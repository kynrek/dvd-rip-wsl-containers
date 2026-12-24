# Rip DVDs, Blu-rays and audio CDs on many drives at once: one Linux container per drive on Windows

Each USB optical drive is handed from Windows to WSL 2 and gets its own container that can see only that drive. Put a disc in any drive:

- **DVD:** decrypted ISO made with MakeMKV, then checked for unread video sectors
- **Blu-ray:** decrypted copy made with MakeMKV, checked file by file against the disc, saved as an image or a folder
- **Audio CD:** FLAC made with [cyanrip](https://github.com/cyanreg/cyanrip), every track compared with AccurateRip. A data track on the CD is copied too, sector by sector

**The tray opens only after a rip without errors.** A disc with problems stays in its drive.

Only rip discs you own, and check what the law allows where you live.

## Install in one go

You need Windows 11 on a 64-bit Intel or AMD PC, **USB** optical drives, and your own MakeMKV key for DVDs and Blu-rays (music CDs work without it).

1. On GitHub: **Code**, **Download ZIP**. Unpack it, for example to `C:\dvd-rip`.
2. Open PowerShell as your normal user, go to that folder, and look first. This changes nothing:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1 -WhatIf
```

3. Set it up:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

It lists your optical drives by name and asks which ones to hand over. It asks before it installs anything, and says what each administrator prompt is for.
If Windows has to restart, run the same command again: it goes on from there. At the end it shows which drives are ready. Then put discs in.

> **Nobody has run this installer on a clean PC yet.** Its steps are tested with made-up PCs and drives only. The parts it installs are the ones we use,
> apart from the [changes for this public version](#not-tested). If a step stops, please open an issue.

## New on 2026-12-23

- **Data tracks of audio CDs are copied**, one to one, next to the songs. Before, they were dropped. A CD with a data track no longer hangs at the last song.
- **What the disc says about itself is saved** in `disc-info.json`: tracks, sessions, CD-Text, codes, gaps.
- **Faster audio CDs:** a disc that AccurateRip knows is first read at full speed. MusicBrainz is asked once, and the disc never waits for it.
- **Drives are recognised by their own ID**, not by their USB port. You can move them, and Windows can renumber its ports.
- **A drive that comes back is attached within seconds**, and all drives at the same time. After a full restart, 16 idle drives were all in Linux after 16
  seconds; one after another it took over a minute. Drives shared by force with usbipd count too.
- **A drive that stops answering in Linux is restarted by itself**, that drive only, through the tray app. The restart itself brought back one real drive
  (a BU40N) in about 20 seconds; that it starts by itself is only tested with made-up drives.
- **One installer for everything**, `setup.ps1`: finds the drives, sets up Linux, hands the drives over, installs the tray app.
- **New drives need no setup.** Plug one in: it is named, handed over and gets its ripper by itself.
- **`lxmetrics.sh`** records how fast every drive rips.
- **Windows tray app** that keeps Windows out of the drives, in [tray/](tray/README.md).

Updating: see [Update](#update). What has not been tried on real discs yet: see [Not tested](#not-tested).

Setting this up with an AI agent? Point it at [AGENTS.md](AGENTS.md).

## Why Linux: the speed

Our main drives read almost three times as fast after the move. The other models did not get faster.

| Drive | Windows, MB/s | Linux, MB/s | Rips measured (Windows / Linux) |
|---|---|---|---|
| Pioneer DVR-S21, including two LG GH24NSC0 running its firmware | 4.3 | **12.1** | 24 / 24 |
| HP GH60L (full size) | 13.7 | 12.2 | 4 / 5 |
| Sony DRU-820A | 7.8 | 8.1 | 1 / 2 |
| HP 560t (slim, slot loading) | 6.0 | 8.1 | 2 / 1 |
| LG GP65NB60 (slim) | 4.0 | 4.2 | 18 / 12 |
| LG BU40N (Blu-ray drive, reading DVDs) | 3.9 | 4.6 | 3 / 6 |

Median speed over a whole DVD (5% to 95% of the disc), December 2026, one PC, same USB ports. These were different discs before and after,
so small differences mean nothing. Only the Pioneer row is a clear change.

### What was the root cause?

We found most of it, not all of it.

- **Shown: the Pioneers were running at 4x.** They reported 5540 kB/s, which is 4x DVD. The first Linux rips were just as slow as on Windows.
  Sending one "maximum speed" command (`eject -x 0 /dev/srN`) in the middle of five running rips took them from about 3.3 to 11-15 MB/s. The
  watcher now sends it before every DVD and Blu-ray. So the biggest gain comes from drive speed, not from Linux itself.
- **Likely: MakeMKV processes disturb each other on Windows.** Six times, MakeMKV was started on another drive while a Pioneer was reading fast.
  All six times the running rip slowed down, for example from 11.6 to 3.7 MB/s. In quiet periods that happened in 1 of 7 samples. Each MakeMKV
  process on Windows looks at every drive in the PC. In a container it can see only its own.
- **Not known:** what puts the Pioneers at 4x, and which command slows a drive when another MakeMKV starts. We did not test the speed command on
  Windows. If you have only a few drives, try that first.
- **Not the cause: USB bandwidth.** All drives together reached about 117 MB/s in Linux on the same ports, against 65 MB/s at best on Windows.

Besides speed, a container per drive means that one hung drive or one crash does not stop the others.

## What we tested

16 USB drives on one Windows 11 PC (12 threads, 16 GB of memory for WSL):

| Drives | Model | DVD | Blu-ray | Audio CD |
|---|---|---|---|---|
| 4 | Pioneer DVR-S21 | yes | - | yes |
| 2 | LG GH24NSC0 with Pioneer DVR-S21 firmware | yes | - | yes |
| 1 | HP GH60L, full size | yes | - | yes |
| 1 | Sony DRU-820A, full size | yes | - | yes |
| 4 | LG GP65NB60, slim | yes | - | yes |
| 1 | LG GP60NB50, slim | yes | - | yes |
| 1 | HP 560t, slim, slot loading | yes | - | yes |
| 2 | LG BU40N, slim Blu-ray | yes | 1 disc, start to finish | yes |

- **16 drives attached at the same time**, and **14 rips running at the same time**.
- One of the two Blu-ray drives keeps dropping off USB. Blu-ray has had the least use here, and 4K discs have not been ripped with these scripts.

## How many drives can you use?

**16 is the hard limit** with the standard WSL kernel, and it is really two limits:

- **8 USB 2 devices and 8 USB 3 devices.** The kernel has one virtual USB controller with 8 places of each kind. A ninth USB 2 drive will not
  attach even when USB 3 places are free. Other USB devices you attach to WSL count too. `cat /sys/devices/platform/vhci_hcd.0/status` shows the
  places (`hs` = USB 2, `ss` = USB 3).
- Many slim drives are USB 2. Full-size drives in a USB 3 enclosure or adapter use USB 3 places.
- More needs your own WSL kernel with a higher `CONFIG_USBIP_VHCI_HC_PORTS` or `CONFIG_USBIP_VHCI_NR_HCS`. We have not tried that.
- **Read the next section before using many drives.**

**Internal SATA drives cannot be handed over**: usbipd works for USB devices only. An internal drive in a USB enclosure or on a USB adapter works.

## usbipd-win 5.3.0 crashes under this load

With 14 rips running, the 5.3.0 service crashed after 11 minutes and every drive left Linux at once. The Windows event log says
`'overlapped' has already been freed`. The fix ([pull request 1541](https://github.com/dorssel/usbipd-win/pull/1541)) was merged on 2026-11-19,
but 5.3.0 was still the newest release on 2026-12-23.

If the [releases page](https://github.com/dorssel/usbipd-win/releases) has something newer, use that. If not, the project's own builds have the
fix: Actions, "Build", a run on `master` after 2026-11-19, artifact `usbipd-win_..._x64.msi` (you must be signed in to GitHub). Those are
unsigned test builds. We use 5.3.1 from the run of 2026-12-19.

## What the installer does

| Step | What happens | Asks first |
|---|---|---|
| 1. This PC | Checks Windows, processor, virtualisation, free space | |
| 2. Drives | Lists every optical drive by name. Internal and virtual ones are listed as not usable | Which drives to hand over |
| 3. WSL | Installs WSL with Ubuntu if missing, makes your Linux user | Yes, administrator |
| 4. usbipd-win | Installs it with winget if missing | Yes, administrator |
| 5. Keep running | Adds two lines to `.wslconfig` (a copy is kept), so that Windows does not stop Linux | Yes |
| 6. Linux | `install.sh`: Docker and small tools, the scripts in `~/dvdrip`, MakeMKV, the music CD image | Yes, for the programs and separately for MakeMKV |
| 7. Hand over | Builds the tray app, installs it with the lock-out, drives go to Linux | Administrator |

- `-Check` shows the drives and what works. `-NoTray` leaves the tray app out. `-Output D:\Rips` sets the folder for finished discs, else you are asked.
- `-Yes` answers yes to everything, **also to handing over all USB optical drives**, but not to MakeMKV's licence. That is `-AcceptMakeMKV`.
- Linux asks for your Linux password a few times (`sudo`).
- Plan 130 GB of free space for many drives. New rips wait while drive C: has less than 60 GB free. Change `NEEDC` and `NEEDGB` in `~/dvdrip/config.env`.

### MakeMKV and your key

MakeMKV is not in this repo. It has its own licence. Program and licence: [makemkv.com](https://www.makemkv.com). Questions and keys:
[forum.makemkv.com](https://forum.makemkv.com). The scripts run it from [jlesage/makemkv](https://hub.docker.com/r/jlesage/makemkv), a container image that
somebody else makes. It is downloaded only after you say yes. If you say no, music CDs work and DVDs stay in their drives.

You type the key when asked (it is not shown), or give a text file: `-KeyFile C:\key.txt`. It is stored in
`~/dvdrip/homes/template/.MakeMKV/settings.conf`, readable only for you, and copied into one folder per drive. It is never on a command line, in a log or in git.

### Drives you plug in later

**With the tray app nothing has to be edited or clicked.** The lock-out service shares a new USB optical drive, Linux takes it (it looks for new ones every 30
seconds), names it after its model and starts its ripper. If you turned the lock-out off, tick the drive in the tray app and press
**Send to Linux and lock Windows out**. With `-NoTray`, run `setup.ps1` again.

You do not want that for a drive? Tick it in the tray app and press **Give to Windows**. It stays there.

For audio CDs, a new drive *model* needs its AccurateRip read offset once: see [Audio CDs](#audio-cds). You get an alert when it is missing.

### Undo

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1 -Undo
```

This stops the rippers, removes the lock-out and the tray app, and gives all optical drives back to Windows. It names discs that are still being ripped and asks
before it breaks them off. It keeps everything you may want to keep. To remove that too:

| What | How |
|---|---|
| Scripts, settings and MakeMKV key. **Unfinished rips in it too, and finished discs if you kept them there** | in Linux: `rm -rf ~/dvdrip` and `rm ~/.config/systemd/user/dvdrip*` |
| Container images | in Linux: `docker image rm local/cyanrip:0.9.3.1 jlesage/makemkv:v26.12.3` |
| usbipd-win | Windows Settings, Apps |
| "Keep running" | delete `vmIdleTimeout` and `instanceIdleTimeout` in `%USERPROFILE%\.wslconfig` |
| The log of the lock-out | `C:\Program Files\OpticalToLinux` |
| Ubuntu itself, **with every file in it** | `wsl --unregister Ubuntu` |

### By hand

The Linux half also works alone, from a clone inside WSL: `./install.sh` (`./install.sh --help` lists its options). It needs drives that are shared with
usbipd: `usbipd bind --busid 5-1` as administrator. Share only drives: Linux takes every storage device that usbipd shares. A device that turns out to be a
disk is let go again. The drives go to the default WSL distribution. Docker Desktop's own Docker has not been tried.

### Speed of every drive

```bash
~/dvdrip/lx/lxmetrics.sh
```

Writes one line per drive every 10 seconds to `~/dvdrip/metrics/`, and ends when nothing has ripped for 3 minutes: time, drive, state, disc, size in MB,
progress, MB/s written to the disk, load, free memory, discs being ripped. The progress is 0 to 1 for DVDs and the track number for music CDs.

### Update

When no drive is ripping: get the new version and run `setup.ps1` again, then in Linux `systemctl --user restart 'dvdrip@*'`. Your settings stay. A drive list from before
2026-12-23 holds port numbers. `install.sh` turns them into drive IDs for every drive that is attached at that moment, so attach them all first.

## Where things end up

| Disc | Default folder | Setting |
|---|---|---|
| DVD | `~/dvdrip/out/NAME` (an ISO without extension), or `DEST/NAME.iso` | `DEST` |
| Blu-ray | `~/dvdrip/bluray/NAME.iso` or a `BDMV` folder | `BDDEST`, `BD_FORMAT` |
| Audio CD | `~/dvdrip/music/ARTIST - ALBUM [ID]` with FLAC, data tracks (`.bin`), cue sheet, log, `disc-info.json` and `rip.json` | `CDDEST`, `CD_MODE` |
| Audio CD that is not clean | `~/dvdrip/notclean` | |

The installer sets `DEST`, `BDDEST` and `CDDEST` to `DVD`, `Blu-ray` and `Music` in the folder you choose (Enter = `Videos\Rips` in Windows).

Every copy is read back and compared by MD5 before the original is deleted. Results are in `~/dvdrip/results.log`, details per drive in `~/dvdrip/lx.log`.

## What happens to a disc

| Result | What it does |
|---|---|
| Clean | Tray opens |
| Read error | One more read at low speed. If that fails too, the disc stays in the drive and you get an alert |
| DVD with blank video sectors | Read again from the disc. Real data is patched in. If any stay unread, the disc stays in the drive |
| No progress (10 minutes, 30 for CDs) | Only that container is ended, and the rip is tried again, 3 times in all |
| Drive drops off USB | Not held against the disc. The drive is attached again, usually within seconds |
| Already ripped | Recognised by its contents, tray opens |

### Audio CDs

- If AccurateRip knows the disc, each track is read once at full speed: a match proves the track. Tracks that do not match are read again until two
  reads agree. If the fast read logs any error, the whole disc is read again with full error checking (paranoia). `CD_MODE=twice` reads
  everything twice. For one of our CDs, reading once took 17 minutes instead of 34.
- Your CD can be another pressing than the one in the database: the same audio, shifted by a fixed number of samples. `arpress` looks for one shift
  that fits all tracks. The audio itself is never changed.
- Discs AccurateRip does not know count as clean when every track gives the same result twice.
- Each drive model needs its **read offset**. Ours are in `offsets.txt`; add yours to `~/dvdrip/offsets.txt` from the
  [AccurateRip list](http://www.accuraterip.com/driveoffsets.htm).
- Sometimes AccurateRip knows a disc but has no entry for one of its tracks. Such a track counts when two reads agree.
- Names come from MusicBrainz. Unknown discs are ripped as "Unknown CD".
- `mcfast.so` is loaded into cyanrip. cyanrip asks the drive for every sector whether the disc was changed, about 3 ms over USB/IP, which
  held our drives at 4-5x. Now the drive is asked 4 times a second.

### Data tracks on audio CDs

Many CDs have a second session with files or video. It is copied like this:

- `cdraw` reads every sector of the data track raw (2352 bytes, with its error-correction bytes) into `NN - Title.bin`. It checks each sector's
  address and checksum (EDC). A bad sector is read up to 20 more times.
- The `.bin` is in the same cue sheet as the FLAC files, marked as session 2. So the folder is the whole disc: songs in FLAC, data as it is on the disc.
- **One bad sector and the disc does not count as clean.** `rip.json` has the number of sectors, the checksums that were right, and the list of files.
- Up to two empty sectors that a CD burner leaves at the very end can be unreadable. They are written as zeros and named in the log.
- The hang: drives with a positive read offset make cyanrip ask for one or two sectors after the last song. On these CDs that is the gap before the data
  session, which no drive can read, and cyanrip then waits forever. `mcfast.so` answers with silence there, only inside that gap, and logs each sector.

### What is saved about the disc

`cdinfo.py` asks the drive before the rip starts, for at most 75 seconds, and never stops a rip. Song codes and gaps get 12 seconds of that, so that
the rip starts soon; what was not asked in time is named in the file. `disc-info.json` holds: drive model and firmware (no
serial number), table of contents, all sessions with the raw lead-in entries, whether it is a pressed disc or a CD-R, CD-Text, barcode, and per track the
ISRC, flags and the gap before the song. The drive's raw answers are kept as hex next to the explanation.
A CD that you ripped before this existed: put it in again, the file is added to its album folder and the tray opens.

### Blu-rays

MakeMKV must support your drive (see the LibreDrive section of the MakeMKV forum). The copy is checked against the disc's own file list, every
playlist entry must have its clip, and every video packet must be intact.

## Tray app for Windows

![The window: one row per drive with lock, place, disc and a Restart button](tray/window.png)

Windows and programs in Windows can grab a drive the moment it connects. The tray app shows whether Windows is locked out of each drive, sends drives to
Linux or gives them to Windows, and restarts one drive or the whole USB sharing. It warns before it breaks off a rip. The picture shows made-up drives and
discs. How it works and how to install it: [tray/README.md](tray/README.md).

## Not tested

- **`setup.ps1`** has not been run for real, on any PC: not the installation of WSL, usbipd-win and Docker, not the hand-over, not `-Undo`. Its decisions, the
  order of its steps, the dry run and the search for drives are tested with made-up PCs and drives (`tests/setup.ps1`).
- **Restart of a drive that hangs in Linux:** done once for real, started by a person. That the scripts notice it and ask by themselves is only simulated.
- **Drives plugged in later:** naming them and starting their ripper is only simulated.
- **Finished discs in a Windows folder** (`/mnt/c/...`): ours go elsewhere. Every copy is read back and compared there too.
- **Windows 10** and ARM: not tried; ARM is refused.

These parts pass the simulated tests in `tests/`, or are only written, and have **not** been run for real:

- **Data tracks:** tried on one real CD, with one data track after 20 songs. All 20 songs matched AccurateRip, and all 46,830 data sectors had the right
  checksum in two reads. CDs with the data first, several data tracks, or Mode 2 (XA) data have not been tried.
- **`disc-info.json`:** the file list of the data track was read from that CD. The questions to the drive have not run on a real disc.
- **This public version of the CD scripts:** the same steps as ours, but put together differently (programs built into the image, `cdcheck.py` instead of
  our database). It has not ripped a real disc.
- **A disk in an old drive's port** being let go again: only simulated.
- **Tray app:** see the list in [tray/README.md](tray/README.md#not-tested).

## Good to know

- `/dev/srN` numbers change each time drives are attached. The scripts know a drive by the ID it reports (its serial
  number), so it can move to another port. `drives.tab` holds these IDs: leave it out when you post your setup somewhere.
- Two drives that report the same ID, or none, cannot be told apart. Only one of them is used, and `install.sh` says so.
- `python3 ~/dvdrip/lx/speed.py sr1` shows a drive's maximum and current speed.
- Rip again without opening the tray: `touch ~/dvdrip/st/drive1.poke`. To rip a finished disc again, delete its line in `~/dvdrip/ripped.txt`.
- Leave one port to Windows: `touch ~/dvdrip/noattach_5-1` (the number from `usbipd list`).
- Pause everything: `touch ~/dvdrip/STOP`. Running rips finish first. Delete the file to go on.
- **Give the drives back to Windows:** `touch ~/dvdrip/noattach`, wait for the rips to end, then run `setup.ps1 -Undo`.
- The containers run as your own user, not as root and not in privileged mode, and get only the device files of their own drive (`/dev/srX`, and `/dev/sgY` for MakeMKV) and the group that owns them (`cdrom`, 24, on Ubuntu).
- MakeMKV's container has network access, because MakeMKV downloads its own data files. `MKVNET=none` turns that off.
- Some copy-protected DVDs open but fail with `Backup failed` when copying starts. We have no solution for those.

## Problems

| You see | Do this |
|---|---|
| `Device busy (exported)` when attaching | Close MakeMKV in Windows: the drive is then attached by itself. If not, see [Restarting usbipd](#restarting-usbipd) |
| All drives leave Linux at once | The usbipd service crashed, see above. As administrator: `Restart-Service usbipd`. See [Restarting usbipd](#restarting-usbipd) |
| `usbipd attach` hangs | Restart the usbipd service, then attach one drive at a time |
| A drive does not attach, others do | Count the USB 2 and USB 3 places, see "How many drives" |
| One drive is missing or stuck | Restarting the usbipd service can free it, but see [the next section](#restarting-usbipd) first |
| `HOLD` in `lx.log` | Not enough free disk space or memory; it goes on by itself |

### Restarting usbipd

`Restart-Service usbipd` (as administrator) breaks off every running rip, so do it when nothing is ripping. It is also not harmless: on 2026-12-23 one such
restart left 8 of our 16 drives stuck. Windows then shows a "VBoxUSB" device on the drive's port, and `usbipd list` does not show the drive. Restarting only
that device freed 7 of the 8, and a second full restart freed the last one. After that restart the service did not start by itself: check it with
`Get-Service usbipd` and start it again if needed. The [tray app](tray/README.md) is made to do these repairs for you.
A later full restart, with the drives idle, left none stuck.

It also disconnects every other USB device that WSL has through usbipd, for example a disk. Unmount that first.

By hand, as administrator, find the `VID_80EE&PID_CAFE` device of the stuck
drive with the first command. Drives that work in Linux have such a device too, so compare its last part with what `usbipd state` lists:

```powershell
pnputil /enum-devices /connected /class USB
```

```powershell
pnputil /restart-device "USB\VID_80EE&PID_CAFE\..."
```

## Files

| File | Purpose |
|---|---|
| `setup.ps1` | **Start here.** Windows: sets up everything, checks it, undoes it |
| `install.sh` | The Linux half: programs, images, drives, rippers |
| `status.sh` | One line per drive |
| `lxwatch.sh` | One drive: wait, rip, check, eject, retry |
| `handoff.sh` | Names, copies, list of finished discs, alerts. **Change this one to fit your own setup** |
| `mkv.sh`, `cd.sh` | Start the MakeMKV or cyanrip container with one drive |
| `cdjob.sh`, `Dockerfile.cyanrip` | Inside the CD container: rip, read again, copy data tracks. The image builds the three C programs |
| `arpress.c`, `mcfast.c`, `cdraw.c` | Other pressings in AccurateRip; loaded into cyanrip for speed and the gap before a data track; raw copy of a data track |
| `cdinfo.py` | What a CD says about itself, and the file list of a data track |
| `cdcheck.py`, `lxcd.py`, `offsets.txt` | CD disc IDs, verdict, table of contents, read offsets |
| `bdfs.py` | Reads the Blu-ray file system, checks the rip and the finished image |
| `linid.py`, `lxcheck.sh`, `vobcheck.py`, `linreread.py`, `protdetect.py` | DVD fingerprint, unread sectors, reading them again, telling damage from copy protection |
| `lxattach.sh`, `lxmap.sh`, `lxid.py`, `speed.py` | Attach drives that dropped out, find `srN` by drive ID, read that ID, drive speed |
| `lxnew.sh` | Names a new drive and starts its ripper |
| `lxundo.sh` | Stops the rippers, for `setup.ps1 -Undo` |
| `lxmetrics.sh` | Records the speed of every drive |
| `lxstat.sh` | State of every drive for programs |
| `tray/` | Windows tray app and lock-out, with its own tests |
| `tests/run.sh`, `tests/setup.ps1` | Tests with simulated drives, about 3 minutes; tests of the installer, in Windows |

`lxwatch.sh`, `cdjob.sh`, `bdfs.py` and the DVD checks are what we run every day. `install.sh`, `setup.ps1`, `handoff.sh` and `cdcheck.py`
replace our own server parts. They pass the tests here but have not yet been through a full install on another PC.

### Building the C programs

`install.sh` does it: the image is built from `Dockerfile.cyanrip`. No binaries are in this repo. By hand:

```bash
gcc -O2 -static -o arpress arpress.c
gcc -O2 -static -o cdraw cdraw.c
gcc -O2 -shared -fPIC -o mcfast.so mcfast.c -ldl
```

## License

MIT for these scripts. MakeMKV, cyanrip and usbipd-win have their own licenses and are not included.
