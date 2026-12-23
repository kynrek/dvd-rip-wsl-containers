# setup-windows.ps1 : share every USB optical drive with usbipd (run once, in PowerShell as administrator).
# Only shares ("binds") the drives. install.sh in WSL attaches them. Undo: usbipd detach --all ; usbipd unbind --all
#Requires -RunAsAdministrator
$u = "$env:ProgramFiles\usbipd-win\usbipd.exe"
if (-not (Test-Path $u)) { throw 'usbipd-win is not installed: https://github.com/dorssel/usbipd-win/releases' }
$usb = (& $u state | ConvertFrom-Json).Devices | Where-Object BusId
foreach ($cd in Get-PnpDevice -Class CDROM -PresentOnly) {
  # walk up from the CD-ROM device to the USB device it sits on
  $id = $cd.InstanceId; $dev = $null
  while ($id -and -not $dev) {
    $dev = $usb | Where-Object InstanceId -eq $id
    if (-not $dev) { $id = (Get-PnpDeviceProperty -InstanceId $id -KeyName DEVPKEY_Device_Parent -ErrorAction SilentlyContinue).Data }
  }
  if (-not $dev) { "skipped (not USB): $($cd.FriendlyName)"; continue }
  & $u bind --busid $dev.BusId
  "$($dev.BusId)  $($cd.FriendlyName)"
}
