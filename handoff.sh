#!/bin/bash
# handoff.sh CMD ... : everything around a rip: names, copies, list of finished discs, alerts. lxwatch.sh calls it; change this file to connect the
# rips to your own system. Every command may be asked again after a restart and must then give the same answer.
# DVD      start NAME IDLINE MODEL LABEL DESC -> "RN name rip" (rip it) | "DONE text" (already have it, eject) | "BUSY text" (wait)
#          ripped RN | done RN CHECKEXIT ejected|left CHECKTEXT | fail RN KIND WHY TRY
# Blu-ray  bdstart (as start) | bdfinish RN CHECKTEXT -> "CLEAN text" (copied and read back) | "COPYFAIL text" | "WAIT text" (ask again)
#          bdejected RN ejected|left|changed|readerrors | bdfail RN KIND WHY TRY
# Music CD cdstart NAME TOC MODEL DESC -> "RN name OFFSET[ once|twice ARID]" | "DONE text" | "DONE INFO KEY text" (known, but disc-info.json is missing) | "BUSY text" | "LEFT text" (cannot be ripped here) | "WAIT text"
#          cdfinish RN -> "CLEAN text" | "NOTCLEAN text" | "COPYFAIL text" | "FAILED text" / "RETRY text" (rip again) | "WAIT text"
#          cdinfo KEY FILE -> text : puts disc-info.json into the album folder of a CD that was ripped before
#          cdejected RN ejected|left|changed | cdfail RN KIND WHY TRY
# All      alert KEY TEXT | winbusy -> "OK" when MakeMKV is not running in Windows
X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; [ -f $B/config.env ] && . $B/config.env
BDDEST=${BDDEST:-$B/bluray}; CDDEST=${CDDEST:-$B/music}; BD_FORMAT=${BD_FORMAT:-iso}; CD_MODE=${CD_MODE:-once}
DB=$B/ripped.txt; F=$B/st/fp; mkdir -p $F $B/out; touch $DB; c=$1; shift; set -o pipefail
log(){ echo "$(date '+%m-%d %T') $*" >> $B/results.log; }
alert(){ local k=$B/st/alert_${1//[^A-Za-z0-9_]/_}; [ -n "$(find $k -mmin -60 2>/dev/null)" ] && return; touch $k; log "ALERT $2"; [ -n "$NOTIFY" ] && $NOTIFY "$2" >/dev/null 2>&1; }
known(){ grep -F "$1|" $DB | awk -F'|' -v k="$1" '$1==k{n=$2} END{if(n!="") print n}'; }
finished(){ [ -n "$1" ] && echo "$1|$2|$(date +%F)" >> $DB; }
name(){ # LABEL [DIR EXT ...] : a free rip name, reserved with the fingerprint in st/fp
  local n rn i=2 d; n=$(tr -c 'A-Za-z0-9_\n-' _ <<<"$1" | cut -c1-60); [ -n "$n" ] || n=DISC; rn=$n
  while [ -e $B/out/$rn ] || [ -e $F/$rn ] || grep -qF "|$rn|" $DB || [ -e "$DEST/$rn.iso" ] || [ -e "$BDDEST/$rn.iso" ] || [ -e "$BDDEST/$rn" ]; do rn=${n}_$i; i=$((i+1)); done
  rm -f $B/st/res_$rn; echo "$fp" > $F/$rn; echo "$rn"; }
start(){ # -> "RN name rip" | DONE | BUSY
  local old rn; fp=$(cut -d'|' -f4 <<<"$2"); [[ $fp =~ ^[0-9a-f]{32}$ ]] || fp=""
  exec 6>$B/st/name.lock; flock 6; old=$([ -n "$fp" ] && known "$fp"); [ -n "$old" ] && { echo "DONE already ripped as $old"; exit 0; }
  if [ -n "$fp" ]; then old=$(grep -lx "$fp" $F/* 2>/dev/null | head -1); old=${old##*/}
    if [ -n "$old" ]; then [ "$(cat $B/st/owner_$old 2>/dev/null)" = "$1" ] && rm -f $F/$old || { echo "BUSY the same disc is being ripped or checked ($old)"; exit 0; }; fi; fi      # this drive's own watcher asks again: its rip is gone
  rn=$(name "$4"); echo "$1" > $B/st/owner_$rn; log "START $rn ($4) in $5"; echo "RN $rn rip"; }
save(){ # DVD image: copy to DEST, read it back, compare, only then delete the local image
  local rn=$1 fp a b; fp=$(cat $F/$rn 2>/dev/null)
  if [ -n "$DEST" ]; then
    exec 7>$B/st/copy.lock; flock 7
    [ -e "$DEST/$rn.iso" ] && { alert "exists_$rn" "$rn.iso is already in $DEST and was not overwritten. The new image stays in $B/out"; return 1; }
    a=$(md5sum < $B/out/$rn) && cp $B/out/$rn "$DEST/.$rn.part" && sync "$DEST/.$rn.part" && b=$(md5sum < "$DEST/.$rn.part")
    [ -n "$a" ] && [ "$a" = "$b" ] || { rm -f "$DEST/.$rn.part"; alert "copy_$rn" "Copy of $rn does not match. The image stays in $B/out"; return 1; }
    mv -n "$DEST/.$rn.part" "$DEST/$rn.iso" && [ ! -e "$DEST/.$rn.part" ] && rm -f $B/out/$rn; log "COPIED $rn.iso md5 ${a%% *}"
  fi
  finished "$fp" "$rn"; rm -f $F/$rn $B/st/owner_$rn; }
failed(){ # RN KIND WHY TRY
  rm -f $F/$1 $B/st/owner_$1; log "FAILED $1 ($2, try $4): $3"
  case $2 in read) if [ "${4:-0}" -ge 2 ]; then alert "fail_$1" "$1 has read errors, also at low speed. Clean the disc or try another drive."; fi;; massusb) alert massusb "Several drives dropped out of Linux at once. Check the usbipd service.";;
    protect) [ "${4:-0}" -ge 3 ] && alert "fail_$1" "MakeMKV opens $1 but cannot copy it: unusual copy protection. The disc and the drive are probably fine.";;
    *) [ "${4:-0}" -ge 3 ] && alert "fail_$1" "$1 failed 3 times ($2): $3. Probably not damage.";; esac; }
