# Tray app: keep Windows out of the optical drives

![The window with made-up drives and discs](window.png)

When a drive connects, Windows or a program in Windows can open it before Linux gets it. This folder has two parts that stop that:

- **`optical-to-linux.ps1`**, a service task (SYSTEM). It shares every USB optical drive *by force* with usbipd as soon as it appears, so Windows cannot use
  it. Linux then takes it by itself (`lxattach.sh`, every 3 seconds). It locks only devices behind which Windows sees optical drives and nothing else.
  Disks, sticks, keyboards and hubs are left alone.
- **`OpticalTray.exe`**, an icon beside the clock: a CD with a padlock. It has no administrator rights. It shows the state and writes your wishes to a small
  file that the service checks and carries out.

| Icon | Means |
|---|---|
| Green, closed | Windows is locked out |
| Amber, closed | Locked out of some drives |
| Red, open | The lock-out is off |
| Grey, `!` | The service is not running |

## What you can do

- Turn the lock-out on or off for all drives.
- Tick drives, then **Send to Linux and lock Windows out** or **Give to Windows**.
- **Restart** on a row, for a drive that is stuck. Only that drive leaves the USB sharing and comes back. You can restart several: requests that arrive
  together are done at the same time.
- **Restart USB sharing** restarts the usbipd service. All drives leave Linux and come back. So does every other USB device that WSL has through usbipd, for
  example a disk: unmount it first. The app does not warn about those.

When a drive is ripping, the app names the disc and asks before it breaks off the work. You can force it; that disc then has to be done again.

### What it does without asking

A full restart can leave drives hanging in the USB sharing: usbipd does not list them, and neither Windows nor Linux has them.

1. **The service repairs drives that hang**, all at the same time: after 8 seconds, and up to two more rounds. The first round restarts the placeholder
   device on the drive's port. If that does not help, it removes the placeholder and lets Windows look at the port again.
2. **The service starts usbipd when it is not running.** A start that fails is tried up to 5 more times. If you want usbipd to stay stopped, set the
   service to "Disabled" or run `uninstall.ps1`.
3. **The app restarts the USB sharing by itself** when a drive still hangs after the repairs. It does this only when no drive is working or holds a disc,
   what every drive does is known, and no other USB device is in Linux through usbipd. At most once every 10 minutes.
4. **Linux asks for a restart of one drive that stopped answering.** Windows then still says the drive is in Linux, but Linux shows no drive. After 60 seconds
   `lxattach.sh` asks the service to restart that drive only, at most 3 times, 5 minutes apart, until the drive is seen again. Devices that were never seen as an
   optical drive are left alone. Without this service nothing is asked.

## Install

`setup.ps1` in the main folder does all of this, and asks first which drives you want to hand over. By hand: usbipd-win and `~/dvdrip` in WSL must be there.
**Installed by hand, the lock-out takes every USB optical drive of the PC at once.** Build the app with the C# compiler that is part of Windows. No binaries
are in this repo.

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

```powershell
powershell -ExecutionPolicy Bypass -File .\test.ps1
```

Then, **as administrator**:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Build again after every change; `install.ps1` can be run over an older version.

It copies the files to `C:\Program Files\OpticalToLinux`, which only administrators can change, and starts two tasks: `OpticalToLinux` at startup and
`OpticalTray` when you sign in. The wish file is in `C:\ProgramData\OpticalToLinux`. `uninstall.ps1`, also as administrator, removes the tasks and the wish
folder. A locked drive that is in Linux at that moment stays locked: run it again when the drive is free. The program folder stays, because of the log.

`test.ps1` checks the decisions with made-up devices and changes nothing. Its last tests look at your real USB devices, read only. They need at least one
drive that is shared with usbipd. The tests of the app itself need `build.ps1` first.

To draw the window with your own made-up data: `OpticalTray.exe --shot out.png --test FOLDER` (`state.json`, `linux.txt`, `status.json`, `wish.txt`).

## Safety

- The wish file counts as untrusted. Every line must have exactly the right form, else the lock-out stays on. It can only move or restart optical drives.
- Restart requests are valid for 60 seconds, and the USB sharing restarts at most once a minute.
- A device that Linux finds to be a disk, for example a disk dock in an old drive's port, is given back to Windows.
- Restarting one drive touches only the device on that drive's own port, never a hub and never another device.
- `C:\Program Files\OpticalToLinux` and `C:\ProgramData\OpticalToLinux` have files with the IDs of your drives. Do not post them.

## Not tested

Used with real drives, on one Windows 11 PC with 16 drives:

- The lock-out: a drive was locked when it reconnected, and Linux had it about 3 seconds later.
- **Restart** on a row: it freed 7 of 8 stuck drives. The eighth stayed stuck, also after its placeholder was removed.
- **Restart USB sharing**: the first one left 8 of 16 drives stuck. A later one freed the eighth drive, but the usbipd service did not start again by
  itself. A second request started it, and all 16 drives came back.
- **Restart USB sharing, this version**, with 16 idle drives: all were in Linux after 16 seconds. Before, one after another, it took over a minute. One
  attach failed and was tried again by itself. No drive hung that time.

- **Restart of a drive that hung inside Linux**: one Blu-ray drive was back after about 20 seconds. A person started that restart; that Linux asks for it by
  itself is only simulated.

**Only tested with made-up devices:** everything under "What it does without asking", restarting several drives together, giving a drive to Windows,
turning the lock-out off, and handing a disk back to Windows. `uninstall.ps1` has not been run at all.

This public copy differs from ours in its folders, and in one check: it does not restart the USB sharing by itself while another USB device is in Linux. It was built and tested here, but not installed.
