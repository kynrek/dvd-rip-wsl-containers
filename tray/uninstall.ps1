# uninstall.ps1 (administrator) : no lock-out and no tray app any more. Locked drives are shared with Linux the normal way again; drives given to Windows stay there.
# A locked drive that is in Linux at this moment is left alone (it may be ripping): run this again when it is free. The program folder stays (log).
foreach ($n in 'OpticalToLinux', 'OpticalTray') { Stop-ScheduledTask $n -ErrorAction SilentlyContinue; Unregister-ScheduledTask $n -Confirm:$false -ErrorAction SilentlyContinue }
Get-Process OpticalTray -ErrorAction SilentlyContinue | Where-Object Path -eq 'C:\Program Files\OpticalToLinux\OpticalTray.exe' | Stop-Process -Force
$u = 'C:\Program Files\usbipd-win\usbipd.exe'
foreach ($x in (& $u state | ConvertFrom-Json).Devices | Where-Object { $_.BusId -and $_.IsForced }) {
  if ($x.ClientIPAddress) { "Left locked, it is in Linux now: $($x.BusId)"; continue }
  & $u unbind --busid $x.BusId; & $u bind --busid $x.BusId }
Remove-Item -Recurse -Force 'C:\ProgramData\OpticalToLinux' -ErrorAction SilentlyContinue
