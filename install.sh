#!/bin/bash
# install.sh [--key-file FILE] [--no-start] : run inside WSL 2 (Ubuntu 26.04), after setup-windows.ps1. Safe to run again: settings are kept, new drives are added.
# Installs what is missing (sudo), builds the CD image, copies the scripts to ~/dvdrip, attaches the shared drives, writes drives.tab and starts one
# watcher per drive. The MakeMKV key comes from --key-file, or it is asked for. It is never shown and never put on a command line.
set -e
S=$(cd "$(dirname "$0")" && pwd); B=$HOME/dvdrip; U=${USBIPD:-/mnt/c/Program Files/usbipd-win/usbipd.exe}; KF=""; START=1
while [ $# -gt 0 ]; do case $1 in --key-file) KF=$2; shift 2;; --no-start) START=""; shift;; *) sed -n 2,4p "$0"; exit 1;; esac; done
die(){ echo "STOP: $*" >&2; exit 1; }; step(){ echo "== $*"; }
[ "$(id -u)" != 0 ] || die "run this as your normal user, not as root"
grep -qi microsoft /proc/version || [ -n "$NOWSL" ] || die "this is not WSL"
[ -d /run/systemd/system ] || [ -n "$NOWSL" ] || die "systemd is off. Put these two lines in /etc/wsl.conf, run 'wsl --shutdown' in Windows, and start again:
[boot]
systemd=true"
[ -x "$U" ] || die "usbipd-win is not installed: run setup-windows.ps1 in Windows first"

step "programs"
miss=""; for p in docker:docker.io eject:eject blkid:util-linux python3:python3 genisoimage:genisoimage curl:curl; do command -v ${p%%:*} >/dev/null || miss="$miss ${p#*:}"; done
[ -z "$miss" ] || { echo "installing:$miss"; sudo apt-get update -q; sudo DEBIAN_FRONTEND=noninteractive apt-get install -y $miss; }
if ! docker info >/dev/null 2>&1; then sudo systemctl enable --now docker; id -nG | grep -qw docker || { sudo usermod -aG docker "$USER"; die "you are now in the docker group. Close this shell, run 'wsl --shutdown' in Windows, and run install.sh again"; }; docker info >/dev/null || die "docker does not answer"; fi

step "files in $B"
mkdir -p $B/{lx,out,log,st,checks,bd,cdout} $B/homes/template/.MakeMKV ~/.config/systemd/user
cp "$S"/*.sh "$S"/*.py "$S"/*.c "$S"/Dockerfile.cyanrip "$S"/offsets.txt $B/lx/; chmod +x $B/lx/*.sh; cp "$S"/systemd/* ~/.config/systemd/user/
[ -f $B/config.env ] || cp "$S/config.env.example" $B/config.env

step "MakeMKV key"
C=$B/homes/template/.MakeMKV/settings.conf
if [ -n "$KF" ] || [ ! -s $C ]; then
  if [ -n "$KF" ]; then [ -r "$KF" ] || die "cannot read $KF"; k=$(tr -d '\r' < "$KF" | grep -oE '[TM]-[A-Za-z0-9@_-]{20,}' | head -1 || true); else read -rsp "MakeMKV key (not shown): " k; echo; fi
  [[ $k =~ ^[TM]-[A-Za-z0-9@_-]{20,}$ ]] || die "that does not look like a MakeMKV key (it starts with T- or M-)"
  (umask 077; printf 'app_Key = "%s"\n' "$k" > $C); echo "saved"; for h in $B/homes/*/; do [ "$h" = "$B/homes/template/" ] || rm -f "$h.MakeMKV/settings.conf"; done; else echo "kept"; fi

step "containers"
docker pull -q "$(grep -oE 'jlesage/makemkv:[a-z0-9.]+' $B/lx/mkv.sh | head -1)"
docker build -q --network host -t local/cyanrip:0.9.3.1 -f $B/lx/Dockerfile.cyanrip $B/lx

step "drives"
sudo modprobe vhci_hcd 2>/dev/null || true; cd ${CDRV:-/mnt/c}
"$U" list </dev/null | tr -d '\r' | sed -n '/^Connected/,/^Persisted/p' | grep -E '^[0-9]+-[0-9]+' | grep -E ' Shared( \(forced\))?$' | while read -r bus _; do
  echo "attaching $bus"; "$U" attach --wsl --busid "$bus" </dev/null 2>&1 | grep -iE 'error|fail|busy' || true; done      # one at a time
touch $B/lx/drives.tab; sleep ${SETTLE:-8}; i=$(grep -oE '\|drive[0-9]+\|' $B/lx/drives.tab | tr -dc '0-9\n' | sort -n | tail -1 || true)
seen=" "; while read -r _ bus sr _; do [ -n "$sr" ] || continue      # a drive is known by its own ID (lxid.py), not by its USB port
  id=$(python3 -I $B/lx/lxid.py $sr </dev/null || true); [ -n "$id" ] || { echo "note: the drive on port $bus gives no ID, skipped. Run install.sh again when it is idle"; continue; }
  case $seen in *" $id "*) echo "note: two drives give the same ID; only the first one is used (port $bus is skipped)"; continue;; esac; seen="$seen$id "
  grep -q "^$id|" $B/lx/drives.tab && continue; grep -q "^$bus|" $B/lx/drives.tab && { sed -i "s/^$bus|/$id|/" $B/lx/drives.tab; continue; }      # a list from before: port numbers become IDs
  i=$((i+1)); m=$(cat ${SYSB:-/sys/block}/$sr/device/{vendor,model} | xargs); echo "$id|drive$i|$m" >> $B/lx/drives.tab
  [ -n "$(cat $B/lx/offsets.txt $B/offsets.txt 2>/dev/null | awk -F'|' -v m="$m" '!/^#/ && $1!="" && index(m,$1)')" ] || echo "note: no AccurateRip read offset for '$m' yet. DVDs work; for music CDs add it to $B/offsets.txt"
done < <($B/lx/lxmap.sh | sort -V -k2)
[ -s $B/lx/drives.tab ] || die "no optical drive arrived in Linux. Run setup-windows.ps1 in Windows, close MakeMKV there, and look at 'usbipd list'"
awk -F'|' '{print $2": "$3}' $B/lx/drives.tab
[ -n "$START" ] || { echo "not started (--no-start)"; exit 0; }

step "start"
sudo loginctl enable-linger "$USER"; systemctl --user daemon-reload
while IFS='|' read -r _ n _; do systemctl --user enable --now "dvdrip@$n" </dev/null; done < $B/lx/drives.tab
systemctl --user enable --now dvdrip-attach.timer
echo "Ready. Put discs in.   State: $B/lx/status.sh   Results: tail -f $B/results.log"
