#!/usr/bin/env python3
"""cdcheck.py - disc IDs of a music CD, and the verdict on a finished cyanrip rip.
  cdcheck.py ids TOC          "KEY FREEDB ARID AUDIO DATA"   (TOC = the line lxcd.py prints; KEY = MusicBrainz disc ID, ARID = AccurateRip ID)
  cdcheck.py finish BASE/RIP  reads RIP.out, RIP.exit, RIP.flact, the cyanrip log(s) and NAME.pressing.txt; prints "VERDICT<TAB>SOURCE_FOLDER<TAB>NAME<TAB>REASON"
                              and writes everything it looked at to RIP.json
Verdicts:  clean            every track matches AccurateRip (as read, or all at one common shift = another pressing), no read errors
           clean-consistent not in AccurateRip (the disc, or the tracks that do not match); read twice with the same result, no read errors
           not-clean        read errors, reads that do not agree, or AccurateRip knows the disc and a track does not match, or a data track is not a good copy
           failed           the rip did not finish; nothing is known about the disc
           retry            AccurateRip was not reached during the rip"""
import sys, os, re, hashlib, base64, glob, json, subprocess

def parse_toc(line):
    f = line.strip().split('|')
    if len(f) < 5 or not f[1].isdigit(): return None
    return {'leadout': int(f[3]), 'tracks': [tuple(map(int, x.split(':'))) for x in f[4].split(',')]}

def ids(toc):
    tr = toc['tracks']; audio = [t for t in tr if not t[1] & 4]; data = [t for t in tr if t[1] & 4]
    if not audio: return None
    first, last = audio[0][0], audio[-1][0]; lead = toc['leadout']
    after = [t for t in data if t[0] > last]
    if after: lead = after[0][2] - 11400          # enhanced CD: the audio session ends 11400 sectors before the data track
    off = [0] * 100; off[0] = lead + 150
    for n, _, l in audio: off[n] = l + 150
    s = ('%02X%02X' % (first, last) + ''.join('%08X' % o for o in off)).encode()
    mb = base64.b64encode(hashlib.sha1(s).digest()).decode().translate(str.maketrans('+/=', '._-'))
    secs = lambda l: (l + 150) // 75
    n = sum(sum(int(d) for d in str(secs(l))) for _, _, l in tr); t = secs(toc['leadout']) - secs(tr[0][2])
    freedb = '%08x' % (((n % 0xff) << 24) | (t << 8) | len(tr))
    end = toc['leadout']      # AccurateRip counts to the end of the whole disc, a data track included
    a1 = sum(l for _, _, l in audio) + end; a2 = sum(max(l, 1) * k for k, _, l in audio) + end * (last + 1)
    return mb, freedb, '%03d-%08x-%08x-%s' % (len(audio), a1 & 0xffffffff, a2 & 0xffffffff, freedb), len(audio), len(data)

def read(p):
    try: return open(p, encoding='utf-8-sig', errors='replace').read()
    except OSError: return ''

def parse_log(txt):
    g = lambda pat: (re.search(pat, txt, re.M) or [None, None])[1]
    d = {'offset': g(r'^Offset:\s+(\S+)'), 'discid': g(r'^DiscID:\s+(\S+)'), 'release': g(r'^Release ID:\s+(\S+)'), 'cddb': g(r'^CDDB ID:\s+(\S+)'),
         'album': g(r'^Album:\s+(.*)$'), 'artist': g(r'^Album artist:\s+(.*)$'), 'accuraterip': (g(r'^AccurateRip:\s+(.*)$') or '').strip(),
         'errors': g(r'^Ripping errors:\s+(\d+)'), 'finished': g(r'^Ripping finished at\s+(.*)$')}
    tracks, cur, pending = {}, None, []           # problem lines printed while a track is read come before its "Track N ripped..." header
    for line in txt.splitlines():
        h = re.match(r'^Track (\d+) (ripped and encoded successfully!|is data:)', line)
        if h: cur = tracks.setdefault(int(h[1]), {'kind': 'data' if 'data' in h[2] else 'audio', 'lines': [], 'pre': pending}); pending = []; continue
        if re.match(r'^(Done; |Repeating ripping|Frame read failed|cdio error|Error )', line.strip()): pending.append(line.strip()); continue
        if cur is not None: cur['lines'].append(line)
    for t in tracks.values():
        b = '\n'.join(t.pop('lines')); conf = [int(x) for x in re.findall(r'accurately ripped, confidence (\d+)', b)]; r = re.search(r'EAC CRC32:\s+[0-9A-F]{8} \(after (\d+) rips\)', b)
        done = [p for p in t['pre'] if p.startswith('Done;')]
        t['noentry'] = not conf and bool(re.search(r'max confidence: 0\)', b))      # AccurateRip knows the disc, but nobody has sent this track in
        t.update(accurate=bool(conf), confidence=max(conf, default=0), reads=int(r[1]) if r else 0, reread=done[-1] if done else '', crc=(re.search(r'EAC CRC32:\s+([0-9A-F]{8})', b) or [None, None])[1])
    d['tracks'] = tracks
    return d

