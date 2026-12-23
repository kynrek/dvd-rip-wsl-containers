#!/usr/bin/env python3
"""bdfs.py - Blu-ray discs and their copies, read directly (UDF 1.02 to 2.60, metadata partition included; nothing is mounted).
  bdfs.py id DEV|ISO NAME [LISTFILE]    NAME|LABEL|BYTES|FINGERPRINT|FILES|CONTENT_HASH|blu-ray or uhd ; exit 1 = not a Blu-ray film disc.
                                        LISTFILE gets every file of the disc with the size in the disc's own file system.
         FINGERPRINT = md5 of "path:size" of every file under BDMV (SSIF left out) + the md5 of BDMV/index.bdmv
         CONTENT_HASH = TheDiscDB's: md5 of the sizes of BDMV/STREAM/*.m2ts
  bdfs.py check DIR LISTFILE MANIFEST   MakeMKV backup folder against the disc's list: every file there with the right size, every playlist entry
                                        has its clip, every video packet has its sync byte. Writes MANIFEST (md5, size, path of every file).
                                        "check: ..." ; exit 0 = complete, 2 = not, 3 = could not be decided
  bdfs.py verify ISO MANIFEST MD5       read the ISO back in one pass: whole MD5, and every file in it against MANIFEST ; exit 0 = all the same
  bdfs.py probe DEV                     bd=yes|no (can this drive read Blu-rays) sense=KEY/ASC/ASCQ (30 = a disc this drive cannot read)"""
import sys, os, struct, hashlib, json, re
S = 2048
u16 = lambda b, o: struct.unpack_from('<H', b, o)[0]
u32 = lambda b, o: struct.unpack_from('<I', b, o)[0]
u64 = lambda b, o: struct.unpack_from('<Q', b, o)[0]

