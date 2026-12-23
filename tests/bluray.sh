#!/bin/bash
# Blu-rays with fakes: lxwatch.sh (startbd, tendbd) and the real bdfs.py on a small made-up disc image. No real drive or docker. Usage: tests/bluray.sh
SRC=$(cd "$(dirname "$0")/.." && pwd); T=/tmp/lxbd; rm -rf $T; mkdir -p $T/{lx,bin,dev,st,out,log,run,bd}; cd $T
cp $SRC/*.sh $SRC/*.py $SRC/tests/drives.tab lx/; mv lx/linid.py lx/linid_real.py; mv lx/bdfs.py lx/bdfs_real.py; chmod +x lx/*.sh
cat > lx/linid.py <<'E'
import sys,runpy
if sys.argv[1]=='--state':
    try: print(open(sys.argv[2]+'.state').read().strip())
    except OSError: print('gone')
else: sys.argv[1]=sys.argv[1]+'.iso'; runpy.run_path('/tmp/lxbd/lx/linid_real.py',run_name='__main__')
E
cat > lx/bdfs.py <<'E'
import sys,runpy
if sys.argv[1]=='probe': print(open('/tmp/lxbd/probe').read().strip()); sys.exit()
if sys.argv[1]=='id': sys.argv[2]+='.iso'
runpy.run_path('/tmp/lxbd/lx/bdfs_real.py',run_name='__main__')
E
echo 'import sys; sys.exit(1)' > lx/lxcd.py
printf '#!/bin/bash\ngrep "^${1:-lx}" /tmp/lxbd/map\n' > lx/lxmap.sh
cat > lx/mkv.sh <<'E'
#!/bin/bash
cd /tmp/lxbd; setsid nohup bash scen "$4" > /dev/null 2>&1 9>&- & echo $! > run/mkv_$1; echo "$4" >> starts
E
cat > bin/docker <<'E'
#!/bin/bash
cd /tmp/lxbd; a=("$@"); n=${a[-1]}; case $1 in info) [ ! -e nodocker ];; inspect) [ -e run/$n ] || exit 1; case "$*" in *Running*) kill -0 $(cat run/$n) 2>/dev/null && echo true || echo false;; *Exit*) echo 0;; esac;;
 kill) kill -9 -- -$(cat run/$n);; rm) rm -f run/$n; true;; esac
E
cat > bin/eject <<'E'
#!/bin/bash
[ "$1" = -x ] && { echo "$2" >> /tmp/lxbd/speeds; exit; }
echo "$1" >> /tmp/lxbd/ejects; echo open > /tmp/lxbd/dev/sr1.state
E
cat > lr <<'E'
#!/bin/bash
echo "$*" >> /tmp/lxbd/calls; case $1 in bdstart) [ -s /tmp/lxbd/startsay ] && { cat /tmp/lxbd/startsay; exit; }; n=$(( $(cat /tmp/lxbd/n 2>/dev/null || echo 0)+1 )); echo $n > /tmp/lxbd/n; echo "RN BD_$n rip";;
 bdfinish) sleep ${SLOWFIN:-0}; k=$(( $(cat /tmp/lxbd/fn 2>/dev/null || echo 0)+1 )); echo $k > /tmp/lxbd/fn; [ $k -le $(cat /tmp/lxbd/waits 2>/dev/null || echo 0) ] && echo "WAIT x" || cat /tmp/lxbd/fin;; esac; exit 0
E
chmod +x bin/* lx/*.sh lr; export PATH=$T/bin:$PATH MKVB=$T LINRIP=$T/lr CDRV=/tmp NEEDGB=1 HANG=6 PAUSE=1 TICK=1 EJW=0 GONEW=0 NEEDC=1 BACK=0 COPYW=1
python3 $SRC/tests/mkbd.py disc; genisoimage -quiet -udf -iso-level 3 -V TEST_BD -o bd.iso disc; python3 $SRC/tests/mkbd.py other seed=b; genisoimage -quiet -udf -V OTHER -o other.iso other; V=dev/sr1; cp bd.iso $V.iso
reset(){ touch st/lxO.quit; [ -n "$P" ] && { for i in $(seq 40); do kill -0 $P 2>/dev/null || break; sleep .5; done; kill $P 2>/dev/null; }; rm -rf st out log run bd; mkdir st out log run bd; rm -f speeds calls ejects starts n nodocker startsay waits fn lx.log; echo "CLEAN 16 files read back | /x" > fin; echo "bd=yes sense=0/00/00" > probe; echo disc > $V.state; cp bd.iso $V.iso; seq 1 15 | while read i; do echo "lx$i b srx sg"; done > map; echo "lxO 4-1 ../tmp/lxbd/dev/sr1 sg1" >> map; }
go(){ lx/lxwatch.sh lxO > w.out 2>&1 & P=$!; }; till(){ local i; for i in $(seq 1 $((${2:-25}*2))); do eval "$1" 2>/dev/null && return 0; sleep .5; done; return 1; }
ok(){ if till "$2" $3; then echo "ok   $1"; else echo "FAIL $1"; cat calls lx.log w.out 2>/dev/null | tail -12; fi; }
H='L=/tmp/lxbd/log/$1.log; O=/tmp/lxbd/out/$1; echo "MSG:5085,0,0,\"Loaded content hash table, will verify integrity of M2TS files.\"" > $L; cp -r /tmp/lxbd/disc $O; mkdir $O/MAKEMKV; echo k > $O/MAKEMKV/discattd.dat; sleep 1'
D='echo "MSG:5070,128,0,\"Backup done\"" >> $L'; E2='echo "MSG:2003,0,3,\"Error MEDIUM ERROR:L-EC UNCORRECTABLE ERROR\"" >> $L'; F='echo "MSG:5080,516,0,\"Backup failed.\"" >> $L'
reset; echo "$H; $D" > scen; go; ok "clean Blu-ray: complete, on the server, folder gone, ejected" 'grep -q "^bdfinish BD_1 check: Blu-ray complete: 15 of 15 files, 2 playlists, longest 90 min, 0 unread of 3520 video packets; MakeMKV: 0 read errors, all video matches" calls && grep -q "^bdejected BD_1 ejected" calls && [ -s ejects ] && [ ! -e out/BD_1 ] && ! grep -qE "^(start|done) " calls'
reset; SLOWFIN=40 go; ok "slow server copy: heartbeat goes on" '[ -s calls ] && grep -q "^bdfinish" calls && sleep 34 && [ $(( $(date +%s) - $(cut -d"|" -f1 st/lxO.now) )) -lt 10 ]' 30
reset; echo 3 > waits; go; ok "server busy: folder kept until it answers" '[ "$(cat fn 2>/dev/null)" = 2 ] && [ -d out/BD_1 ] && [ ! -e ejects ]'; ok "  then ejected" 'grep -q "^bdejected BD_1 ejected" calls'
reset; echo "COPYFAIL bad" > fin; go; ok "server copy not right: folder kept, disc left" 'grep -q "COPY of" lx.log && [ -d out/BD_1 ] && [ ! -e ejects ]'
reset; echo "DONE already has a clean copy (X)" > startsay; go; ok "known disc: ejected, not ripped" '[ -s ejects ] && [ ! -e starts ]'
reset; echo "$H; $E2; $F" > scen; go; ok "read error: one more try at low speed, then left" 'grep -q "^bdfail BD_1 read .* 1$" calls && grep -q "^bdfail BD_2 read .* 2$" calls && [ "$(xargs < speeds)" = "0 2" ]' 30; sleep 4; ok "  no third try, no eject, no folders" '[ $(wc -l < starts) = 2 ] && [ ! -e ejects ] && [ -z "$(ls out)" ]' 1
reset; echo "$H; $E2; $D" > scen; go; ok "read errors but every hash right, twice: kept, disc left" 'grep -q "^bdfail BD_1 read" calls && grep -q "^bdejected BD_2 readerrors" calls && [ ! -e ejects ] && [ "$(xargs < speeds)" = "0 2" ]' 30
reset; echo "$H; echo 'MSG:4004,0,2,\"Hash check failed for file 00001.m2ts at offset 6144, file is corrupt.\"' >> \$L; echo 'MSG:5079,0,1,\"Backup done but 1 files failed hash check\"' >> \$L" > scen; go; ok "hash check failure: not clean, never sent" 'grep -q "^bdfail BD_2 read .*1:*.*HASH.* 2$\|^bdfail BD_2 read .*HASH CHECK FAILURES.* 2$" calls && ! grep -q bdfinish calls && [ ! -e ejects ]' 30
reset; echo "$H; rm \$O/BDMV/CLIPINF/00002.clpi; $D" > scen; go; ok "a file is missing: found" 'grep -q "^bdfail BD_1 read Blu-ray NOT complete: 1 of 15 files missing (BDMV/CLIPINF/00002.clpi); 1 clips named in playlists are missing" calls'
reset; echo "$H; truncate -s 60000 \$O/BDMV/STREAM/00001.m2ts; $D" > scen; go; ok "a file is short: found" 'grep -q "1 files with the wrong size (BDMV/STREAM/00001.m2ts)" calls'
reset; echo "$H; dd if=/dev/zero of=\$O/BDMV/STREAM/00001.m2ts bs=6144 seek=10 count=2 conv=notrunc 2>/dev/null; $D" > scen; go; ok "a hole in the video: found" 'grep -q "64 of 3520 video packets damaged or still encrypted (BDMV/STREAM/00001.m2ts 64)" calls'
reset; echo "$H; for i in 1 2 3 4 5 6 7 8 9; do echo x >> \$O/BDMV/STREAM/00001.m2ts; sleep 1; done; sleep 100" > scen; go; ok "grows slowly: not a hang; stops growing: hang" 'grep -q "^bdfail BD_1 hang" calls && [ $(wc -l < starts) = 2 ]' 40
reset; echo "$H; sleep 5; $D" > scen; go; till '[ -s starts ]'; sleep 1; kill -9 $P; sleep 1; go; ok "watcher killed and restarted: same rip goes on" 'grep -q "^bdejected BD_1 ejected" calls && [ $(wc -l < starts) = 1 ]'
reset; echo 99 > waits; echo "$H; $D" > scen; go; till '[ -s fn ]'; kill -9 $P; sleep 1; echo 0 > waits; go; ok "killed during the server copy: goes on, not checked twice" 'grep -q "^bdejected BD_1 ejected" calls && [ $(wc -l < starts) = 1 ]'
reset; echo "$H; sleep 5; $D" > scen; go; till '[ -s starts ]'; sleep 1; cp other.iso $V.iso; ok "another disc in the drive at the end: not ejected" 'grep -q "^bdejected BD_1 changed" calls && [ ! -e ejects ]'
reset; echo "$H; sleep 60" > scen; go; till '[ -s starts ]'; sleep 2; grep -v lxO map > m2; mv m2 map; ok "drive drops: usb, no eject" 'grep -q "^bdfail BD_1 usb" calls && [ ! -e ejects ]'
reset; NEEDGB=999999 go; ok "disk full: held" 'grep -q "^alert lxhold_disk" calls && [ ! -e starts ]'; kill $P
reset; : > $V.iso; echo "bd=no sense=5/30/00" > probe; go; ok "Blu-ray in a DVD drive, shown as a disc: clear message" 'grep -q "^alert lxunread_lxO .*most likely a Blu-ray.*use a Blu-ray drive" calls && [ ! -e ejects ]' 30
reset; echo notready > $V.state; echo "bd=no sense=2/30/00" > probe; go; ok "  shown as not ready: same" 'grep -q "^alert lxkind_lxO .*most likely a Blu-ray" calls' 30
reset; : > $V.iso; echo "bd=no sense=3/02/00" > probe; go; ok "scratched disc in a DVD drive: both possibilities named" 'grep -q "^alert lxunread_lxO .*If it is a Blu-ray" calls' 30
reset; kill $P 2>/dev/null; rm -rf $T
