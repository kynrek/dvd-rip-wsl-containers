#!/bin/bash
# lxcheck.sh DEV|- RN : looks for unread (blank) video sectors in out/RN while the disc is still in DEV
# ("-": disc no longer there), re-reads every bad run from the disc and prints the same "check: ..." line.
# Exit 0 = clean / authored blanks only, 2 = unread sectors remain, 3 = could not be decided. Evidence in checks/<RN>__<time>/.
X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; dev=$1; rn=$2; img=$B/out/$rn
C=$B/checks/${rn}__$(date +%Y%m%d-%H%M%S); mkdir -p "$C" $B/st; echo "mkv $dev $rn (linux)" > "$C/mode"; echo "$C" > "$B/st/check_$rn"
vc(){ timeout 1800 nice python3 -I $X/vobcheck.py "$img" --json | grep '^{' > "$C/$1"; }
field(){ python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2],"") or "0")' "$C/$1" "$2"; }
runs(){ python3 -I -c 'import json,sys; print(",".join(f"{a}:{b}" for a,b,k,f in json.load(open(sys.argv[1]))["all"] if k!="missing"))' "$C/$1"; }
prot(){ local r; r=$(runs "$1"); [ -n "$r" ] && [ ${#r} -lt 100000 ] && timeout 300 python3 -I $X/protdetect.py --classify "$img" "$r" 2>/dev/null | grep '^PROT '; }
vc first.json; [ -s "$C/first.json" ] || { echo "check: vobcheck failed"; exit 3; }
e=$(field first.json error); [ "$e" != 0 ] && { echo "check: skipped ($e)"; exit 3; }
bad=$(field first.json bad_sectors); tot=$(field first.json vob_sectors); nr=$(field first.json runs)
[ "$tot" = 0 ] && { echo "check: no video sectors found"; exit 3; }
[ "$bad" = 0 ] && { echo "check: 0 unread of $tot VOB sectors"; exit 0; }
allprot(){ local p v; read -r _ p _ v _ <<<"$(prot "$1")"; [ "${v:-1}" = 0 ] && [ "${p:-0}" -gt 0 ]; }
if [ "$dev" = - ]; then
  allprot first.json && { echo "check: $bad blank sectors in $nr VOB runs, all copy protection outside the video (not damage), 0 unread in the video"; exit 0; }
  echo "check: $bad blank sectors in $nr VOB runs; disc no longer in the drive, so they could not be re-read -> $bad still zero"; exit 2; fi
runs first.json | timeout 3600 python3 -I $X/linreread.py "$dev" "$img" > "$C/reread.txt" 2>&1
s=$(grep '^SUMMARY' "$C/reread.txt"); [ -n "$s" ] || { echo "check: $bad blank sectors in $nr VOB runs, re-read failed -> $bad still zero"; exit 3; }
read -r fx zk er < <(sed -E 's/[^0-9]+/ /g' <<<"$s"); vc after.json; bad2=$(field after.json bad_sectors)
[ "$bad2" = 0 ] && { echo "check: $bad zero sectors in $nr VOB runs, all re-read from the disc and patched in"; exit 0; }
[ "$er" = 0 ] && [ "$fx" = 0 ] && { echo "check: $bad zero sectors in $nr VOB runs, disc reads zero there too (authored padding, OK)"; exit 0; }
allprot after.json && { echo "check: $bad zero sectors in $nr VOB runs, patched $fx runs; all $bad2 left are copy protection outside the video (not damage), 0 unread in the video"; exit 0; }
[ "$er" = 0 ] && { echo "check: $bad zero sectors in $nr VOB runs; patched $fx runs from the disc, the other $zk runs: disc reads zero there too (authored)"; exit 0; }
echo "check: $bad zero sectors in $nr VOB runs; patched $fx runs from the disc, $zk read zero again (authored), $er unreadable or encrypted -> $bad2 still zero"; exit 2
