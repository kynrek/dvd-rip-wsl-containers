#!/bin/bash
# lxwatch.sh NAME : one optical drive attached to WSL (names in drives.tab). Waits for a disc, rips it with MakeMKV in a container that can open
# only this drive, checks the image, then calls handoff.sh (name, copy, MD5, list of finished discs, alerts).
# A disc is ejected only after a rip without errors. The container is detached: a restart of this script picks the running rip up again (st/NAME.run).
# A drive that is not attached to WSL is left alone; this script then only waits.
n=$1; X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; S=$B/st; mkdir -p $S $B/log $B/out $B/checks
HANG=${HANG:-600}; PAUSE=${PAUSE:-60}; NEEDGB=${NEEDGB:-130}; TICK=${TICK:-5}
exec 9>$S/$n.lock; flock -n 9 || exit 0
desc=$(awk -F'|' -v n=$n '$2==n{print $3}' $X/drives.tab); now(){ date +%s; }
log(){ echo "$(date '+%m-%d %T') $n [$desc] $*" >> $B/lx.log; }
hb(){ echo "$(now)|$1|$2|$3" > $S/$n.now.t && mv $S/$n.now.t $S/$n.now; }   # heartbeat: epoch|state|label|rip
R(){ "${LINRIP:-$X/handoff.sh}" "$@" 9>&- </dev/null; }     # everything outside the rip itself: handoff.sh
Rwait(){ until R "$@"; do hb noserver "$lab" "$rn"; log "handoff.sh gave an error ($1 $2), trying again"; sleep 30; done; }
state(){ timeout 30 python3 -I $X/linid.py --state /dev/$1 || echo notready; }
srnow(){ $X/lxmap.sh $n | cut -d' ' -f3; }
tries(){ local k="" c=0; read -r c k 2>/dev/null < $S/$n.tries; [ "$k" = "$1" ] && echo $c || echo 0; }
settle(){ last=$key; echo "$last" > $S/$n.last; }       # finished with this disc: it stays in the drive until the tray is opened (or st/NAME.poke)
doeject(){ local i; now > $S/$n.ejt; for i in 1 2 3; do timeout 40 eject /dev/$1; sleep ${EJW:-3}; case $(state $1) in open|empty) return 0;; esac; done; return 1; }
hold(){ [ "$held" = "$1" ] || { held=$1; log "HOLD $lab: $2"; R alert "lxhold_$1" "Rips are waiting, not the discs' fault: $2. The discs stay in their drives and start by themselves."; }; hb hold "$lab"; sleep 30; }

