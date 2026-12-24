#!/usr/bin/env python3
"""cdinfo.py /dev/srN : everything a music CD says about itself, as JSON. Reads only the disc's administration, not the songs; a few seconds.
Raw answers of the drive are kept as hex next to what they mean, so nothing is lost when something is not understood here. A question the drive cannot answer is left out ("errors").
cdinfo.py iso FILE FIRST_LBA : the file system in a raw data track (2352-byte sectors): volume details and file list."""
import sys, os, fcntl, ctypes, json, time, struct
class Hdr(ctypes.Structure):
    _fields_ = [('interface_id', ctypes.c_int), ('dxfer_direction', ctypes.c_int), ('cmd_len', ctypes.c_ubyte), ('mx_sb_len', ctypes.c_ubyte), ('iovec_count', ctypes.c_ushort),
                ('dxfer_len', ctypes.c_uint), ('dxferp', ctypes.c_void_p), ('cmdp', ctypes.c_void_p), ('sbp', ctypes.c_void_p), ('timeout', ctypes.c_uint), ('flags', ctypes.c_uint),
                ('pack_id', ctypes.c_int), ('usr_ptr', ctypes.c_void_p), ('status', ctypes.c_ubyte), ('masked_status', ctypes.c_ubyte), ('msg_status', ctypes.c_ubyte), ('sb_len_wr', ctypes.c_ubyte),
                ('host_status', ctypes.c_ushort), ('driver_status', ctypes.c_ushort), ('resid', ctypes.c_int), ('duration', ctypes.c_uint), ('info', ctypes.c_uint)]
def cmd(fd, cdb, n):
    c = (ctypes.c_ubyte * len(cdb))(*cdb); b = ctypes.create_string_buffer(n); s = ctypes.create_string_buffer(32)
    h = Hdr(ord('S'), -3, len(cdb), 32, 0, n, ctypes.addressof(b), ctypes.addressof(c), ctypes.addressof(s), 15000); fcntl.ioctl(fd, 0x2285, h)
    if h.status or h.host_status or h.driver_status & 0xF7: raise OSError(0, f'sense {s.raw[2] & 15:x}/{s.raw[12]:02x}/{s.raw[13]:02x}')
    return b.raw[:n - max(h.resid, 0)]
