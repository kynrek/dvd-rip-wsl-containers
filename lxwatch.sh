#!/bin/bash
# lxwatch.sh NAME : one optical drive attached to WSL (names in drives.tab). Waits for a disc and rips it in a container that can open only this drive.
#   DVD      tend    MakeMKV makes an ISO; lxcheck.sh looks for unread video sectors
#   Blu-ray  tendbd  MakeMKV leaves a decrypted folder; bdfs.py checks it against the disc's own file list
#   Music CD tendcd  cyanrip makes FLAC files (cd.sh, cdjob.sh); cdcheck.py compares them with AccurateRip
# Everything outside the rip itself (names, copies, list of finished discs, alerts) is done by handoff.sh.
# A disc is ejected only after a rip without errors. The container is detached: a restart of this script picks the running rip up again (st/NAME.run).
# A drive that is not attached to WSL is left alone; this script then only waits.
n=$1; X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; S=$B/st; mkdir -p $S $B/log $B/out $B/checks; [ -f $B/config.env ] && . $B/config.env
HANG=${HANG:-600}; PAUSE=${PAUSE:-60}; NEEDGB=${NEEDGB:-130}; TICK=${TICK:-5}; CDIMG=${CDIMG:-local/cyanrip:0.9.3.1}; export CDIMG
exec 9>$S/$n.lock; flock -n 9 || exit 0
desc=$(awk -F'|' -v n=$n '$2==n{print $3}' $X/drives.tab); now(){ date +%s; }
log(){ echo "$(date '+%m-%d %T') $n [$desc] $*" >> $B/lx.log; }
hb(){ echo "$(now)|$1|$2|$3" > $S/$n.now.t && mv $S/$n.now.t $S/$n.now; }   # heartbeat: epoch|state|label|rip
R(){ "${LINRIP:-$X/handoff.sh}" "$@" 9>&- </dev/null; }     # everything outside the rip itself: handoff.sh
C(){ R "$@"; }; BD(){ R "$@"; }
cdtoc(){ timeout 60 python3 -I $X/lxcd.py toc /dev/$1 $n; }; cdkey(){ cut -d'|' -f2- <<<"$1" | md5sum | cut -c1-32; }
Rwait(){ until R "$@"; do hb noserver "$lab" "$rn"; log "handoff.sh gave an error ($1 $2), trying again"; sleep 30; done; }
state(){ timeout 30 python3 -I $X/linid.py --state /dev/$1 || echo notready; }
srnow(){ $X/lxmap.sh $n | cut -d' ' -f3; }
tries(){ local k="" c=0; read -r c k 2>/dev/null < $S/$n.tries; [ "$k" = "$1" ] && echo $c || echo 0; }
settle(){ last=$key; echo "$last" > $S/$n.last; }       # finished with this disc: it stays in the drive until the tray is opened (or st/NAME.poke)
doeject(){ local i; now > $S/$n.ejt; for i in 1 2 3; do timeout 40 eject /dev/$1; sleep ${EJW:-3}; case $(state $1) in open|empty) return 0;; esac; done; return 1; }
speed(){ # SR : drives come up at 4x; ask for full speed, only before MakeMKV starts. During a rip the speed is never touched: a drive that slows
  # itself is working on a bad spot. After a read or drive error the disc gets its next read at low speed (st/NAME.slow).
  if [ -e $S/$n.slow ]; then timeout 20 eject -x 2 /dev/$1 >/dev/null 2>&1; else timeout 20 eject -x 0 /dev/$1 >/dev/null 2>&1; fi; }
hold(){ [ "$held" = "$1" ] || { held=$1; log "HOLD $lab: $2"; R alert "lxhold_$1" "Rips are waiting, not the discs' fault: $2. The discs stay in their drives and start by themselves."; }; hb hold "$lab"; sleep 30; }

rmout(){ # RIP : delete a Blu-ray folder in out/ (its files belong to root, written by the container)
  [[ $1 =~ ^[A-Za-z0-9_-]+$ ]] && [ -d "$B/out/$1" ] || return 0; rm -rf "$B/out/$1" 2>/dev/null; [ -e "$B/out/$1" ] || return 0
  docker run --rm --pull never --network none -v $B/out:/out --entrypoint /bin/rm ${MKVIMG:-jlesage/makemkv:v26.12.3} -rf "/out/$1" >/dev/null 2>&1; [ ! -e "$B/out/$1" ] || log "could not delete $B/out/$1"; }

