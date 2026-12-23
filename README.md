# Rip DVDs, Blu-rays and audio CDs on many drives at once: one Linux container per drive on Windows

Each USB optical drive is handed from Windows to WSL 2 and gets its own container that can see only that drive. Put a disc in any drive:

- **DVD:** decrypted ISO made with MakeMKV, then checked for unread video sectors
- **Blu-ray:** decrypted copy made with MakeMKV, checked file by file against the disc, saved as an image or a folder
- **Audio CD:** FLAC made with [cyanrip](https://github.com/cyanreg/cyanrip), every track compared with AccurateRip

**The tray opens only after a rip without errors.** A disc with problems stays in its drive.

Only rip discs you own, and check what the law allows where you live.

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
| 1 | LG GP60NB50, slim | yes | - | not finished yet |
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

Internal SATA drives cannot be handed over. Put them on a USB adapter.

## usbipd-win 5.3.0 crashes under this load

With 14 rips running, the 5.3.0 service crashed after 11 minutes and every drive left Linux at once. The Windows event log says
`'overlapped' has already been freed`. The fix ([pull request 1541](https://github.com/dorssel/usbipd-win/pull/1541)) was merged on 2026-11-19,
but 5.3.0 was still the newest release on 2026-12-23.

If the [releases page](https://github.com/dorssel/usbipd-win/releases) has something newer, use that. If not, the project's own builds have the
fix: Actions, "Build", a run on `master` after 2026-11-19, artifact `usbipd-win_..._x64.msi` (you must be signed in to GitHub). Those are
unsigned test builds. We use 5.3.1 from the run of 2026-12-19.

## Install

You need Windows 11, USB optical drives, and a MakeMKV key for DVDs and Blu-rays. Plan 130 GB of free space inside WSL: below that, new rips wait
(`NEEDGB` in `lxwatch.sh`). A Blu-ray needs its own size on top.

**1. Hand the drives to Linux.** In PowerShell **as administrator**, from a copy of this repo:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup-windows.ps1 -Install
```

This installs WSL (Ubuntu) and usbipd-win if they are missing, and shares every USB optical drive. If it installed WSL, restart Windows, start
"Ubuntu" once to make your user, and run it again. Close MakeMKV in Windows first: it holds all drives open. `-Check` only looks.

Sharing is needed once per drive and USB port. From then on Linux takes the drives by itself, also after a restart or replug. Windows no longer
sees a drive while Linux has it.

**2. Set up Linux.** In Ubuntu, from a clone made inside WSL (not under `/mnt/c`):

```bash
git clone https://github.com/kynrek/dvd-rip-wsl-containers
cd dvd-rip-wsl-containers
./install.sh
```

It installs Docker and a few tools, asks for your MakeMKV key (or takes `--key-file FILE`), builds the CD image, attaches the drives, and starts one
watcher per drive. You can run it again any time; it keeps your settings and adds new drives.

**3. Optional:** set where finished discs go, and a command for alerts, in `~/dvdrip/config.env`.

**4. Keep WSL running.** Windows can shut WSL down when no window is open. Put this in `%USERPROFILE%\.wslconfig`, then run `wsl --shutdown` once:

```ini
[wsl2]
vmIdleTimeout=-1
[general]
instanceIdleTimeout=-1
```

Put discs in. `~/dvdrip/lx/status.sh` shows what every drive is doing.

## Where things end up

| Disc | Default folder | Setting |
|---|---|---|
| DVD | `~/dvdrip/out/NAME` (an ISO without extension), or `DEST/NAME.iso` | `DEST` |
| Blu-ray | `~/dvdrip/bluray/NAME.iso` or a `BDMV` folder | `BDDEST`, `BD_FORMAT` |
| Audio CD | `~/dvdrip/music/ARTIST - ALBUM [ID]` with FLAC, cue sheet, log and `rip.json` | `CDDEST`, `CD_MODE` |
| Audio CD that is not clean | `~/dvdrip/notclean` | |

Every copy is read back and compared by MD5 before the original is deleted. Results are in `~/dvdrip/results.log`, details per drive in `~/dvdrip/lx.log`.

## What happens to a disc

| Result | What it does |
|---|---|
| Clean | Tray opens |
| Read error | One more read at low speed. If that fails too, the disc stays in the drive and you get an alert |
| DVD with blank video sectors | Read again from the disc. Real data is patched in. If any stay unread, the disc stays in the drive |
| No progress (10 minutes, 30 for CDs) | Only that container is ended, and the rip is tried again, 3 times in all |
| Drive drops off USB | Not held against the disc. The drive is attached again within about a minute |
| Already ripped | Recognised by its contents, tray opens |

### Audio CDs

- If AccurateRip knows the disc, each track is read once. Tracks that do not match are read again until two reads agree. `CD_MODE=twice` reads
  everything twice. For one of our CDs, reading once took 17 minutes instead of 34.
- Your CD can be another pressing than the one in the database: the same audio, shifted by a fixed number of samples. `arpress` looks for one shift
  that fits all tracks. The audio itself is never changed.
- Discs AccurateRip does not know count as clean when every track gives the same result twice.
- Each drive model needs its **read offset**. Ours are in `offsets.txt`; add yours to `~/dvdrip/offsets.txt` from the
  [AccurateRip list](http://www.accuraterip.com/driveoffsets.htm).
- Names come from MusicBrainz. Unknown discs are ripped as "Unknown CD". Data tracks on a CD are not saved.

### Blu-rays

MakeMKV must support your drive (see the LibreDrive section of the MakeMKV forum). The copy is checked against the disc's own file list, every
playlist entry must have its clip, and every video packet must be intact.

## Good to know

- `/dev/srN` numbers change each time drives are attached. The scripts know a drive by its Windows USB port, so keep each drive on its port.
- `python3 ~/dvdrip/lx/speed.py sr1` shows a drive's maximum and current speed.
- Rip again without opening the tray: `touch ~/dvdrip/st/drive1.poke`. To rip a finished disc again, delete its line in `~/dvdrip/ripped.txt`.
- Pause everything: `touch ~/dvdrip/STOP`. Running rips finish first. Delete the file to go on.
- **Give the drives back to Windows:** `touch ~/dvdrip/noattach`, wait for the rips to end, then run `setup-windows.ps1 -Undo` as administrator.
- MakeMKV's container has network access, because MakeMKV downloads its own data files. `MKVNET=none` turns that off.
- Some copy-protected DVDs open but fail with `Backup failed` when copying starts. We have no solution for those.

## Problems

| You see | Do this |
|---|---|
| `Device busy (exported)` when attaching | Close MakeMKV in Windows, then unplug the drive and plug it back in |
| All drives leave Linux at once | The usbipd service crashed, see above. As administrator: `Restart-Service usbipd`. The drives come back by themselves |
| `usbipd attach` hangs | Restart the usbipd service, then attach one drive at a time |
| A drive does not attach, others do | Count the USB 2 and USB 3 places, see "How many drives" |
| A drive keeps dropping off | Other cable, other port, or a powered hub |
| `HOLD` in `lx.log` | Not enough free disk space or memory; it goes on by itself |

## Files

| File | Purpose |
|---|---|
| `setup-windows.ps1` | Windows: shares the drives, checks versions, gives them back |
| `install.sh` | Linux: installs, attaches the drives, starts the watchers |
| `status.sh` | One line per drive |
| `lxwatch.sh` | One drive: wait, rip, check, eject, retry |
| `handoff.sh` | Names, copies, list of finished discs, alerts. **Change this one to fit your own setup** |
| `mkv.sh`, `cd.sh` | Start the MakeMKV or cyanrip container with one drive |
| `cdjob.sh`, `arpress.c`, `Dockerfile.cyanrip` | Inside the CD container: rip, read again, look for another pressing |
| `cdcheck.py`, `lxcd.py`, `offsets.txt` | CD disc IDs, verdict, table of contents, read offsets |
| `bdfs.py` | Reads the Blu-ray file system, checks the rip and the finished image |
| `linid.py`, `lxcheck.sh`, `vobcheck.py`, `linreread.py`, `protdetect.py` | DVD fingerprint, unread sectors, reading them again, telling damage from copy protection |
| `lxattach.sh`, `lxmap.sh`, `speed.py` | Attach drives that dropped out, find `srN` by USB port, drive speed |
| `tests/run.sh` | Tests with simulated drives, about 3 minutes |

`lxwatch.sh`, `cdjob.sh`, `bdfs.py` and the DVD checks are what we run every day. `install.sh`, `setup-windows.ps1`, `handoff.sh` and `cdcheck.py`
replace our own server parts. They pass the tests here but have not yet been through a full install on another PC.

## License

MIT for these scripts. MakeMKV, cyanrip and usbipd-win have their own licenses and are not included.
