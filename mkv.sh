#!/bin/bash
# mkv.sh NAME SG SR RIP : MakeMKV backup in a detached container that can open only one optical drive (no network); messages in log/RIP.log
n=$1; sg=$2; sr=$3; rn=$4; B=$HOME/dvdrip; [[ $rn =~ ^[A-Za-z0-9_-]+$ ]] || { echo "bad rip name"; exit 1; }
exec docker run -d --name mkv_$n --network none --device /dev/$sg --device /dev/$sr -v $B/home:/mkvhome -v $B/out:/out -v $B/log:/log \
  -e HOME=/mkvhome --entrypoint /bin/sh jlesage/makemkv:v26.12.3 -c 'exec /opt/makemkv/bin/makemkvcon -r --progress=-same backup --decrypt disc:0 "/out/$1" > "/log/$1.log" 2>&1' sh "$rn"
