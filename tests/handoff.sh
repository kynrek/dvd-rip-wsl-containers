#!/bin/bash
# handoff.sh, cdcheck.py, cdjob.sh, mkv.sh and status.sh with made-up discs in /tmp/lxho. No drive, docker or network. Usage: tests/handoff.sh   (needs genisoimage)
SRC=$(cd "$(dirname "$0")/.." && pwd); T=/tmp/lxho; rm -rf $T; mkdir -p $T/{bin,st,out,bd,cdout,dvd,lib}; cd $T; export MKVB=$T ARSTUB=$T/ar FAKE=$T/scene CDD=$T/cdout CDRAW=$SRC/tests/fakecdraw.sh PATH=$T/bin:$PATH; H=$SRC/handoff.sh; echo known > ar; : > scene.args
printf '#!/bin/bash\nexit 0\n' > bin/flac; printf '#!/bin/bash\n[ "$1" = --show-md5sum ] && md5sum < "$2" | cut -c1-32; exit 0\n' > bin/metaflac; cp $SRC/tests/fakecyanrip.py bin/cyanrip; printf '#!/bin/bash\necho "$1" >> %s/notes\n' $T > bin/note
printf 'DEST=%s/dvd\nBDDEST=%s/lib\nCDDEST="%s/music lib"\nNOTIFY=%s/bin/note\n' $T $T $T $T > config.env; chmod +x bin/*
ok(){ local i; for i in 1 2 3 4 5 6; do eval "$2" && { echo "ok   $1"; return; }; sleep .5; done; echo "FAIL $1"; tail -5 results.log; }
fp(){ printf "d1|X|5|$1|1|A"; }; f1=$(printf a%.0s {1..32}); f2=$(printf b%.0s {1..32}); f3=$(printf c%.0s {1..32})
o=$($H start d1 "$(fp $f1)" m "My Disc: 1" desc); ok "DVD: name ($o)" '[ "$o" = "RN My_Disc__1 rip" ]'
o=$($H start d2 "$(fp $f1)" m "My Disc: 1" desc); ok "  same disc in a second drive waits" '[[ $o = BUSY* ]]'
echo image > out/My_Disc__1; $H done My_Disc__1 0 ejected fine; ok "  clean: copied, checked, local image gone" '[ "$(cat dvd/My_Disc__1.iso 2>/dev/null)" = image ] && [ ! -e out/My_Disc__1 ] && [ -z "$(ls st/fp)" ]'
o=$($H start d2 "$(fp $f1)" m "My Disc: 1" desc); ok "  put in again: known ($o)" '[ "$o" = "DONE already ripped as My_Disc__1" ]'
o=$($H start d1 "$(fp $f2)" m "My Disc: 1" desc); ok "  other disc, same label ($o)" '[ "$o" = "RN My_Disc__1_2 rip" ]'
o=$($H start d1 "$(fp $f2)" m "My Disc: 1" desc); ok "  its own drive asks again: not blocked ($o)" '[[ $o = "RN "* ]]'
echo keep > dvd/Z.iso; cp dvd/Z.iso z0; echo new > out/Z; echo "$f3" > st/fp/Z; $H save Z; ok "  a file that is already there is never overwritten" 'cmp -s dvd/Z.iso z0 && [ -e out/Z ] && grep -q "not overwritten" notes'
rm -f st/fp/*
bd(){ python3 $SRC/tests/mkbd.py out/$1 seed=$1; (cd out/$1 && find . -type f -printf '%P\n' | sort | while read -r f; do echo "$(md5sum < "$f" | cut -c1-32) $(stat -c %s "$f") $f"; done) > bd/$1.md5; }
o=$($H bdstart d1 "$(fp $f3)" m "BLU" desc); ok "Blu-ray: name ($o)" '[ "$o" = "RN BLU rip" ]'; bd BLU; o=$($H bdfinish BLU "check: fine"); ok "  one image, every file read back ($o)" '[[ $o = "CLEAN "*"all the same as the rip | $T/lib/BLU.iso" ]] && [ -s lib/BLU.iso ] && [ -d out/BLU ]'
ok "  asked again: same answer" '[ "$($H bdfinish BLU x)" = "$o" ]'; $H bdejected BLU ejected; o=$($H bdstart d1 "$(fp $f3)" m "BLU" desc); ok "  put in again: known" '[[ $o = DONE* ]]'
echo 'BD_FORMAT=folder' >> config.env; bd BLU2; echo "$f2" > st/fp/BLU2; o=$($H bdfinish BLU2 x); ok "  as a folder ($o)" '[[ $o = CLEAN* ]] && [ -s lib/BLU2/BDMV/index.bdmv ] && diff -r out/BLU2 lib/BLU2'
bd BLU3; echo damage >> out/BLU3/BDMV/index.bdmv; o=$($H bdfinish BLU3 x); ok "  copy differs from the MD5 list: not accepted ($o)" '[[ $o = COPYFAIL* ]] && [ ! -e lib/BLU3 ] && [ -d out/BLU3 ]'
toc(){ echo "$1|1|4|90000|1:0:0,2:0:$2,3:0:36000,4:4:66000"; }
cds(){ o=$($H cdstart $1 "$(toc $1 $2)" "${3:-PIONEER DVD-RW DVR-S21 PR00}" desc); rn=$(awk '$1=="RN"{print $2}' <<<"$o"); }; rip(){ echo $1 > scene; bash $SRC/cdjob.sh /dev/none $rn ${o#RN * }; }; fin(){ o=$($H cdfinish $rn); rm -rf cdout/$rn cdout/$rn.*; }
cds d1 18000; ok "music CD: name, offset, read once ($o)" '[[ $o =~ ^RN\ CD_[0-9a-f]{8}\ 6\ once\ 003(-[0-9a-f]{8}){3}$ ]]'; a=$o; cds d2 18000; ok "  same CD in a second drive waits" '[[ $o = BUSY* ]]'; o=$a; rn=$(cut -d' ' -f2 <<<"$a")
rip clean; fin; d="$T/music lib/Some Artist - Test_ Album_One [1E02D704]"; ok "  clean ($o)" '[[ $o = "CLEAN all 3 tracks match AccurateRip"* ]] && [ "$(ls "$d" | grep -c flac)" = 3 ] && [ -s "$d/rip.json" ] && grep -q "\"verdict\": \"clean\"" "$d/rip.json"'
cds d1 18000; ok "  put in again: known" '[[ $o = DONE* ]]'
f=$(ls -d "music lib"/*/ | head -1); rm -f "$f/disc-info.json"; cds d1 18000; k=$(cut -d' ' -f3 <<<"$o"); ok "  known, but its details were never saved: asked for" '[[ $o = "DONE INFO "*" already ripped as "* ]]'
echo '{"tracks": []}' > inf; echo '{"tra' > bad; ok "  half a file is not taken" '[ "$($H cdinfo "$k" bad)" = "could not be saved" ] && [ ! -e "$f/disc-info.json" ]'; ok "  saved in the album folder, once" '[ "$($H cdinfo "$k" inf)" = saved ] && cmp -s inf "$f/disc-info.json" && [ "$($H cdinfo "$k" inf)" = "already there" ]'; cds d1 18000; ok "  then known as usual" '[[ $o = "DONE already"* ]]'
ok "  data track: filled in, in the cue sheet as session 2" '[ $(stat -c %s "$d/04 - Data.bin") = 23520 ] && grep -q "all 10 sectors copied, 10 checksums right" "$d/rip.json" && [ "$(grep -A1 "REM SESSION 02" "$d"/*.cue | tail -1)" = "FILE \"04 - Data.bin\" BINARY" ] && grep -q "REM SESSION 01" "$d"/*.cue'
cds d1 18050; rip databad; fin; ok "  a bad sector in the data track ($o)" '[[ $o = "NOTCLEAN data track 4 has 1 bad sectors"* ]]'
cds d1 18060; CDRAW=/none rip clean; fin; ok "  data track not copied: never clean ($o)" '[[ $o = "NOTCLEAN data track 4 was not copied"* ]]'
cds d1 18070; rip noentry; fin; ok "  AccurateRip has no entry for one track: two equal reads ($o)" '[[ $o = "CLEAN 2 of 3 tracks match AccurateRip; it has no entry for track 2"* ]]'
cds d1 18080; rip readerr; ok "  errors in the fast pass: the whole disc again with paranoia" '[ "$(tail -2 scene.args | grep -o -- "-P [03]" | xargs)" = "-P 0 -P 3" ]'; fin
cds d1 18100; rip badonce; fin; ok "  a track that only matches when read again ($o)" '[[ $o = CLEAN* ]]'
cds d1 18200; rip mismatch; fin; ok "  a track that never matches ($o)" '[[ $o = "NOTCLEAN "*"(not: track 2)" ]] && [ -d notclean/$rn/flac ]'
cds d1 18300; rip readerr; fin; ok "  read errors ($o)" '[[ $o = "NOTCLEAN 2 read errors"* ]]'
cds d1 18400; rip arfail; fin; ok "  AccurateRip away during the rip ($o)" '[[ $o = RETRY* ]]'; $H cdfail $rn net x 1
echo nonet > ar; cds d1 18500; ok "  AccurateRip away at the start: nothing started" '[[ $o = WAIT* ]] && [ -z "$rn" ]'
echo absent > ar; cds d1 18600; ok "  not in AccurateRip: two reads asked for ($o)" '[[ $o =~ \ 6$ ]]'; rip noar; fin; ok "  two equal reads ($o)" '[[ $o = "CLEAN not in AccurateRip"* ]]'
cds d1 18700; rip nomb; fin; ok "  not on MusicBrainz: Unknown CD" 'ls "music lib" | grep -q "^Unknown CD "'
echo known > ar; cds d1 18800; rip clean; echo x >> cdout/$rn/flac/01*; o=$($H cdfinish $rn); ok "  file damaged after the rip ($o)" '[[ $o = FAILED* ]]'; rm -rf cdout/*; $H cdfail $rn other x 1
cds d1 18900 "ACME DVD 1"; ok "  drive without a known offset ($o)" '[[ $o = LEFT* ]]'; echo 'ACME|-24' > offsets.txt; cds d1 18900 "ACME DVD 1"; ok "  your own offsets.txt ($o)" '[[ $o = *" -24 once "* ]]'
mkdir -p homes/template/.MakeMKV; echo x > homes/template/.MakeMKV/settings.conf; printf '#!/bin/bash\necho "$*" > %s/dk\n' $T > bin/docker; chmod +x bin/docker; $SRC/mkv.sh d1 sg1 sr1 A_1; ok "container: one drive, its own home" '[ $(grep -o -- "--device" dk | wc -l) = 2 ] && [ -s homes/d1/.MakeMKV/settings.conf ] && grep -q -- "--network bridge" dk'
mkdir lx; cp $SRC/lxstat.sh $SRC/status.sh lx/; echo 'ID-x|d1|my drive' > lx/drives.tab; echo 'echo "d1 5-1 sr3 sg3"' > lx/lxmap.sh; chmod +x lx/*.sh; echo "$(date +%s)|ripping|MY DISC|MY_DISC" > st/d1.now
ok "lxstat.sh: state for programs" 'lx/lxstat.sh | grep -qE "^DRV\|d1\|sr3\|[a-z]*\|[0-9]\|ripping\|MY DISC\|MY_DISC\|my drive$"'; ok "status.sh shows the port, not the drive ID" 'lx/status.sh | grep -q "^d1 *5-1 *sr3 *my drive" && ! lx/status.sh | grep -q ID-x'
rm -rf $T
