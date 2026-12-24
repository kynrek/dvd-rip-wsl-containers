#!/bin/bash
# install.sh [options] : the Linux half, inside WSL 2 (Ubuntu). setup.ps1 in Windows runs it for you. Safe to run again: settings are kept, new drives are added.
# Installs what is missing (asks first), builds the CD image, copies the scripts to ~/dvdrip, attaches the shared drives and starts one ripper per drive.
#   --key-file FILE   take the MakeMKV key from this file; else it is asked for. It is never shown and never put on a command line
#   --makemkv         yes, download the MakeMKV image and accept MakeMKV's own licence      --no-makemkv   music CDs only
#   --output DIR      finished discs go to DIR/DVD, DIR/Blu-ray and DIR/Music (only where config.env has no folder yet)
#   --yes             do not ask before installing programs (MakeMKV is still asked)
#   --later           it is fine when no drive is there yet: drives are found by themselves
#   --no-start        prepare everything, start nothing
# Exit 10: you were added to the docker group and WSL has to start again before this goes on.
set -e
S=$(cd "$(dirname "$0")" && pwd); B=$HOME/dvdrip; U=${USBIPD:-/mnt/c/Program Files/usbipd-win/usbipd.exe}; KF=""; START=1; MK=""; YES=""; LATER=""; OUT=""; export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
die(){ echo "STOP: $*" >&2; exit 1; }; step(){ echo "== $*"; }
lin(){ case $1 in [A-Za-z]:*) wslpath -a "$1";; *) echo "$1";; esac; }      # C:/folder -> /mnt/c/folder
ask(){ local a=""; read -rp "$1 [y/N] " a || true; [[ $a = [yY]* ]]; }
while [ $# -gt 0 ]; do case $1 in --key-file) KF=$(lin "$2"); shift;; --output) OUT=$(lin "$2"); shift;; --makemkv) MK=yes;; --no-makemkv) MK=no;; --yes) YES=1;; --later) LATER=1;; --no-start) START="";; *) sed -n 2,11p "$0"; exit 1;; esac; shift; done
[ "$(id -u)" != 0 ] || die "run this as your normal user, not as root"
grep -qi microsoft /proc/version || [ -n "$NOWSL" ] || die "this is not WSL"
[ -d /run/systemd/system ] || [ -n "$NOWSL" ] || die "systemd is off. Put these two lines in /etc/wsl.conf, run 'wsl --shutdown' in Windows, and start again:
[boot]
systemd=true"
[ -x "$U" ] || die "usbipd-win is not installed: run setup.ps1 in Windows first"

step "programs"
CDI=local/cyanrip:0.9.3.1; miss=""; for p in docker:docker.io eject:eject blkid:util-linux python3:python3 genisoimage:genisoimage curl:curl; do command -v ${p%%:*} >/dev/null || miss="$miss ${p#*:}"; done
more=""; docker image inspect $CDI >/dev/null 2>&1 || more="a container image for music CDs, built here from Ubuntu's own image with cyanrip and flac"
if [ -n "$miss$more" ] && [ -z "$YES" ]; then echo "Needed from Ubuntu's archive and Docker Hub:"; for p in $miss; do echo "  - $p"; done; [ -z "$more" ] || echo "  - $more"; ask "Install these?" || die "nothing was installed. Run this again when you want them (or with --yes)"; fi
[ -z "$miss" ] || { sudo apt-get update -q; sudo DEBIAN_FRONTEND=noninteractive apt-get install -y $miss; }
if ! docker info >/dev/null 2>&1; then sudo systemctl enable --now docker
  id -nG "$(id -un)" | grep -qw docker || sudo usermod -aG docker "$(id -un)"
  docker info >/dev/null 2>&1 || { id -nG | grep -qw docker && die "docker does not answer"; echo "You are in the docker group now. WSL has to start again: run 'wsl --shutdown' in Windows, then run this again (setup.ps1 does it for you)"; exit 10; }; fi

step "files in $B"
mkdir -p $B/{lx,out,log,st,checks,bd,cdout,metrics} $B/homes/template/.MakeMKV ~/.config/systemd/user
cp "$S"/*.sh "$S"/*.py "$S"/*.c "$S"/Dockerfile.cyanrip "$S"/offsets.txt $B/lx/; chmod +x $B/lx/*.sh; cp "$S"/systemd/* ~/.config/systemd/user/
[ -f $B/config.env ] || cp "$S/config.env.example" $B/config.env
if [ -n "$OUT" ]; then for k in DEST:DVD BDDEST:Blu-ray CDDEST:Music; do d=$OUT/${k#*:}; grep -q "^${k%%:*}=\"\"" $B/config.env || continue
  mkdir -p "$d" || die "cannot make the folder $d"; V=$(printf %q "$d") awk -v k="${k%%:*}" 'index($0, k "=\"\"")==1{print k "=" ENVIRON["V"]; next} {print}' $B/config.env > $B/config.env.new; mv $B/config.env.new $B/config.env; done; fi

step "MakeMKV, for DVDs and Blu-rays"
IMG=$(. $B/config.env; echo "${MKVIMG:-$(grep -oE 'jlesage/makemkv:[a-z0-9.]+' $B/lx/mkv.sh | head -1)}"); C=$B/homes/template/.MakeMKV/settings.conf
if [ "$MK" != no ] && ! docker image inspect "$IMG" >/dev/null 2>&1; then
  if [ "$MK" != yes ]; then cat <<E
MakeMKV is not part of this repo. It is a program of GuinpinSoft with its own licence, and you need your own key for it:
  program and licence   https://www.makemkv.com
  questions and keys    https://forum.makemkv.com
The scripts use it from a container image that somebody else makes and publishes on Docker Hub: $IMG
Without it, music CDs still work, and DVDs and Blu-rays stay in their drives.
E
    ask "Download that image now, and accept MakeMKV's licence?" && MK=yes || MK=no; fi
  [ $MK = no ] || docker pull -q "$IMG"; fi
if [ "$MK" != no ] && { [ -n "$KF" ] || [ ! -s $C ]; }; then
  if [ -n "$KF" ]; then [ -r "$KF" ] || die "cannot read $KF"; k=$(tr -d '\r' < "$KF" | grep -oE '[TM]-[A-Za-z0-9@_-]{20,}' | head -1 || true); [ -n "$k" ] || k=none; else read -rsp "Your MakeMKV key (not shown; Enter = later): " k || true; echo; fi
  if [ -z "$k" ]; then MK=no; else [[ $k =~ ^[TM]-[A-Za-z0-9@_-]{20,}$ ]] || die "that does not look like a MakeMKV key (it starts with T- or M-)"
    (umask 077; printf 'app_Key = "%s"\n' "$k" > $C); echo "key saved in $C, readable only for you"; for h in $B/homes/*/; do [ "$h" = "$B/homes/template/" ] || rm -f "$h.MakeMKV/settings.conf"; done; fi; unset k; fi
if [ "$MK" = no ]; then touch $B/st/nomakemkv; echo "not set up: only music CDs are ripped. Run this again to add it"; else rm -f $B/st/nomakemkv; echo "ready"; fi

step "music CDs"
docker build -q --network host -t $CDI -f $B/lx/Dockerfile.cyanrip $B/lx

step "drives"
sudo modprobe vhci_hcd 2>/dev/null || true; rm -f $B/st/looked; touch $B/lx/drives.tab; [ ! -e $B/noattach ] || echo "note: $B/noattach is there, so all drives are left to Windows. Delete it to use them here"
NOSTART=1 $B/lx/lxattach.sh || true; $B/lx/lxnew.sh --no-start
if [ -s $B/lx/drives.tab ]; then awk -F'|' '{print $2": "$3}' $B/lx/drives.tab
elif [ -n "$LATER" ]; then echo "none here yet. Each one is found by itself once Windows shares it"
else die "no optical drive arrived in Linux. Run setup.ps1 in Windows, close MakeMKV there, and look at 'usbipd list'"; fi
[ -n "$START" ] || { echo "not started (--no-start)"; exit 0; }

step "start"
sudo loginctl enable-linger "$(id -un)"; for i in 1 2 3 4 5 6 7 8 9 10; do [ -n "$NOWSL" ] || [ -S $XDG_RUNTIME_DIR/bus ] && break; sleep 1; done; systemctl --user daemon-reload
while IFS='|' read -r _ n _; do systemctl --user enable --now "dvdrip@$n" </dev/null; done < $B/lx/drives.tab
systemctl --user enable dvdrip-attach.timer; systemctl --user restart dvdrip-attach.timer
echo "Ready. Put discs in.   State: $B/lx/status.sh   Results: tail -f $B/results.log"