def safe(s): return re.sub(r'\s+', ' ', re.sub(r'[\\/:*?"<>|\x00-\x1f]', '_', s or '').strip().strip('.'))[:150]

def datatracks(path, out, tracks):
    """the data tracks, from cdraw's result line in RIP.out. -> (what was copied, what is wrong). Adds file and file system to the track."""
    res = {int(m[0]): m for m in re.findall(r'^=== data track (\d+) result: cdraw mode (\d) sectors (\d+) checked (\d+) nocheck (\d+) bad (\d+) runout (\d+) \| (.+)$', out, re.M)}
    files = {os.path.basename(p): p for p in glob.glob(f'{glob.escape(path)}/**/*.bin', recursive=True)}; note, bad = [], []
    for n, t in sorted(tracks.items()):
        if t['kind'] != 'data': continue
        m = res.get(n); p = files.get(m[7].strip()) if m else None
        if m and int(m[5]): bad.append(f'data track {n} has {m[5]} bad sectors'); continue
        if not p or os.path.getsize(p) != int(m[2]) * 2352: bad.append(f'data track {n} was not copied'); continue
        note.append(f'data track {n}: all {m[2]} sectors copied, {m[3]} checksums right' + (f', {m[4]} without a checksum' if int(m[4]) else '') + (f', {m[6]} empty run-out sectors at the end' if int(m[6]) else ''))
        t['file'] = os.path.basename(p)
        try:
            info = json.loads(read(os.path.join(os.path.dirname(p), 'disc-info.json'))); lba = next(x['start_lba'] for x in info['tracks'] if x['track'] == n)
            t['file_system'] = json.loads(subprocess.run([sys.executable, '-I', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'cdinfo.py'), 'iso', p, str(lba)], capture_output=True, text=True, timeout=60).stdout)
        except Exception as e: t['file_system'] = f'not read: {e}'
    return note, bad

