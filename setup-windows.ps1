# setup-windows.ps1 : hand every USB optical drive over to Linux (WSL 2). Run in PowerShell AS ADMINISTRATOR. Safe to run again.
#   .\setup-windows.ps1 -Check     only look: what is installed, which optical drives there are (no administrator needed)
#   .\setup-windows.ps1 -Install   also install WSL (Ubuntu) and usbipd-win when they are missing
#   .\setup-windows.ps1            share the drives with usbipd; install.sh in WSL then attaches them
#   .\setup-windows.ps1 -Undo      give the drives back to Windows
# Sharing is needed once per drive and USB port. Attaching needs no administrator rights and is done from WSL.
param([switch]$Check, [switch]$Install, [switch]$Undo)
$ErrorActionPreference = 'Stop'
$u = "$env:ProgramFiles\usbipd-win\usbipd.exe"
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators')
if (-not $admin -and -not $Check) { throw 'Run this in PowerShell as administrator (or use -Check to only look).' }

$env:WSL_UTF8 = 1
$distros = try { @(wsl.exe --list --quiet 2>$null | Where-Object { $_ -and $_ -notmatch 'docker-desktop' }) } catch { @() }
if (-not $distros) {
  if ($Install) { wsl.exe --install -d Ubuntu --no-launch; 'WSL was installed. Restart Windows, start "Ubuntu" once to make your user, then run this again.' }
  else { 'WSL has no Linux distribution yet. Run this with -Install, or: wsl --install -d Ubuntu' }
}
if (-not (Test-Path $u)) {
  if ($Install) { winget.exe install --exact --id dorssel.usbipd-win --accept-package-agreements --accept-source-agreements }
  if (-not (Test-Path $u)) { 'usbipd-win is not installed: run this with -Install, or see https://github.com/dorssel/usbipd-win/releases'; return }
}
$v = (& $u --version) -replace '\+.*'; "usbipd-win $v"
if ($v -match '^(\d+\.\d+\.\d+)' -and [version]$Matches[1] -le [version]'5.3.0') { Write-Warning 'usbipd-win 5.3.0 crashed with 14 drives reading at once. See "usbipd-win 5.3.0" in the README before you use many drives.' }
if (Get-Process makemkv, makemkvcon, makemkvcon64 -ErrorAction SilentlyContinue) { Write-Warning 'MakeMKV is running in Windows. It holds every optical drive open: close it before the drives are attached.' }

$usb = @((& $u state | ConvertFrom-Json).Devices | Where-Object BusId)
if ($Undo) {
  # Only devices that are optical drives: those attached to WSL are recognised by the list this script keeps
  $list = "$env:ProgramData\dvdrip-drives.txt"
  $mine = if (Test-Path $list) { Get-Content $list } else { @() }
  foreach ($d in $usb | Where-Object { $_.PersistedGuid -and $mine -contains $_.BusId }) {
    if ($d.ClientIPAddress) { & $u detach --busid $d.BusId }
    & $u unbind --busid $d.BusId; "$($d.BusId)  given back to Windows: $($d.Description)"
  }
  'Stop the watchers in WSL too:  systemctl --user disable --now dvdrip-attach.timer ''dvdrip@*'''
  return
}

$found = @()
foreach ($cd in Get-PnpDevice -Class CDROM -PresentOnly -ErrorAction SilentlyContinue) {
  # walk up from the CD-ROM device to the USB device it sits on
  $id = $cd.InstanceId; $dev = $null
  while ($id -and -not $dev) {
    $dev = $usb | Where-Object InstanceId -eq $id
    if (-not $dev) { $id = (Get-PnpDeviceProperty -InstanceId $id -KeyName DEVPKEY_Device_Parent -ErrorAction SilentlyContinue).Data }
  }
  if (-not $dev) { "skipped, not on USB: $($cd.FriendlyName)"; continue }
  $found += $dev.BusId
  if ($Check) { "$($dev.BusId)  $($cd.FriendlyName)  $(if ($dev.PersistedGuid) { 'shared' } else { 'NOT shared yet' })"; continue }
  if (-not $dev.PersistedGuid) { & $u bind --busid $dev.BusId; if ($LASTEXITCODE) { Write-Warning "$($dev.BusId) could not be shared"; continue } }
  "$($dev.BusId)  shared  $($cd.FriendlyName)"
}
$att = @($usb | Where-Object ClientIPAddress)
"$($found.Count) optical drives seen in Windows, $($att.Count) USB devices attached to Linux already"
if ($found.Count + $att.Count -gt 16) { Write-Warning 'The WSL kernel has 16 USB places: 8 for USB 2 and 8 for USB 3 devices. The rest will not attach.' }
if (-not $Check -and $found) {
  $list = "$env:ProgramData\dvdrip-drives.txt"
  @(if (Test-Path $list) { Get-Content $list }) + $found | Sort-Object -Unique | Set-Content $list
  'Next, in WSL: ./install.sh'
}
