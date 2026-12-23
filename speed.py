import fcntl,ctypes,os,sys
class H(ctypes.Structure): _fields_=[('iid',ctypes.c_int),('dir',ctypes.c_int),('cl',ctypes.c_ubyte),('mxsb',ctypes.c_ubyte),('iov',ctypes.c_ushort),('dl',ctypes.c_uint),('dp',ctypes.c_void_p),('cp',ctypes.c_void_p),('sp',ctypes.c_void_p),('to',ctypes.c_uint),('fl',ctypes.c_uint),('pid',ctypes.c_int),('up',ctypes.c_void_p),('st',ctypes.c_ubyte),('ms',ctypes.c_ubyte),('mst',ctypes.c_ubyte),('sbw',ctypes.c_ubyte),('hs',ctypes.c_ushort),('ds',ctypes.c_ushort),('res',ctypes.c_int),('dur',ctypes.c_uint),('info',ctypes.c_uint)]
def cmd(fd,c,n):
    cb=(ctypes.c_ubyte*len(c))(*c);b=(ctypes.c_ubyte*max(n,1))();s=(ctypes.c_ubyte*32)()
    h=H(ord('S'),-3 if n else -1,len(c),32,0,n,ctypes.addressof(b),ctypes.addressof(cb),ctypes.addressof(s),15000);fcntl.ioctl(fd,0x2285,h);return h.st,bytes(b)[:n]
for a in sys.argv[1:]:
    d,_,sp=a.partition('=');fd=os.open('/dev/'+d,os.O_RDONLY|os.O_NONBLOCK)
    if sp: v=int(sp);print(d,'set',cmd(fd,[0xBB,0,v>>8,v&255,255,255,0,0,0,0,0,0],0)[0])
    st,b=cmd(fd,[0x5A,0,0x2A,0,0,0,0,0,64,0],64);p=b[8:]
    print(d,'max',int.from_bytes(p[8:10],'big'),'current',int.from_bytes(p[14:16],'big'),'kB/s, status',st)