def finish(path):
    base, rn = os.path.split(path); out = read(path + '.out'); code = read(path + '.exit').strip(); code = int(code) if code.lstrip('-').isdigit() else None
    logs = sorted(glob.glob(f'{glob.escape(path)}/**/*.log', recursive=True), key=os.path.getmtime)
    again = [p for p in logs if p.endswith('.reread.log')]; logs = [p for p in logs if p not in again]        # read-once rips: second pass over the tracks without a match
    lp = logs[-1] if logs else ''; txt = read(lp) if lp else ''; d = parse_log(txt) if txt else {'tracks': {}}
    once = bool(re.search(r'^=== \S+ cyanrip (?!.*-Z)', out, re.M)); reread = []; ar = d.get('accuraterip') or ''
    for p in again if txt else []:
        e = parse_log(read(p)); d['errors'] = str(int(d['errors']) + int(e['errors'])) if d.get('errors') and e.get('errors') else None      # an error in either pass counts
        d['finished'] = d.get('finished') and e.get('finished') and e.get('discid') == d.get('discid'); ar = e['accuraterip'] if ar.startswith('found') else ar
        for n, t in e['tracks'].items():
            if n in d['tracks'] and t['kind'] == 'audio': d['tracks'][n] = t; reread.append(n)
    audio = {n: t for n, t in d['tracks'].items() if t['kind'] == 'audio'}
    if once:
        for n, t in audio.items():
            if n not in reread: t['reads'] = 1
    press = read(lp[:-4] + '.pressing.txt') if lp else ''; shift = None; pm = re.search(r'^shift (-?\d+) matched (\d+) of (\d+)', press, re.M)
    pt = {int(n): (ok == 'ok', int(c)) for n, ok, c in re.findall(r'^track (\d+) (ok|no) (\d+) ', press, re.M)}
    if pm and int(pm[1]) and set(pt) == set(audio):          # compared at one common shift: that replaces the comparison of the audio as read
        shift = int(pm[1])
        for n, (ok, c) in pt.items(): audio[n]['accurate'] = ok and c > 0; audio[n]['confidence'] = c if ok else 0
    bad = [l[2:] for l in read(path + '.flact').splitlines() if l.strip() and not l.startswith('0 ')]
    acc = sum(t['accurate'] for t in audio.values()); errs = int(d['errors']) if d.get('errors') else None; miss = ', '.join(str(n) for n, t in sorted(audio.items()) if not t['accurate'])
    norepeat = [n for n, t in audio.items() if 'no matches' in t['reread']]; single = [n for n, t in audio.items() if not t['accurate'] and not t['reread'].startswith('Done; (') and t['reads'] < 2]
    noentry = [n for n, t in audio.items() if t['noentry'] and not t['accurate']]
    dnote, dbad = datatracks(path, out, d['tracks'])
    lst = lambda x: ', '.join(map(str, sorted(x)))
    if code is None: v, why = 'failed', 'the rip did not finish (no exit code)'
    elif not txt: v, why = 'failed', 'cyanrip wrote no log: ' + (re.findall(r'^(?!===).*\S.*$', out, re.M)[-1:] or ['?'])[0][:200]
    elif code in (90, 91, 92) and not errs: v, why = 'not-clean', {90: 'another disc was in the drive for the second read', 91: 'the second read did not finish', 92: 'the second read could not be put in place'}[code]
    elif code == 93 and not errs: v, why = 'not-clean', '; '.join(dbad) or 'the data track could not be read'
    elif code != 0 or (errs or 0) > 0: v, why = 'not-clean', f'{errs} read errors (cyanrip exit {code})'
    elif not audio or errs is None or not d.get('finished'): v, why = 'failed', 'the rip stopped before the last track'
    elif bad: v, why = 'not-clean', 'FLAC test failed: ' + ', '.join(bad[:5])
    elif acc == len(audio): v, why = 'clean', f'all {acc} tracks match AccurateRip' + (f' as another pressing, shift {shift} samples' if shift else '') + f' (lowest confidence {min(t["confidence"] for t in audio.values())})'
    elif norepeat: v, why = 'not-clean', 'reads did not agree on track ' + lst(norepeat)
    elif not shift and not ar.startswith('found') and not ar.startswith('not found') and not ar.startswith('disabled'): v, why = 'retry', f'AccurateRip was not reached during the rip ({ar or "?"})'
    elif once and single: v, why = 'not-clean', 'read only once and no AccurateRip match: track ' + lst(single)
    elif shift: v, why = 'not-clean', f'another pressing (shift {shift} samples), but only {acc} of {len(audio)} tracks match (not: track {miss})'
    elif ar.startswith('found') and acc and not single and acc + len(noentry) == len(audio): v, why = 'clean-consistent', f'{acc} of {len(audio)} tracks match AccurateRip; it has no entry for track {lst(noentry)}, read twice with the same result'
    elif ar.startswith('found'): v, why = 'not-clean', f'AccurateRip knows this disc, but only {acc} of {len(audio)} tracks match (not: track {miss})'
    elif single: v, why = 'not-clean', 'no matching second read for track ' + lst(single)
    else: v, why = 'clean-consistent', 'not in AccurateRip; every track was read twice with the same result'
    if v.startswith('clean'):
        if dbad: v, why = 'not-clean', '; '.join(dbad) + f' ({why})'
        elif dnote: why += '; ' + '; '.join(dnote)
    artist, album = d.get('artist') or '', d.get('album') or ''
    name = safe(f'{artist} - {album}' if artist and album and not album.startswith('Unknown CD') else 'Unknown CD') + f' [{d.get("cddb") or rn}]'
    json.dump({'rip': rn, 'verdict': v, 'reason': why, 'exit': code, 'read_once': once, 'read_again': reread, 'shift': shift, **d}, open(path + '.json', 'w'), indent=1, ensure_ascii=False)
    print('\t'.join((v, os.path.dirname(lp) if lp else '-', name, why)))          # no empty field: bash read with IFS=tab would merge them

if __name__ == '__main__':
    a = sys.argv[1:]
    if len(a) == 2 and a[0] == 'ids':
        t = parse_toc(a[1]); r = ids(t) if t else None
        if not r: sys.exit(1)
        print(*r)
    elif len(a) == 2 and a[0] == 'finish': finish(a[1])
    else: sys.exit(__doc__)
