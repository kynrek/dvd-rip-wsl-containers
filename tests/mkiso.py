"""mkiso.py OUT LABEL [zero=LBA:N] [seed=x] : tiny fake DVD image for tests (VIDEO_TS with 2 IFOs and one VOB of unencrypted packs)"""
import sys,struct,hashlib
S=2048; out,label=sys.argv[1:3]; o=dict(a.split('=') for a in sys.argv[3:]); seed=o.get('seed','a')
files={'VIDEO_TS.IFO':(b'DVDVIDEO-VMG'+seed.encode()).ljust(2*S,b'\1'),'VTS_01_0.IFO':(b'DVDVIDEO-VTS'+seed.encode()).ljust(3*S,b'\2')}
pk=lambda i: (b'\0\0\1\xba'+b'\x44\0\4\0\4\1\1\x89\xc3\xf8'+b'\0\0\1\xe0'+struct.pack('>H',S-20)+b'\x80\0\0'+hashlib.md5(f'{seed}{i}'.encode()).digest()*130)[:S]
files['VTS_01_1.VOB']=b''.join(pk(i) for i in range(int(o.get('n',4000))))
def rec(n,lba,size,d): n=n if isinstance(n,bytes) else n.encode(); l=33+len(n)+(1-len(n)%2); return (bytes([l,0])+struct.pack('<I',lba)+struct.pack('>I',lba)+struct.pack('<I',size)+struct.pack('>I',size)+b'\0'*7+bytes([2 if d else 0,0,0])+struct.pack('<H',1)+struct.pack('>H',1)+bytes([len(n)])+n).ljust(l,b'\0')
lba=22; pos={}
for n in sorted(files): pos[n]=lba; lba+=-(-len(files[n])//S)
tot=lba+1; im=bytearray(tot*S)
root=rec(b'\0',20,S,1)+rec(b'\1',20,S,1)+rec('VIDEO_TS',21,S,1); vt=rec(b'\0',21,S,1)+rec(b'\1',20,S,1)+b''.join(rec(n+';1',pos[n],len(files[n]),0) for n in sorted(files))
p=bytearray(S); p[0:7]=b'\1CD001\1'; p[8:40]=b' '*32; p[40:72]=label.encode().ljust(32); p[80:88]=struct.pack('<I',tot)+struct.pack('>I',tot); p[128:132]=struct.pack('<H',S)+struct.pack('>H',S); p[156:190]=rec(b'\0',20,S,1)
im[16*S:17*S]=p; im[17*S:17*S+7]=b'\xffCD001\1'; im[20*S:20*S+len(root)]=root; im[21*S:21*S+len(vt)]=vt
for n in files: im[pos[n]*S:pos[n]*S+len(files[n])]=files[n]
if 'zero' in o: a,k=map(int,o['zero'].split(':')); im[a*S:(a+k)*S]=bytes(k*S)
open(out,'wb').write(im); print(out,pos,tot)
