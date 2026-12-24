#!/bin/bash
# cd.sh NAME SR RIP "OFFSET[ once|twice ARID]" : rip a music CD with cyanrip in a detached container that can open only this drive (image: Dockerfile.cyanrip).
# It needs the network, for AccurateRip and MusicBrainz (only disc IDs are sent). Results in cdout/RIP*, written by cdjob.sh.
n=$1; sr=$2; rn=$3; read -r off how arid <<<"$4"      # given when AccurateRip knows the disc (see cdjob.sh)
B=${MKVB:-$HOME/dvdrip}; X=$(cd "$(dirname "$0")" && pwd)
[[ $rn =~ ^CD_[0-9a-f]{8}(_[0-9]+)?$ && $off =~ ^-?[0-9]+$ && $how =~ ^(once|twice)?$ && $arid =~ ^([0-9]{3}(-[0-9a-f]{8}){3})?$ ]] || { echo "bad rip name or offset"; exit 1; }; mkdir -p $B/cdout
timeout 75 python3 -I $X/cdinfo.py /dev/$sr > $B/cdout/$rn.info.json 2>/dev/null || rm -f $B/cdout/$rn.info.json      # what the disc says about itself; a few seconds, never stops the rip
exec docker run -d --name mkv_$n --pull never --device /dev/$sr --user $(id -u):$(id -g) --group-add $(stat -c %g /dev/$sr) --security-opt no-new-privileges \
  -v $B/cdout:/cd -v $X/cdjob.sh:/cdjob.sh:ro -v "$(readlink -f /etc/localtime)":/tz:ro -e TZ=:/tz -e HOME=/tmp --entrypoint /bin/bash ${CDIMG:-local/cyanrip:0.9.3.1} /cdjob.sh /dev/$sr "$rn" "$off" $how $arid
