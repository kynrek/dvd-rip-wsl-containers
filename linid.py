#!/usr/bin/env python3
"""linid.py /dev/srN|ISO [NAME:] - fingerprint a DVD on Linux:
NAME:|LABEL|VOLUME_BYTES|IFO_FP|IFO_COUNT|CONTENT_HASH   (IFO_FP = md5 of "NAME:md5" lines of VIDEO_TS/*.IFO sorted by name)
No ISO9660 / VIDEO_TS or a read error: NAME:|label|bytes|error:why|0
linid.py --state /dev/srN : disc | empty | open | notready | gone"""
import sys, os, struct, hashlib
S = 2048
def state(dev):
    import fcntl
    try: f = os.open(dev, os.O_RDONLY | os.O_NONBLOCK)
    except OSError: return 'gone'
    try: return {1: 'empty', 2: 'open', 3: 'notready', 4: 'disc'}.get(fcntl.ioctl(f, 0x5326, 0), 'notready')
    except OSError: return 'gone'
    finally: os.close(f)
def ident(path):
    lab = ''; size = 0
    try: f = os.open(path, os.O_RDONLY)
    except OSError as e: return lab, size, f'error:{e.strerror}', 0, ''
    os.posix_fadvise(f, 0, 0, os.POSIX_FADV_RANDOM)
    def rd(lba, size):
        b = b''
        while len(b) < size:
            x = os.pread(f, size - len(b), lba * S + len(b))
            if not x: break
            b += x
        return b
    def ls(lba, size):
        d = rd(lba, (size + S - 1) // S * S); i = 0; o = {}
        while i < len(d):
            n = d[i]
            if n == 0: i = (i // S + 1) * S; continue
            o[d[i+33:i+33+d[i+32]].decode('latin1').split(';')[0].upper()] = struct.unpack_from('<I', d, i+2)[0], struct.unpack_from('<I', d, i+10)[0]; i += n
        return o
    try:
        p = rd(16, S)
        if p[1:6] != b'CD001': return lab, size, 'error:no ISO9660 volume descriptor', 0, ''
        lab = p[40:72].decode('latin1').strip(' \0').replace('|', ' '); size = struct.unpack_from('<I', p, 80)[0] * S - S
        root = ls(*struct.unpack_from('<I4xI', p, 158))
        if 'VIDEO_TS' not in root: return lab, size, 'error:no VIDEO_TS', 0, ''
        vt = ls(*root['VIDEO_TS']); t = ''; names = sorted(n for n in vt if n.endswith('.IFO'))
        for n in names:
            d = rd(*vt[n])
            if len(d) != vt[n][1]: return lab, size, 'error:short read of ' + n, 0, ''
            t += f'{n}:{hashlib.md5(d).hexdigest()}\n'
        ch = hashlib.md5(b''.join(struct.pack('<q', vt[n][1]) for n in sorted(vt) if n[-4:] in ('.VOB', '.IFO', '.BUP'))).hexdigest().upper()
        return lab, size, hashlib.md5(t.encode()).hexdigest(), len(names), ch
    except OSError as e: return lab, size, f'error:{e.strerror}', 0, ''
    finally: os.close(f)
if __name__ == '__main__':
    if sys.argv[1] == '--state': print(state(sys.argv[2])); sys.exit()
    n = sys.argv[2] if len(sys.argv) > 2 else os.path.basename(sys.argv[1]) + ':'
    print('|'.join([n] + [str(x) for x in ident(sys.argv[1])]))
