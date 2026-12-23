#!/bin/bash
# lxattach.sh : (every minute, dvdrip-attach.timer) a drive that is plugged in and shared by usbipd but not attached to WSL (WSL or usbipd restarted,
# drive replugged) is attached again. Needs no admin rights: the drives are already bound. A MakeMKV running in Windows holds every drive open and blocks
# attaching, so nothing is attached while MakeMKV is open in Windows. Leave drives to Windows: touch ~/dvdrip/noattach (all) or noattach_NAME (one).
X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; U=${USBIPD:-/mnt/c/Program Files/usbipd-win/usbipd.exe}; [ -e $B/noattach ] && exit 0
map=$($X/lxmap.sh | cut -d' ' -f1); miss=$(while IFS='|' read -r bus n desc let; do grep -qx $n <<<"$map" || [ -e $B/noattach_$n ] || echo "$bus|$n|$desc|$let"; done < $X/drives.tab); [ -z "$miss" ] && exit 0
cd ${CDRV:-/mnt/c}; l=$(timeout 20 "$U" list </dev/null 2>/dev/null | tr -d '\r'); grep -q 'Shared' <<<"$(grep -v 'Not shared' <<<"$l")" || exit 0
w=$("${LINRIP:-$X/handoff.sh}" winbusy); [ "$(xargs <<<"$w")" = OK ] || exit 0
say(){ echo "$(date '+%m-%d %T') $n [$desc] $*" >> $B/lx.log; }
while IFS='|' read -r bus n desc let; do s=$(awk -v b=$bus '$1==b' <<<"$l"); [ -n "$s" ] || continue
  case $s in *"Not shared"*|*Attached*) ;; *Shared*) o=$(timeout 40 "$U" attach --wsl --busid $bus </dev/null 2>&1 | tr -d '\r' | tail -1); say "attached $bus: ${o:0:120}";; esac; done <<<"$miss"
