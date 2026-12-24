#!/bin/bash
# cdinfo.py (file system of a data track, CD-Text), disc IDs, and the C programs build. Made-up data, no drive. Usage: tests/cdinfo.sh   (needs genisoimage; gcc for the last part)
SRC=$(cd "$(dirname "$0")/.." && pwd); T=/tmp/lxci; rm -rf $T; mkdir -p $T/d/SUB; cd $T; ok(){ if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fi; }
echo hello > d/A.TXT; head -c 5000 /dev/zero > d/SUB/B.DAT; genisoimage -quiet -V TESTDISC -o t.iso d 2>/dev/null
python3 - <<'E'
b = open('t.iso', 'rb').read(); o = open('t.bin', 'wb')      # as raw 2352-byte sectors, mode 1
for i in range(0, len(b), 2048): o.write(b'\0' + b'\xff' * 10 + b'\0' + b'\0\0\0\x01' + b[i:i + 2048].ljust(2048, b'\0') + b'\0' * 288)
E
python3 -I $SRC/cdinfo.py iso t.bin 0 > o.json; ok "file system of a data track" 'python3 -c "
import json; j=json.load(open(\"o.json\")); f={x[\"name\"]: x[\"size\"] for x in j[\"files\"]}
assert j[\"volume\"]==\"TESTDISC\" and f[\"/A.TXT\"]==6 and f[\"/SUB/B.DAT\"]==5000, j"'
ok "CD-Text" 'PYTHONPATH=$SRC python3 -B -c "
import cdinfo
p=lambda t,k,s,d: bytes([t,k,s,0])+d+bytes(2)
b=p(0x80,0,0,b\"Album\\0Song A\")+p(0x80,1,1,b\"\\0Song B\\0\\0\\0\\0\\0\")+p(0x81,0,2,b\"Band\\0\\t\\0\\t\\0\\0\\0\\0\")
r=cdinfo.cdtext((len(b)+2).to_bytes(2,\"big\")+bytes(2)+b)[\"0\"]
assert r[\"0\"]=={\"title\":\"Album\",\"performer\":\"Band\"} and r[\"1\"]=={\"title\":\"Song A\",\"performer\":\"Band\"} and r[\"2\"][\"title\"]==\"Song B\", r"'
a=$(python3 -I $SRC/cdcheck.py ids "x|1|2|30000|1:0:0,2:0:10000"); ok "AccurateRip ID, music only ($a)" '[[ $a = *" 002-00009c40-0001adb1-"*" 2 0" ]]'
a=$(python3 -I $SRC/cdcheck.py ids "x|1|3|60000|1:0:0,2:0:10000,3:4:41400"); ok "AccurateRip ID, data track at the end: counts to the end of the whole disc ($a)" '[[ $a = *" 002-00011170-00030d41-"*" 2 1" ]]'
command -v gcc >/dev/null && { ok "arpress, cdraw and mcfast build" 'gcc -O2 -Wall -o arpress $SRC/arpress.c && gcc -O2 -Wall -o cdraw $SRC/cdraw.c && gcc -O2 -Wall -shared -fPIC -o mcfast.so $SRC/mcfast.c -ldl'; ok "mcfast.so can be loaded" '[ "$(LD_PRELOAD=$T/mcfast.so echo hi 2>&1)" = hi ]'; }
rm -rf $T
