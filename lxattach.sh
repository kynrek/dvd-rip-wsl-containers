#!/bin/bash
# lxattach.sh : (every 3 s, dvdrip-attach.timer) a drive that is plugged in and shared by usbipd, normally or by force, but not attached to WSL is attached.
# Needs no admin rights: the drives are already bound. Only storage devices are taken. A device that shows a disk and no optical drive (a disk dock in an old
# drive's port) is let go again and written to the file "not-optical": it is not attached while it is listed there and still shared.
# A MakeMKV running in Windows holds every drive open and blocks attaching, so nothing is attached while MakeMKV is open in Windows.
# A drive that is not in drives.tab yet is added there and gets its ripper (lxnew.sh). When all known drives are here, usbipd is asked for new ones every 30 s.
# A drive that is attached but shows no drive here for 60 s has stopped answering: the tray app's service is asked to restart that drive alone (restart-drive.txt),
# at most 3 times, 5 minutes apart, until it is seen again. Only devices known as optical drives, and only while that service runs: nothing happens without it.
# Leave drives to Windows: touch ~/dvdrip/noattach (all) or noattach_BUSID (one port, for example noattach_5-1), or the tray app (tray/, its wish file is read here).
X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; U=${USBIPD:-/mnt/c/Program Files/usbipd-win/usbipd.exe}; [ -e $B/noattach ] && exit 0
O=/mnt/c/ProgramData/OpticalToLinux; W=${WISH:-$O/wish.txt}; NO=${NOTOPT:-$([ -d $O ] && echo $O/not-optical || echo $B/st/not-optical)}; V=${VHCI:-/sys/devices/platform/vhci_hcd.0/status}; D=${USBDEV:-/sys/bus/usb/devices}
map=$($X/lxmap.sh); n=$(grep -c . <<<"$map"); t=$(grep -c . $X/drives.tab 2>/dev/null); L=$B/st/looked; mkdir -p $B/st
grep -qE '^lx[0-9]+-[0-9]+ ' <<<"$map" && [ -z "$NOSTART" ] && $X/lxnew.sh >/dev/null 2>&1
[ $n -ge ${t:-0} ] && [ ! -s "$NO" ] && [ $(( $(date +%s) - $(stat -c %Y $L 2>/dev/null || echo 0) )) -lt ${LOOK:-30} ] && exit 0; touch $L   # all there, and looked for new ones just now
cd ${CDRV:-/mnt/c}; j=$(timeout 20 "$U" state </dev/null 2>/dev/null) || exit 0
say(){ echo "$(date '+%m-%d %T') lxattach $*" >> $B/lx.log; }

