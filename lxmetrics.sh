#!/bin/bash
# lxmetrics.sh [CSV] : one line per drive every 10 s while discs are being ripped, ends when nothing has ripped for 3 minutes.
# time|drive|state|rip|disc MB|progress 0-1|write MB/s of the work disk|load|free memory MB|discs ripping
X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; o=${1:-$B/metrics/$(date +%Y%m%d_%H%M%S).csv}; mkdir -p "$(dirname "$o")"; echo "$o"; idle=0
dev=$(basename "$(readlink -f "$(df --output=source $B | tail -1)")"); sect(){ awk '{print $7}' /sys/class/block/$dev/stat 2>/dev/null || echo 0; }; w0=$(sect); t0=$(date +%s.%N)
while [ $idle -lt 18 ]; do
  now=$(date +%s); w1=$(sect); t1=$(date +%s.%N); mb=$(awk -v a=$w0 -v b=$w1 -v s=$t0 -v e=$t1 'BEGIN{d=e-s; printf "%.1f", (d>0 ? (b-a)*512/1e6/d : 0)}'); w0=$w1; t0=$t1
  mem=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo); ld=$(cut -d' ' -f1 /proc/loadavg); n=0; l=""
  for f in $B/st/*.now; do IFS='|' read -r t st lab rn < $f; d=$(basename $f .now); [ "$st" = ripping ] || [ "$st" = checking ] || { l="$l$now|$d|$st|||0"$'\n'; continue; }; n=$((n+1)); p=0; m=$(grep -a " START $rn (" $B/lx.log | tail -1 | grep -oE '[0-9]+ MB' | cut -d' ' -f1)
    if [ -f $B/log/$rn.log ]; then p=$(tail -c 4000 $B/log/$rn.log | grep -a '^PRGV' | tail -1 | awk -F'[:,]' '{printf "%.4f", $4?$3/$4:0}')
    elif [ -f $B/cdout/$rn.out ]; then p=$(tr '\r' '\n' < $B/cdout/$rn.out | grep -aoE 'encoding track [0-9]+' | tail -1 | awk '{print $3}'); fi
    l="$l$now|$d|$st|$rn|$m|${p:-0}"$'\n'; done
  while read -r x; do [ -n "$x" ] && echo "$x|$mb|$ld|$mem|$n"; done <<<"$l" >> "$o"
  [ $n = 0 ] && idle=$((idle+1)) || idle=0; sleep ${EVERY:-10}; done; echo "done $(date +%T)"
