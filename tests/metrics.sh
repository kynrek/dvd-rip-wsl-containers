#!/bin/bash
# lxmetrics.sh with made-up rips. No drive. Usage: tests/metrics.sh
SRC=$(cd "$(dirname "$0")/.." && pwd); T=/tmp/lxme; rm -rf $T; mkdir -p $T/{st,log,cdout}; cd $T; ok(){ if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; cat m.csv | head -5; fi; }
echo "1|ripping|FILM|FILM_1" > st/drive1.now; echo "1|ripping|Audio CD|CD_0a0b0c0d" > st/drive2.now; echo "1|empty||" > st/drive3.now
echo "12-23 10:00:00 drive1 [x] START FILM_1 (FILM, 7900 MB, sr1, rip)" > lx.log; printf 'PRGV:10,16384,65536\n' > log/FILM_1.log; printf 'x\rencoding track 3, 5%%\n' > cdout/CD_0a0b0c0d.out
(sleep 1; for i in 1 2; do echo "1|empty||" > st/drive$i.now; done) & EVERY=0.1 MKVB=$T $SRC/lxmetrics.sh $T/m.csv > o; wait
ok "metrics: DVD with size and progress" 'grep -qE "^[0-9]+\|drive1\|ripping\|FILM_1\|7900\|0.2500\|" m.csv'; ok "metrics: music CD with its track" 'grep -qE "^[0-9]+\|drive2\|ripping\|CD_0a0b0c0d\|\|3\|" m.csv'
ok "metrics: ends by itself, no empty fields at the end" 'grep -q ^done o && [ -z "$(awk -F"|" "NF!=10" m.csv)" ]'; rm -rf $T