nomkv(){ # MakeMKV was not set up (install.sh): say so once and leave the disc in the drive
  [ -e $S/nomakemkv ] || return 1; log "$lab: MakeMKV is not set up, disc left in the drive"; R alert nomakemkv "There is a DVD or Blu-ray in the $desc, but MakeMKV is not set up here. Run install.sh again to add it, then open and close the tray."; settle; seen=left; }
startbd(){ # $bdl : Blu-ray in the drive (bdfs.py id line)
  local f c m g model out kind files; IFS='|' read -r _ lab bytes fp files _ kind <<<"$bdl"; [ -n "$lab" ] || { lab="NOLABEL_${fp:0:8}"; bdl="$n|$lab|${bdl#*|*|}"; }; key="$fp|$lab"; [ "$key" = "$last" ] && { seen=left; return; }; nomkv && return
  g=$((bytes/1000000000 + 1)); f=$(df -BG --output=avail $B | tail -1 | tr -dc 0-9); c=$(df -BG --output=avail ${CDRV:-/mnt/c} | tail -1 | tr -dc 0-9); m=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  [ $f -ge $((NEEDGB + g)) ] && [ $c -ge $((${NEEDC:-60} + g)) ] || { hold disk "the Blu-ray $lab needs $g GB, the disk for Linux rips has $f GB free (C: $c GB)"; return; }      # its own size on top of what the DVD rips need
  [ $m -ge 400 ] || { hold mem "only $m MB memory left in WSL"; return; }; held=""
  model=$(cat ${SYSB:-/sys/block}/$sr/device/{vendor,model,rev} 2>/dev/null | xargs); out=$(BD bdstart $n "$bdl" "$model" "$lab" "$desc")
  case $out in "RN "*) read -r _ rn _ <<<"$out";; "BUSY "*) hb waiting "$lab"; sleep 30; return;;
    "DONE "*) doeject $sr; log "$lab: ${out#DONE }, ejected"; settle; seen=left; return;; *) hb noserver "$lab"; log "handoff.sh gave no rip name for $lab: ${out:0:100}"; sleep 30; return;; esac
  mkdir -p $B/bd; mv $S/$n.bdl $B/bd/$rn.list; rm -f $B/bd/$rn.md5; echo "$rn|bd|$lab|$bytes|$fp|$sr|$bus|$(now)" > $S/$n.run; docker rm -f mkv_$n >/dev/null 2>&1; rmout "$rn"; speed $sr
  log "START $rn ($lab, $kind, $g GB, $files files, $sr$([ -e $S/$n.slow ] && echo ", low speed"))"; $X/mkv.sh $n $sg $sr "$rn" > $S/$n.dock 2>&1 || log "docker: $(tail -1 $S/$n.dock | cut -c1-200)"; }

