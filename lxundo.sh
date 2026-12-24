#!/bin/bash
# lxundo.sh : stops everything here that has to do with the drives, so that Windows can have them back. Used by "setup.ps1 -Undo". A rip that is running ends.
# Nothing is deleted: finished discs, settings and Docker stay. install.sh starts it all again.
X=$(cd "$(dirname "$0")" && pwd); B=${MKVB:-$HOME/dvdrip}; export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
touch $B/noattach; systemctl --user disable --now dvdrip-attach.timer </dev/null
[ -f $X/drives.tab ] && while IFS='|' read -r _ n _; do [[ $n =~ ^[A-Za-z0-9-]+$ ]] || continue; systemctl --user disable --now "dvdrip@$n" </dev/null; docker rm -f "mkv_$n" </dev/null >/dev/null 2>&1; done < $X/drives.tab
echo "rippers stopped"
