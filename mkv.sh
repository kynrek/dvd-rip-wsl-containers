#!/bin/bash
# mkv.sh NAME SG SR RIP : MakeMKV backup (DVD: one ISO, Blu-ray: a folder) in a detached container that can open only one optical drive; messages in log/RIP.log
# MakeMKV may download its own data files and rewrites them, so every drive has its own home (homes/NAME), made from homes/template.
# MKVNET=none in config.env keeps the container off the network; some Blu-rays then cannot be opened.
n=$1; sg=$2; sr=$3; rn=$4; B=${MKVB:-$HOME/dvdrip}; [ -f $B/config.env ] && . $B/config.env
[[ $rn =~ ^[A-Za-z0-9_-]+$ && $n =~ ^[A-Za-z0-9-]+$ ]] || { echo "bad rip name"; exit 1; }
H=$B/homes/$n; T=$B/homes/template; t=$H/.MakeMKV/_private_data.tar
if [ ! -s $H/.MakeMKV/settings.conf ] || { [ -e $t ] && ! tar tf $t >/dev/null 2>&1; }; then      # first use, a new key, or a damaged data file
  [ -e $H ] && mv $H $H.old.$(date +%s); cp -r $T $H || { echo "no MakeMKV home for $n"; exit 1; }; fi
# It runs as your own user, not as root, with only the group that owns this drive (cdrom on Ubuntu); no privileged mode.
exec docker run -d --pull never --name mkv_$n --network ${MKVNET:-bridge} --user $(id -u):$(id -g) --group-add $(stat -c %g /dev/$sr) --group-add $(stat -c %g /dev/$sg) --security-opt no-new-privileges \
  --device /dev/$sg --device /dev/$sr -v $H:/mkvhome -v $B/out:/out -v $B/log:/log \
  -e HOME=/mkvhome --entrypoint /bin/sh ${MKVIMG:-jlesage/makemkv:v26.12.3} -c 'exec /opt/makemkv/bin/makemkvcon -r --progress=-same backup --decrypt disc:0 "/out/$1" > "/log/$1.log" 2>&1' sh "$rn"
