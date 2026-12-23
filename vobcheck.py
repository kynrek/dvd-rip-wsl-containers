#!/usr/bin/env python3
"""vobcheck.py ISO [--json]: find unread/zero-filled sectors in a DVD-Video ISO.
Every 2048-byte sector inside a VIDEO_TS/*.VOB file must be an MPEG-2 pack (starts 00 00 01 BA).
A sector there that is all zeros (or not a pack) is data the drive/ripper did not read: disc damage or dirt.
Zero sectors outside VOBs (file-system padding, gaps between files) are normal and ignored.
Exit 0 = clean, 2 = bad sectors found, 3 = could not parse (no ISO9660 VIDEO_TS)."""
import json, struct, sys
S = 2048; PACK = b'\x00\x00\x01\xba'; ZERO = bytes(S)
def rd(f, lba, n=1):
    import errno, time
    for k in range(40):   # WSL can run short of memory for a while: smaller reads, then wait
        try:
            f.seek(lba*S); out = bytearray(); step = max(1, n >> min(k, 8))
            while len(out) < n*S:
                b = f.read(min(step*S, n*S-len(out)))
                if not b: break
                out += b
            return bytes(out)
        except OSError as e:
            if e.errno != errno.ENOMEM or k == 39: raise
            time.sleep(min(k, 5))
def recs(f, lba, size):
    d = rd(f, lba, (size+S-1)//S); i = 0
    while i < len(d):
        l = d[i]
        if l == 0: i = (i//S+1)*S; continue
        ext, ln, nl = struct.unpack_from('<I', d, i+2)[0], struct.unpack_from('<I', d, i+10)[0], d[i+32]
        yield d[i+33:i+33+nl].decode('latin1').split(';')[0], ext, ln; i += l
def check(path):
    f = open(path, 'rb', buffering=0); pvd = rd(f, 16)
    if pvd[1:6] != b'CD001': return None
    rext, rlen = struct.unpack_from('<I', pvd, 158)[0], struct.unpack_from('<I', pvd, 166)[0]
    vt = [r for r in recs(f, rext, rlen) if r[0].upper() == 'VIDEO_TS']
    if not vt: return None
    vobs = sorted([r for r in recs(f, vt[0][1], vt[0][2]) if r[0].upper().endswith('.VOB') and r[2] > 0], key=lambda r: r[1])
    seen = set(); bad = []; total = 0  # bad = [lba, length, kind, file]
    for nm, lba, ln in vobs:
        if lba in seen: continue
        seen.add(lba); n = (ln+S-1)//S; done = 0
        while done < n:
            k = min(4096, n-done); buf = rd(f, lba+done, k); mv = memoryview(buf)
            for i in range(len(buf)//S):
                s = mv[i*S:i*S+4]
                if s != PACK:
                    kind = 'zero' if mv[i*S:(i+1)*S] == ZERO else 'garbage'
                    x = lba+done+i
                    if bad and bad[-1][0]+bad[-1][1] == x and bad[-1][2] == kind and bad[-1][3] == nm: bad[-1][1] += 1
                    else: bad.append([x, 1, kind, nm])
            if len(buf) < k*S:  # image shorter than the file system says: truncated rip
                bad.append([lba+done+len(buf)//S, k-len(buf)//S, 'missing', nm]); break
            done += k
        total += n
    nb = sum(b[1] for b in bad)
    return dict(file=path, vob_sectors=total, bad_sectors=nb, runs=len(bad),
                zero=sum(b[1] for b in bad if b[2]=='zero'), garbage=sum(b[1] for b in bad if b[2]=='garbage'),
                missing=sum(b[1] for b in bad if b[2]=='missing'),
                first=[(b[0], b[1], b[2], b[3]) for b in bad[:5]], all=bad)
if __name__ == '__main__':
    r = check(sys.argv[1])
    if r is None: print(json.dumps(dict(file=sys.argv[1], error='no ISO9660 VIDEO_TS'))); sys.exit(3)
    if '--json' in sys.argv: print(json.dumps(r))
    else:
        print(f"{r['bad_sectors']} bad of {r['vob_sectors']} VOB sectors ({r['runs']} runs: {r['zero']} zero, {r['garbage']} garbage, {r['missing']} missing)  first: "
              + ', '.join(f"LBA {a} x{b} {c} in {d}" for a,b,c,d in r['first']))
    sys.exit(2 if r['bad_sectors'] else 0)
