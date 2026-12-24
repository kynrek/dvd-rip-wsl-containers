#!/bin/bash
# lxattach.sh and lxmap.sh with a made-up usbipd and made-up USB ports. No real drive. Usage: tests/attach.sh
SRC=$(cd "$(dirname "$0")/.." && pwd); T=/tmp/lxat; rm -rf $T; mkdir -p $T/{lx,st,usb,idc}; cd $T; cp $SRC/lxattach.sh $SRC/lxmap.sh $SRC/lxnew.sh $SRC/offsets.txt lx/; mkdir bin; printf '#!/bin/bash\necho "$*" >> /tmp/lxat/units\n' > bin/systemctl; chmod +x bin/systemctl; export PATH=$T/bin:$PATH SYSB=$T/sys; printf 'ID-sr1|drive1|first\nID-sr2|drive2|second\n' > lx/drives.tab
echo "import sys; open('/tmp/lxat/asked','a').write(sys.argv[1]+'\n'); print('ID-' + sys.argv[1])" > lx/lxid.py
export MKVB=$T USBIPD=$T/usbipd VHCI=$T/vhci USBDEV=$T/usb IDC=$T/idc CDRV=/tmp LINRIP=$T/lr NOTOPT=$T/not-optical WISH=$T/wish SETTLE=0 WAIT=0 TRIES=2; echo 'echo OK' > lr; chmod +x lr lx/*.sh
# usbipd: "state" prints state.json; attaching bus 5-N makes the device in new/5-N appear
cat > usbipd <<'E'
#!/bin/bash
cd /tmp/lxat; echo "$*" >> calls; case $1 in state) cat state.json;; attach) b=${@: -1}; if [ -s fail/$b ]; then sed -i 1d fail/$b; echo "error: port in use"; exit 1; fi; sleep ${SLOW:-0}; [ -e new/$b ] && . new/$b;; esac; exit 0
E
chmod +x usbipd; ok(){ if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; cat calls lx.log 2>/dev/null | tail; fi; }
dev(){ python3 - "$@" > state.json <<'E'
import sys, json      # BUS:shared|forced|attached|no:DESCRIPTION
o = []
for a in sys.argv[1:]:
    b, k, d = a.split(':'); o.append({'BusId': b, 'InstanceId': 'USB\\VID_0000&PID_0000\\' + b, 'PersistedGuid': None if k == 'no' else 'x', 'IsForced': k == 'forced', 'ClientIPAddress': '1' if k == 'attached' else None, 'Description': d})
print(json.dumps({'Devices': o}))
E
}
put(){ # BUS PORT block-name : what appears in Linux after the attach
  mkdir -p new; echo "mkdir -p usb/$2/$2:1.0/host1/target1/1/block/$3 usb/$2/$2:1.0/host1/target1/1/scsi_generic/sg1; echo $4 > usb/$2/devnum; echo 'hs 0 6 3 $(printf %04x%04x ${1%-*} ${1#*-}) 0 $2' >> vhci" > new/$1; }
reset(){ rm -rf st/looked units sys fail calls lx.log usb new vhci not-optical wish noattach* idc asked; mkdir usb new idc; echo 'hub port sta spd dev sockfd local' > vhci; }
M="USB Mass Storage Device"
reset; dev "5-1:shared:$M" "5-2:forced:$M" "5-3:no:$M" "5-4:attached:$M" "5-5:shared:YubiKey"; put 5-1 1-1 sr1 7; put 5-2 1-2 sr2 8; lx/lxattach.sh
ok "shared and forced drives are attached, nothing else" '[ "$(grep -c ^attach calls)" = 2 ] && grep -q "busid 5-1" calls && grep -q "busid 5-2" calls'; ok "  nothing detached" '! grep -q ^detach calls && [ ! -e not-optical ]'
ok "drives are known by their own ID" '[ "$(lx/lxmap.sh | sort | xargs)" = "drive1 5-1 sr1 sg1 drive2 5-2 sr2 sg1" ]'; lx/lxmap.sh drive1 > /dev/null; ok "  asked once per attach" '[ $(wc -l < asked) = 2 ]'
rm calls; lx/lxattach.sh; ok "all there: usbipd is not even asked" '[ ! -e calls ]'
reset; mkdir fail; echo x > fail/5-1; dev "5-1:shared:$M"; put 5-1 1-1 sr1 7; lx/lxattach.sh; ok "an attach that fails is tried again" '[ "$(grep -c ^attach calls)" = 2 ] && grep -q "attach 5-1 failed (try 1): error: port in use" lx.log && grep -q "attached 5-1" lx.log'
reset; mkdir fail; seq 9 > fail/5-1; dev "5-1:shared:$M"; lx/lxattach.sh; ok "  three times at most" '[ "$(grep -c ^attach calls)" = 3 ] && ! grep -q "attached 5-1" lx.log'
reset; l=""; for i in 1 2 3 4 5 6 7 8; do l="$l 5-$i:shared:$M|"; put 5-$i 1-$i sr$i 7; done; cp lx/drives.tab tab; IFS='|' read -ra l <<<"$l"; dev "${l[@]# }"; s=$(date +%s); SLOW=2 lx/lxattach.sh; s=$(( $(date +%s) - s )); ok "eight drives at the same time ($s s, one takes 2 s)" '[ "$(grep -c ^attach calls)" = 8 ] && [ $s -lt 12 ]'; cp tab lx/drives.tab
reset; put 7-9 1-1 sr1 9; . new/7-9; ok "another Windows port: still the same drive" '[ "$(lx/lxmap.sh drive1)" = "drive1 7-9 sr1 sg1" ]'
reset; dev "5-1:shared:$M"; put 5-1 1-1 sda 7; lx/lxattach.sh; ok "a disk in an old drive's port: let go, and reported" 'grep -q "^detach --busid 5-1" calls && [ "$(cat not-optical)" = 5-1 ]'
rm calls; lx/lxattach.sh; ok "  not taken again" '! grep -q ^attach calls'; dev "5-1:no:$M"; lx/lxattach.sh; ok "  forgotten once Windows has it back" '[ ! -e not-optical ]'
reset; dev "5-1:shared:$M" "5-2:shared:$M"; printf 'OTL1\r\nlockout on\r\ndrive windows USB\\VID_0000&PID_0000\\5-1\r\n' > wish; touch noattach_5-2; lx/lxattach.sh; ok "drives left to Windows (wish file, noattach_BUS) are not taken" '! grep -q ^attach calls'
reset; dev "5-1:shared:$M"; echo 'echo BUSY' > lr; lx/lxattach.sh; ok "MakeMKV open in Windows: nothing is taken" '! grep -q ^attach calls'; echo 'echo OK' > lr
sysm(){ mkdir -p sys/$1/device; echo "$2" > sys/$1/device/vendor; echo "$3" > sys/$1/device/model; }
reset; put 5-1 1-1 sr1 7; put 5-2 1-2 sr2 8; . new/5-1; . new/5-2; dev "5-1:attached:$M" "5-2:attached:$M" "5-3:forced:$M"; put 5-3 1-3 sr3 9; sysm sr3 HL-DT-ST "BD-RE BU40N"; touch st/looked; lx/lxattach.sh; ok "new drive, all others there: not looked for in the first 30 s" '[ ! -e calls ]'
LOOK=0 lx/lxattach.sh; ok "new drive plugged in later: attached, named, its ripper started, nothing edited" 'grep -q "^attach.*5-3" calls && [ "$(tail -1 lx/drives.tab)" = "ID-sr3|drive3|LG Blu-ray drive BU40N" ] && grep -q "enable --now dvdrip@drive3" units'
rm units; LOOK=0 lx/lxattach.sh; ok "  only once" '[ $(grep -c . lx/drives.tab) = 3 ] && [ ! -e units ]'
reset; : > lx/drives.tab; put 5-4 1-1 sr4 7; put 5-6 1-2 sr6 7; . new/5-4; . new/5-6; sysm sr4 PIONEER "DVD-RW  DVR-S21"; sysm sr6 TSSTcorp "CDDVDW SH-224DB"; lx/lxnew.sh --no-start > o; ok "empty list: every drive gets a readable name" '[ "$(cat lx/drives.tab)" = "$(printf "ID-sr4|drive1|Pioneer DVD drive DVR-S21\nID-sr6|drive2|Samsung DVD drive SH-224DB")" ] && [ ! -e units ]'
ok "  a missing read offset is named, no ID is shown" 'grep -q "no AccurateRip read offset for .TSSTcorp CDDVDW SH-224DB" o && ! grep -q "offset for .PIONEER" o && ! grep -q ID- o'
rm -rf $T
