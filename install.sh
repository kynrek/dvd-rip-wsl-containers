#!/bin/bash
# install.sh : run inside WSL 2 (Ubuntu with systemd and Docker), after setup-windows.ps1. Safe to run again.
# Copies the scripts to ~/dvdrip, attaches the shared drives, writes drives.tab and starts one watcher per drive.
set -e
S=$(cd "$(dirname "$0")" && pwd); B=$HOME/dvdrip; U="/mnt/c/Program Files/usbipd-win/usbipd.exe"
for t in docker eject blkid python3 flock; do command -v $t >/dev/null || { echo "missing: $t"; exit 1; }; done
[ -d /run/systemd/system ] || { echo "systemd is not on: put [boot] systemd=true in /etc/wsl.conf, then wsl --shutdown"; exit 1; }
docker info >/dev/null || { echo "docker does not answer (is $USER in the docker group?)"; exit 1; }
mkdir -p $B/lx $B/out $B/log $B/st $B/checks $B/home/.MakeMKV ~/.config/systemd/user
cp "$S"/*.sh "$S"/*.py $B/lx/; chmod +x $B/lx/*.sh; cp "$S"/systemd/* ~/.config/systemd/user/
[ -f $B/config.env ] || cp "$S/config.env.example" $B/config.env
if [ ! -f $B/home/.MakeMKV/settings.conf ]; then
  read -rsp "MakeMKV key (not shown): " k; echo; (umask 077; printf 'app_Key = "%s"\n' "$k" > $B/home/.MakeMKV/settings.conf); fi
docker pull -q "$(grep -oE 'jlesage/makemkv:[a-z0-9.]+' $B/lx/mkv.sh)"
sudo modprobe vhci_hcd 2>/dev/null || true
cd /mnt/c
"$U" list | tr -d '\r' | sed -n '/^Connected/,/^Persisted/p' | grep -E '^[0-9]+-[0-9]+' | grep -v 'Not shared' | while read -r bus _; do
  "$U" attach --wsl --busid "$bus" </dev/null 2>&1 | grep -i error || true; done
touch $B/lx/drives.tab; sleep 5; : > $B/lx/drives.tab.new; i=0
$B/lx/lxmap.sh | sort -V -k2 | while read -r _ bus sr _; do i=$((i+1)); echo "$bus|drive$i|$(xargs < /sys/block/$sr/device/model)"; done > $B/lx/drives.tab.new
if [ -s $B/lx/drives.tab ]; then echo "kept your drives.tab, the drives found now are in drives.tab.new"; else mv $B/lx/drives.tab.new $B/lx/drives.tab; fi
cat $B/lx/drives.tab; sudo loginctl enable-linger $USER; systemctl --user daemon-reload
cut -d'|' -f2 $B/lx/drives.tab | while read -r n; do systemctl --user enable --now dvdrip@$n </dev/null; done
systemctl --user enable --now dvdrip-attach.timer
echo "Ready. Put discs in. Results: tail -f $B/results.log"