tendbd(){ # follow a Blu-ray to its end: read without errors, folder complete, copy read back; only then the folder goes and the disc comes out
  local mode bytes fp sr bus t0 lg z lz="" tp ts z0=0 d best=0 sp="" usb="" hang="" ok=0 errs=0 hf=0 hashed="" chk="" crc=9 kind=other why="" c out said="" ej=left cur hbp
  IFS='|' read -r rn mode lab bytes fp sr bus t0 < $S/$n.run; key="$fp|$lab"; lg=$B/log/$rn.log; tp=$(now); ts=$tp
  while [ "$(docker inspect -f '{{.State.Running}}' mkv_$n 2>/dev/null)" = true ]; do
    hb ripping "$lab" "$rn"; z=$(du -sb "$B/out/$rn" 2>/dev/null | cut -f1); z=${z:-0}; [ "$z" = "$lz" ] || { lz=$z; tp=$(now); }        # progress = the folder grows
    if [ $(( $(now) - ts )) -ge ${SLOWT:-60} ]; then d=$(( (z - z0) / 100000 / ($(now) - ts) )); z0=$z; ts=$(now)
      if [ $z -gt 2000000000 ]; then if [ $best -gt 0 ] && [ $((d * 3)) -lt $best ] && [ $z -lt $((bytes - 200000000)) ]; then [ -n "$sp" ] || log "$rn: slow spot at $((z/1000000)) MB: $((d/10)).$((d%10)) MB/s, best so far $((best/10)).$((best%10))"; sp=1; else sp=""; fi; [ $d -gt $best ] && best=$d; fi; fi
    [ "$(srnow)" = "$sr" ] || usb=1; [ $(( $(now) - tp )) -gt $HANG ] && hang=1
    if [ -n "$usb$hang" ]; then timeout 60 docker kill mkv_$n >/dev/null 2>&1; sleep 2
      [ "$(docker inspect -f '{{.State.Running}}' mkv_$n 2>/dev/null)" = true ] && { log "$rn: container does not stop"; R alert "lxstuck_$n" "The $desc is stuck: MakeMKV on $lab does not stop. When no other drive is ripping, restart the usbipd service (README, Problems)."; sleep 60; return; }; fi
    sleep $TICK; done
  docker info >/dev/null 2>&1 || { hb nodocker "$lab" "$rn"; sleep 10; return; }
  docker rm mkv_$n >/dev/null 2>&1; hb checking "$lab" "$rn"; tr '\r' '\n' < "$lg" 2>/dev/null | grep -a '^MSG' > $S/$n.msg
  grep -qi '"Backup done' $S/$n.msg && ok=1; errs=$(grep -c '^MSG:2003' $S/$n.msg); hf=$(grep -ciE '"(Hash check|Too many hash|M2TS hash check|Backup done but)' $S/$n.msg); grep -q '"Loaded content hash table' $S/$n.msg && hashed=1
  if [ $ok = 1 ]; then Rwait ripped "$rn"
    if [ -s $B/bd/$rn.chk ] && [ -s $B/bd/$rn.md5 ]; then chk=$(cat $B/bd/$rn.chk); crc=0        # already checked before a restart
    else exec 8>$S/check0.lock; flock 8; hb checking "$lab" "$rn"; chk=$(nice ionice -c3 python3 -I $X/bdfs.py check "$B/out/$rn" $B/bd/$rn.list $B/bd/$rn.md5); crc=$?; exec 8>&-; fi
    chk="$chk; MakeMKV: $errs read errors, $([ $hf -gt 0 ] && echo "$hf HASH CHECK FAILURES" || { [ -n "$hashed" ] && echo "all video matches the disc's hash table" || echo "disc has no usable hash table"; })"
    [ $crc = 0 ] && [ ! -s $B/bd/$rn.chk ] && echo "${chk%; MakeMKV: *}" > $B/bd/$rn.chk
    c=$(tries "$key"); if [ $crc = 0 ] && [ $hf = 0 ] && { [ $errs = 0 ] || [ $c -ge 1 ]; }; then      # read errors although every hash matches: one more read at low speed, then the good copy is kept and the disc stays in
      while :; do hb checking "$lab" "$rn"; ( while sleep 30 && kill -0 $$ 2>/dev/null; do hb checking "$lab" "$rn"; done ) 9>&- >/dev/null 2>&1 & hbp=$!      # it may wait behind other copies: keep the heartbeat going
        out=$(BD bdfinish "$rn" "$chk"); kill $hbp 2>/dev/null; wait $hbp 2>/dev/null; case ${out%% *} in CLEAN|COPYFAIL) break;; esac
        [ -n "$said" ] || log "$rn: ripped, the copy waits: ${out:-no answer from handoff.sh}"; said=1; hb noserver "$lab" "$rn"; sleep ${COPYW:-60}; done
      if [ ${out%% *} = CLEAN ]; then rmout "$rn"; rm -f $B/bd/$rn.md5 $B/bd/$rn.chk
        if [ $errs -gt 0 ]; then ej=readerrors; elif [ "$(srnow)" = "$sr" ]; then cur=$(timeout 180 python3 -I $X/bdfs.py id /dev/$sr $n 2>/dev/null | cut -d'|' -f4); if [ "$cur" = "$fp" ]; then doeject $sr && ej=ejected; else [ "$(state $sr)" = disc ] && ej=changed; fi; fi       # never eject another disc
        until BD bdejected "$rn" $ej; do hb noserver "$lab" "$rn"; sleep 30; done; log "RIPPED $rn ($lab): $chk | ${out#CLEAN } | disc $ej"
      else log "COPY of $rn is not right, rip kept in $B/out/$rn, disc left: ${out#COPYFAIL }"; fi
      rm -f $S/$n.run $S/$n.tries $S/$n.slow $S/$n.off; [ $ej = changed ] || settle; return; fi
    kind=read; why="${chk#check: }"
  else why=$(grep -E '^MSG:(2003|2004|2018|5069|5080)' $S/$n.msg | head -1 | cut -d'"' -f2 | cut -c1-200); sleep ${GONEW:-10}; [ "$(srnow)" = "$sr" ] || usb=1; grep -qiE 'no such device|not connected|MEDIUM NOT PRESENT|TRAY OPEN' $S/$n.msg && usb=1
    if [ -n "$usb" ]; then kind=usb; [ $(( $(wc -l < $X/drives.tab) - $($X/lxmap.sh | wc -l) )) -ge 3 ] && kind=massusb
    elif [ -n "$hang" ]; then kind=hang; why="no progress for $((HANG/60)) min"; elif grep -qiE '^MSG:2018|disk was full|not enough space|no space left' $S/$n.msg; then kind=disk
    elif [ $errs -gt 0 ] || [ $hf -gt 0 ]; then kind=read; fi; fi
  rmout "$rn"; rm -f $B/bd/$rn.md5 $B/bd/$rn.chk; c=$(tries "$key"); [ $kind = massusb ] || { c=$((c+1)); echo "$c $key" > $S/$n.tries; }
  if [ $kind = read ]; then touch $S/$n.slow; [ $c -ge 2 ] && settle; elif [ $kind != massusb ] && [ $c -ge 3 ]; then settle; fi
  log "FAILED $rn ($lab), $kind, time $c: ${why:-no message}"; until BD bdfail "$rn" $kind "${why:-MakeMKV ended without a message}" $c; do hb noserver "$lab" "$rn"; sleep 30; done
  rm -f $S/$n.run; pause=$(( $(now) + PAUSE * (c>0?c:1) )); }

