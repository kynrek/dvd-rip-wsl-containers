#!/bin/bash
# lxmap.sh [NAME] : "NAME BUSID srN sgN" for every optical drive attached through usbipd. A drive is known by its own ID (lxid.py, first column of
# drives.tab): Windows gives the USB ports new numbers now and then, so ports and srN numbers are never used as identity.
# The ID is asked once per attach (devnum changes with every attach) and kept in memory, so a drive that is ripping is not asked again.
B=$(cd "$(dirname "$0")" && pwd); S=${VHCI:-/sys/devices/platform/vhci_hcd.0/status}; U=${USBDEV:-/sys/bus/usb/devices}; K=${IDC:-/dev/shm/lxid}; mkdir -p $K
cat $S* 2>/dev/null | while read -r _ _ _ _ dev _ loc; do
  [[ $dev =~ ^[0-9a-f]{8}$ && $dev != 00000000 && $loc != 0-0 ]] || continue
  bus=$((16#${dev:0:4}))-$((16#${dev:4:4}))
  for d in $U/$loc/$loc:*/host*/target*/*/block/sr*; do [ -e "$d" ] || continue; p=${d%/block/*}; sr=${d##*/}; k=$K/$loc.$(cat $U/$loc/devnum 2>/dev/null).$sr
    [ -s $k ] || { timeout 20 python3 -I $B/lxid.py $sr > $k.$$ 2>/dev/null </dev/null && [ -s $k.$$ ] && mv $k.$$ $k || rm -f $k.$$; }; [ -s $k ] || continue
    n=$(awk -F'|' -v i="$(cat $k)" '$1==i{print $2}' $B/drives.tab); [ -z "$1" ] || [ "$1" = "$n" ] || continue
    echo "${n:-lx$bus} $bus $sr $(ls $p/scsi_generic 2>/dev/null)"; done
done