class Udf:
    def __init__(self, path):
        self.f = os.open(path, os.O_RDONLY); self.bytes = os.lseek(self.f, 0, os.SEEK_END); self.pd = {}; self.maps = []; self.label = ''
        a = next((b for b in (self.sec(x) for x in (256, self.bytes // S - 257, self.bytes // S - 1)) if len(b) == S and u16(b, 0) == 2 and u32(b, 16)), None)
        if a is None: raise ValueError('no UDF anchor')
        fsd = None
        for ln, loc in ((u32(a, 16), u32(a, 20)), (u32(a, 24), u32(a, 28))):       # main, then reserve descriptor sequence
            for i in range(ln // S):
                b = self.sec(loc + i); t = u16(b, 0) if len(b) == S else 0
                if t == 5: self.pd[u16(b, 22)] = u32(b, 188)
                elif t == 6:
                    self.label = self.name(b[84:84 + max(1, b[211])]) if b[211] else ''; fsd = (u16(b, 256), u32(b, 252)); o = 440; self.maps = []
                    for _ in range(u32(b, 268)):
                        self.maps.append(('phys', u16(b, o + 4)) if b[o] == 1 else ('meta', u16(b, o + 38), u32(b, o + 40), u32(b, o + 44)) if b'Metadata' in b[o + 4:o + 28] else ('?',)); o += b[o + 1]
                elif t in (0, 8): break
            if fsd and self.pd: break
        if not fsd: raise ValueError('no UDF volume')
        self.meta = {}
        for i, m in enumerate(self.maps):
            if m[0] != 'meta': continue
            ph = next(k for k, x in enumerate(self.maps) if x[0] == 'phys' and x[1] == m[1])
            for loc in m[2:4]:
                try: self.meta[i] = self.icb(ph, loc)[2]; break
                except (ValueError, OSError): continue
        b = self.block(*fsd)
        if u16(b, 0) != 256: raise ValueError('no UDF file set')
        self.root = (u16(b, 408), u32(b, 404)); self.files = {}; self.dirs = set(); self.walk(self.root, '', 0)
    def sec(self, n, c=1):
        b = b''
        while len(b) < c * S:
            x = os.pread(self.f, c * S - len(b), n * S + len(b))
            if not x: break
            b += x
        return b
    def lba(self, part, n):
        m = self.maps[part]
        if m[0] == 'phys': return self.pd[m[1]] + n
        for start, size in self.meta[part]:
            k = (size + S - 1) // S
            if n < k: return start + n
            n -= k
        raise ValueError('outside the metadata file')
    def block(self, part, n): return self.sec(self.lba(part, n))
    @staticmethod
    def name(b): return b[1:].decode('utf-16-be' if b[0] == 16 else 'latin1', 'replace').rstrip('\0') if b else ''
    def icb(self, part, n):
        """file entry -> (file type, size, [(disc sector, bytes)], inline data or None)"""
        b = self.block(part, n); t = u16(b, 0)
        if t == 261: ea, ad, o = u32(b, 168), u32(b, 172), 176
        elif t == 266: ea, ad, o = u32(b, 208), u32(b, 212), 216
        else: raise ValueError(f'no file entry at block {n}')
        kind = u16(b, 34) & 7; size = u64(b, 56); d = b[o + ea:o + ea + ad]; ext = []
        if kind == 3: return b[27], size, [], d[:size]
        step = 8 if kind == 0 else 16
        while d:
            nxt = None
            for i in range(0, len(d) - step + 1, step):
                ln = u32(d, i); e, ln = ln >> 30, ln & 0x3FFFFFFF
                if not ln: break
                p = part if kind == 0 else u16(d, i + 8)
                if e == 3: nxt = (p, u32(d, i + 4)); break
                ext.append((self.lba(p, u32(d, i + 4)) if e == 0 else None, ln))
            d = b''
            if nxt: c = self.block(*nxt); d = c[24:24 + u32(c, 20)]
        out = []; left = size                          # allocated tail beyond the file size does not count
        for a, ln in ext:
            if left <= 0: break
            out.append((a, min(ln, left))); left -= ln
        return b[27], size, out, None
    def data(self, e): return e[3] if e[3] is not None else b''.join(self.sec(a, (n + S - 1) // S)[:n] for a, n in e[2])
    def walk(self, ref, pre, depth):
        d = self.data(self.icb(*ref)); i = 0
        while i + 38 <= len(d):
            if u16(d, i) != 257: break
            ch, ln, iu = d[i + 18], d[i + 19], u16(d, i + 36); r = (u16(d, i + 28), u32(d, i + 24)); n = self.name(d[i + 38 + iu:i + 38 + iu + ln]); i += (38 + iu + ln + 3) & ~3
            if ch & 0x0C or not n: continue            # deleted, or the parent entry
            if ch & 2:
                self.dirs.add(pre + n)
                if depth < 12: self.walk(r, pre + n + '/', depth + 1)
            else: self.files[pre + n] = self.icb(*r)

def ident(path):
    u = Udf(path); up = {p.upper(): p for p in u.files}; ix = up.get('BDMV/INDEX.BDMV')
    if not ix or not any(re.match(r'BDMV/STREAM/.*\.M2TS$', p) for p in up): return None
    sz = {p: e[1] for p, e in u.files.items()}; raw = u.data(u.files[ix]); film = {p: s for p, s in sz.items() if '/SSIF/' not in p.upper()}
    t = ''.join(f'{p.upper()}:{s}\n' for p, s in sorted((p.upper(), s) for p, s in film.items()) if p.upper().startswith('BDMV/')) + 'index:' + hashlib.md5(raw).hexdigest() + '\n'
    ch = hashlib.md5(b''.join(struct.pack('<q', sz[up[p]]) for p in sorted(up) if re.fullmatch(r'BDMV/STREAM/[^/]+\.M2TS', p))).hexdigest().upper()
    return {'label': u.label.replace('|', ' ').strip(), 'bytes': sum(film.values()), 'fp': hashlib.md5(t.encode()).hexdigest(), 'n': len(sz), 'content_hash': ch, 'kind': 'uhd' if raw[4:8] >= b'0300' else 'blu-ray', 'files': sz}

def playlist(b):
    """clip names in an .mpls (angles and sub paths too), and its length in seconds"""
    if b[:4] != b'MPLS': raise ValueError('not a playlist')
    be = lambda o, n: int.from_bytes(b[o:o + n], 'big'); o = be(8, 4); n, sub = be(o + 6, 2), be(o + 8, 2); o += 10; clips = []; t = 0
    for _ in range(n):
        ln = be(o, 2); clips.append(b[o + 2:o + 7].decode('latin1')); t += max(0, be(o + 18, 4) - be(o + 14, 4))
        if b[o + 12] & 0x10: clips += [b[q:q + 5].decode('latin1') for q in (o + 36 + 10 * k for k in range(b[o + 34] - 1))]
        o += 2 + ln
    for _ in range(sub):
        q = o + 10
        for _ in range(b[o + 9]): clips.append(b[q + 2:q + 7].decode('latin1')); q += 2 + be(q, 2)
        o += 4 + be(o, 4)
    return clips, t // 45000

def check(d, listfile, manifest):
    disc = json.load(open(listfile)); want = {p: s for p, s in disc['files'].items() if p.upper().split('/')[0] in ('BDMV', 'CERTIFICATE')}
    have = {}
    for r, _, fs in os.walk(d):
        for f in fs: p = os.path.join(r, f); have[os.path.relpath(p, d)] = os.path.getsize(p)
    H = {p.upper(): p for p in have}; bad = []; note = []
    miss = sorted(p for p in want if p.upper() not in H); ssif = [p for p in miss if '/SSIF/' in p.upper()]; miss = [p for p in miss if p not in ssif]
    if ssif: note.append(f'{len(ssif)} 3D index files (.ssif) not kept, their video is in the .m2ts files')
    if miss: bad.append(f'{len(miss)} of {len(want)} files missing ({", ".join(miss[:3])})')
    diff = [p for p in want if p.upper() in H and have[H[p.upper()]] != want[p]]
    if diff: bad.append(f'{len(diff)} files with the wrong size ({", ".join(diff[:3])})')
    on = {p.upper() for p in want}; lost = set(); absent = set(); npl = longest = 0
    for p in sorted(H):
        if not re.fullmatch(r'BDMV/PLAYLIST/[^/]+\.MPLS', p): continue
        npl += 1
        try: clips, t = playlist(open(os.path.join(d, H[p]), 'rb').read()); longest = max(longest, t)
        except (ValueError, IndexError) as e: bad.append(f'{H[p]} is not a readable playlist'); continue
        for c in set(clips):
            for q in (f'BDMV/STREAM/{c}.M2TS', f'BDMV/CLIPINF/{c}.CLPI'):
                if q not in H: (lost if q in on else absent).add(q)
    if lost: bad.append(f'{len(lost)} clips named in playlists are missing ({", ".join(sorted(lost)[:3])})')
    if absent: note.append(f'{len(absent)} clips named in playlists are not on the disc either')
    pk = nosync = 0; badf = []
    with open(manifest + '.t', 'w') as mf:
        for p in sorted(have):
            m = hashlib.md5(); v = p.upper().startswith('BDMV/STREAM/') and p.upper().endswith('.M2TS'); n = miss_ = 0; one = b'\x47' * 32768
            with open(os.path.join(d, p), 'rb', buffering=0) as f:
                fd = f.fileno(); os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_SEQUENTIAL)
                while True:
                    b = b''
                    while len(b) < 6291456:            # 32768 packets of 192 bytes
                        x = f.read(6291456 - len(b))
                        if not x: break
                        b += x
                    if not b: break
                    m.update(b)
                    if v:
                        s = b[4::192]; n += len(s)
                        if s != one[:len(s)]: miss_ += len(s) - s.count(b'\x47')
                    if len(b) < 6291456: break
                os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
            pk += n; nosync += miss_
            if miss_: badf.append(f'{p} {miss_}')
            mf.write(f'{m.hexdigest()} {have[p]} {p}\n')
    os.replace(manifest + '.t', manifest)
    if nosync: bad.append(f'{nosync} of {pk} video packets damaged or still encrypted ({", ".join(badf[:3])})')
    if not pk: bad.append('no video packets found')
    txt = f'{len(want) - len(miss) - len(ssif)} of {len(want) - len(ssif)} files, {npl} playlists, longest {longest // 60} min'
    print('check: Blu-ray ' + (f'NOT complete: {"; ".join(bad)} | {txt}' if bad else f'complete: {txt}, 0 unread of {pk} video packets') + (f' ({"; ".join(note)})' if note else ''))
    return 2 if bad else 0

def verify(iso, manifest, md5):
    want = {}
    for l in open(manifest): h, s, p = l.rstrip('\n').split(' ', 2); want[p] = (h, int(s))
    fd = os.open(iso, os.O_RDONLY); os.fsync(fd); os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED); os.close(fd)       # not from this machine's memory
    u = Udf(iso); bad = [f'{p} missing' for p in want if p not in u.files] + [f'{p} not expected' for p in u.files if p not in want] + [f'{p} size {u.files[p][1]}' for p in want if p in u.files and u.files[p][1] != want[p][1]]
    H = {p: hashlib.md5() for p in u.files}; ex = []; done = dict.fromkeys(u.files, 0)
    for p, e in u.files.items():
        if e[3] is not None: H[p].update(e[3]); continue
        o = 0
        for a, n in e[2]:
            if a is None: bad.append(f'{p} has a hole'); break
            ex.append((a * S, n, p, o)); o += n
    ex.sort(); whole = hashlib.md5(); pos = 0; i = 0; late = []; cur = None; os.posix_fadvise(u.f, 0, 0, os.POSIX_FADV_SEQUENTIAL)
    def go(n, h=None):
        nonlocal pos
        while n > 0:
            b = os.pread(u.f, min(n, 8388608), pos)
            if not b: raise OSError('image is short')
            whole.update(b); pos += len(b); n -= len(b)
            if h: h.update(b)
    for a, n, p, o in ex:
        if a < pos or done[p] != o: late.append(p); continue
        go(a - pos); go(n, H[p]); done[p] += n
    go(u.bytes - pos)
    for p in set(late): m = hashlib.md5(); [m.update(u.sec(a, (n + S - 1) // S)[:n]) for a, n in u.files[p][2]]; H[p] = m       # shared or out of order extents
    bad += [f'{p} content' for p in want if p in H and H[p].hexdigest() != want[p][0]]
    if whole.hexdigest() != md5: bad.append(f'whole image is {whole.hexdigest()}, sent was {md5}')
    print(f'{len(want)} files read back, ' + ('all the same as the rip' if not bad else f'{len(bad)} DIFFERENT: ' + '; '.join(bad[:5]))); return 1 if bad else 0

def probe(dev):
    import fcntl, ctypes
    class Hdr(ctypes.Structure):
        _fields_ = [('id', ctypes.c_int), ('dir', ctypes.c_int), ('cl', ctypes.c_ubyte), ('sl', ctypes.c_ubyte), ('ic', ctypes.c_ushort), ('dl', ctypes.c_uint), ('dp', ctypes.c_void_p), ('cp', ctypes.c_void_p), ('sp', ctypes.c_void_p),
                    ('to', ctypes.c_uint), ('fl', ctypes.c_uint), ('pid', ctypes.c_int), ('up', ctypes.c_void_p), ('st', ctypes.c_ubyte), ('ms', ctypes.c_ubyte), ('mst', ctypes.c_ubyte), ('sw', ctypes.c_ubyte), ('hs', ctypes.c_ushort), ('ds', ctypes.c_ushort),
                    ('res', ctypes.c_int), ('du', ctypes.c_uint), ('inf', ctypes.c_uint)]
    f = os.open(dev, os.O_RDONLY | os.O_NONBLOCK)
    def cmd(c, n):
        cb = ctypes.create_string_buffer(bytes(c), len(c)); d = ctypes.create_string_buffer(max(n, 1)); s = ctypes.create_string_buffer(32)
        h = Hdr(ord('S'), -3 if n else -1, len(c), 32, 0, n, ctypes.addressof(d) if n else None, ctypes.addressof(cb), ctypes.addressof(s), 15000)
        fcntl.ioctl(f, 0x2285, h); return d.raw[:n], s.raw
    d, _ = cmd([0x46, 2, 0, 0, 0, 0, 0, 1, 0, 0], 256); p = {d[i] << 8 | d[i + 1] for i in range(12, 12 + (d[11] if d[8:10] == b'\0\0' else 0), 4)}; _, s = cmd([0] * 6, 0)
    print(f"bd={'yes' if any(0x40 <= x <= 0x43 for x in p) else 'no' if p else 'unknown'} sense={s[2] & 15:x}/{s[12]:02x}/{s[13]:02x}")

if __name__ == '__main__':
    c, *a = sys.argv[1:] or ['']
    if c == 'id':
        try: r = ident(a[0])
        except (OSError, ValueError, IndexError, KeyError, struct.error, StopIteration) as e: print(f'not a Blu-ray: {e}', file=sys.stderr); sys.exit(1)
        if not r: sys.exit(1)
        if len(a) > 2: json.dump(r, open(a[2] + '.t', 'w')); os.replace(a[2] + '.t', a[2])
        print('|'.join(str(x) for x in (a[1], r['label'], r['bytes'], r['fp'], r['n'], r['content_hash'], r['kind'])))
    elif c == 'check':
        try: sys.exit(check(*a[:3]))
        except (OSError, ValueError, KeyError) as e: print(f'check: could not be made ({e})'); sys.exit(3)
    elif c == 'verify':
        try: sys.exit(verify(*a[:3]))
        except (OSError, ValueError, IndexError, KeyError, struct.error) as e: print(f'could not be read back ({e})'); sys.exit(1)
    elif c == 'probe': probe(a[0])
    else: print(__doc__); sys.exit(1)