tend(){ # follow the running container to its end, then check and hand over
  local ts=$(date +%s) sp="" z z0=0 d best=0 off old mode bytes fp sr bus img lg p lp="" tp hang="" usb="" rc ok errs why kind chk crc h out ej c
  IFS='|' read -r rn mode lab bytes fp sr bus < $S/$n.run; key="$fp|$lab"; img=$B/out/$rn; lg=$B/log/$rn.log; tp=$(now)
  while [ "$(docker inspect -f '{{.State.Running}}' mkv_$n 2>/dev/null)" = true ]; do
    hb ripping "$lab" "$rn"; p="$(stat -c %s "$img" 2>/dev/null) $(tail -c 600 "$lg" 2>/dev/null | tr '\r' '\n' | grep -a '^PRGV' | tail -1)"
    [ "$p" = "$lp" ] || { lp=$p; tp=$(now); }
    if [ $(( $(now) - ts )) -ge ${SLOWT:-60} ]; then z=$(stat -c %s "$img" 2>/dev/null || echo 0); d=$(( (z - z0) / 100000 / ($(now) - ts) )); z0=$z; ts=$(now)      # slow spots, from the growth of the image (0.1 MB/s)
      if [ $best -gt 0 ] && [ $((d * 3)) -lt $best ]; then [ -n "$sp" ] || log "$rn: slow spot at $((z/1000000)) MB: $((d/10)).$((d%10)) MB/s, best so far $((best/10)).$((best%10))"; sp=1; else sp=""; fi; [ $d -gt $best ] && best=$d; fi
    [ "$(srnow)" = "$sr" ] || usb=1; [ $(( $(now) - tp )) -gt $HANG ] && hang=1
    if [ -n "$usb$hang" ]; then timeout 60 docker kill mkv_$n >/dev/null 2>&1; sleep 2
      [ "$(docker inspect -f '{{.State.Running}}' mkv_$n 2>/dev/null)" = true ] && { log "$rn: container does not stop"; R alert "lxstuck_$n" "The $desc is stuck: MakeMKV on $lab does not stop. When no other drive is ripping, restart the usbipd service (README, Problems)."; sleep 60; return; }; fi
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
    rm -f $S/$n.run $S/$n.tries $S/$n.slow $S/$n.off; settle; return; fi
  # the rip failed: a read error is the disc; everything else is ours and is tried again
  why=$(grep -E '^MSG:(2003|2004|2018|5069|5080)' $S/$n.msg | grep -v 'SCRAMBLED SECTOR WITHOUT AUTH' | head -1 | cut -d'"' -f2 | cut -c1-200); kind=other
  sleep ${GONEW:-10}; [ "$(srnow)" = "$sr" ] || usb=1; grep -qiE 'no such device|not connected|MEDIUM NOT PRESENT|TRAY OPEN' $S/$n.msg && usb=1
  if [ -n "$usb" ]; then kind=usb; [ $(( $(wc -l < $X/drives.tab) - $($X/lxmap.sh | wc -l) )) -ge 3 ] && kind=massusb
  elif [ -n "$hang" ]; then kind=hang; why="no progress for $((HANG/60)) min"; elif grep -qiE '^MSG:2018|disk was full|not enough space|no space left' $S/$n.msg; then kind=disk
  elif [ "$errs" -gt 0 ]; then kind=read; grep '^MSG:2003' $S/$n.msg | grep -v 'SCRAMBLED SECTOR WITHOUT AUTH' | grep -qv 'HARDWARE ERROR' || kind=drive      # only drive errors (timeouts), no unreadable sector
  elif [ ! -s "$img" ] && tr '\r' '\n' < "$lg" | grep -qa '^PRGT:5047'; then kind=protect; fi      # opened the disc, then gave up before the first byte without any read error: unusual copy protection
  if [ $kind = drive ]; then off=$(grep '^MSG:2003' $S/$n.msg | grep -v 'SCRAMBLED SECTOR WITHOUT AUTH' | tail -1 | grep -oE "at offset '[0-9]+" | tr -dc 0-9); old=$(cat $S/$n.off 2>/dev/null); touch $S/$n.slow
    [ -n "$off" ] && [ -n "$old" ] && [ $((off > old ? off - old : old - off)) -le 10000000 ] && { kind=read; [ "$(tries "$key")" -ge 1 ] || echo "1 $key" > $S/$n.tries; why="stops at the same place each time ($((off/1000000)) MB): $why"; }; echo "$off" > $S/$n.off; fi   # twice at the same spot: the disc in this drive, not the drive
  rm -f "$img"; c=$(tries "$key"); case $kind in read) c=$((c+1)); echo "$c $key" > $S/$n.tries; touch $S/$n.slow; [ $c -ge 2 ] && settle;; massusb) ;; *) c=$((c+1)); echo "$c $key" > $S/$n.tries; [ $c -ge 3 ] && settle;; esac   # many drives gone at once: no strike against this one
  log "FAILED $rn ($lab), $kind, time $c: ${why:-exit ${rc:-?}, no message}"; Rwait fail "$rn" $kind "${why:-MakeMKV ended with exit ${rc:-?} and no message}" $c; rm -f $S/$n.run
  pause=$(( $(now) + PAUSE * (c>0?c:1) )); }

