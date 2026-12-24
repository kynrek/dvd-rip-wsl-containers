#!/bin/bash
# All tests, with simulated drives, side by side. Touches no real drive, needs no key. Usage: tests/run.sh [dvd|bluray|cd|handoff|install|attach|cdinfo ...]
cd "$(dirname "$0")"; o=$(mktemp -d); [ $# -gt 0 ] || set -- install attach metrics cdinfo handoff dvd cd bluray
for t in "$@"; do bash ./$t.sh > $o/$t 2>&1 & done; wait
for t in "$@"; do echo "=== $t"; cat $o/$t; done
n=$(cat $o/* | grep -c '^FAIL'); echo "=== $(cat $o/* | grep -c '^ok') ok, $n failed"; rm -rf $o; [ $n = 0 ]