# "shared BUS" for every shared bus, "held BUS INSTANCEID" for storage devices that are attached, "take BUS" for those to attach now
l=$(python3 -I -c '
import json, re, sys
def text(f):
    try: return open(f, encoding="ascii", errors="replace").read(8192)
    except OSError: return ""
wish = {m.group(1).lower() for m in re.finditer(r"^drive windows (USB\\[^\r\n]+?)\r?$", text(sys.argv[1]), re.M)}
no = text(sys.argv[2]).split()
for d in json.load(sys.stdin)["Devices"]:
    b = d.get("BusId") or ""
    if not re.fullmatch(r"[0-9]+-[0-9]+", b) or not d.get("PersistedGuid"): continue
    print("shared", b)
    if not re.search(r"storage|scsi|\buas\b|optical|\bcd|dvd|blu-?ray", d.get("Description") or "", re.I): continue      # shared for another purpose
    if d.get("ClientIPAddress") and b not in no and d["InstanceId"].lower() not in wish and re.fullmatch(r"USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}\\[A-Za-z0-9&._#-]{1,100}", d["InstanceId"]): print("held", b, d["InstanceId"])
    if not d.get("ClientIPAddress") and b not in no and d["InstanceId"].lower() not in wish: print("take", b)
' "$W" "$NO" <<<"$j" 2>/dev/null) || exit 0

if [ -s "$NO" ]; then      # forget reports about buses that are not shared any more
  k=$(tr -d '\r' < "$NO" | while read -r b; do grep -qx "shared $b" <<<"$l" && echo "$b"; done); if [ -n "$k" ]; then [ "$k" = "$(tr -d '\r' < "$NO")" ] || echo "$k" > "$NO"; else rm -f "$NO"; fi; fi
kind(){      # what the device on Windows bus $1 is in Linux: optical | other | none (nothing there yet)
  local loc dev; loc=$(cat $V* 2>/dev/null | awk -v h="$(printf '%04x%04x' ${1%-*} ${1#*-})" '$5""==h""{print $7; exit}'); [ -n "$loc" ] || { echo none; return; }
  dev=$(ls -d $D/$loc/$loc:*/host*/target*/*/block/* 2>/dev/null); if grep -q '/sr[0-9]*$' <<<"$dev"; then echo optical; elif [ -n "$dev" ]; then echo other; else echo none; fi; }

# drives that hang: H has one file per device "first seen without a drive | requests | last request | last look". SEEN = devices that were optical drives here, KN = those the service knows
H=${HUNGD:-$B/st/hung}; TP=${TRAYP:-/mnt/c/Program Files/OpticalToLinux}; RF=${RESTARTF:-$O/restart-drive.txt}; SEEN=$B/st/optical; now=$(date +%s); mkdir -p $H; touch $SEEN; ask=""; asked=""
tray=""; [ -d "$(dirname "$RF")" ] && [ ! -e "$RF" ] && [ $((now - $(stat -c %Y "$TP/status.json" 2>/dev/null || echo 0))) -lt 120 ] && tray=1      # the service is alive and has taken the last request
while read -r _ bus id; do [ -n "$id" ] && [ ! -e $B/noattach_$bus ] || continue; f=$H/$(md5sum <<<"$id" | cut -c1-32)
  case $(kind $bus) in optical) rm -f $f; grep -qxF "$id" $SEEN || echo "$id" >> $SEEN; continue;;
    other) rm -f $f; grep -qxF "$id" $SEEN && { grep -vxF "$id" $SEEN > $SEEN.new; mv $SEEN.new $SEEN; }; continue;; esac
  { cat $SEEN; tr -d '\r' < "$TP/known.txt"; } 2>/dev/null | grep -qxF "$id" || continue
  t0=$now; c=0; last=0; look=$now; [ -s $f ] && read -r t0 c last look < $f; [ $((now - look)) -le 120 ] || t0=$now      # it was away in between: count from now
  [ $((now - t0)) -ge ${HUNG:-60} ] && [ $c -lt 3 ] && [ $((now - last)) -ge 300 ] && [ -n "$tray" ] && { c=$((c+1)); last=$now; ask+="OTL1 restart-drive $(date -u +%Y-%m-%dT%H:%M:%SZ) $id"$'\n'; asked="$asked $bus"; }
  echo "$t0 $c $last $now" > $f
done < <(grep '^held ' <<<"$l")
[ -z "$ask" ] || { printf %s "$ask" > "$RF.lx" && mv "$RF.lx" "$RF" && say "HUNG$asked: attached, but no drive seen for ${HUNG:-60} s; asked the tray app's service to restart only that"; }

take=$(awk '$1=="take"{print $2}' <<<"$l"); take=$(for b in $take; do [ -e $B/noattach_$b ] || echo $b; done); [ -n "$take" ] || exit 0
w=$("${LINRIP:-$X/handoff.sh}" winbusy); [ "$(xargs <<<"$w")" = OK ] || exit 0

# all at the same time, one process per drive, at most 16. Two that pick the same free port in Linux: one fails and tries again a moment later
att(){ local o i; for i in 1 2 3; do o=$(timeout 40 "$U" attach --wsl --busid $1 </dev/null 2>&1) && { say "attached $1"; return; }; say "attach $1 failed (try $i): $(tr -d '\r' <<<"$o" | tail -1 | cut -c1-120)"; sleep 0.$((RANDOM%9+1)); done; }
new=""; for bus in $take; do while [ $(jobs -rp | wc -l) -ge ${MAXATT:-16} ]; do wait -n; done; att $bus & new="$new $bus"; done; wait
for i in $(seq ${TRIES:-15}); do left=""      # a drive needs a few seconds to show up
  for bus in $new; do case $(kind $bus) in optical) ;; none) left="$left $bus";;
    other) sleep ${SETTLE:-2}; [ "$(kind $bus)" = other ] || { left="$left $bus"; continue; }
      echo $bus >> "$NO"; say "NOT OPTICAL $bus: detached, Windows gets it back"; timeout 20 "$U" detach --busid $bus </dev/null >/dev/null 2>&1;; esac; done
  new=$left; [ -n "$new" ] || break; sleep ${WAIT:-1}; done
[ -z "$new" ] || say "no drive seen yet on$new (left attached)"
$X/lxmap.sh | grep -qE '^lx[0-9]+-[0-9]+ ' && [ -z "$NOSTART" ] && $X/lxnew.sh >/dev/null 2>&1
exit 0