startcd(){ # $toc : music CD in the drive (any audio track; data tracks are copied too)
  local out f c m model rest off ar k; lab="Audio CD"; fp=$(cdkey "$toc"); key="$fp|$lab"; [ "$key" = "$last" ] && { seen=left; return; }
  if ! docker image inspect $CDIMG >/dev/null 2>&1; then docker info >/dev/null 2>&1 || { hb nodocker "$lab"; sleep 10; return; }
    log "MUSIC CD: the CD ripper ($CDIMG) is not installed, disc left in the drive"; R alert lxcdimg "There is a music CD in the $desc. The Linux CD ripper is not installed yet; the disc is fine and stays in the drive."; settle; seen=left; return; fi
  f=$(df -BG --output=avail $B | tail -1 | tr -dc 0-9); c=$(df -BG --output=avail ${CDRV:-/mnt/c} | tail -1 | tr -dc 0-9); m=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  [ $f -ge ${NEEDCD:-10} ] && [ $c -ge ${NEEDC:-60} ] || { hold disk "the disk for Linux rips has $f GB free (C: $c GB)"; return; }
  [ $m -ge 400 ] || { hold mem "only $m MB memory left in WSL"; return; }; held=""
  model=$(cat ${SYSB:-/sys/block}/$sr/device/{vendor,model,rev} 2>/dev/null | xargs); out=$(C cdstart $n "$toc" "$model" "$desc")
  case $out in "RN "*) read -r _ rn off <<<"$out";; "BUSY "*) hb waiting "$lab"; sleep 30; return;;
    "DONE INFO "*) read -r _ _ k rest <<<"$out"; hb reading "$lab"      # clean rip from before the disc's details were saved: read them now
      if timeout 45 python3 -I $X/cdinfo.py /dev/$sr > $S/$n.cdinfo 2>/dev/null && [ -s $S/$n.cdinfo ]; then out=$(C cdinfo "$k" "$S/$n.cdinfo"); else out="not readable"; fi; rm -f $S/$n.cdinfo
      doeject $sr; log "$lab: $rest; disc details: ${out:-no answer from handoff.sh}, ejected"; settle; seen=left; return;;
    "DONE "*) doeject $sr; log "$lab: ${out#DONE }, ejected"; settle; seen=left; return;; "LEFT "*) log "$lab left in the drive: ${out#LEFT }"; settle; seen=left; return;;
    *) hb noserver "$lab"; [ "$cdsaid" = "$out" ] || log "music CD waits: ${out:-no answer from handoff.sh}"; cdsaid=$out; sleep 30; return;; esac
  cdsaid=""; mkdir -p $B/cdout; rm -rf "$B/cdout/$rn" "$B/cdout/$rn".*; echo "$rn|cd|$lab|0|$fp|$sr|$bus|$(now)" > $S/$n.run; docker rm -f mkv_$n >/dev/null 2>&1; log "START $rn ($lab, $sr, read offset $off)"
  $X/cd.sh $n $sr "$rn" "$off" > $S/$n.dock 2>&1 || log "docker: $(tail -1 $S/$n.dock | cut -c1-200)"; }

