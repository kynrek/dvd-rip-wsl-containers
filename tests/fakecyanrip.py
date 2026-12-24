#!/usr/bin/env python3
"""fakecyanrip.py - stand-in for cyanrip in the tests: 3 audio tracks + 1 data track, log lines in cyanrip's own format.
$FAKE (file) holds the scene: clean | noar | arfail | mismatch | readerr | nomb | mbdown | nodev | full
| noentry (AccurateRip has nothing for track 2) | badonce (track 2 differs in a single read, matches in the second pass) | gone (no disc in the second pass). Without -Z every track is read once; -l N picks tracks."""
import sys, os
a = sys.argv[1:]; s = open(os.environ['FAKE']).read().strip(); N = '-N' in a; Z = '-Z' in a; pick = [int(x) for x in a[a.index('-l') + 1].split(',')] if '-l' in a else [1, 2, 3]; off = a[a.index('-s') + 1]
open(os.environ['FAKE'] + '.args', 'a').write(' '.join(a) + '\n')
if s == 'gone' and '-l' in a: print('cdio error: no medium'); sys.exit(1)
if s == 'nodev': print('Unable to open device!'); sys.exit(1)
if s == 'nomb' and not N: print('MusicBrainz lookup failed: DiscID has no associated releases.\nUnable to find release info for this CD, and metadata hasn\'t been manually added!'); sys.exit(1)
if s == 'mbdown' and not N: print('Could not connect to MusicBrainz.'); sys.exit(1)
if s == 'full': print('Error writing: No space left on device'); os.makedirs('flac', exist_ok=True); open('flac/01 - A.flac', 'w').write('x'); sys.exit(1)
album, artist = (a[a.index('-a') + 1][6:], '') if N else ('Test: Album/One', 'Some Artist')
al = album.replace(':', '_').replace('/', '_'); os.makedirs('flac', exist_ok=True)
ar = {'noar': 'not found', 'arfail': 'error'}.get(s, 'found'); o = []; acc = 0
o += ['cyanrip 0.9.3.1 (fake)', f'Offset:         +{off} samples', 'DiscID:         FAKEDISCID', 'CDDB ID:        1E02D704', f'Album:          {album}'] + ([f'Album artist:   {artist}'] if artist else []) + [f'AccurateRip:    {ar}', 'Total time:     12:00.00', '', 'Tracks:', '']
for n in pick:
    bad = n == 2 and (s in ('mismatch', 'gone', 'noentry') or s == 'badonce' and not Z); ok = ar == 'found' and not bad; acc += ok; f = f'flac/0{n}.flac' if '-F' in a else f'flac/0{n} - Song {n}.flac'; open(f, 'wb').write(os.urandom(5000))
    o += (['Repeating ripping (0 out of 1 matches for current checksum 47F9F5CF)', '', 'Done; (1 out of 1 matches for current checksum 47F9F5CF)'] if Z else []) + [f'Track {n} ripped and encoded successfully!', '  Properties:', '    Duration:    04:00.00', '    Samples:     10584000',
          '    Sample peak: 0.926056', '    Start LSN:   0', '    End LSN:     17999', '', '  EAC CRC32:     B8060A30' + (' (after 2 rips)' if Z else ''), '  Accurip:       ' + (f'disc found in database (max confidence: {0 if s == "noentry" and n == 2 else 200})' if ar == 'found' else ar),
          '    Accurip v1:  6EDDE140' + (' (not found, either a new pressing, or bad rip)' if bad else ''), '    Accurip v2:  C750B119' + (' (accurately ripped, confidence 34)' if ok else ''), '', '  Metadata:', f'    title:                         Song {n}', '', '  File(s):', f'    {f}', '']
o += ['Track 4 is data:', '  Start LSN:   66000', '', f'Tracks ripped accurately: {acc}/{len(pick)}', f'Tracks ripped partially accurately: 0/{len(pick)}', '', 'Paranoia status counts:', '  READ:          1234', '', f'Ripping errors: {2 if s == "readerr" else 0}', 'Ripping finished at 2026-12-23T07:00:00']
open(f'flac/{al}.log', 'w').write('\n'.join(o) + '\n'); open(f'flac/{al}.cue', 'w').write(''.join(f'FILE "0{n} - Song {n}.flac" WAVE\n  TRACK 0{n} AUDIO\n    INDEX 01 00:00:00\n' for n in (1, 2, 3)) + 'FILE "04 - Data.bin" BINARY\n  TRACK 04 MODE1/2352\n    INDEX 01 00:00:00\n'); open('flac/04 - Data.bin', 'w').close(); print('\n'.join(o)); sys.exit(1 if s == 'readerr' else 0)
