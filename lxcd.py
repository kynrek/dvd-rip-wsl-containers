#!/usr/bin/env python3
"""lxcd.py toc /dev/srN NAME - table of contents of the disc (nothing is read from the disc's tracks):
NAME|FIRST|LAST|LEADOUT_LBA|N:CTL:LBA,...   (CTL bit 4 = data track)     exit 0 only when at least one track is audio, else 1"""
import sys, os, fcntl, struct
HDR, ENTRY, LBA, LEADOUT = 0x5305, 0x5306, 1, 0xAA
def entry(f, t):
    b = bytearray(struct.pack('=BBBxiB3x', t, 0, LBA, 0, 0)); fcntl.ioctl(f, ENTRY, b)
    _, ac, _, lba, _ = struct.unpack('=BBBxiB3x', b); return ac >> 4, lba          # struct cdrom_tocentry: adr = low, ctrl = high 4 bits
def toc(dev):
    f = os.open(dev, os.O_RDONLY | os.O_NONBLOCK)
    try:
        h = bytearray(2); fcntl.ioctl(f, HDR, h); first, last = h
        if not 1 <= first <= last <= 99: raise OSError(0, f'bad table of contents {first}-{last}')
        return first, last, entry(f, LEADOUT)[1], [(t, *entry(f, t)) for t in range(first, last + 1)]
    finally: os.close(f)
if __name__ == '__main__':
    if len(sys.argv) != 4 or sys.argv[1] != 'toc': sys.exit(__doc__)
    try: first, last, lead, tr = toc(sys.argv[2])
    except OSError as e: print(f'{sys.argv[3]}|error:{e.strerror}'); sys.exit(1)
    print(f'{sys.argv[3]}|{first}|{last}|{lead}|' + ','.join(f'{t}:{c}:{l}' for t, c, l in tr))
    sys.exit(0 if any(not c & 4 for _, c, _ in tr) else 1)
