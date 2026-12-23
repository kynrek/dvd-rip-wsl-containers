#!/usr/bin/env python3
"""protdetect.py - what copy protection / authored filler is on a DVD ISO, from the ISO alone (opened read-only).

  protdetect.py ISO [ISO ...]     analyse, print one summary line each, store in Postgres table disc_protection
  protdetect.py --json ISO        print the full analysis as JSON, store nothing (works on partial raw images too)
  protdetect.py --all             every library ISO (disc.iso_path) not yet analysed by this version; one copy at a time
  protdetect.py --lba ISO LBA[-LBA] ...   which VOB / cell / title / PGC each LBA belongs to (is it in played video?)

What it looks at (this repo only uses --classify; the other modes need a Postgres database):
  - the IFO cell map of every title set: which VOB sectors any title PGC plays, cell commands, cell times
  - every VOB sector: MPEG pack / all zero / 0xEF fill / "READ ERROR" text / other junk, as runs
  - periodic junk runs (e.g. 240 of every 256 sectors) = mastered bad-sector protection (ARccOS / RipGuard type)
  - decoy titles: impossible bit rates, cells past the end of the VOBs, overlapping or looping cell lists, 99-title VMGs
  - IFO vs BUP differences and IFO header sizes that do not match the files (MakeMKV "BUP offset" message)
  - CSS scrambling still present (a raw, undecrypted image) and the region mask
Schemes written: bad-sector protection | structure protection | ifo/bup mismatch | filler in played video | none detected.
"""
import sys, os, json, hashlib, subprocess, time, re
VERSION = 'protdetect 1.1 (2026-12-22)'
S = 2048
PSQL = ['docker', 'exec', '-i', 'postgres', 'psql', '-U', 'postgres', '-d', 'disc_library', '-qAt', '-v', 'ON_ERROR_STOP=1']
be = lambda b: int.from_bytes(b, 'big')
le = lambda b: int.from_bytes(b, 'little')
bcd = lambda b: (b >> 4) * 10 + (b & 15)

def tsec(t):
    """DVD BCD playback time -> seconds"""
    return bcd(t[0]) * 3600 + bcd(t[1]) * 60 + bcd(t[2]) + (bcd(t[3] & 0x3f) / (30 if t[3] >> 6 == 3 else 25) if t[3] >> 6 else 0)

