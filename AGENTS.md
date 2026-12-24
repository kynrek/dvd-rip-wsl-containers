# Instructions for an AI agent setting this up

Goal: every USB optical drive of a Windows 11 PC runs in its own Linux container, and a disc put in any drive is ripped, checked and ejected.
Read README.md first. Work through the steps in order and check each one before the next.

## Rules

- **Never show the MakeMKV key**: not in replies, logs, command lines or git. Let the user put it in a text file and pass `-KeyFile`, or let them type it
  when `setup.ps1` asks.
- Ask the user before installing software, restarting Windows, running `wsl --shutdown` (it stops everything in WSL), or using an unsigned usbipd build.
- Steps marked **admin** need an administrator PowerShell. If you do not have one, give the user the exact command.
- Never delete rips, `ripped.txt` or `st/` to "fix" something. A disc that stays in its drive is the normal answer to a problem, not a fault.
- Do not change a drive's speed or run anything else on `/dev/srN` while it is ripping.
- Do not run MakeMKV in Windows: it holds every drive open.

## 1. Look (changes nothing)

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1 -Check
powershell -ExecutionPolicy Bypass -File .\setup.ps1 -WhatIf
```

The first lists the drives and what works already, the second every step it would take. Tell the user when:
- a drive is internal (SATA): it cannot be used
- there are more than 8 USB 2 or 8 USB 3 drives (they will not all attach)
- usbipd-win is 5.3.0 or older and there will be many drives (README, "usbipd-win 5.3.0")

## 2. Set up

Let the user run it, in a window they can type in. It asks questions, Windows shows administrator prompts, and Linux asks for passwords:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

**Do not use `-Yes` or `-AcceptMakeMKV` on your own.** `-Yes` hands over every USB optical drive, and Windows cannot use them afterwards. Read the list of drives
to the user and ask first; accepting MakeMKV's licence is the user's decision too. If it says to restart Windows, the user restarts and runs the same command again.
When the Linux part stops with a line starting `STOP:`, do what the line says and run it again; it is safe to repeat.

## 3. Check

```bash
~/dvdrip/lx/status.sh                               # every drive: attached (srN) and "open", "empty" or "notready"
systemctl --user list-units 'dvdrip@*'              # one active unit per drive
cat /sys/devices/platform/vhci_hcd.0/status         # the 16 USB places
```

## 4. Settings

Ask the user where finished discs should go, then edit `~/dvdrip/config.env`: `DEST`, `BDDEST`, `CDDEST`, `NOTIFY`. The folders must exist and be writable.
Rename drives in the third column of `~/dvdrip/lx/drives.tab` to something the user recognises. Keep the first two columns: the first is the
drive's own ID (often its serial number), so never show or post it.
For audio CDs, every drive model needs a line in `offsets.txt`; `install.sh` names the ones that are missing. Take the number from the AccurateRip list.
Never guess it.

## 5. Prove it

Ask the user for one DVD, and one audio CD if they want music. Follow `~/dvdrip/results.log`. Done means: `CLEAN` in that log, the tray opened by itself, and
the file is in its folder. For a CD, `rip.json` in the album folder says `"verdict": "clean"`. Start with one disc, then fill the other drives.

When you report on a disc, keep two things apart: is the saved copy complete, and did the disc itself read without errors.

## When something is wrong

| Look at | For |
|---|---|
| `~/dvdrip/lx/status.sh` | state per drive; `gone` = not attached, `hold` = no space or memory, `left` = finished or failed, disc still in the drive |
| `~/dvdrip/results.log` | results and alerts |
| `~/dvdrip/lx.log` | every step per drive, with the reason of a failure |
| `~/dvdrip/log/NAME.log` | MakeMKV's own messages |
| `~/dvdrip/st/NAME.dock` | errors from starting a container |
| `journalctl --user -u 'dvdrip@*'` | the watchers themselves |

Failure kinds in `lx.log`: `read` = the disc in that drive. `usb`, `massusb`, `hang`, `disk`, `net`, `other` = not the disc, tried again by itself.
`drive` = the drive reported a timeout. `protect` = copy protection MakeMKV cannot copy. Known problems and what to do are in the README.

## Changing the code

- `handoff.sh` is the place to connect another library, database or alert system. Its header describes every command and answer.
- Run `tests/run.sh` in Linux and `tests/setup.ps1` in Windows after every change. They use simulated drives and need no key.
- `~/dvdrip/lx` is a copy: run `install.sh` again to install a change. Containers that are ripping go on, and the watchers pick them up.
