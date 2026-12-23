#!/usr/bin/env python3
"""linreread.py DEV IMG : "lba:count,..." on stdin. Every bad run of a finished rip is read
again from the disc, past the kernel cache: disc gives zeros, or the same filler as the image -> "zero" (mastered that way);
unencrypted video packs where the image has zeros -> patched in; anything else (read error, encrypted) -> error.
Output: RUN lba count data|zero|error ; last line SUMMARY fixed= zero= error="""
import sys, os, mmap
S = 2048; STEP = 64
def clear(b):
    for o in range(0, len(b), S):
        if b[o:o+4] != b'\0\0\1\xba': return False
        p = o + 14 + (b[o+13] & 7); s = b[p+3]
        if b[p:p+3] == b'\0\0\1' and (s in (0xE0, 0xBD) or 0xC0 <= s <= 0xDF) and b[p+6] & 0x30: return False
    return True
def main(dev, img, runs):
    try: f = os.open(dev, os.O_RDONLY | os.O_DIRECT)
    except OSError: f = os.open(dev, os.O_RDONLY)     # a file system without O_DIRECT (tests)
    g = open(img, 'r+b'); m = mmap.mmap(-1, STEP * S); size = os.lseek(f, 0, os.SEEK_END)
    def rd(lba, n):
        try:
            v = memoryview(m)[:n * S]
            return bytes(v) if os.preadv(f, [v], lba * S) == n * S else None
        except OSError: return None
    fx = ze = er = 0
    for r in filter(None, runs.strip().split(',')):
        lba, n = map(int, r.split(':')); res = 'zero'; patch = []
        for a in range(lba, lba + n, STEP):
            k = min(STEP, lba + n - a); b = None
            for t in range(4):
                rd((a + 300000 * (t % 2 + 1)) % max(size // S - 1, 1), 1)   # move away so the drive cannot answer from its cache
                b = rd(a, k)
                if b is not None: break
            g.seek(a * S); old = g.read(k * S)
            if b is None: res = 'error'; break
            if b == old or not any(b): continue
            if not any(old) and clear(b): patch.append((a, b)); res = 'data'
            else: res = 'error'; break
        if res == 'data':
            for a, b in patch: g.seek(a * S); g.write(b)
        fx += res == 'data'; ze += res == 'zero'; er += res == 'error'; print('RUN', lba, n, res)
    print(f'SUMMARY fixed={fx} zero={ze} error={er}')
main(sys.argv[1], sys.argv[2], sys.stdin.read())
