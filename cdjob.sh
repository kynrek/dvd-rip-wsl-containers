#!/bin/bash
# cdjob.sh DEV RIP OFFSET [once|twice|recheck [ARID]] : runs inside the CD container. It writes to /cd:
#   RIP/flac/ (FLAC per track, cyanrip .log, .cue)   RIP.out all output   RIP.md5 "md5  rel/path"   RIP.flact flac -t per file   RIP.exit last
# With "once" the first pass runs at full speed without paranoia (-P 0): an AccurateRip match proves the track anyway. If that
# pass ends with an error or logs read errors, the whole disc is read once more with -P 3. Everything that is read again (second pass, other modes) uses -P 3.
# -P 3 paranoia max, AccurateRip v1/v2, read offset -s, no cover art, MusicBrainz tags.
# Without "once": -Z 1, every track read until two reads agree. With "once" (discs AccurateRip knows): every track read once; then only the
# tracks without an AccurateRip match are read again with -Z 1, into RIP.p2, and their log is kept as "NAME.reread.log" next to the first one.
# ARID (the disc's AccurateRip ID): when tracks do not match, arpress looks for ANOTHER PRESSING first: the same audio shifted by one number of samples on all
# tracks. If that fits better, "NAME.pressing.txt" says so and only tracks that do not match at that shift are read again. The audio is never changed.
# recheck: reads no disc; only this pressing check on the files that are there.
# A read error in the first pass ends it there. A second pass that does not finish, or meets another disc, gives a non-zero exit code: never clean.
# Data tracks are copied last, with cdraw: exit 93 when a sector is bad. disc-info.json is what cdinfo.py read from the disc before the rip (cd.sh).
dev=$1; rn=$2; off=$3; how=$4; arid=$5; cd ${CDD:-/cd} || exit 1; mkdir -p "$rn"; [ "$how" = recheck ] && code=$(cat "$rn.exit"); rm -rf "$rn".{exit,md5,flact,p2,ar.*}
say(){ echo "=== $*" >> "$rn.out"; }
rip(){ local d=$1; shift; local a=(-d "$dev" -s "$off" -P "${PL:-3}" -r 10 -o flac -D flac -T simple -U "$@"); echo "=== $(date '+%FT%T') cyanrip ${a[*]}" >> "$rn.out"
  (cd "$d" && exec env ${MCFAST:+LD_PRELOAD=$MCFAST} CDDEV="$dev" cyanrip "${a[@]}" < /dev/null) >> "$rn.out" 2>&1; code=$?; echo "=== exit $code" >> "$rn.out"; }
noflac(){ [ -z "$(find "$rn" -name '*.flac' -print -quit)" ]; }
f1(){ sed -n "s/^$2:[[:space:]]*//p" "$1" | head -1; }                  # one header line of a cyanrip log
# audio tracks of a log: "N ok|no FILE"; ok = the rule cdcheck.py uses: "accurately ripped, confidence N"
tracks(){ awk 'function out(){ if(n!="") print n, (ok?"ok":"no"), f; n="" }
  /^Track [0-9]+ (ripped and encoded successfully!|is data:)/{ out(); if(/is data:/) next; n=$2; ok=0; f=""; w=0; next }
  /^(Album Loudness Summary|Tracks ripped accurately):/{ out() }
  /accurately ripped, confidence [0-9]+/{ ok=1 }  w==1&&f==""{ sub(/^[ \t]+/,""); f=$0 }  /^[ \t]+File\(s\):/{ w=1 }  END{ out() }' "$1"; }
sums(){ awk '/^Track [0-9]+ ripped and/{ n=$2 } /^Track [0-9]+ is data:|^Album Loudness Summary:/{ n="" } n==""{ next }
  /^ +Samples: /{ s=$2 } /^ +Accurip v1: /{ a=$3 } /^ +Accurip v2: /{ print n, s, a, $3 }' "$1"; }      # "N SAMPLES V1 V2" as the ripper logged them
pressing(){ # another pressing? writes NAME.pressing.txt only when a shift other than 0 matches more tracks than shift 0
  local m n f x; [ -n "$arid" ] && [ -x "${ARPRESS:-/arpress}" ] && [ "$code" = 0 ] || return; m=$(find "$rn/flac" -maxdepth 1 -name '*.log' ! -name '*.reread.log'); [ "$(wc -l <<<"$m")" = 1 ] && [ -f "$m" ] || return
  rm -f "${m%.log}.pressing.txt"; case "$(f1 "$m" AccurateRip)" in found*) ;; *) return;; esac; tracks "$m" | grep -q ' no ' || return
  { sums "$m"; [ -f "${m%.log}.reread.log" ] && sums "${m%.log}.reread.log"; } | awk '{ if(!($1 in a)) o[++k]=$1; a[$1]=$0 } END{ for(i=1;i<=k;i++) print a[o[i]] }' > "$rn.ar.list"
  n=$(wc -l < "$rn.ar.list"); [ "$n" = "$((10#${arid%%-*}))" ] || { say "pressing check: $n tracks here, ${arid%%-*} on the disc, skipped"; return; }
  if [ ! -s "$rn.ar.db" ]; then IFS=- read -r _ x _ <<<"$arid"      # plain HTTP, the way every ripper asks
    if [ -n "$ARDB" ]; then cp "$ARDB" "$rn.ar.db"; else timeout 40 bash -c 'exec 3<>/dev/tcp/www.accuraterip.com/80 && printf "GET /accuraterip/%s/%s/%s/dBAR-%s.bin HTTP/1.0\r\nHost: www.accuraterip.com\r\n\r\n" "$1" "$2" "$3" "$4" >&3 && cat <&3' x "${x:7:1}" "${x:6:1}" "${x:5:1}" "$arid" > "$rn.ar.db" 2>/dev/null; fi; fi
  tracks "$m" | cut -d' ' -f3- | while IFS= read -r f; do flac -d -s -c --force-raw-format --endian=little --sign=signed "$rn/$f" || exit 1; done > "$rn.ar.pcm" 2>/dev/null
  x=$("${ARPRESS:-/arpress}" "$rn.ar.db" "$rn.ar.pcm" "$rn.ar.list" 2>&1); n=$?; rm -f "$rn.ar.pcm" "$rn.ar.list"
  [ $n = 0 ] || { say "pressing check not possible: $x"; rm -f "$rn.ar.db"; return; }; say "pressing check: $(head -1 <<<"$x")"
  [[ $x = "shift 0 "* ]] || { echo "AccurateRip $arid: this disc is another pressing. Tracks compared at one common shift; the audio is as read, not shifted."; echo "$x"; } > "${m%.log}.pressing.txt"; }