tendcd(){ # follow a music CD to its end; handoff.sh checks it against AccurateRip and copies it; only then the local copy goes and the disc comes out
  local o=$B/cdout t0 tp z lz="" usb="" hang="" long="" out said="" ej=left kind=other why="" c mode bytes sr bus
  IFS='|' read -r rn mode lab bytes fp sr bus t0 < $S/$n.run; key="$fp|$lab"; tp=$(now)
  while [ "$(docker inspect -f '{{.State.Running}}' mkv_$n 2>/dev/null)" = true ]; do
    hb ripping "$lab" "$rn"; z=$(du -sb $o/$rn $o/$rn.out 2>/dev/null | cut -f1 | xargs); [ "$z" = "$lz" ] || { lz=$z; tp=$(now); }
    [ "$(srnow)" = "$sr" ] || usb=1; [ $(( $(now) - tp )) -gt ${CDHANG:-1800} ] && hang=1; [ $(( $(now) - t0 )) -gt ${CDMAX:-14400} ] && long=1
    if [ -n "$usb$hang$long" ]; then timeout 60 docker kill mkv_$n >/dev/null 2>&1; sleep 2
      [ "$(docker inspect -f '{{.State.Running}}' mkv_$n 2>/dev/null)" = true ] && { log "$rn: container does not stop"; R alert "lxstuck_$n" "The $desc is stuck: the CD ripper does not stop. When no other drive is ripping, restart the usbipd service (README, Problems)."; sleep 60; return; }; fi
    sleep $TICK; done
  docker info >/dev/null 2>&1 || { hb nodocker "$lab" "$rn"; sleep 10; return; }
  docker rm mkv_$n >/dev/null 2>&1; hb checking "$lab" "$rn"
  if grep -qiE 'no space left|disk full' $o/$rn.out 2>/dev/null; then kind=disk why="the disk for Linux rips is full"
  elif [ -s $o/$rn.exit ] && [ -n "$(find $o/$rn -name '*.flac' -print -quit 2>/dev/null)" ]; then
    while :; do hb checking "$lab" "$rn"; out=$(C cdfinish "$rn"); case ${out%% *} in CLEAN|NOTCLEAN|COPYFAIL|FAILED|RETRY) break;; esac
      [ -n "$said" ] || log "$rn: ripped, the copy waits: ${out:-no answer from handoff.sh}"; said=1; hb noserver "$lab" "$rn"; sleep ${COPYW:-60}; done
    case $out in
    CLEAN*) rm -rf "$o/$rn" "$o/$rn".*; if [ "$(srnow)" = "$sr" ]; then if [ "$(cdkey "$(cdtoc $sr)")" = "$fp" ]; then doeject $sr && ej=ejected; else ej=changed; fi; fi     # never eject another disc
      until C cdejected "$rn" $ej; do hb noserver "$lab" "$rn"; sleep 30; done; log "RIPPED $rn: ${out#CLEAN } | disc $ej";;
    NOTCLEAN*) rm -rf "$o/$rn" "$o/$rn".*; log "NOT CLEAN $rn, disc left in the drive: ${out#NOTCLEAN }";;
    COPYFAIL*) log "COPY of $rn is not right, rip kept in $o/$rn, disc left: ${out#COPYFAIL }";;
    *) kind=other; [ "${out%% *}" = RETRY ] && kind=net; why=${out#* };; esac
    [ -n "$why" ] || { rm -f $S/$n.run $S/$n.tries; [ $ej = changed ] || settle; return; }
  else sleep ${GONEW:-10}; [ "$(srnow)" = "$sr" ] || usb=1; why=$(tr '\r' '\n' < $o/$rn.out 2>/dev/null | grep -v '^===' | grep '[^ ]' | tail -1 | cut -c1-200)
    if [ -n "$usb" ]; then kind=usb; [ $(( $(wc -l < $X/drives.tab) - $($X/lxmap.sh | wc -l) )) -ge 3 ] && kind=massusb
    elif [ -n "$long" ]; then kind=long why="no result after $((${CDMAX:-14400}/3600)) hours"; elif [ -n "$hang" ]; then kind=hang why="no progress for $((${CDHANG:-1800}/60)) min"; fi; fi
  rm -rf "$o/$rn" "$o/$rn".*; c=$(tries "$key"); [ $kind = massusb ] || { c=$((c+1)); echo "$c $key" > $S/$n.tries; [ $c -ge 3 ] || [ $kind = long ] && settle; }
  log "FAILED $rn ($lab), $kind, time $c: ${why:-no message}"; until C cdfail "$rn" $kind "${why:-the CD ripper ended without a message}" $c; do hb noserver "$lab" "$rn"; sleep 30; done
  rm -f $S/$n.run; pause=$(( $(now) + PAUSE * (c>0?c:1) )); }