tend(){ # follow the running container to its end, then check and hand over
  local mode bytes fp sr bus img lg p lp="" tp hang="" usb="" rc ok errs why kind chk crc h out ej c
  IFS='|' read -r rn mode lab bytes fp sr bus < $S/$n.run; key="$fp|$lab"; img=$B/out/$rn; lg=$B/log/$rn.log; tp=$(now)
  while [ "$(docker inspect -f '{{.State.Running}}' mkv_$n 2>/dev/null)" = true ]; do
    hb ripping "$lab" "$rn"; p="$(stat -c %s "$img" 2>/dev/null) $(tail -c 600 "$lg" 2>/dev/null | tr '\r' '\n' | grep -a '^PRGV' | tail -1)"
    [ "$p" = "$lp" ] || { lp=$p; tp=$(now); }
    [ "$(srnow)" = "$sr" ] || usb=1; [ $(( $(now) - tp )) -gt $HANG ] && hang=1
    if [ -n "$usb$hang" ]; then timeout 60 docker kill mkv_$n >/dev/null 2>&1; sleep 2
      [ "$(docker inspect -f '{{.State.Running}}' mkv_$n 2>/dev/null)" = true ] && { log "$rn: container does not stop"; R alert "lxstuck_$n" "The $desc is stuck: MakeMKV on $lab does not stop. Unplug that drive and plug it back in."; sleep 60; return; }; fi
    sleep $TICK; done
  docker info >/dev/null 2>&1 || { hb nodocker "$lab" "$rn"; sleep 10; return; }
  rc=$(docker inspect -f '{{.State.ExitCode}}' mkv_$n 2>/dev/null); docker rm mkv_$n >/dev/null 2>&1; hb checking "$lab" "$rn"
  tr '\r' '\n' < "$lg" 2>/dev/null | grep -a '^MSG' > $S/$n.msg; ok=$(grep -c '^MSG:5070' $S/$n.msg); errs=$(grep '^MSG:2003' $S/$n.msg | grep -vc 'SCRAMBLED SECTOR WITHOUT AUTH')
  if [ "$ok" -gt 0 ] && [ -s "$img" ]; then
    Rwait ripped "$rn"; [ "$(srnow)" = "$sr" ] && c=/dev/$sr || c=-
    exec 8>$S/check$((RANDOM % 3)).lock; flock 8; hb checking "$lab" "$rn"; chk=$($X/lxcheck.sh $c "$rn"); crc=$?; exec 8>&-; [ "$errs" -gt 0 ] && chk="$chk; MakeMKV logged $errs read errors"
    rm -f $S/check_$rn
    ej=left; if [ "$mode" = test ]; then
      if [ $crc = 0 ]; then h=$(md5sum "$img" | cut -d' ' -f1); until out=$(R same "$rn" "$h" "$chk") && [ -n "$out" ]; do hb noserver "$lab" "$rn"; sleep 30; done
        case $out in IDENTICAL*) rm -f "$img"; [ "$errs" = 0 ] && doeject $sr && ej=ejected;; esac; Rwait note "$rn" $ej "$out"
      else out="NOT CLEAN"; Rwait fail "$rn" testread "$chk"; fi; log "TEST READ $rn ($lab): $out | $chk | disc $ej"
    else [ $crc = 0 ] && [ "$errs" = 0 ] && doeject $sr && ej=ejected; Rwait 'done' "$rn" $crc $ej "$chk"; log "RIPPED $rn ($lab): $chk | disc $ej, handed over"; fi
    rm -f $S/$n.run $S/$n.tries; settle; return; fi
  # the rip failed: a read error is the disc; everything else is ours and is tried again
  why=$(grep -E '^MSG:(2003|2004|2018|5069|5080)' $S/$n.msg | grep -v 'SCRAMBLED SECTOR WITHOUT AUTH' | head -1 | cut -d'"' -f2 | cut -c1-200); kind=other
  sleep ${GONEW:-10}; [ "$(srnow)" = "$sr" ] || usb=1; grep -qiE 'no such device|not connected|MEDIUM NOT PRESENT|TRAY OPEN' $S/$n.msg && usb=1
  if [ -n "$usb" ]; then kind=usb; [ $(( $(wc -l < $X/drives.tab) - $($X/lxmap.sh | wc -l) )) -ge 3 ] && kind=massusb
  elif [ -n "$hang" ]; then kind=hang; why="no progress for $((HANG/60)) min"; elif grep -qiE '^MSG:2018|disk was full|not enough space|no space left' $S/$n.msg; then kind=disk
  elif [ "$errs" -gt 0 ]; then kind=read; fi
  rm -f "$img"; c=$(tries "$key"); case $kind in read) c=1; settle;; massusb) ;; *) c=$((c+1)); echo "$c $key" > $S/$n.tries; [ $c -ge 3 ] && settle;; esac   # many drives gone at once: no strike against this one
  log "FAILED $rn ($lab), $kind, time $c: ${why:-exit ${rc:-?}, no message}"; Rwait fail "$rn" $kind "${why:-MakeMKV ended with exit ${rc:-?} and no message}" $c; rm -f $S/$n.run
  [ $kind = read ] || pause=$(( $(now) + PAUSE * (c>0?c:1) )); }