second(){ # the tracks AccurateRip does not confirm, read again; sets code
  local m p l t f g s q x want; [ "$code" = 0 ] || { say "first pass ended with exit $code: no second pass"; return; }
  m=$(find "$rn/flac" -maxdepth 1 -name '*.log'); [ -n "$m" ] && [ "$(wc -l <<<"$m")" = 1 ] && grep -q '^Ripping finished at' "$m" || { say "no finished log of the first pass"; code=91; return; }
  [ "$(f1 "$m" 'Ripping errors')" = 0 ] || { say "read errors in the first pass: no second pass"; return; }
  case "$(f1 "$m" AccurateRip)" in found*) ;; *) say "AccurateRip did not answer in the first pass: no second pass"; return;; esac     # handoff.sh: rip again
  x=${m%.log}.pressing.txt; if [ -s "$x" ]; then want=$(awk '$1=="track"&&$3=="no"{print $2}' "$x"); else want=$(tracks "$m" | awk '$2=="no"{print $1}'); fi
  [ -n "$want" ] || { say "read once: every track matches AccurateRip"; return; }
  l=$(paste -sd, <<<"$want"); say "read again, no AccurateRip match in the first pass: track $l"; mkdir -p "$rn.p2"
  rip "$rn.p2" -Z 1 -l "$l" -N -a "album=reread" -F "{track}"; p=$(find "$rn.p2/flac" -maxdepth 1 -name '*.log' 2>/dev/null | head -1)
  [ -n "$p" ] && cp "$p" "${m%.log}.reread.log" || { say "the second pass wrote no log"; [ "$code" = 0 ] && code=91; return; }
  [ "$code" = 0 ] || return
  [ -n "$(f1 "$m" DiscID)" ] && [ "$(f1 "$m" DiscID)" = "$(f1 "$p" DiscID)" ] || { say "another disc in the second pass"; code=90; return; }
  grep -q '^Ripping finished at' "$p" && [ "$(tracks "$p" | cut -d' ' -f1)" = "$want" ] || { say "the second pass is not complete"; code=91; return; }
  for t in $want; do f=$rn/$(tracks "$m" | sed -nE "s/^$t (ok|no) //p"); g=$rn.p2/$(tracks "$p" | sed -nE "s/^$t (ok|no) //p"); s=$(metaflac --show-md5sum "$f"); q=$(metaflac --show-md5sum "$g")
    [[ $s =~ ^[0-9a-f]{32}$ && $q =~ ^[0-9a-f]{32}$ ]] || { say "track $t: file missing"; code=92; return; }
    [ "$s" = "$q" ] && { say "track $t: the second pass is identical to the first"; continue; }
    say "track $t: the reads of the second pass agree with each other but not with the first; the second is kept"      # its audio, the first file's tags, its own track loudness
    x='^(REPLAYGAIN_TRACK_|R128_TRACK_)'; { metaflac --no-utf8-convert --export-tags-to=- "$f" | grep -vE "$x"; metaflac --no-utf8-convert --export-tags-to=- "$g" | grep -E "$x"; } > "$rn.p2/tags"
    metaflac --remove-all-tags "$g" && metaflac --no-utf8-convert --import-tags-from="$rn.p2/tags" "$g" && [ "$(metaflac --show-md5sum "$g")" = "$q" ] && mv "$g" "$f" || { say "track $t: could not be put in place"; code=92; return; }; done; pressing; }
