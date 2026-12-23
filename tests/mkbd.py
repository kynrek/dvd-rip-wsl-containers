#!/usr/bin/env python3
"""mkbd.py DIR [uhd] [packets=N] [seed=X] : small made-up Blu-ray folder for the tests (2 clips, 2 playlists, one with 2 angles)"""
import os, sys, struct
d = sys.argv[1]; o = dict(x.split('=') if '=' in x else (x, 1) for x in sys.argv[2:]); n = int(o.get('packets', 3200)); seed = o.get('seed', 'a').encode(); v = b'0300' if 'uhd' in o else b'0200'
def w(p, b): p = os.path.join(d, p); os.makedirs(os.path.dirname(p), exist_ok=True); open(p, 'wb').write(b)
def item(c, sec, ang=()):
    b = c.encode() + b'M2TS' + (b'\0\x11' if ang else b'\0\x01') + b'\0' + struct.pack('>II', 0, sec * 45000) + bytes(8) + b'\0\0' + bytes(2)
    b += b'' if not ang else bytes([len(ang) + 1, 0]) + b''.join(a.encode() + b'M2TS\0' for a in ang)
    return struct.pack('>H', len(b)) + b
def mpls(items, sub=b'', ns=0): pl = struct.pack('>HHH', 0, len(items), ns) + b''.join(items) + sub; return b'MPLS' + v + struct.pack('>I', 40) + bytes(28) + struct.pack('>I', len(pl)) + pl
si = b'00002M2TS' + bytes(20); sub = struct.pack('>H', len(si)) + si; sub = struct.pack('>I', 6 + len(sub)) + bytes([0, 5, 0, 0, 0, 1]) + sub
idx = b'INDX' + v + bytes(100) + seed; mo = b'MOBJ' + v + bytes(60)
for b in ('BDMV/', 'BDMV/BACKUP/'):
    w(b + 'index.bdmv', idx); w(b + 'MovieObject.bdmv', mo); w(b + 'PLAYLIST/00000.mpls', mpls([item('00001', 5400)], sub, 1)); w(b + 'PLAYLIST/00001.mpls', mpls([item('00001', 60, ['00002'])]))
    for c in ('00001', '00002'): w(b + f'CLIPINF/{c}.clpi', b'HDMV' + v + bytes(200))
pk = b'\0\1\2\3\x47' + bytes(range(187)); w('BDMV/STREAM/00001.m2ts', (pk * 32 * (n // 32))); w('BDMV/STREAM/00002.m2ts', pk * 320); w('CERTIFICATE/id.bdmv', b'x' * 104)
