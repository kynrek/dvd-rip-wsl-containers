#!/bin/bash
# stand-in for cdraw in the tests: one data track of 10 sectors. Scene "databad": one sector is bad.
[ "$1" = toc ] && { echo "4 66000 66010"; exit; }
head -c 23520 /dev/zero > "$4"; [ "$(cat $FAKE)" = databad ] && { echo "cdraw mode 1 sectors 10 checked 9 nocheck 0 bad 1 runout 0"; exit 1; }
echo "cdraw mode 1 sectors 10 checked 10 nocheck 0 bad 0 runout 0"
