#!/bin/bash
# Music CDs with fakes: lxwatch.sh (startcd, tendcd), cd.sh, cdjob.sh. No real drive, docker or network. Usage: tests/cd.sh
SRC=$(cd "$(dirname "$0")/.." && pwd); T=/tmp/lxcdt; rm -rf $T; mkdir -p $T/{lx,bin,dev,st,log,run,out,cdout}; cd $T; cp $SRC/*.sh $SRC/*.py $SRC/tests/drives.tab lx/; V=dev/sr1
cat > lx/linid.py <<'E'
import sys
if sys.argv[1]=='--state': print(open(sys.argv[2]+'.state').read().strip())
else: print(sys.argv[2]+open(sys.argv[1]+'.id').read().strip())
E
cat > lx/lxcd.py <<'E'
import sys
t=open(sys.argv[2]+'.toc').read().strip(); print(sys.argv[3]+'|'+t); sys.exit('error' in t or ':0:' not in t)
E
echo "print('{\"tracks\": []}')" > lx/cdinfo.py; export CDRAW=$SRC/tests/fakecdraw.sh
printf '#!/bin/bash\ngrep "^${1:-lx}" %s/map\n' $T > lx/lxmap.sh
cat > lx/mkv.sh <<'E'
#!/bin/bash
echo "$4" >> /tmp/lxcdt/dvdstarts; sleep 1000 & echo $! > /tmp/lxcdt/run/mkv_$1
E
cat > bin/docker <<'E'
#!/bin/bash
cd /tmp/lxcdt; a=("$@"); n=${a[-1]}; case $1 in info) [ ! -e nodocker ];; image) [ ! -e noimage ] && [ ! -e nodocker ];; inspect) [ -e run/$n ] || exit 1; case "$*" in *Running*) kill -0 $(cat run/$n) 2>/dev/null && echo true || echo false;; esac;;
 kill) kill -9 -- -$(cat run/$n);; rm) rm -f run/$n; true;;
 run) echo "$*" >> dockerruns; n=$(grep -o 'mkv_[A-Za-z]*' <<<"$*" | head -1); export CDD=/tmp/lxcdt/cdout FAKE=/tmp/lxcdt/scene MBW=0; if [ -e slow ]; then setsid nohup sleep 100 >/dev/null 2>&1 9>&- & else setsid nohup bash lx/cdjob.sh "${a[-3]}" "${a[-2]}" "${a[-1]}" >/dev/null 2>&1 9>&- & fi; echo $! > run/$n;; esac
E
printf '#!/bin/bash\n[ "$1" = -x ] && { echo "$2" >> %s/speeds; exit; }\necho "$1" >> %s/ejects; echo open > %s/%s.state\n' $T $T $T $V > bin/eject
printf '#!/bin/bash\nexit 0\n' > bin/flac; cp $SRC/tests/fakecyanrip.py bin/cyanrip
cat > lr <<'E'
#!/bin/bash
echo "$*" >> /tmp/lxcdt/calls; case $1 in cdstart) n=$(( $(cat /tmp/lxcdt/n 2>/dev/null || echo 0)+1 )); echo $n > /tmp/lxcdt/n; [ -e /tmp/lxcdt/startsay ] && cat /tmp/lxcdt/startsay || echo "RN CD_0000000$n 6";;
 cdfinish) ls /tmp/lxcdt/cdout/$2/flac > /tmp/lxcdt/seen; cp /tmp/lxcdt/cdout/$2.{md5,flact,exit} /tmp/lxcdt/ ; [ -e /tmp/lxcdt/srvdown ] && exit 255; cat /tmp/lxcdt/verdict;; start) echo "RN DVD_1 rip";; esac; exit 0
E
chmod +x bin/* lx/*.sh lr; export PATH=$T/bin:$PATH MKVB=$T LINRIP=$T/lr CDRV=/tmp NEEDGB=1 PAUSE=1 TICK=1 EJW=0 GONEW=0 NEEDC=1 NEEDCD=1 BACK=0 COPYW=1
reset(){ touch st/lxF.quit; [ -n "$P" ] && { for i in $(seq 20); do kill -0 $P 2>/dev/null || break; sleep .5; done; kill $P 2>/dev/null; }; for i in run/*; do [ -e $i ] && kill -9 -- -$(cat $i) 2>/dev/null; done; rm -rf st log run cdout out lx.log; mkdir st log run cdout out
 rm -f speeds calls ejects n nodocker noimage slow startsay srvdown dockerruns dvdstarts scene.args seen; echo disc > $V.state; echo '|||error:no ISO9660 volume descriptor|0' > $V.id; echo '1|4|90000|1:0:0,2:0:18000,3:0:36000,4:4:66000' > $V.toc; echo "CLEAN all fine | /lib/X" > verdict; echo clean > scene
 seq 1 15 | while read i; do echo "lx$i b srx sg"; done > map; echo "lxF 5-1 ../tmp/lxcdt/dev/sr1 sg1" >> map; }
go(){ lx/lxwatch.sh lxF > w.out 2>&1 & P=$!; }; till(){ local i; for i in $(seq 1 $((${2:-25}*2))); do eval "$1" 2>/dev/null && return 0; sleep .5; done; return 1; }
ok(){ if till "$2" $3; then echo "ok   $1"; else echo "FAIL $1"; cat calls lx.log w.out 2>/dev/null | tail -12; fi; }
sed -i 's#stat -c %g /dev/$sr#echo 24#' lx/cd.sh
reset; go; ok "clean CD: server verdict, local copy gone, ejected" 'grep -q "^cdejected CD_00000001 ejected" calls && [ -s ejects ] && [ -z "$(ls cdout)" ]'
ok "  cyanrip options" 'grep -q -- "-s 6 -P 3 -r 10 -o flac -D flac -T simple -U -Z 1 -R 1" scene.args' 1; ok "  7 files in the MD5 list (disc-info.json and the data track too), 3 FLAC tests, exit 0" '[ $(wc -l < CD_00000001.md5) = 7 ] && grep -q "  flac/disc-info.json" CD_00000001.md5 && grep -q "  flac/04 - Data.bin" CD_00000001.md5 && [ $(grep -c "^0 " CD_00000001.flact) = 3 ] && [ "$(cat CD_00000001.exit)" = 0 ] && grep -q "  flac/01 - Song 1.flac" CD_00000001.md5' 1
ok "  drive speed never touched, one drive in the container, no DVD rip" '[ ! -e speeds ] && [ $(grep -o -- "--device" dockerruns | wc -l) = 1 ] && [ ! -e dvdstarts ]' 1
reset; echo nomb > scene; go; ok "not on MusicBrainz: ripped without tags" 'grep -q "^cdejected CD_00000001 ejected" calls && grep -q -- "-N -a album=Unknown CD CD_00000001" scene.args && [ $(wc -l < scene.args) = 2 ]'
reset; echo mbdown > scene; go; ok "MusicBrainz down: asked once, then without tags" 'grep -q "^cdejected" calls && [ $(wc -l < scene.args) = 2 ]'
reset; echo "NOTCLEAN track 2" > verdict; go; ok "not clean: stays in the drive" 'grep -q "NOT CLEAN" lx.log'; sleep 4; ok "  not ejected, not started again" '[ ! -e ejects ] && [ $(wc -l < dockerruns) = 1 ]' 1; echo open > $V.state; sleep 2; echo disc > $V.state; ok "  tray opened and closed: read again" '[ $(wc -l < dockerruns) = 2 ]'
reset; touch srvdown; go; ok "copy not possible after the rip: waits, keeps rip and disc" 'grep -q "copy waits" lx.log && [ -e cdout/CD_00000001.exit ] && [ ! -e ejects ]'; rm srvdown; ok "  back: finished and ejected" 'grep -q "^cdejected CD_00000001 ejected" calls && [ $(wc -l < dockerruns) = 1 ]'
reset; echo "COPYFAIL md5" > verdict; go; ok "server copy wrong: rip kept, disc kept" 'grep -q "COPY of" lx.log && [ -e cdout/CD_00000001 ] && [ ! -e ejects ]'
reset; echo "RETRY AccurateRip did not answer" > verdict; go; ok "AccurateRip away: tried 3 times, never ejected" 'grep -q "^cdfail CD_00000003 net .* 3$" calls && [ ! -e ejects ]' 40
reset; echo full > scene; go; ok "disk full: ours, not ejected" 'grep -q "^cdfail CD_00000001 disk" calls && [ ! -e ejects ]'
reset; echo nodev > scene; go; ok "cyanrip cannot open the drive: ours" 'grep -q "^cdfail CD_00000001 other Unable to open device" calls && [ ! -e ejects ]'
reset; touch slow; go; till '[ -s dockerruns ]'; sleep 1; grep -v lxF map > m2; mv m2 map; ok "drive drops: usb, no eject" 'grep -q "^cdfail CD_00000001 usb" calls && [ ! -e ejects ]'
reset; touch slow; CDHANG=3 go; ok "no progress: hang, tried again" 'grep -q "^cdfail CD_00000001 hang" calls && [ $(wc -l < dockerruns) -ge 2 ]'
reset; touch slow; CDMAX=3 go; ok "too long: failed once, left" 'grep -q "^cdfail CD_00000001 long" calls'; sleep 4; ok "  not again, not ejected" '[ $(wc -l < dockerruns) = 1 ] && [ ! -e ejects ]' 1
reset; touch srvdown; go; till 'grep -q waits lx.log'; kill -9 $P; rm srvdown; sleep 1; go; ok "watcher restarted: same rip goes on" 'grep -q "^cdejected CD_00000001 ejected" calls && [ $(wc -l < dockerruns) = 1 ]'
reset; touch srvdown; go; till 'grep -q waits lx.log'; echo '1|1|9000|1:0:0' > $V.toc; echo "BUSY x" > startsay; rm srvdown; ok "disc swapped before the verdict: the other disc is not ejected" 'grep -q "^cdejected CD_00000001 changed" calls && [ ! -e ejects ]'
reset; echo "DONE INFO KEY1 already ripped as X" > startsay; go; ok "known CD without saved details: read and handed over, then ejected" 'grep -q "^cdinfo KEY1 " calls && [ -s ejects ] && [ ! -e dockerruns ]'
reset; echo "DONE already" > startsay; go; ok "clean copy exists: ejected" '[ -s ejects ] && [ ! -e dockerruns ]'
reset; echo "LEFT no offset" > startsay; go; ok "unknown drive offset: left" 'grep -q "left in the drive: no offset" lx.log && [ ! -e ejects ]'
reset; touch noimage; go; ok "CD image not installed: one message, left" 'grep -q "^alert lxcdimg" calls && [ ! -e ejects ] && [ ! -e n ]'; sleep 3; ok "  one message only" '[ $(grep -c lxcdimg calls) = 1 ]' 1
reset; echo '|DATA CD|600000000|error:no VIDEO_TS|0' > $V.id; go; ok "mixed CD (data first, then audio) goes the CD way" 'grep -q "^cdejected" calls && [ ! -e dvdstarts ]'
reset; echo '|MOVIE|600000000|0123456789abcdef0123456789abcdef|5' > $V.id; go; ok "DVD: MakeMKV way, TOC not even asked" '[ -s dvdstarts ] && ! grep -q cdstart calls'
reset; echo '|DATADVD|600000000|error:no VIDEO_TS|0' > $V.id; echo '1|1|2000000|1:4:0' > $V.toc; go; ok "data DVD: as before" '[ -s dvdstarts ] && ! grep -q cdstart calls'
reset; echo 'error:Input/output error' > $V.toc; go; ok "unreadable disc: as before" 'grep -q "^alert lxunread_lxF" calls && [ ! -e ejects ]' 30
reset; kill $P 2>/dev/null; rm -rf $T
