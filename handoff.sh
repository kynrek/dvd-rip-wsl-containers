#!/bin/bash
# handoff.sh CMD ... : what happens around a rip. lxwatch.sh calls it; change this file to connect the rips to your own system.
#   start NAME IDLINE MODEL LABEL DESC  -> "RN name rip" (rip it) | "DONE text" (already have it, eject) | "BUSY text" (wait)
#   ripped RN | done RN CHECKEXIT ejected|left CHECKTEXT | fail RN KIND WHY TRY | alert KEY TEXT | winbusy -> "OK" when Windows is not ripping
# Settings (config.env): DEST = folder for finished images ("" = leave them in out/), NOTIFY = command that gets the alert text as $1
X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; [ -f $B/config.env ] && . $B/config.env
DB=$B/ripped.txt; F=$B/st/fp; mkdir -p $F $B/out; touch $DB; c=$1; shift
log(){ echo "$(date '+%m-%d %T') $*" >> $B/results.log; }
alert(){ local k=$B/st/alert_${1//[^A-Za-z0-9_]/_}; [ -n "$(find $k -mmin -60 2>/dev/null)" ] && return; touch $k; log "ALERT $2"; [ -n "$NOTIFY" ] && $NOTIFY "$2" >/dev/null 2>&1; }
save(){ # copy to DEST, read it back, compare, only then delete the local image
  local rn=$1 fp a b; fp=$(cat $F/$rn 2>/dev/null)
  if [ -n "$DEST" ]; then
    exec 7>$B/st/copy.lock; flock 7
    [ -e "$DEST/$rn.iso" ] && { alert "exists_$rn" "$rn.iso is already in $DEST and was not overwritten. The new image stays in $B/out"; return 1; }
    a=$(md5sum < $B/out/$rn) && cp $B/out/$rn "$DEST/.$rn.part" && sync "$DEST/.$rn.part" && b=$(md5sum < "$DEST/.$rn.part")
    [ -n "$a" ] && [ "$a" = "$b" ] || { rm -f "$DEST/.$rn.part"; alert "copy_$rn" "Copy of $rn does not match. The image stays in $B/out"; return 1; }
    mv -n "$DEST/.$rn.part" "$DEST/$rn.iso" && rm -f $B/out/$rn; log "COPIED $rn.iso md5 ${a%% *}"
  fi
  [ -n "$fp" ] && echo "$fp|$rn|$(date +%F)" >> $DB; rm -f $F/$rn; }
case $c in
  start) IFS='|' read -r _ _ _ fp _ <<<"$2"; lab=$4
    [[ $fp =~ ^[0-9a-f]{32}$ ]] || fp=""
    old=$([ -n "$fp" ] && grep "^$fp|" $DB | tail -1 | cut -d'|' -f2); [ -n "$old" ] && { echo "DONE already ripped as $old"; exit 0; }
    [ -n "$fp" ] && grep -qx "$fp" $F/* 2>/dev/null && { echo "BUSY the same disc is being ripped or checked"; exit 0; }
    exec 6>$B/st/name.lock; flock 6; n=$(tr -c 'A-Za-z0-9_\n-' _ <<<"$lab" | cut -c1-60); [ -n "$n" ] || n=DVD; rn=$n; i=2
    while [ -e $B/out/$rn ] || [ -e $F/$rn ] || grep -q "|$rn|" $DB || { [ -n "$DEST" ] && [ -e "$DEST/$rn.iso" ]; }; do rn=${n}_$i; i=$((i+1)); done
    echo "$fp" > $F/$rn; log "START $rn ($lab) in $5"; echo "RN $rn rip";;
  ripped) log "RIPPED $1, checking";;
  done) log "$([ "$2" = 0 ] && echo CLEAN || echo "NOT CLEAN") $1: $4; disc $3"
    if [ "$2" = 0 ]; then setsid "$0" save "$1" >/dev/null 2>&1 & else rm -f $F/$1; alert "bad_$1" "$1 has unread sectors: $4"; fi;;
  save) save "$1";;
  fail) rm -f $F/$1; log "FAILED $1 ($2, try $4): $3"
    case $2 in read) alert "fail_$1" "$1 has read errors. Clean the disc or try another drive.";; massusb) alert massusb "Several drives dropped out of Linux at once. Check the usbipd service.";; *) [ "${4:-0}" -ge 3 ] && alert "fail_$1" "$1 failed 3 times ($2): $3. Probably not damage.";; esac;;
  alert) alert "$1" "$2";;
  winbusy) p=$(cd ${CDRV:-/mnt/c} && timeout 15 /mnt/c/Windows/System32/tasklist.exe /FI "IMAGENAME eq makemkvcon64.exe" </dev/null 2>/dev/null | tr -d '\r'); q=$(cd ${CDRV:-/mnt/c} && timeout 15 /mnt/c/Windows/System32/tasklist.exe /FI "IMAGENAME eq makemkv.exe" </dev/null 2>/dev/null | tr -d '\r')
    [ -n "$p" ] && ! grep -qi 'makemkv.*exe ' <<<"$p$q" && echo OK || echo "BUSY MakeMKV is running in Windows";;
esac; exit 0
