#!/bin/bash
# install.sh in a fresh home with fake usbipd, docker, sudo and systemctl. Usage: tests/install.sh
SRC=$(cd "$(dirname "$0")/.." && pwd); T=/tmp/lxin; rm -rf $T; mkdir -p $T/{bin,home,sys}; cd $T; export HOME=$T/home NOWSL=1 CDRV=/tmp SETTLE=0 USBIPD=$T/bin/usbipd SYSB=$T/sys PATH=$T/bin:$PATH USER=me
ok(){ if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; tail -5 o; fi; }
cat > bin/usbipd <<'E'
#!/bin/bash
[ "$1" = state ] && { cat /tmp/lxin/state; exit; }; [ "$1" = list ] && { printf 'Connected:\nBUSID  VID:PID    DEVICE                 STATE\n5-1    152d:0578  USB Mass Storage       Shared\n8-1    152d:0578  USB Mass Storage       Not shared\n9-1    152d:0578  USB Mass Storage       Attached\n\nPersisted:\nGUID  DEVICE\n'; exit; }; echo "$*" >> /tmp/lxin/usb
E
for x in docker sudo systemctl genisoimage eject; do printf '#!/bin/bash\necho "%s $*" >> /tmp/lxin/calls\n' $x > bin/$x; done; cat > bin/docker <<'E'
#!/bin/bash
echo "docker $*" >> /tmp/lxin/calls; case $1 in image) [ -e "/tmp/lxin/img_${3//[^a-z]/}" ];; pull) touch "/tmp/lxin/img_${3//[^a-z]/}";; build) touch /tmp/lxin/img_localcyanrip;; esac
E
chmod +x bin/*; export LINRIP=$T/lr VHCI=$T/none WAIT=0 TRIES=1; echo 'echo OK' > lr; chmod +x lr
echo '{"Devices":[{"BusId":"5-1","InstanceId":"USB\\\\VID_0000&PID_0000\\\\1","PersistedGuid":"x","ClientIPAddress":null,"Description":"USB Mass Storage Device"},{"BusId":"8-1","InstanceId":"USB\\\\VID_0000&PID_0000\\\\2","PersistedGuid":null,"ClientIPAddress":null,"Description":"USB Mass Storage Device"}]}' > state
for i in 1 2 3; do mkdir -p sys/sr$i/device; done; echo "PIONEER" > sys/sr1/device/vendor; echo "DVD-RW DVR-S21" > sys/sr1/device/model; echo ACME > sys/sr2/device/vendor; echo "DVD 9000" > sys/sr2/device/model; cp -r sys/sr1/device/* sys/sr3/device/
mkdir -p src; cp -r $SRC/* src/; echo 'echo "lx5-1 5-1 sr1 sg1"; echo "lx9-1 9-1 sr2 sg2"; [ -e /tmp/lxin/third ] && echo "lx10-1 10-1 sr3 sg3"; exit 0' > src/lxmap.sh; echo "import sys; print('ID-' + sys.argv[1])" > src/lxid.py
K="T-$(printf x%.0s {1..60})"; printf 'My key:\r\n%s\r\n' "$K" > key
src/install.sh --no-start < /dev/null > o 2>&1; ok "asks before it installs anything" '[ $? != 0 ] && grep -q cyanrip o && ! grep -qE "docker (pull|build)|apt-get" calls'
src/install.sh --yes --no-start < /dev/null > o 2>&1; ok "MakeMKV: where to get it is said, nothing is downloaded without a yes" 'grep -q "https://www.makemkv.com" o && ! grep -q "docker pull" calls && [ -e home/dvdrip/st/nomakemkv ]'; rm -rf home usb calls; mkdir home
src/install.sh --yes --makemkv --output "$T/my rips" --key-file key --no-start > o 2>&1; ok "first install" '[ $? = 0 ] && [ "$(cat home/dvdrip/lx/drives.tab)" = "$(printf "ID-sr1|drive1|Pioneer DVD drive DVR-S21\nID-sr2|drive2|ACME DVD drive 9000")" ]'
ok "only the shared drive is attached" '[ "$(cat usb)" = "attach --wsl --busid 5-1" ]'
ok "key saved, private, not shown" 'grep -q "app_Key = \"$K\"" home/dvdrip/homes/template/.MakeMKV/settings.conf && [ "$(stat -c %a home/dvdrip/homes/template/.MakeMKV/settings.conf)" = 600 ] && ! grep -q "$K" o calls'
ok "folders for finished discs" '[ "$(. home/dvdrip/config.env; echo "$DEST|$BDDEST|$CDDEST")" = "$T/my rips/DVD|$T/my rips/Blu-ray|$T/my rips/Music" ] && [ -d "my rips/Music" ] && [ ! -e home/dvdrip/st/nomakemkv ]'
ok "unknown read offset is named" 'grep -q "no AccurateRip read offset for .ACME DVD 9000" o && ! grep -q "offset for .PIONEER" o'; ok "nothing started with --no-start" '! grep -q "enable --now dvdrip" calls'
sed -i 's/DVD drive DVR-S21$/my best drive/' home/dvdrip/lx/drives.tab; sed -i 's/^ID-sr1|/5-1|/' home/dvdrip/lx/drives.tab; echo 'DEST=/x' > home/dvdrip/config.env; touch third; src/install.sh > o 2>&1 < /dev/null; ok "second run: settings kept, port number became the drive ID, new drive added" 'grep -q "^ID-sr1|drive1|.*my best drive" home/dvdrip/lx/drives.tab && [ "$(tail -1 home/dvdrip/lx/drives.tab)" = "ID-sr3|drive3|Pioneer DVD drive DVR-S21" ] && [ "$(cat home/dvdrip/config.env)" = DEST=/x ]'
ok "one watcher per drive" '[ $(grep -c "enable --now dvdrip@drive" calls) = 3 ] && grep -q "restart dvdrip-attach.timer" calls'
ok "the drive IDs are not shown" '! grep -q ID-sr o'
echo "print('SAME')" > src/lxid.py; rm home/dvdrip/lx/drives.tab; src/install.sh --no-start > o 2>&1 < /dev/null; ok "drives with the same ID: only one is used, and said" '[ $(wc -l < home/dvdrip/lx/drives.tab) = 1 ] && [ $(grep -c "same ID" o) = 2 ]'
echo '#!/bin/bash' > src/lxmap.sh; rm home/dvdrip/lx/drives.tab; src/install.sh --later > o 2>&1 < /dev/null; ok "no drive yet, with --later: goes on, drives are found later" '[ $? = 0 ] && grep -q "none here yet" o'; src/install.sh > o 2>&1 < /dev/null; ok "  without it: says what to do" '[ $? != 0 ] && grep -q "setup.ps1" o'
printf 'X|drive1|a\nY|drive2|b\n' > home/dvdrip/lx/drives.tab; : > calls; home/dvdrip/lx/lxundo.sh > o 2>&1; ok "undo stops every ripper and leaves the drives to Windows" '[ $(grep -c "disable --now dvdrip@drive" calls) = 2 ] && grep -q "disable --now dvdrip-attach.timer" calls && [ -e home/dvdrip/noattach ]'
echo nonsense > key; ok "a wrong key file stops it" '! src/install.sh --key-file key > o 2>&1 && grep -q "does not look like" o'
rm -rf $T