z=(-Z 1); [ "$how" = once ] && z=(); [ -n "$CDTRACKS" ] && z+=(-l "$CDTRACKS")      # CDTRACKS: tests only
first(){ local p      # one try for the names; without an answer the disc is read without them: a drive never waits for a web site
  : > "$rn.try"; p=$(stat -c %s "$rn.out" 2>/dev/null || echo 0); rip "$rn" "${z[@]}" -R 1; tail -c +$((p+1)) "$rn.out" > "$rn.try"
if noflac && grep -qE 'Unable to find release info|MusicBrainz lookup failed|not found on MusicBrainz|MusicBrainz query failed|Could not connect to MusicBrainz|Error fetching/requesting/auth' "$rn.try"; then
  rm -rf "${rn:?}"/*; rip "$rn" "${z[@]}" -N -a "album=Unknown CD $rn"; fi; }      # no release on MusicBrainz, or it is down: rip without tags
if [ "$how" != recheck ]; then
  [ "$how" = once ] && PL=0; first
  if [ "$PL" = 0 ]; then PL=3; m=$(find "$rn/flac" -maxdepth 1 -name '*.log' 2>/dev/null | head -1)
    [ "$code" = 0 ] && [ -n "$m" ] && [ "$(f1 "$m" 'Ripping errors')" = 0 ] || { say "the fast pass had errors (exit $code): the whole disc again with paranoia"; rm -rf "${rn:?}"/*; first; }; fi
fi
rm -f "$rn.try"; pressing; [ "$how" = once ] && second; rm -rf "$rn.p2" "$rn".ar.*
datatracks(){ # the whole disc, one to one: every data track as raw 2352-byte sectors next to the songs (cdraw checks each sector's checksum) and in the same .cue. A bad sector: exit 93, never clean
  local t a b m d f x c q; [ "$how" != recheck ] && [ "$code" = 0 ] && [ -x "${CDRAW:-/cdraw}" ] || return; m=$(find "$rn/flac" -maxdepth 1 -name '*.log' ! -name '*.reread.log' | head -1); [ -n "$m" ] || return; d=${m%/*}; c=$(find "$d" -maxdepth 1 -name '*.cue' | head -1)
  x=$("${CDRAW:-/cdraw}" toc "$dev") || { say "data tracks: no table of contents"; code=93; return; }; [ -n "$x" ] || return
  while read -r t a b; do f=""      # cyanrip already names every data track in the .cue (with the gap before it) and leaves its file empty: that file is filled
    [ -n "$c" ] && f=$(awk -v t="$(printf 'TRACK %02d MODE' "$t")" '/^FILE /{l=$0} index($0,t){sub(/^FILE "/,"",l); sub(/" BINARY.*/,"",l); print l; exit}' "$c" | tr -d '\r')
    [ -n "$f" ] && [ "${f#*/}" = "$f" ] && [ ! -s "$d/$f" ] || { say "data track $t: no empty place for it in the .cue"; code=93; return; }
    say "data track $t: sectors $a to $((b-1))"; "${CDRAW:-/cdraw}" "$dev" "$a" "$b" "$d/$f" > "$rn.data" 2>> "$rn.out"; q=$?; cat "$rn.data" >> "$rn.out"
    [ $q = 0 ] || { say "data track $t: NOT clean"; code=93; }; q=$(sed -n 's/^cdraw mode \([0-9]\).*/\1/p' "$rn.data"); say "data track $t result: $(tail -1 "$rn.data") | $f"
    awk -v t="$t" -v m="${q:-1}" -v n="$(printf '  TRACK %02d MODE' "$t")" -v f="FILE \"$f\" BINARY" '
      /^FILE /&&!d&&t>1{print "REM SESSION 01"; d=1}  index($0,f)==1&&t>1{print "REM SESSION 02"}  index($0,n)==1{sub(/MODE[0-9]/,"MODE" m)}  {print}' "$c" > "$rn.cue2" && [ -s "$rn.cue2" ] && cat "$rn.cue2" > "$c"
    rm -f "$rn.data" "$rn.cue2"; done <<<"$x"; }
datatracks
d=$(find "$rn/flac" -maxdepth 1 -name '*.log' | head -1); [ -n "$d" ] && [ -s "$rn.info.json" ] && cp "$rn.info.json" "${d%/*}/disc-info.json"
find "$rn" -type f -printf '%P\n' | sort | while IFS= read -r f; do s=$(md5sum < "$rn/$f") || exit; echo "${s%% *}  $f"; done > "$rn.md5"
find "$rn" -name '*.flac' -printf '%P\n' | sort | while IFS= read -r f; do flac -t -s "$rn/$f" > /dev/null 2>&1; echo "$? $f"; done > "$rn.flact"
echo "$code" > "$rn.exit.t" && mv "$rn.exit.t" "$rn.exit"
