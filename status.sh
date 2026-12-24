#!/bin/bash
# status.sh : one line per drive (what it is doing, for how long the watcher has been silent) and the last results. Changes nothing.
X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; S=$B/st; now=$(date +%s); map=$($X/lxmap.sh)
echo "attached: $(grep -c . <<<"$map") of $(grep -c . $X/drives.tab)   free: $(df -BG --output=avail $B | tail -1 | xargs)   docker: $(docker info >/dev/null 2>&1 && echo ok || echo "NOT ANSWERING")$([ -e $B/STOP ] && echo "   STOPPED (rm $B/STOP)")"
while IFS='|' read -r _ n desc; do bus=$(awk -v n=$n '$1==n{print $2}' <<<"$map"); t=0; st="no watcher"; lab=""; rn=""; [ -s $S/$n.now ] && IFS='|' read -r t st lab rn < $S/$n.now
  a=$((now - t)); [ $t != 0 ] && [ $a -gt 300 ] && st="$st (watcher silent for $a s)"
  printf '%-9s %-6s %-5s %-34s %-12s %s\n' "$n" "${bus:--}" "$(awk -v n=$n '$1==n{print $3}' <<<"$map")" "${desc:0:34}" "$st" "${rn:-$lab}"; done < $X/drives.tab
[ -s $B/results.log ] && { echo; tail -${1:-8} $B/results.log; }; exit 0
