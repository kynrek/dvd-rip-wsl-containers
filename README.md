# Rip many DVDs at once on Windows, with one Linux container per drive

MakeMKV opens every optical drive in the PC, even when it rips only one. With many USB drives on Windows, each new rip made
our other rips pause. Here every drive is passed to WSL 2 with [usbipd-win](https://github.com/dorssel/usbipd-win) and gets
its own [MakeMKV container](https://github.com/jlesage/docker-makemkv) that can see only that drive.

Each drive then works on its own: put a disc in, it is ripped to a decrypted ISO, checked for blank (unread) video sectors, and
**the tray opens only after a rip without errors**. A disc with problems stays in the drive.

Only rip discs you own, and check what the law allows where you live.

## What we saw

One Windows 11 PC, 15 USB drives, DVDs. Different discs were used before and after, so treat this as a rough comparison.

| Drive | Windows, MB/s | Linux containers, MB/s |
|---|---|---|
| Pioneer DVR-S21, and LG GH24NSC0 with Pioneer firmware | 3.1 to 6.9 | 11 to 14 |
| HP GH60L (slim) | about 5 | 11 |
| Sony DRU-820A | 5.3 | 10 |
| LG GP65NB60 (slim) | 3 to 4 | 3 to 4 (the drive's own limit) |

The Windows column is the average of whole rips. The Linux column was measured over 40 seconds with 14 rips running.

## You need

- Windows 11 with WSL 2 (Ubuntu), systemd on, and Docker working inside WSL
- USB optical drives. Internal SATA drives cannot be passed through.
- A MakeMKV key
- Free space in WSL: about 10 GB per drive in use. A drive waits when less than 130 GB is free (`NEEDGB` in `lxwatch.sh`).
- **usbipd-win newer than 5.3.0**, see the next section

## Read this first: usbipd-win 5.3.0 crashes under this load

With 14 rips running, the 5.3.0 service crashed after 11 minutes and every drive left Linux at once. The message in the Windows
event log is `'overlapped' has already been freed`. The fix ([pull request 1541](https://github.com/dorssel/usbipd-win/pull/1541))
was merged on 2026-11-19, but was not in an official release on 2026-12-23.

If the [releases page](https://github.com/dorssel/usbipd-win/releases) has something newer than 5.3.0, use that. If not, the
project's own builds have the fix: Actions, "Build", a run on `master` after 2026-11-19, artifact `usbipd-win_..._x64.msi`
(you must be signed in to GitHub). Those are unsigned test builds. We use 5.3.1 from the run of 2026-12-19.

## Install

1. Install usbipd-win. Close MakeMKV in Windows: it holds all drives open, and Windows then refuses to hand them over
   (`Device busy (exported)`).
2. In PowerShell **as administrator**, from this folder. This is needed once per drive and USB port:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\setup-windows.ps1
   ```
3. In WSL, from a clone of this repo:
   ```bash
   ./install.sh
   ```
   It asks for your MakeMKV key, attaches the drives, lists them in `~/dvdrip/lx/drives.tab` and starts one watcher per drive.
   You can change the descriptions in `drives.tab`. Leave the names in the second column as they are.
4. Optional: set a folder for finished images and an alert command in `~/dvdrip/config.env`.

Then put discs in. `tail -f ~/dvdrip/results.log` shows the results and `~/dvdrip/lx.log` the details per drive.

## What happens to a disc

| Result | What it does |
|---|---|
| Clean | Tray opens. With `DEST` set, the image is copied, read back, compared by MD5, and only then deleted from WSL |
| Read error | Disc stays in the drive, partial image deleted, alert |
| Blank sectors in the video | Read again from the disc. Real data is patched in; if any stay unread, the disc stays in the drive |
| No progress for 10 minutes | Only that container is ended, and the rip is tried again (3 times) |
| Drive drops off USB | Not counted against the disc. The drive is attached again within about a minute, and the disc is ripped again |
| Already ripped | Recognised by its IFO files, tray opens |

## Useful to know

- **Slow after being used in Windows:** our Pioneers were left at 5.5 MB/s, a quarter to a third of their speed. The watcher sets
  full speed for each disc. By hand: `eject -x 0 /dev/sr1`. `python3 speed.py sr1` shows the maximum and current speed. Set it
  before a rip: one of our drives timed out at about the moment we changed it during a rip.
- `/dev/srN` numbers change each time drives are attached. The scripts identify a drive by its Windows USB port, so keep each
  drive on its port.
- WSL only runs while something uses it. The scripts turn on systemd lingering, but Windows can still shut WSL down.
- Stop everything: `touch ~/dvdrip/STOP`. Running rips finish first. Delete the file to go on.
- Give the drives back to Windows: `touch ~/dvdrip/noattach`, wait for the rips to end, then `usbipd detach --all`.
- Some copy-protected discs scan fine but fail with `Backup failed` when copying starts. We have one such disc and no solution yet.
- Audio CDs are not ripped.

## Files

| File | Purpose |
|---|---|
| `setup-windows.ps1` | Shares all USB optical drives with usbipd |
| `install.sh` | Sets up WSL and starts the watchers |
| `lxwatch.sh` | One drive: wait, rip, check, eject, retry |
| `mkv.sh` | Starts MakeMKV in a container with one drive and no network |
| `lxattach.sh` | Every minute: attaches drives that dropped out |
| `lxmap.sh` | Finds the `srN` and `sgN` of each USB port |
| `lxcheck.sh`, `vobcheck.py`, `linreread.py`, `protdetect.py` | Find blank sectors, read them again, tell damage from copy protection |
| `linid.py` | Fingerprint of a disc or image |
| `handoff.sh` | Names, copying, list of finished discs, alerts. Change this one to fit your own setup |
| `tests/run.sh` | Tests with simulated drives |

These are our working scripts with our own server parts replaced by `handoff.sh`. `lxwatch.sh` and the checks are what we run.
`install.sh`, `setup-windows.ps1` and `handoff.sh` were written for this repo and have had less use.

## License

MIT
