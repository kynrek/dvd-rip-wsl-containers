#!/bin/bash
# lxmap.sh [NAME] : "NAME BUSID srN sgN" for every optical drive attached through usbipd. A drive is known by the Windows USB port it
# is plugged into (drives.tab), which the vhci status file carries; srN numbers change after every re-attach and are never used as identity.
B=$(cd "$(dirname "$0")" && pwd); S=${VHCI:-/sys/devices/platform/vhci_hcd.0/status}; U=${USBDEV:-/sys/bus/usb/devices}
cat $S* 2>/dev/null | while read -r _ _ _ _ dev _ loc; do
  [[ $dev =~ ^[0-9a-f]{8}$ && $dev != 00000000 && $loc != 0-0 ]] || continue
  bus=$((16#${dev:0:4}))-$((16#${dev:4:4})); n=$(awk -F'|' -v b=$bus '$1==b{print $2}' $B/drives.tab); [ -z "$1" ] || [ "$1" = "$n" ] || continue
  for d in $U/$loc/$loc:*/host*/target*/*/block/sr*; do [ -e "$d" ] || continue; p=${d%/block/*}; echo "${n:-lx$bus} $bus ${d##*/} $(ls $p/scsi_generic 2>/dev/null)"; done
done
