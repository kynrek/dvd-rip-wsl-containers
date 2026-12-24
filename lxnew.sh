#!/bin/bash
# lxnew.sh [--no-start] : every optical drive that is in Linux but not in drives.tab yet gets a line there (drive1, drive2, ... with a readable name) and its own
# ripper. lxattach.sh calls it, so a drive that is plugged in later needs no editing. A drive is known by its own ID (lxid.py), not by its USB port.
X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; T=$X/drives.tab; [ "$1" = --no-start ] && NOSTART=1; export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
mkdir -p $B/st; exec 8>$B/st/new.lock; flock 8; touch $T
look(){ # VENDOR MODEL -> "LG DVD drive GH24NSC0"
  local v=$1 k=drive m; case ${v^^} in HL-DT-ST) v=LG;; PIONEER) v=Pioneer;; TSSTCORP) v=Samsung;; MATSHITA) v=Panasonic;; SLIMTYPE|PLDS) v=Lite-On;; HP) v=HP;; SONY|OPTIARC) v=Sony;; esac
  case ${2^^} in *BD*|*BLU*) k="Blu-ray drive";; *DVD*|*DRW*|*DVR*) k="DVD drive";; *CD*) k="CD drive";; esac
  m=$(tr ' ' '\n' <<<"$2" | grep -viE '^(DVD|BD|CD|CDDVD|BDDVD)([-_+]*(RAM|RW|W|R|RE|ROM|MLT|CMB))*$|^$' | xargs); echo "$v $k $m" | tr '|' ' ' | xargs; }
i=$(grep -oE '\|drive[0-9]+\|' $T | tr -dc '0-9\n' | sort -n | tail -1); seen=" "; map=$($X/lxmap.sh | sort -V -k2)
[ -z "$(awk '{print $1}' <<<"$map" | sort | uniq -d)" ] || echo "note: two drives give the same ID; only one of them is used"
while read -r name bus sr _; do [ -n "$sr" ] && [[ $name =~ ^lx[0-9]+-[0-9]+$ ]] || continue
  id=$(timeout 20 python3 -I $X/lxid.py $sr </dev/null); [ -n "$id" ] || { echo "note: the drive on port $bus gives no ID yet, skipped. It is asked again when it is idle"; continue; }
  case $seen in *" $id "*) echo "note: two drives give the same ID; only the first one is used (port $bus is skipped)"; continue;; esac; seen="$seen$id "
  cut -d'|' -f1 $T | grep -qxF "$id" && continue; grep -q "^$bus|" $T && { sed -i "s/^$bus|/$id|/" $T; continue; }      # a list from before 2026-12-23: port numbers become IDs
  i=$((i+1)); v=$(xargs < ${SYSB:-/sys/block}/$sr/device/vendor); m=$(xargs < ${SYSB:-/sys/block}/$sr/device/model); d=$(look "$v" "$m"); echo "$id|drive$i|$d" >> $T
  echo "new: drive$i, $d"; echo "$(date '+%m-%d %T') lxnew drive$i [$d]" >> $B/lx.log
  [ -n "$(cat $X/offsets.txt $B/offsets.txt 2>/dev/null | awk -F'|' -v m="$v $m" '!/^#/ && $1!="" && index(m,$1)')" ] || echo "note: no AccurateRip read offset for '$v $m' yet. DVDs work; for music CDs add it to $B/offsets.txt"
  [ -n "$NOSTART" ] || systemctl --user enable --now "dvdrip@drive$i" </dev/null >/dev/null 2>&1
done <<<"$map"; exit 0