offset(){ cat $B/offsets.txt $X/offsets.txt 2>/dev/null | awk -F'|' -v m="$1" '!/^#/ && $1!="" && !n && index(m,$1){n=1; print $2}'; }      # your own file first
archeck(){ # ARID -> known | absent | nonet
  [ -n "$ARSTUB" ] && { cat $ARSTUB; return; }; local n a b c r; IFS=- read -r n a b c <<<"$1"
  r=$(curl -s -o /dev/null -m 25 -w '%{http_code}' "http://www.accuraterip.com/accuraterip/${a:7:1}/${a:6:1}/${a:5:1}/dBAR-$n-$a-$b-$c.bin"); case $r in 200) echo known;; 404) echo absent;; *) echo nonet;; esac; }
sums(){ (cd "$1" && md5sum -c --quiet --strict - >/dev/null 2>&1); }
ans(){ echo "$1" > $B/st/res_$rn; echo "$1"; exit 0; }       # the final answer, kept in case it is asked again
case $c in
  start) start "$@";;
  ripped) log "RIPPED $1, checking";;
  done) log "$([ "$2" = 0 ] && echo CLEAN || echo "NOT CLEAN") $1: $4; disc $3"
    rm -f $B/st/owner_$1; if [ "$2" = 0 ]; then setsid "$0" save "$1" >/dev/null 2>&1 & else rm -f $F/$1; alert "bad_$1" "$1 has unread sectors: $4"; fi;;
  save) save "$1";;
  fail|bdfail) failed "$@";;

  bdstart) start "$@";;
  bdfinish) rn=$1; [[ $rn =~ ^[A-Za-z0-9_-]+$ ]] || exit 1; [ -s $B/st/res_$rn ] && { cat $B/st/res_$rn; exit 0; }
    exec 7>$B/st/copy.lock; flock -w 5 7 || { echo "WAIT another copy is running"; exit 0; }; mkdir -p "$BDDEST" || { echo "WAIT $BDDEST is not there"; exit 0; }
    m=$B/bd/$rn.md5; d=$B/out/$rn; [ -s $m ] && [ -d $d ] || { echo "WAIT the rip or its MD5 list is missing"; exit 0; }; fp=$(cat $F/$rn 2>/dev/null)
    need=$(awk '{s+=$2} END{print int(s/1e9)+5}' $m); free=$(df -BG --output=avail "$BDDEST" | tail -1 | tr -dc 0-9); [ "$free" -ge "$need" ] || { alert bdspace "A finished Blu-ray waits: $BDDEST has $free GB free, $need GB needed."; echo "WAIT $BDDEST has only $free GB free"; exit 0; }
    if [ "$BD_FORMAT" = folder ]; then t=$BDDEST/$rn; p=$BDDEST/.$rn.part; else t=$BDDEST/$rn.iso; p=$BDDEST/.$rn.iso.part; fi; v="the copy broke off"
    [ -e "$t" ] && { v="$t is already there and was not overwritten"; alert "exists_$rn" "$v. The rip stays in $d"; ans "COPYFAIL $v"; }
    for i in 1 2 3; do rm -rf "$p"
      if [ "$BD_FORMAT" = folder ]; then cp -r "$d" "$p" && sync -f "$p" && sed -E 's/^([0-9a-f]{32}) [0-9]+ /\1  /' $m | sums "$p" && v="$(wc -l < $m) files read back, all the same as the rip" && break; v="the copied files differ"
      else h=$(nice genisoimage -quiet -udf -iso-level 3 -allow-limited-size -input-charset utf-8 -V "$(cut -c1-32 <<<"$rn")" "$d" 2>>$B/copy.err | tee "$p" | md5sum | cut -d' ' -f1) && v=$(nice python3 -I $X/bdfs.py verify "$p" $m "$h" 2>&1) && break; fi
      [ $i = 3 ] && { rm -rf "$p"; alert "copy_$rn" "The copy of the Blu-ray $rn failed its check 3 times (not the disc). The rip stays in $d"; ans "COPYFAIL $v"; }; done
    mv -n -T "$p" "$t" && [ ! -e "$p" ] || { echo "WAIT could not move the copy into place"; exit 0; }
    finished "$fp" "$rn"; rm -f $F/$rn $B/st/owner_$rn; log "CLEAN $rn (Blu-ray): $2; $v; $t"; ans "CLEAN $v | $t";;
  bdejected) case $2 in ejected) log "EJECTED $1";; readerrors) alert "kept_$1" "$1 is complete, but the disc gave read errors twice. It is still in the drive.";; *) log "KEPT $1: clean and copied, disc still in the drive ($2)";; esac; rm -f $B/st/res_$1;;

  cdstart) toc=$2 model=$3; read -r key cddb arid na nd < <(python3 -I $X/cdcheck.py ids "$toc") || { echo "LEFT its table of contents makes no sense"; exit 0; }
    old=$(known "$key")
    [ -n "$old" ] && { [ -d "$CDDEST/$old" ] && [ ! -e "$CDDEST/$old/disc-info.json" ] && echo "DONE INFO $key already ripped as $old" || echo "DONE already ripped as $old"; exit 0; }
    off=$(offset "$model"); [ -n "$off" ] || { alert "offset_$1" "A music CD is in $4, but the AccurateRip read offset of '$model' is not known. Look it up at accuraterip.com/driveoffsets.htm and add it to $B/offsets.txt"; echo "LEFT no read offset known for '$model'"; exit 0; }
    exec 6>$B/st/name.lock; flock 6; old=$(grep -lxF "$key" $F/* 2>/dev/null | head -1); old=${old##*/}
    if [ -n "$old" ]; then [ "$(cat $B/st/owner_$old 2>/dev/null)" = "$1" ] && rm -f $F/$old || { echo "BUSY the same CD is being ripped ($old)"; exit 0; }; fi
    ar=$(archeck "$arid"); [ "$ar" = nonet ] && { echo "WAIT AccurateRip does not answer"; exit 0; }
    rn=CD_$cddb; i=2; while [ -e $F/$rn ] || [ -e $B/notclean/$rn ] || [ -e $B/cdout/$rn ]; do rn=CD_${cddb}_$i; i=$((i+1)); done
    rm -f $B/st/res_$rn; echo "$key" > $F/$rn; echo "$1" > $B/st/owner_$rn; echo "$ar" > $B/st/ar_$rn; how=""; [ "$ar" = known ] && { how=" once $arid"; [ "$CD_MODE" = twice ] && how=" twice $arid"; }       # not in AccurateRip: always two reads
    log "START $rn (music CD, $na audio + $nd data tracks, AccurateRip $ar) in $4"; echo "RN $rn $off$how";;
  cdfinish) rn=$1; [[ $rn =~ ^CD_[0-9a-f_]+$ ]] || exit 1; [ -s $B/st/res_$rn ] && { cat $B/st/res_$rn; exit 0; }; o=$B/cdout; key=$(cat $F/$rn 2>/dev/null)
    [ -s $o/$rn.md5 ] && sums $o/$rn < $o/$rn.md5 || { alert "cdmd5_$rn" "$rn changed on the work disk after the rip. Not the disc's fault."; ans "FAILED the files on the work disk do not match their MD5 list"; }
    IFS=$'\t' read -r v src name why < <(python3 -I $X/cdcheck.py finish $o/$rn); [ -n "$v" ] || { echo "WAIT cdcheck.py gave no answer"; exit 0; }
    [ "$v" = clean-consistent ] && [[ $why = "not in AccurateRip"* ]] && [ "$(cat $B/st/ar_$rn 2>/dev/null)" = known ] && { v=retry; why="AccurateRip knows this disc but gave no answer during the rip"; }
    case $v in
    clean|clean-consistent) mkdir -p "$CDDEST" || { echo "WAIT $CDDEST is not there"; exit 0; }; t=$CDDEST/$name; [ -e "$t" ] && t="$CDDEST/$name ($rn)"; [ -e "$t" ] && { echo "WAIT $t is already there"; exit 0; }
      p=$CDDEST/.$rn.part; s=${src#$o/$rn/}; ok=""; for i in 1 2 3; do rm -rf "$p"; cp -r "$src" "$p" && sync -f "$p" && sed "s#  $s/#  #" $o/$rn.md5 | sums "$p" && { ok=1; break; }; done
      [ -n "$ok" ] || { rm -rf "$p"; alert "copy_$rn" "The copy of $rn failed its check 3 times (not the disc). The rip stays in $o/$rn"; ans "COPYFAIL MD5 differs after 3 copies"; }
      cp $o/$rn.json "$p/rip.json"; mv -n -T "$p" "$t" && [ ! -e "$p" ] || { echo "WAIT could not move the files into place"; exit 0; }
      finished "$key" "$(basename "$t")"; rm -f $F/$rn $B/st/{owner,ar}_$rn; log "CLEAN $rn: $why; $t"; ans "CLEAN $why | $t";;
    retry) ans "RETRY $why";; failed) ans "FAILED $why";;
    *) mkdir -p $B/notclean; rm -rf $B/notclean/$rn; cp -r $o/$rn $B/notclean/$rn; cp $o/$rn.json $o/$rn.out $B/notclean/$rn/; rm -f $F/$rn $B/st/{owner,ar}_$rn; log "NOT CLEAN $rn: $why; files in $B/notclean/$rn, disc left in the drive"
      alert "bad_$rn" "A music CD is not a clean rip: $why. The disc is still in the drive."; ans "NOTCLEAN $why";; esac;;
  cdinfo) old=$(known "$1"); d=$CDDEST/$old; [ -n "$old" ] && [ -d "$d" ] || { echo "album folder not found"; exit 0; }; [ -e "$d/disc-info.json" ] && { echo "already there"; exit 0; }
    python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$2" 2>/dev/null && cp "$2" "$d/.disc-info.new" && mv "$d/.disc-info.new" "$d/disc-info.json" && echo "saved" || echo "could not be saved";;
  cdejected) log "$([ "$2" = ejected ] && echo EJECTED || echo "KEPT ($2)") $1"; rm -f $B/st/res_$1;;
  cdfail) rm -f $B/st/{res,ar}_$1; [ "$2" = long ] && alert "long_$1" "The music CD $1 could not be read in time: $3. Clean it or try another drive."; failed "$@";;

  alert) alert "$1" "$2";;
  winbusy) p=$(cd ${CDRV:-/mnt/c} && timeout 15 /mnt/c/Windows/System32/tasklist.exe /FI "IMAGENAME eq makemkvcon64.exe" </dev/null 2>/dev/null | tr -d '\r'); q=$(cd ${CDRV:-/mnt/c} && timeout 15 /mnt/c/Windows/System32/tasklist.exe /FI "IMAGENAME eq makemkv.exe" </dev/null 2>/dev/null | tr -d '\r')
    [ -n "$p" ] && ! grep -qi 'makemkv.*exe ' <<<"$p$q" && echo OK || echo "BUSY MakeMKV is running in Windows";;
  *) sed -n 2,14p "$0"; exit 1;;
esac; exit 0