log "watching"; last=$(cat $S/$n.last 2>/dev/null); seen=""; pause=0; held=""; nr=0; rn=""; lab=""
while :; do
  [ -s $S/$n.run ] && { tend; seen=""; continue; }
  [ -e $S/$n.quit ] && exit 0      # tests
  [ -e $B/STOP ] && { hb stopped; sleep 20; continue; }
  [ -e $S/$n.poke ] && { rm -f $S/$n.poke $S/$n.last $S/$n.tries; last=""; seen=""; }
  read -r _ bus sr sg <<<"$($X/lxmap.sh $n)"; [ -n "$sr" ] && [ -n "$sg" ] || { hb gone; seen=""; sleep $TICK; continue; }
  docker inspect mkv_$sr >/dev/null 2>&1 && { hb byhand; sleep $TICK; continue; }
  st=$(state $sr)
  if [ "$st" != disc ]; then hb $st; seen=""; nr=0; held=""
    case $st in open|empty) [ $(( $(now) - $(cat $S/$n.ejt 2>/dev/null || echo 0) )) -gt ${BACK:-120} ] && { last=""; rm -f $S/$n.last $S/$n.tries; };; esac; sleep $TICK; continue; fi
  [ "$seen" = left ] && { hb left "$lab"; sleep $TICK; continue; }
  [ "$(now)" -lt $pause ] && { hb pause "$lab"; sleep $TICK; continue; }
  hb reading "$lab"; did=$(timeout 180 python3 -I $X/linid.py /dev/$sr $n); IFS='|' read -r _ lab bytes fp _ <<<"$did"
  [[ $fp =~ ^[0-9a-f]{32}$ ]] || { nr=$((nr+1)); [ $nr -lt 3 ] && { sleep $((TICK*3)); continue; }; }        # still spinning up, or hard to read: ask 3 times
  u=$(timeout 60 blkid -p -s LABEL -o value /dev/$sr 2>/dev/null | tr '|' ' ' | xargs -0); [ -n "$u" ] && { lab=$u; did="$n|$lab|${did#*|*|}"; }    # the UDF name, as Windows shows it (often the real title)
  [ -z "$lab" ] && [[ $fp =~ ^[0-9a-f]{32}$ ]] && lab="NOLABEL_${fp:0:8}"
  key="$fp|$lab"; [ "$key" = "$last" ] && { seen=left; continue; }
  if [ -z "$lab" ]; then log "UNREADABLE disc: ${fp:-no answer}"; R alert "lxunread_$n" "The disc in the $desc cannot be read as a DVD (${fp:-no answer}). It may be a music CD (not ripped in Linux yet) or badly scratched. It is left in the drive."; settle; seen=left; continue; fi
  f=$(df -BG --output=avail $B | tail -1 | tr -dc 0-9); c=$(df -BG --output=avail ${CDRV:-/mnt/c} | tail -1 | tr -dc 0-9); m=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  [ $f -ge $NEEDGB ] && [ $c -ge ${NEEDC:-60} ] || { hold disk "the disk for Linux rips has $f GB free (C: $c GB)"; continue; }
  [ $m -ge 400 ] || { hold mem "only $m MB memory left in WSL"; continue; }; held=""
  model=$(cat ${SYSB:-/sys/block}/$sr/device/{vendor,model,rev} 2>/dev/null | xargs); out=$(R start $n "$did" "$model" "$lab" "$desc")
  case $out in "RN "*) read -r _ rn mode <<<"$out";; "BUSY "*) hb waiting "$lab"; sleep 30; continue;;
    "DONE "*) doeject $sr; log "$lab: ${out#DONE }, ejected"; settle; seen=left; continue;; *) hb noserver "$lab"; log "handoff.sh gave no rip name for $lab: ${out:0:100}"; sleep 30; continue;; esac
  echo "$rn|$mode|$lab|$bytes|$fp|$sr|$bus" > $S/$n.run; docker rm -f mkv_$n >/dev/null 2>&1; log "START $rn ($lab, $((bytes/1000000)) MB, $sr, $mode)"
  eject -x 0 /dev/$sr 2>/dev/null      # full speed: a drive can come back from Windows set to a slow speed
  $X/mkv.sh $n $sg $sr "$rn" > $S/$n.dock 2>&1 || log "docker: $(tail -1 $S/$n.dock | cut -c1-200)"
done