log "watching"; last=$(cat $S/$n.last 2>/dev/null); seen=""; pause=0; held=""; nr=0; nrd=0; rn=""; lab=""
while :; do
  [ -s $S/$n.run ] && { if [ "$(cut -d"|" -f2 $S/$n.run)" = cd ]; then tendcd; elif [ "$(cut -d"|" -f2 $S/$n.run)" = bd ]; then tendbd; else tend; fi; seen=""; continue; }
  [ -e $S/$n.quit ] && exit 0      # tests
  [ -e $B/STOP ] && { hb stopped; sleep 20; continue; }
  [ -e $S/$n.poke ] && { rm -f $S/$n.poke $S/$n.last $S/$n.tries; last=""; seen=""; }
  read -r _ bus sr sg <<<"$($X/lxmap.sh $n)"; [ -n "$sr" ] && [ -n "$sg" ] || { hb gone; seen=""; sleep $TICK; continue; }
  docker inspect mkv_$sr >/dev/null 2>&1 && { hb byhand; sleep $TICK; continue; }
  st=$(state $sr)
  if [ "$st" != disc ]; then hb $st; seen=""; nr=0; held=""
    if [ $st = notready ]; then nrd=$((nrd+1)); [ $nrd = 12 ] && case $(timeout 40 python3 -I $X/bdfs.py probe /dev/$sr 2>/dev/null) in *bd=no*sense=*/30/*) log "WRONG KIND of disc for this drive (Blu-ray?)"
      R alert "lxkind_$n" "The disc in the $desc is of a kind this drive cannot read, most likely a Blu-ray. This drive reads only DVDs and CDs: use a Blu-ray drive.";; esac; else nrd=0; fi
    case $st in open|empty) [ $(( $(now) - $(cat $S/$n.ejt 2>/dev/null || echo 0) )) -gt ${BACK:-20} ] && { last=""; rm -f $S/$n.last $S/$n.tries $S/$n.slow $S/$n.off; };; esac; sleep $TICK; continue; fi
  [ "$seen" = left ] && { hb left "$lab"; sleep $TICK; continue; }
  [ "$(now)" -lt $pause ] && { hb pause "$lab"; sleep $TICK; continue; }
  hb reading "$lab"; did=$(timeout 180 python3 -I $X/linid.py /dev/$sr $n); IFS='|' read -r _ lab bytes fp _ <<<"$did"
  if ! [[ $fp =~ ^[0-9a-f]{32}$ ]] && toc=$(cdtoc $sr); then nr=0; startcd; continue; fi        # not a DVD and the table of contents has audio tracks
  if ! [[ $fp =~ ^[0-9a-f]{32}$ ]] && bdl=$(timeout 180 python3 -I $X/bdfs.py id /dev/$sr $n $S/$n.bdl 2>/dev/null); then nr=0; startbd; continue; fi        # not a DVD, and a UDF disc with a BDMV folder
  [[ $fp =~ ^[0-9a-f]{32}$ ]] || { nr=$((nr+1)); [ $nr -lt 3 ] && { sleep $((TICK*3)); continue; }; }        # still spinning up, or hard to read: ask 3 times
  u=$(timeout 60 blkid -p -s LABEL -o value /dev/$sr 2>/dev/null | tr '|' ' ' | xargs -0); [ -n "$u" ] && { lab=$u; did="$n|$lab|${did#*|*|}"; }    # the UDF name, as Windows shows it (often the real title)
  [ -z "$lab" ] && [[ $fp =~ ^[0-9a-f]{32}$ ]] && lab="NOLABEL_${fp:0:8}"
  key="$fp|$lab"; [ "$key" = "$last" ] && { seen=left; continue; }
  if [ -z "$lab" ] && [ -s $S/$n.off ]; then log "DRIVE STUCK: no sector can be read since the drive error on this disc (${fp:-no answer})"
    R alert "lxwedge_$n" "The $desc stopped working after a read timeout on its disc: it answers every read with an error. When no other drive is ripping, restart the usbipd service (README, Problems), and try the disc in another drive."; settle; seen=left; continue; fi
  if [ -z "$lab" ]; then log "UNREADABLE disc: ${fp:-no answer}"; pr=$(timeout 40 python3 -I $X/bdfs.py probe /dev/$sr 2>/dev/null)
    case $pr in *bd=no*sense=*/30/*) say="The disc in the $desc is of a kind this drive cannot read, most likely a Blu-ray. This drive reads only DVDs and CDs: use a Blu-ray drive.";;
      *bd=no*) say="The disc in the $desc cannot be read as a DVD or a music CD (${fp:-no answer}). If it is a Blu-ray: this drive reads only DVDs and CDs, use a Blu-ray drive. Otherwise it may be badly scratched. It is left in the drive.";;
      *) say="The disc in the $desc cannot be read as a DVD, a Blu-ray or a music CD (${fp:-no answer}). It may be badly scratched. It is left in the drive.";; esac; R alert "lxunread_$n" "$say"; settle; seen=left; continue; fi
  nomkv && continue
  f=$(df -BG --output=avail $B | tail -1 | tr -dc 0-9); c=$(df -BG --output=avail ${CDRV:-/mnt/c} | tail -1 | tr -dc 0-9); m=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  [ $f -ge $NEEDGB ] && [ $c -ge ${NEEDC:-60} ] || { hold disk "the disk for Linux rips has $f GB free (C: $c GB)"; continue; }
  [ $m -ge 400 ] || { hold mem "only $m MB memory left in WSL"; continue; }; held=""
  model=$(cat ${SYSB:-/sys/block}/$sr/device/{vendor,model,rev} 2>/dev/null | xargs); out=$(R start $n "$did" "$model" "$lab" "$desc")
  case $out in "RN "*) read -r _ rn mode <<<"$out";; "BUSY "*) hb waiting "$lab"; sleep 30; continue;;
    "DONE "*) doeject $sr; log "$lab: ${out#DONE }, ejected"; settle; seen=left; continue;; *) hb noserver "$lab"; log "handoff.sh gave no rip name for $lab: ${out:0:100}"; sleep 30; continue;; esac
  echo "$rn|$mode|$lab|$bytes|$fp|$sr|$bus" > $S/$n.run; docker rm -f mkv_$n >/dev/null 2>&1; speed $sr; log "START $rn ($lab, $((bytes/1000000)) MB, $sr, $mode)"
  $X/mkv.sh $n $sg $sr "$rn" > $S/$n.dock 2>&1 || log "docker: $(tail -1 $S/$n.dock | cut -c1-200)"
done
