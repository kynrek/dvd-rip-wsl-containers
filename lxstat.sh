#!/bin/bash
# lxstat.sh : what every drive is doing, for programs (the Windows tray app reads it). For people: status.sh. Changes nothing.
# HOST free_GB mem_MB docker(1/0) stopped(1/0)
# DRV|name|sr or -|watcher unit|heartbeat age s|state|label|rip|description
X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; S=$B/st; now=$(date +%s); export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
echo "HOST $(df -BG --output=avail $B | tail -1 | tr -dc 0-9) $(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo) $(timeout 10 docker info >/dev/null 2>&1 && echo 1 || echo 0) $([ -e $B/STOP ] && echo 1 || echo 0)"
map=$($X/lxmap.sh); while IFS='|' read -r _ n desc _; do t=0; st=none; lab=""; rn=""; [ -s $S/$n.now ] && IFS='|' read -r t st lab rn < $S/$n.now
  echo "DRV|$n|$(awk -v n=$n '$1==n{s=$3} END{print s?s:"-"}' <<<"$map")|$(systemctl --user is-active dvdrip@$n 2>/dev/null </dev/null)|$((now - t))|$st|$lab|$rn|$desc"; done < $X/drives.tab
