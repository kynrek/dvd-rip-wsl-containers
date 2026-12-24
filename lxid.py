#!/usr/bin/env python3
"""lxid.py SR : the drive's own ID (its serial number, MMC feature 0108h; without one: the model name). No disc is touched. exit 1 = no answer"""
import fcntl,ctypes,os,re,sys
class H(ctypes.Structure):
    _fields_=[('i',ctypes.c_int),('d',ctypes.c_int),('cl',ctypes.c_ubyte),('ms',ctypes.c_ubyte),('io',ctypes.c_ushort),('dl',ctypes.c_uint),('dp',ctypes.c_void_p),('cp',ctypes.c_void_p),('sp',ctypes.c_void_p),('to',ctypes.c_uint),('fl',ctypes.c_uint),('pk',ctypes.c_int),('up',ctypes.c_void_p),('st',ctypes.c_ubyte),('mst',ctypes.c_ubyte),('msg',ctypes.c_ubyte),('sbl',ctypes.c_ubyte),('hs',ctypes.c_ushort),('ds',ctypes.c_ushort),('res',ctypes.c_int),('du',ctypes.c_uint),('info',ctypes.c_uint)]
def cmd(fd,c,n):
    b=ctypes.create_string_buffer(n);s=ctypes.create_string_buffer(32);cb=ctypes.create_string_buffer(bytes(c),len(c))
    h=H(ord('S'),-3,len(c),32,0,n,ctypes.addressof(b),ctypes.addressof(cb),ctypes.addressof(s),8000)
    fcntl.ioctl(fd,0x2285,h); return None if h.st or h.hs or h.ds&15 else b.raw
c=lambda b:re.sub(r'[^A-Za-z0-9.-]+','_',b.decode('latin1').strip(' \0')).strip('_')
try:
    fd=os.open('/dev/'+sys.argv[1],os.O_RDONLY|os.O_NONBLOCK); f=cmd(fd,[0x46,2,1,8,0,0,0,0,64,0],64); q=cmd(fd,[0x12,0,0,0,96,0],96)
except OSError: sys.exit(1)
if f is None or q is None: sys.exit(1)
print((c(f[12:12+f[11]]) if f[8:10]==b'\x01\x08' else '') or c(q[8:32]) or sys.exit(1))