class Iso:
    def __init__(s, path):
        s.path = path; s.f = open(path, 'rb'); s.size = os.path.getsize(path)
    def rd(s, lba, n=1): s.f.seek(lba * S); return s.f.read(n * S)
    def readdir(s, lba, size):
        d = s.rd(lba, (size + S - 1) // S); i = 0; o = {}
        while i < len(d):
            l = d[i]
            if l == 0: i = (i // S + 1) * S; continue
            r = d[i:i+l]; o[r[33:33+r[32]].decode('latin1').split(';')[0].upper()] = (le(r[2:6]), le(r[10:14])); i += l
        return o

def pgcs_of(data, base, start_entries):
    """list of PGC byte offsets in a PGCIT-like table at `base` (entries 8 bytes after an 8-byte header)"""
    n = be(data[base:base+2]); out = []
    for k in range(min(n, 999)):
        e = base + 8 + k * 8
        if e + 8 > len(data): break
        out.append((be(data[e:e+4]), base + be(data[e+4:e+8])))
    return out

def parse_pgc(data, off):
    if off + 0xEC > len(data): return None
    nprog, ncell = data[off+2], data[off+3]; dur = tsec(data[off+4:off+8])
    cmd_off, cpb_off = be(data[off+0xE4:off+0xE6]), be(data[off+0xE8:off+0xEA])
    cells = []
    if cpb_off:
        for c in range(ncell):
            e = off + cpb_off + c * 24
            if e + 24 > len(data): break
            x = data[e:e+24]
            cells.append({'n': c + 1, 'cmd': x[3], 'block': x[0] >> 6, 'ilv': bool(x[0] & 4), 'sec': round(tsec(x[4:8]), 2),
                          'first': be(x[8:12]), 'last': be(x[20:24])})
    pre = post = cellc = 0; jumps = 0
    if cmd_off and off + cmd_off + 8 <= len(data):
        c = off + cmd_off; pre, post, cellc = be(data[c:c+2]), be(data[c+2:c+4]), be(data[c+4:c+6])
        for k in range(min(pre + post + cellc, 512)):
            cm = data[c+8+k*8:c+16+k*8]
            if len(cm) == 8 and (cm[0] >> 5) in (1, 2, 3): jumps += 1   # goto/link/jump groups
    return {'programs': nprog, 'cells': cells, 'sec': round(dur, 1), 'pre': pre, 'post': post, 'cellcmds': cellc, 'jumps': jumps}

def analyse(path, scan=True):
    iso = Iso(path); out = {'iso': path, 'iso_bytes': iso.size, 'version': VERSION}
    pvd = iso.rd(16); out['volume_id'] = pvd[40:72].decode('latin1').strip()
    root = pvd[156:190]; top = iso.readdir(le(root[2:6]), le(root[10:14]))
    vt = iso.readdir(*top['VIDEO_TS']); files = {k: v for k, v in vt.items() if k}
    lines = []; ifos = {}
    for name in sorted(files):
        if name.endswith('.IFO'):
            lba, size = files[name]; d = iso.rd(lba, (size + S - 1) // S)[:size]; ifos[name] = d
            lines.append(f'{name}:{hashlib.md5(d).hexdigest()}')
    out['ifo_fp'] = hashlib.md5(('\n'.join(lines) + '\n').encode()).hexdigest()
    st = {'bup_diff': [], 'header_mismatch': [], 'notes': []}
    # VMG
    vmg = ifos.get('VIDEO_TS.IFO', b'')
    ntitles = 0; tts = []
    if len(vmg) > 0x100:
        out['region_mask'] = vmg[0x23]; out['regions_playable'] = [r + 1 for r in range(8) if not (vmg[0x23] >> r) & 1]
        out['title_sets'] = be(vmg[0x3E:0x40])
        tt = be(vmg[0xC4:0xC8]) * S
        if tt and tt + 8 <= len(vmg):
            ntitles = be(vmg[tt:tt+2])
            for k in range(ntitles):
                e = tt + 8 + k * 12; x = vmg[e:e+12]
                if len(x) == 12: tts.append({'title': k + 1, 'angles': x[1], 'chapters': be(x[2:4]), 'vts': x[6], 'vts_ttn': x[7]})
    out['titles'] = ntitles
    # BUP vs IFO
    for name, d in ifos.items():
        b = name[:-3] + 'BUP'
        if b in files:
            lba, size = files[b]; bd = iso.rd(lba, (size + S - 1) // S)[:size]
            if bd != d: st['bup_diff'].append(name)
    # title sets
    vts_list = []; allvob = []; cell_ranges = []   # (abs_first, abs_last, vts, pgc, cell, secs, cmd)
    for name in sorted(ifos):
        if not (name.startswith('VTS_') and name.endswith('_0.IFO')): continue
        d = ifos[name]; v = int(name[4:6]); ifo_lba, ifo_size = files[name]
        vobs = sorted((files[k][0], files[k][0] + (files[k][1] + S - 1) // S, k) for k in files if k.startswith(f'VTS_{v:02d}_') and k.endswith('.VOB') and not k.endswith('_0.VOB'))
        if len(d) < 0x100: continue
        tt_start = ifo_lba + be(d[0xC4:0xC8])
        vts_last = be(d[0x0C:0x10]); ifo_last = be(d[0x1C:0x20])
        bup = files.get(name[:-3] + 'BUP')
        if bup and bup[0] != ifo_lba + vts_last - ifo_last: st['header_mismatch'].append(f'VTS {v}: BUP at {bup[0]}, header says {ifo_lba + vts_last - ifo_last}')
        if vobs and tt_start != vobs[0][0]: st['header_mismatch'].append(f'VTS {v}: title VOBs at {vobs[0][0]}, IFO says {tt_start}')
        vob_lo = vobs[0][0] if vobs else tt_start; vob_hi = vobs[-1][1] if vobs else tt_start
        for a, b, k in vobs: allvob.append((a, b, k, v))
        pg = be(d[0xCC:0xD0]) * S; pgcs = []
        if pg and pg + 8 <= len(d):
            for cat, off in pgcs_of(d, pg, 0):
                p = parse_pgc(d, off)
                if p is None: continue
                p['n'] = len(pgcs) + 1; p['entry'] = bool(cat >> 31); p['title_no'] = (cat >> 24) & 0x7f; pgcs.append(p)
        cadt = be(d[0xE0:0xE4]) * S; ncadt = 0
        if cadt and cadt + 8 <= len(d): ncadt = max(0, (be(d[cadt+4:cadt+8]) + 1 - 8) // 12)
        for p in pgcs:
            secs_total = 0; secs_t = 0; beyond = 0
            for c in p['cells']:
                a, b = tt_start + c['first'], tt_start + c['last']
                if c['last'] < c['first'] or b >= vob_hi + 1: beyond += 1
                else:
                    cell_ranges.append((a, b, v, p['n'], c['n'], c['sec'], c['cmd']))
                    if not c['ilv']: secs_total += b - a + 1; secs_t += c['sec']
            p['sectors'] = secs_total; p['bad_cells'] = beyond
            p['mbps'] = round(secs_total * S * 8 / secs_t / 1e6, 1) if secs_t > 0 else None
        vts_list.append({'vts': v, 'vob_lba': [vob_lo, vob_hi], 'pgcs': pgcs, 'c_adt_cells': ncadt})
    out['vts'] = [{'vts': x['vts'], 'vob_lba': x['vob_lba'], 'pgcs': len(x['pgcs']), 'c_adt_cells': x['c_adt_cells']} for x in vts_list]
    # decoy / bogus structure
    decoy = []
    for x in vts_list:
        cnt = {}
        for p in x['pgcs']:
            if p['entry']: k = tuple((c['first'], c['last']) for c in p['cells']); cnt.setdefault(k, []).append(p['n'])
        for p in x['pgcs']:
            why = []
            if p['bad_cells']: why.append(f"{p['bad_cells']} cells outside the VOBs")
            if p['mbps'] and p['mbps'] > 11: why.append(f"impossible bit rate {p['mbps']} Mb/s")
            if p['sec'] and p['sec'] < 1 and p['sectors'] > 5000: why.append('long data, no playing time')
            key = tuple((c['first'], c['last']) for c in p['cells'])
            same = cnt.get(key, []) if p['entry'] and key else []
            if len(same) >= 3 and p['n'] != same[0]: why.append(f"one of {len(same)} titles in VTS {x['vts']} with identical cells (first PGC {same[0]})")   # a pair is normal (commentary / audio variants)
            firsts = [c['first'] for c in p['cells']]
            if len(firsts) > 3 and sum(1 for i in range(1, len(firsts)) if firsts[i] < firsts[i-1]) > len(firsts) // 3: why.append('cells play out of order')
            if why: decoy.append({'vts': x['vts'], 'pgc': p['n'], 'entry': p['entry'], 'sec': p['sec'], 'why': why})
    st['decoy_pgcs'] = decoy[:60]; st['decoy_pgc_count'] = len(decoy)
    st['pgc_total'] = sum(len(x['pgcs']) for x in vts_list)
    # sector scan
    played = merge([(a, b + 1) for a, b, *_ in cell_ranges])
    out['played_sectors'] = sum(b - a for a, b in played)
    out['vob_sectors'] = sum(b - a for a, b, *_ in allvob)
    runs = []; scr = packs = 0
    if scan:
        ZERO = bytes(S); EF = b'\xef' * S
        for a, b, k, v in sorted(allvob):
            cur = None; lba = a
            iso.f.seek(a * S)
            while lba < b:
                buf = iso.f.read(min(512, b - lba) * S)
                if not buf: runs.append(['missing', lba, b - lba, k]); break
                for i in range(0, len(buf), S):
                    sec = buf[i:i+S]
                    if sec[:4] == b'\0\0\1\xba':
                        kind = None; packs += 1
                        if len(sec) > 21 and sec[17] in (0xe0, 0xbd) and sec[14:17] == b'\0\0\1' and sec[20] & 0x30: scr += 1
                    elif sec == ZERO: kind = 'zero'
                    elif sec == EF or sec.count(0xef) > 1900: kind = 'ef'
                    elif b'READ ERROR' in sec: kind = 'readerror'
                    else: kind = 'junk'
                    if kind:
                        if cur and cur[0] == kind and cur[1] + cur[2] == lba: cur[2] += 1
                        else: cur = [kind, lba, 1, k]; runs.append(cur)
                    lba += 1
    out['scrambled_packs'] = scr; out['packs'] = packs
    # where each run sits
    def where(a, n):
        hits = [(v, p, c, s, cmd) for (x, y, v, p, c, s, cmd) in cell_ranges if x < a + n and y >= a]
        return hits
    rr = []
    for kind, a, n, k in runs:
        h = where(a, n); vobstart = any(a - x[0] < 20000 for x in allvob if x[2] == k)
        long_pgcs = {(v, p) for v, p, c, s, cmd in h if any(pp['n'] == p and pp['sec'] > 300 and not any(d['vts'] == v and d['pgc'] == p for d in decoy) for x in vts_list if x['vts'] == v for pp in x['pgcs'])}
        rr.append({'kind': kind, 'lba': a, 'n': n, 'vob': k, 'played': bool(h), 'in_long_title': bool(long_pgcs),
                   'cells': sorted({f'{v}/{p}/{c}' for v, p, c, s, cmd in h})[:6], 'short_cells': all(s < 3 for *_, s, cmd in h) if h else None,
                   'cell_cmd': any(cmd for *_, cmd in h), 'near_vob_start': vobstart})
    out['runs_total'] = len(rr)
    # periodicity among non-zero junk runs
    jr = [r for r in rr if r['kind'] in ('ef', 'readerror', 'junk')]
    per = periodic(jr); out['periodic'] = per
    st_runs = {k: sum(r['n'] for r in rr if r['kind'] == k) for k in ('zero', 'ef', 'readerror', 'junk', 'missing')}
    out['sectors_by_kind'] = st_runs
    out['runs'] = rr[:200]
    out['structure'] = st
    out['verdicts'] = classify(out, rr, jr, per, st)
    if not scan:
        out['_cells'] = cell_ranges; out['_vobs'] = allvob
        out['_pgcs'] = {(x['vts'], p['n']): p for x in vts_list for p in x['pgcs']}; out['_decoy'] = {(d['vts'], d['pgc']) for d in decoy}
    return out

def merge(rs):
    m = []
    for a, b in sorted(rs):
        if m and a <= m[-1][1]: m[-1][1] = max(m[-1][1], b)
        else: m.append([a, b])
    return m

def periodic(jr):
    """runs that repeat with one period and one length (mastered pattern). Returns {period, length, count, first} or None"""
    if len(jr) < 4: return None
    best = None
    for i in range(len(jr) - 3):
        p = jr[i+1]['lba'] - jr[i]['lba']; L = jr[i+1]['n']; c = 1; j = i + 1
        while j + 1 < len(jr) and jr[j+1]['lba'] - jr[j]['lba'] == p and jr[j]['n'] == L: c += 1; j += 1
        if c >= 3 and (not best or c > best['count']): best = {'period': p, 'length': L, 'count': c + 1, 'first': jr[i]['lba']}
    return best

def classify(out, rr, jr, per, st):
    v = []
    junk_in_title = [r for r in jr if r['in_long_title'] and not r['short_cells'] and not r['cell_cmd']]
    junk_other = [r for r in jr if r not in junk_in_title]
    jn = lambda rs: sum(r['n'] for r in rs)
    ev = lambda rs: [f"{r['lba']}+{r['n']} {r['kind']} {r['vob']}" + (f" cells {','.join(r['cells'][:3])}" if r['cells'] else ' (no cell)') for r in rs[:40]]
    if junk_other and (per or all(r['near_vob_start'] or not r['played'] or r['short_cells'] or r['cell_cmd'] for r in junk_other)):
        conf = 'high' if per and per['count'] >= 6 else 'medium'
        v.append(('bad-sector protection', conf, {'sectors': jn(junk_other), 'runs': len(junk_other), 'periodic': per,
                  'fill': sorted({r['kind'] for r in junk_other}), 'where': 'outside played cells / in short or command-jumped cells / VOB start', 'ranges': ev(junk_other)}))
    elif junk_other:
        v.append(('bad-sector protection', 'low', {'sectors': jn(junk_other), 'runs': len(junk_other), 'ranges': ev(junk_other)}))
    if junk_in_title:
        conf = 'medium' if per and any(r['lba'] >= per['first'] for r in junk_in_title) else 'high'
        v.append(('filler in played video', conf, {'note': 'junk/0xEF inside cells of a real (>5 min, not decoy) title: the ripper filled sectors it could not read; check the disc',
                  'sectors': jn(junk_in_title), 'runs': len(junk_in_title), 'ranges': ev(junk_in_title)}))
    zr = [r for r in rr if r['kind'] == 'zero' and r['in_long_title'] and not r['short_cells'] and r['n'] >= 16]
    if zr:
        v.append(('zero sectors in played video', 'low', {'note': 'all-zero sectors inside a real title: a raw copy skipped them (damage) OR the disc is authored blank there; only a re-read of the disc (discheck) tells which',
                  'sectors': jn(zr), 'runs': len(zr), 'ranges': ev(zr)}))
    dc = st['decoy_pgc_count']
    if dc >= 5 or out['titles'] >= 60:
        v.append(('structure protection', 'high' if dc >= 10 else 'medium', {'titles': out['titles'], 'decoy_pgcs': dc, 'pgcs': st['pgc_total'], 'examples': st['decoy_pgcs'][:15]}))
    elif dc:
        v.append(('structure oddity (probably authoring)', 'low', {'titles': out['titles'], 'decoy_pgcs': dc, 'examples': st['decoy_pgcs'][:10]}))
    if st['bup_diff'] or st['header_mismatch']:
        v.append(('ifo/bup mismatch', 'medium' if st['header_mismatch'] else 'low', {'bup_differs': st['bup_diff'], 'header': st['header_mismatch'][:20]}))
    if out.get('scrambled_packs'):
        v.append(('css still scrambled in image', 'high', {'scrambled_packs': out['scrambled_packs'], 'packs': out['packs'], 'note': 'raw undecrypted image; CSS is not damage'}))
    if not v: v.append(('none detected', 'medium', {'titles': out['titles'], 'pgcs': st['pgc_total']}))
    return [{'scheme': s, 'confidence': c, 'evidence': e} for s, c, e in v]

def store(a):
    q = lambda s: "'" + str(s).replace(chr(0), "").replace(chr(92) + "u0000", "").replace("'", "''") + "'"
    sql = ['BEGIN;', f"DELETE FROM disc_protection WHERE iso_path = {q(a['iso'])};"]
    info = {k: a.get(k) for k in ('volume_id', 'titles', 'title_sets', 'regions_playable', 'played_sectors', 'vob_sectors', 'sectors_by_kind', 'periodic', 'runs_total', 'packs', 'scrambled_packs', 'vts')}
    info['structure'] = {k: a['structure'][k] for k in ('decoy_pgc_count', 'pgc_total', 'bup_diff', 'header_mismatch')}
    for v in a['verdicts']:
        sql.append(f"INSERT INTO disc_protection (iso_path, ifo_fp, volume_label, scheme, confidence, evidence, summary, detector_version) VALUES "
                   f"({q(a['iso'])}, {q(a['ifo_fp'])}, {q(a['volume_id'])}, {q(v['scheme'])}, {q(v['confidence'])}, {q(json.dumps(v['evidence']))}::jsonb, {q(json.dumps(info))}::jsonb, {q(VERSION)});")
    sql.append('COMMIT;')
    subprocess.run(PSQL, input='\n'.join(sql).encode(), check=True, stdout=subprocess.DEVNULL)

def line(a):
    return f"{os.path.basename(a['iso'])} | " + '; '.join(f"{v['scheme']} ({v['confidence']})" for v in a['verdicts']) + f" | titles {a['titles']}, decoy PGCs {a['structure']['decoy_pgc_count']}, by kind {a['sectors_by_kind']}"

def run_one(p, db=True):
    try: a = analyse(p)
    except Exception as e:
        a = {'iso': p, 'ifo_fp': '', 'volume_id': '', 'titles': 0, 'structure': {'decoy_pgc_count': 0, 'pgc_total': 0, 'bup_diff': [], 'header_mismatch': []}, 'sectors_by_kind': {},
             'verdicts': [{'scheme': 'error', 'confidence': 'n/a', 'evidence': {'error': f'{type(e).__name__}: {e}'}}]}
    if db: store(a)
    print(time.strftime('%m-%d %H:%M:%S'), line(a), flush=True); return a

def todo():
    """library ISOs with no result from this version, or replaced (re-ripped) since they were analysed"""
    r = subprocess.run(PSQL + ['-F', '|', '-c', f"SELECT d.iso_path, coalesce(extract(epoch FROM (SELECT max(p.detected_at) FROM disc_protection p WHERE p.iso_path = d.iso_path AND p.detector_version = '{VERSION}')), 0) FROM disc d ORDER BY d.loaded DESC"], capture_output=True, text=True, check=True)
    out = []
    for ln in r.stdout.split('\n'):
        if '|' not in ln: continue
        p, t = ln.rsplit('|', 1)
        try:
            if os.stat(p).st_mtime > float(t): out.append(p)
        except (OSError, ValueError): pass
    return out

if __name__ == '__main__':
    a = sys.argv[1:]
    if not a: sys.exit(__doc__)
    if a[0] == '--json':
        for p in a[1:]: print(json.dumps(analyse(p), indent=1))
    elif a[0] == '--lba':
        A = analyse(a[1], scan=False); cells = A.pop('_cells'); vobs = A.pop('_vobs'); pg = A.pop('_pgcs')
        for spec in a[2:]:
            lo, _, hi = spec.partition('-'); lo = int(lo); hi = int(hi or lo)
            vob = [f'{k} (+{lo - x})' for x, y, k, v in vobs if x <= lo < y]
            hit = sorted({(v, p, c) for x, y, v, p, c, s, cmd in cells if x <= hi and y >= lo})
            tit = sorted({(v, p, pg[(v, p)]['sec'], pg[(v, p)]['entry']) for v, p, c in hit})
            print(f"LBA {spec}: {vob[0] if vob else 'not in a title VOB'} | " + (('played by ' + ', '.join(f'VTS {v} PGC {p} ({int(s)//60} min{", title entry" if e else ""})' for v, p, s, e in tit[:12]) + (f' and {len(tit)-12} more' if len(tit) > 12 else ''))
                                                                                if tit else 'NOT in any cell any PGC plays'))
            for v, p, c in hit[:3]:
                cl = pg[(v, p)]['cells']; me = cl[c - 1]; t0 = sum(x['sec'] for x in cl[:c - 1])
                print(f"    VTS {v} PGC {p} cell {c}/{len(cl)}: {me['sec']:.0f} s long, starts {int(t0)//60}:{int(t0)%60:02d} into the title, cell command {me['cmd'] or 'none'}, PGC jumps {pg[(v, p)]['jumps']}")
    elif a[0] == '--classify':
        # discheck.sh: are these bad runs (LBA:count,...) copy protection outside the video, or inside a real title?
        A = analyse(a[1], scan=False); cells = A['_cells']; pg = A['_pgcs']; dec = A['_decoy']; prot = vid = 0; vr = []
        for x in filter(None, (a[2] if len(a) > 2 else '').split(',')):
            s0, n = map(int, x.split(':'))
            real = [(s, cmd) for c0, c1, v, p, c, s, cmd in cells if c0 < s0 + n and c1 >= s0 and pg[(v, p)]['sec'] > 300 and (v, p) not in dec]
            if any(s >= 3 and not cmd for s, cmd in real): vid += n; vr.append(f'{s0}+{n}')
            else: prot += n
        print(f'PROT {prot} VIDEO {vid}' + (' ' + ','.join(vr[:20]) if vr else ''))
    elif a[0] == '--all':
        import fcntl; lk = open('/tmp/protdetect.lock', 'w')
        try: fcntl.flock(lk, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError: sys.exit('already running')
        for p in todo(): run_one(p)
        print(time.strftime('%m-%d %H:%M:%S'), 'done', flush=True)
    else:
        for p in a: run_one(p, db=True)
