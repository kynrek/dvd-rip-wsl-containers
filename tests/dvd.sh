#!/bin/bash
# DVDs with fakes: lxwatch.sh / lxcheck.sh / linreread.py / lxattach.sh / lxmap.sh. No real drive or docker. Usage: tests/dvd.sh
SRC=$(cd "$(dirname "$0")/.." && pwd); T=/tmp/lxw; [ -n "$T" ] && rm -rf $T; mkdir -p $T/{lx,bin,dev,st,out,log,run}; cd $T
cp $SRC/*.sh $SRC/*.py $SRC/tests/drives.tab lx/; mv lx/linid.py lx/linid_real.py; cp lx/lxmap.sh lxmap_real.sh; chmod +x lx/*.sh
cat > lx/linid.py <<'E'
import sys,runpy
if sys.argv[1]=='--state':
    try: print(open(sys.argv[2]+'.state').read().strip())
    except OSError: print('gone')
else: sys.argv[1]=sys.argv[1]+'.iso'; runpy.run_path('/tmp/lxw/lx/linid_real.py',run_name='__main__')
E
cat > lx/lxmap.sh <<'E'
#!/bin/bash
grep "^${1:-lx}" /tmp/lxw/map
E
cat > lx/mkv.sh <<'E'
#!/bin/bash
cd /tmp/lxw; setsid nohup bash scen "$4" > /dev/null 2>&1 9>&- & echo $! > run/mkv_$1; echo "$4" >> starts
E
cat > bin/docker <<'E'
#!/bin/bash
cd /tmp/lxw; a=("$@"); n=${a[-1]}; case $1 in info) [ ! -e nodocker ];; inspect) [ -e run/$n ] || exit 1; case "$*" in *Running*) kill -0 $(cat run/$n) 2>/dev/null && echo true || echo false;; *Exit*) echo 0;; esac;;
 kill) kill -9 -- -$(cat run/$n);; rm) rm -f run/$n; true;; esac
E
cat > bin/eject <<'E'
#!/bin/bash
[ "$1" = -x ] && { echo "$2" >> /tmp/lxw/speeds; exit; }
echo "$1" >> /tmp/lxw/ejects; echo open > $1.state
E
cat > lr <<'E'
#!/bin/bash
echo "$*" >> /tmp/lxw/calls; case $1 in start) n=$(( $(cat /tmp/lxw/n 2>/dev/null || echo 0)+1 )); echo $n > /tmp/lxw/n; echo "RN DISC_$n $(cat /tmp/lxw/mode)";; same) cat /tmp/lxw/same;; winbusy) cat /tmp/lxw/win;; esac; exit 0
E
chmod +x bin/* lx/*.sh lr; export PATH=$T/bin:$PATH MKVB=$T LINRIP=$T/lr CDRV=/tmp NEEDGB=1 HANG=6 PAUSE=1 TICK=1 EJW=0 GONEW=0 NEEDC=1 BACK=0
V=dev/sr1; python3 $SRC/tests/mkiso.py $T/$V.iso "TEST DISC" >/dev/null; OKMSG='MSG:5070,128,0,"Backup done","Backup done"'
reset(){ touch st/lxF.quit; [ -n "$P" ] && { for i in $(seq 40); do kill -0 $P 2>/dev/null || break; sleep .5; done; kill $P 2>/dev/null; }; rm -rf st out log run; mkdir st out log run; rm -f speeds calls ejects starts n nodocker; echo rip > mode; echo disc > $V.state; seq 1 15 | while read i; do echo "lx$i b srx sg"; done > map; echo "lxF 5-1 ../tmp/lxw/dev/sr1 sg1" >> map; }
go(){ lx/lxwatch.sh lxF > w.out 2>&1 & P=$!; }; till(){ local i; for i in $(seq 1 $((${2:-25}*2))); do eval "$1" 2>/dev/null && return 0; sleep .5; done; return 1; }
ok(){ if till "$2" $3; then echo "ok   $1"; else echo "FAIL $1"; cat calls lx.log w.out 2>/dev/null | tail -12; fi; }
good='cp /tmp/lxw/dev/sr1.iso /tmp/lxw/out/$1; echo "PRGV:1,1,65536" > /tmp/lxw/log/$1.log; sleep 1; echo "'${OKMSG//\"/\\\"}'" >> /tmp/lxw/log/$1.log'
reset; echo "$good" > scen; go; ok "clean rip: done with check 0, ejected" 'grep -q "^done DISC_1 0 ejected check: 0 unread of 4000" calls && [ -s ejects ]'
reset; echo test > mode; echo "IDENTICAL to X" > same; go; ok "test read identical: image deleted, ejected" 'grep -q "^note DISC_1 ejected IDENTICAL" calls && [ ! -e out/DISC_1 ]'
reset; echo test > mode; echo "DIFFERENT from X" > same; go; ok "test read different: image kept, disc left" 'grep -q "^note DISC_1 left DIFFERENT" calls && [ -s out/DISC_1 ] && [ ! -e ejects ]'
reset; echo 'echo "MSG:5080,516,0,\"Backup failed.\"" > /tmp/lxw/log/$1.log' > scen; go; ok "0 bytes, no read error: 3 tries then left" 'grep -q "^fail DISC_3 other .* 3$" calls' 40; sleep 4; ok "  not tried a 4th time, not ejected" '[ $(wc -l < starts) = 3 ] && [ ! -e ejects ]' 1
touch st/lxF.poke; ok "  poke starts it again" '[ $(wc -l < starts) = 4 ]'
reset; echo 'echo x > /tmp/lxw/out/$1; echo "MSG:2003,0,3,\"Error MEDIUM ERROR:L-EC UNCORRECTABLE ERROR\"" > /tmp/lxw/log/$1.log; echo "MSG:5080,516,0,\"Backup failed.\"" >> /tmp/lxw/log/$1.log' > scen; go; ok "read error: failed once, left in drive, partial image removed" 'grep -q "^fail DISC_2 read .* 2$" calls && [ ! -e out/DISC_1 ]'; sleep 4; ok "  one slow retry, no eject" '[ $(wc -l < starts) = 2 ] && [ ! -e ejects ] && [ "$(xargs < speeds)" = "0 2" ]' 1
cat > spot <<'E'
echo x > /tmp/lxw/out/$1; k=$(wc -l < /tmp/lxw/starts); L=/tmp/lxw/log/$1.log
echo "MSG:2003,0,3,\"Error 'Scsi error - HARDWARE ERROR:TIMEOUT ON LOGICAL UNIT' occurred while reading 'X' at offset '56${k}119808'\"" > $L; echo 'MSG:5080,516,0,"Backup failed."' >> $L
E
cat > slowspot <<'E'
for i in 1 2 3 4 5 6 7 8; do head -c 9000000 /dev/zero >> /tmp/lxw/out/$1; sleep .5; done; sleep 5
E
reset; cp spot scen; go; ok "drive timeout twice at one spot: read problem, 2nd read slow" 'grep -q "^fail DISC_1 drive" calls && grep -q "^fail DISC_2 read stops at the same place.* 2$" calls && [ "$(xargs < speeds)" = "0 2" ] && [ ! -e ejects ]' 30
reset; cp $V.iso keep.iso; : > $V.iso; echo 5 > st/lxF.off; go; ok "drive wedged after an error: says replug, not music CD" 'grep -q "^alert lxwedge_lxF" calls && ! grep -q lxunread calls && [ ! -e ejects ]' 30
reset; go; ok "unreadable disc: alert, left" 'grep -q "^alert lxunread_lxF" calls && [ ! -e ejects ]' 30; cp keep.iso $V.iso
reset; cp slowspot scen; SLOWT=2 go; ok "slow spot logged, speed not touched" 'grep -q "slow spot at" lx.log && [ $(wc -l < speeds) = 1 ]' 30
reset; echo 'echo "PRGT:5047,0,x" > /tmp/lxw/log/$1.log; echo "MSG:5080,516,0,\"Backup failed.\"" >> /tmp/lxw/log/$1.log' > scen; go; ok "opens, copies nothing, no error: protected" 'grep -q "^fail DISC_3 protect .* 3$" calls' 40
reset; echo 'echo x > /tmp/lxw/out/$1; sleep 100' > scen; go; ok "hang: container ended and tried again" 'grep -q "^fail DISC_1 hang" calls && [ $(wc -l < starts) = 2 ]' 30
reset; go; till '[ -s starts ]'; sleep 2; grep -v lxF map > m2; mv m2 map; ok "drive drops: usb, no eject" 'grep -q "^fail DISC_1 usb" calls && [ ! -e ejects ]'; ok "  waits as gone" 'grep -q "|gone|" st/lxF.now'; echo "lxF 5-1 ../tmp/lxw/dev/sr1 sg1" >> map; ok "  back: ripped again" '[ $(wc -l < starts) = 2 ]'
reset; go; till '[ -s starts ]'; sleep 2; : > map; ok "all drives drop: massusb, no strike" 'grep -q "^fail DISC_1 massusb .* 0$" calls'
reset; echo 'sleep 6; '"$good" > scen; go; till '[ -s starts ]'; sleep 1; kill -9 $P; sleep 1; go; ok "watcher killed and restarted: same rip goes on" 'grep -q "^done DISC_1 0 ejected" calls && [ $(wc -l < starts) = 1 ]'
reset; NEEDGB=999999 go; ok "disk full: held, not ejected, one alert" 'grep -q "^alert lxhold_disk" calls && grep -q "|hold|" st/lxF.now && [ ! -e ejects ] && [ ! -e starts ]'; kill $P
echo "== check"; rm -rf out/*; python3 $SRC/tests/mkiso.py out/H "TEST DISC" zero=500:20 > /dev/null; lx/lxcheck.sh $T/$V.iso H; echo "exit $?"; cmp out/H $V.iso && echo patched
python3 $SRC/tests/mkiso.py out/H "TEST DISC" zero=500:300 > /dev/null; cp out/H z.iso; lx/lxcheck.sh $T/z.iso H; echo "exit $?"; head -c 1100000 $V.iso > short.iso; lx/lxcheck.sh $T/short.iso H; echo "exit $?"; lx/lxcheck.sh - H; echo "exit $?"
echo "== map"; rm -rf sys; mkdir -p "sys/2-1/2-1:1.0/host3/target3:0:0/3:0:0:0"/{block/sr7,scsi_generic/sg9}; printf 'hub port sta spd dev      sockfd local_busid\nss  0008 006 005 00050001 000003 2-1\nss  0009 004 000 00000000 000000 0-0\n' > vs; VHCI=$T/vs USBDEV=$T/sys ./lxmap_real.sh 2>/dev/null || { cp lxmap_real.sh lx/m.sh; VHCI=$T/vs USBDEV=$T/sys lx/m.sh; }
echo "== attach"; cat > u <<'E'
#!/bin/bash
[ "$1" = list ] && { printf '5-1    152d:0578  USB Mass Storage Device     Shared\n8-1    152d:0578  USB Mass Storage Device     Shared\n9-1  1:1  x    Attached\n10-1  1:1 x   Not shared\n'; exit; }; echo "$*" >> /tmp/lxw/attached
E
chmod +x u; : > map; echo "OK G: " > win; USBIPD=$T/u lx/lxattach.sh; echo "Windows rip running: $(cat attached 2>/dev/null || echo none)"; echo "" > win; USBIPD=$T/u lx/lxattach.sh; echo "no answer: $(cat attached 2>/dev/null || echo none)"; echo "OK " > win; USBIPD=$T/u lx/lxattach.sh; echo "Windows idle: $(xargs < attached)"; rm attached; touch noattach; USBIPD=$T/u lx/lxattach.sh; echo "noattach: $(cat attached 2>/dev/null || echo none)"