u16 = lambda b, o=0: struct.unpack_from('>H', b, o)[0]
s32 = lambda b, o=0: struct.unpack_from('>i', b, o)[0]
bcd = lambda v: (v >> 4) * 10 + (v & 15)
msf = lambda l: '%02d:%02d:%02d' % ((l + 150) // 4500, (l + 150) // 75 % 60, (l + 150) % 75)

def fulltoc(b):      # READ TOC format 2: every entry of the lead-in's Q channel, all sessions
    out = []
    for i in range(4, min(len(b), u16(b) + 2) - 10, 11):
        e = b[i:i + 11]; out.append({'session': e[0], 'adr': e[1] >> 4, 'control': e[1] & 15, 'point': '%02X' % e[3], 'msf': [e[4], e[5], e[6]], 'pmsf': [e[8], e[9], e[10]]})
    return out
CDT = {0x80: 'title', 0x81: 'performer', 0x82: 'songwriter', 0x83: 'composer', 0x84: 'arranger', 0x85: 'message', 0x86: 'disc_id', 0x87: 'genre', 0x8E: 'code'}
def cdtext(b):       # READ TOC format 5: 18-byte packs -> {language block: {track: {field: text}}}
    packs = [b[i:i + 18] for i in range(4, min(len(b), u16(b) + 2) - 17, 18)]; code = {}
    for p in packs:
        if p[0] == 0x8F and p[1] == 0: code[p[3] >> 4 & 7] = p[4]
    buf = {}; first = {}
    for p in packs:
        blk, dbl = p[3] >> 4 & 7, p[3] >> 7
        if p[0] in CDT: buf.setdefault((blk, p[0], dbl), bytearray()).extend(p[4:16]); first.setdefault((blk, p[0]), p[1] & 127)
    out = {}
    for (blk, t, dbl), d in buf.items():
        if t == 0x87: d = d[2:]
        enc = 'cp932' if dbl or code.get(blk) == 0x80 else 'latin-1'; prev = ''
        parts = bytes(d).decode(enc, 'replace').split('\0') if not dbl else [x.decode(enc, 'replace') for x in split2(bytes(d))]
        for k, x in enumerate(parts):
            if x == '\t': x = prev
            if x: out.setdefault(str(blk), {}).setdefault(str(first[(blk, t)] + k), {})[CDT[t]] = x; prev = x
    return out
def split2(d):
    r, c = [], bytearray()
    for i in range(0, len(d) - 1, 2):
        if d[i:i + 2] == b'\0\0': r.append(bytes(c)); c = bytearray()
        else: c += d[i:i + 2]
    return r + [bytes(c)]

def disc(dev):
    fd = os.open(dev, os.O_RDONLY | os.O_NONBLOCK); t0 = time.time(); r = {'made_by': 'cdinfo.py 1', 'read_at': time.strftime('%Y-%m-%dT%H:%M:%S%z')}; err = {}
    def ask(name, f):
        try: v = f()
        except Exception as e: err[name] = str(e)[:80]; return None
        if v not in (None, '', {}, []): r[name] = v
        return v
    q = cmd(fd, [0x12, 0, 0, 0, 96, 0], 96); r['drive'] = ' '.join(q[8:36].decode('latin-1').split())      # maker, model, firmware; no serial number
    tb = cmd(fd, [0x43, 0, 0, 0, 0, 0, 0, 3, 0x24, 0], 804); first, last = tb[2], tb[3]; tr = {}
    for i in range(4, u16(tb) + 2 - 7, 8): tr[tb[i + 2]] = (tb[i + 1] & 15, s32(tb, i + 4))
    lead = tr[0xAA][1]; r['toc'] = {'first_track': first, 'last_track': last, 'leadout_lba': lead, 'leadout_msf': msf(lead), 'raw': tb[:u16(tb) + 2].hex()}
    def raw(fmt, n=4096, trk=0, m=0): b = cmd(fd, [0x43, m, fmt, 0, 0, 0, trk, n >> 8, n & 255, 0], n); return b[:u16(b) + 2]
    ask('sessions', lambda: (lambda b: {'first': b[2], 'last': b[3], 'last_session_first_track': b[6], 'last_session_start_lba': s32(b, 8)})(raw(1, 12)))
    ask('full_toc', lambda: (lambda b: {'entries': fulltoc(b), 'raw': b.hex()})(raw(2, 4096, 1, 2)))
    ask('atip', lambda: (lambda b: {'raw': b.hex(), 'meaning': 'a recordable disc (CD-R/RW), not a pressed one'} if len(b) > 8 else None)(raw(4, 64, 0, 2)))
    ask('cd_text', lambda: (lambda b: {'blocks': cdtext(b), 'raw': b.hex()} if len(b) > 4 else None)(raw(5, 9216)))
    ask('disc_information', lambda: (lambda b: {'status': ['empty', 'incomplete', 'complete', 'other'][b[2] & 3], 'last_session': ['empty', 'incomplete', 'reserved', 'complete'][b[2] >> 2 & 3], 'erasable': bool(b[2] & 16),
        'sessions': b[4] | b[9] << 8, 'disc_type': {0: 'CD-DA or CD-ROM', 0x10: 'CD-I', 0x20: 'CD-ROM XA', 0xFF: 'undefined'}.get(b[8], hex(b[8])), 'raw': b.hex()})(cmd(fd, [0x51, 0, 0, 0, 0, 0, 0, 0, 34, 0], 34)))
    ask('profile', lambda: {8: 'CD-ROM (pressed)', 9: 'CD-R', 10: 'CD-RW'}.get(u16(cmd(fd, [0x46, 2, 0, 0, 0, 0, 0, 0, 8, 0], 8), 6)))
    def sub(fmt, t): b = cmd(fd, [0x42, 2, 0x40, fmt, 0, 0, t, 0, 24, 0], 24); return b if b[8] & 128 else None
    ask('barcode', lambda: (lambda b: b and b[9:22].decode('latin-1').strip('\0 '))(sub(2, 0)))
    if last > first: os.posix_fadvise(fd, 0, 0, 4)
    def qat(l):      # Q channel at a sector -> (track, index) or None. READ CD, no main data, formatted Q
        for k in range(3):
            try: b = cmd(fd, [0xBE, 0, *struct.pack('>i', l), 0, 0, 1, 0, 2, 0], 16)
            except OSError: continue
            if b[0] & 15 == 1: return bcd(b[1]), bcd(b[2])
            l += 1      # this sector carries the barcode or song code instead of the position
        return None
    tracks = []; end = time.time() + 12      # the rip waits for this
    for t in range(first, last + 1):
        c, l = tr[t]; n = tr[t + 1][1] if t < last else lead
        d = {'track': t, 'kind': 'data' if c & 4 else 'audio', 'control': c, 'pre_emphasis': bool(c & 1) and not c & 4, 'copy_permitted': bool(c & 2), 'four_channel': bool(c & 8) and not c & 4, 'start_lba': l, 'start_msf': msf(l), 'sectors_to_next': n - l}
        try:
            b = sub(3, t) if time.time() < end else None
            if b and not c & 4: d['isrc'] = b[9:21].decode('latin-1').strip('\0 ')
        except OSError as e: err[f'isrc {t}'] = str(e)
        try: b = cmd(fd, [0x52, 1, 0, 0, 0, t, 0, 0, 36, 0], 36); d['track_information'] = {'session': b[3] | (b[33] << 8 if len(b) > 33 else 0), 'data_mode': b[6] & 15, 'size': s32(b, 24), 'raw': b.hex()}
        except OSError as e: err[f'track information {t}'] = str(e)
        if time.time() >= end: err['time'] = 'song codes and gaps not asked for every track: time was up'
        elif not c & 4:      # the gap before the song (index 00): from its Q channel, found by halving
            try:
                if t == first: d['pregap_sectors'] = l; d['pregap_note'] = 'hidden audio may be in it' if l > 150 else ''      # after the standard 2 seconds
                elif not tr[t - 1][0] & 4:
                    a = qat(l - 4)
                    if a is None: d['pregap_sectors'] = None
                    elif a[0] != t: d['pregap_sectors'] = 0
                    else:
                        lo, hi = tr[t - 1][1], l - 4      # lo: still the song before. Gaps are short: step back 2 s, 4 s, 8 s ... first, so the drive does not seek far
                        w = 150
                        while l - w > lo:
                            a = qat(l - w)
                            if a and a[0] == t: hi = l - w; w *= 2
                            else: lo = l - w; break
                        while hi - lo > 1:
                            m = (lo + hi) // 2; a = qat(m)
                            if a and a[0] == t: hi = m
                            else: lo = m
                        d['pregap_sectors'] = l - hi; d['index_00_lba'] = hi
                if t != first or l: pass
            except OSError as e: err[f'pregap {t}'] = str(e)
        if not d.get('pregap_note'): d.pop('pregap_note', None)
        tracks.append(d)
    r['tracks'] = tracks; r['errors'] = err; r['seconds'] = round(time.time() - t0, 1); return r

def iso(path, base):      # ISO 9660 in a raw track; addresses count from the start of the disc, or of the track
    f = open(path, 'rb'); n = os.path.getsize(path) // 2352
    def rd(l, k):
        o = b''
        for i in range(k):
            f.seek((l + i) * 2352); s = f.read(2352); o += s[16:2064] if s[15] & 3 == 1 else s[24:2072]
        return o
    v = rd(16, 1); r = {'track_sectors': n}
    if v[1:6] != b'CD001': r['note'] = 'no ISO 9660 file system'; return r
    tx = lambda a, b: v[a:b].decode('latin-1').strip('\0 '); le = lambda b, o: struct.unpack_from('<I', b, o)[0]
    r.update({'system': tx(8, 40), 'volume': tx(40, 72), 'volume_sectors': le(v, 80), 'volume_set': tx(190, 318), 'publisher': tx(318, 446), 'preparer': tx(446, 574), 'application': tx(574, 702),
              'created': tx(813, 829), 'modified': tx(830, 846), 'descriptors': []})
    for i in range(16, 32):
        d = rd(i, 1)
        if d[1:6] not in (b'CD001', b'NSR02', b'BEA01') or d[0] == 255: break
        r['descriptors'].append({0: 'boot record', 1: 'primary', 2: 'Joliet or other supplementary'}.get(d[0], str(d[0])))
    root = le(v, 158); off = base if root >= base else 0; files = []; seen = set()
    def walk(l, size, pre):
        if l in seen or len(files) > 20000: return
        seen.add(l); d = rd(l - off, (size + 2047) // 2048); p = 0; k = 0
        while p < len(d):
            ln = d[p]
            if not ln: p = (p // 2048 + 1) * 2048; continue
            e, s, y, nm = le(d, p + 2), le(d, p + 10), d[p + 18:p + 24], d[p + 33:p + 33 + d[p + 32]].decode('latin-1'); k += 1
            if k > 2:
                isdir = d[p + 25] & 2; x = {'name': pre + nm.split(';')[0] + ('/' if isdir else ''), 'size': s, 'lba': e, 'date': '%04d-%02d-%02d %02d:%02d:%02d' % (1900 + y[0], *y[1:])}
                if not isdir and (e - off) + (s + 2047) // 2048 > n: x['note'] = 'reaches past the end of this track'
                files.append(x)
                if isdir: walk(e, s, pre + nm + '/')
            p += ln
    walk(root, le(v, 166), '/'); r['files'] = files; return r

if __name__ == '__main__':
    if len(sys.argv) == 4 and sys.argv[1] == 'iso': o = iso(sys.argv[2], int(sys.argv[3]))
    elif len(sys.argv) == 2 and sys.argv[1].startswith('/dev/'): o = disc(sys.argv[1])
    else: sys.exit(__doc__)
    print(json.dumps(o, ensure_ascii=False, indent=1))
