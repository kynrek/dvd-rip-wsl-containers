# setup.ps1 : one script that sets up everything. Run it as your normal user, in Windows PowerShell, from a copy of this repo. Safe to run again: it goes on where it stopped.
#   powershell -ExecutionPolicy Bypass -File .\setup.ps1              set up, step by step; asks before it installs something or hands over a drive
#   ... -WhatIf        show every step, change nothing
#   ... -Check         only look: this PC, its optical drives, and what works
#   ... -Undo          stop the rippers and give the drives back to Windows
#   ... -Distro NAME   use this Linux      -Output D:\Rips  folder for finished discs      -KeyFile C:\key.txt  file with your MakeMKV key
#   ... -NoTray        without the tray app and the lock-out; drives you plug in later must then be shared by running this again
#   ... -Yes           say yes to every question, also to handing over ALL USB optical drives (not to MakeMKV's licence: -AcceptMakeMKV)
# Steps that need administrator rights open their own Windows prompt, and this script says before each one what it is for.
param([switch]$WhatIf, [switch]$Check, [switch]$Undo, [switch]$Yes, [switch]$NoTray, [switch]$AcceptMakeMKV, [string]$Distro, [string]$Output, [string]$KeyFile,
  [switch]$Library, [ValidateSet('', 'wsl', 'hand', 'undo')][string]$Elevated, [string]$Job)
$ErrorActionPreference = 'Stop'; $env:WSL_UTF8 = '1'; $here = $PSScriptRoot
$u = "$env:ProgramFiles\usbipd-win\usbipd.exe"; $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"; $wsl = "$env:SystemRoot\System32\wsl.exe"
$idForm = '^USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}\\[A-Za-z0-9&._#-]{1,100}$'

function Say([string]$s) { Write-Host $s }
function Step([string]$s) { Write-Host ''; Write-Host "== $s" -ForegroundColor Cyan }
function Warn([string]$s) { Write-Host "!  $s" -ForegroundColor Yellow }
function Read-Answer([string]$s) { Read-Host $s }
function Ask([string]$q) { if ($WhatIf) { Say "WOULD ASK: $q"; return $true }; if ($Yes) { Say "$q  yes (-Yes)"; return $true }; (Read-Answer "$q [y/N]") -match '^\s*y' }

# --- looking, changes nothing ---
function Invoke-Quiet([string]$exe, [string[]]$a) {      # -> Code, Out. For programs that ask nothing
  $ErrorActionPreference = 'Continue'; if (-not (Test-Path -LiteralPath $exe)) { return [pscustomobject]@{ Code = -1; Out = @() } }
  $o = @(& $exe @a 2>&1 | ForEach-Object { "$_" -replace "`0", '' }); [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o } }
function Invoke-Wsl([string[]]$a) { Invoke-Quiet $wsl $a }
function Get-PC { $c = Get-CimInstance Win32_ComputerSystem; $p = @(Get-CimInstance Win32_Processor)[0]
  [pscustomobject]@{ Build = [Environment]::OSVersion.Version.Build; Arch = $env:PROCESSOR_ARCHITECTURE; Virtual = [bool]($c.HypervisorPresent -or $p.VirtualizationFirmwareEnabled); FreeGB = [int]((Get-PSDrive ($env:SystemDrive[0])).Free / 1GB) } }
function Get-CdRoms {      # every optical drive Windows sees now, with the devices above it and, for a USB drive, everything on that USB device
  $letter = @{}; foreach ($d in Get-CimInstance Win32_CDROMDrive) { $letter[[string]$d.PNPDeviceID] = [string]$d.Drive }
  foreach ($cd in Get-PnpDevice -Class CDROM -PresentOnly -ErrorAction SilentlyContinue) { $up = @(); $id = $cd.InstanceId
    foreach ($i in 1..8) { $id = [string](Get-PnpDeviceProperty -InstanceId $id -KeyName DEVPKEY_Device_Parent -ErrorAction SilentlyContinue).Data; if (-not $id) { break }; $up += $id }
    $usb = Get-UsbParent $up; $kids = if ($usb) { @((Get-PnpDeviceProperty -InstanceId $usb -KeyName DEVPKEY_Device_Children -ErrorAction SilentlyContinue).Data) } else { @() }
    [pscustomobject]@{ Id = [string]$cd.InstanceId; Name = [string]$cd.FriendlyName; Letter = $letter[[string]$cd.InstanceId]; Parents = $up; Children = $kids } } }
function Get-UsbState { if (-not (Test-Path $u)) { return $null }; $r = Invoke-Quiet $u @('state'); try { , @(($r.Out -join "`n" | ConvertFrom-Json).Devices) } catch { $null } }
function Get-PastName([string]$id) {      # name of an optical drive that Windows cannot see now (it is in Linux), from Windows' own records; $null = not known as an optical drive
  $enum = 'HKLM:\SYSTEM\CurrentControlSet\Enum'; $prefix = (Get-ItemProperty -LiteralPath "$enum\$id" -ErrorAction SilentlyContinue).ParentIdPrefix
  $start = if ($prefix) { "$prefix&" } else { "$(($id -split '\\')[-1])&" }; $name = $null
  foreach ($k in Get-ChildItem "$enum\USBSTOR" -ErrorAction SilentlyContinue) { foreach ($s in $k.GetSubKeyNames()) { if (-not $s.StartsWith($start, [StringComparison]::OrdinalIgnoreCase)) { continue }
    if ($k.PSChildName -notmatch '^CdRom&Ven_(.*?)&Prod_(.*?)(&Rev_.*)?$') { return $null }; $name = "$($Matches[1]) $($Matches[2])" -replace '_', ' ' } }
  $name }
function Get-Distros { $r = Invoke-Wsl @('--list', '--verbose'); if ($r.Code) { return }
  foreach ($l in $r.Out) { if ($l -match '^\s*(\*?)\s*([A-Za-z0-9][\w.-]*)\s+.*\s([12])\s*$') { [pscustomobject]@{ Name = $Matches[2]; Default = $Matches[1] -eq '*'; Version = [int]$Matches[3] } } } }
function Get-Beat { try { $s = Get-Content "$env:ProgramFiles\OpticalToLinux\status.json" -Raw | ConvertFrom-Json; ([DateTime]::UtcNow - ([DateTime]$s.heartbeat).ToUniversalTime()).TotalSeconds } catch { $null } }

# --- which drives ---
function Get-UsbParent([string[]]$up) {      # the USB device a drive sits on; "&MI_" is one half of a combined device, the device itself is above it
  foreach ($p in $up) { if ($p -match '^USB\\VID_' -and $p -notmatch '&MI_\d\d') { return $p }; if ($p -match '^(PCI|ACPI|ROOT)\\') { return '' } }; '' }
function Get-Look([string]$s) {      # "HL-DT-ST DVDRAM GH24NSC0 USB Device" -> "LG DVD drive GH24NSC0"
  $w = @(($s -replace '\s*(USB|SCSI|ATA|CdRom)?\s*Device\s*$', '').Trim() -split '\s+'); $v = $w[0]; $rest = @($w | Select-Object -Skip 1)
  $makers = @{ 'HL-DT-ST' = 'LG'; 'PIONEER' = 'Pioneer'; 'TSSTCORP' = 'Samsung'; 'MATSHITA' = 'Panasonic'; 'SLIMTYPE' = 'Lite-On'; 'PLDS' = 'Lite-On'; 'HP' = 'HP'; 'SONY' = 'Sony'; 'OPTIARC' = 'Sony' }
  if ($makers.ContainsKey($v)) { $v = $makers[$v] }
  $kind = if ("$rest" -match 'BD|BLU') { 'Blu-ray drive' } elseif ("$rest" -match 'DVD|DRW|DVR') { 'DVD drive' } elseif ("$rest" -match 'CD') { 'CD drive' } else { 'drive' }
  (@($v, $kind) + @($rest | Where-Object { $_ -notmatch '^(DVD|BD|CD|CDDVD|BDDVD)([-_+]*(RAM|RW|W|R|RE|ROM|MLT|CMB))*$' })) -join ' ' }
function Find-Drives($cds, $state, [scriptblock]$PastName) {      # -> Id, Look, Kind: usb | plain (USB, but not a USBSTOR drive: shared the normal way) | internal | virtual | combined; Now: Windows | Linux | shared
  $seen = @{}; $all = @(
    foreach ($c in $cds) { $usb = Get-UsbParent $c.Parents; $dev = @($state | Where-Object { $usb -and $_.InstanceId -eq $usb })[0]
      $kind = if ($c.Id -match 'VIRTUAL|VEN_MSFT|^ROOT\\') { 'virtual' } elseif (-not $usb -or $usb -notmatch $idForm) { 'internal' } elseif (@($c.Children | Where-Object { $_ -and $_ -notmatch '\\CDROM' }).Count) { 'combined' } elseif ($c.Id -match '^USBSTOR\\CDROM') { 'usb' } else { 'plain' }
      if ($usb) { $seen[$usb] = 1 }
      [pscustomobject]@{ Id = $usb; Look = "$(Get-Look $c.Name)$(if ($c.Letter) { " ($($c.Letter))" })"; Kind = $kind; Now = $(if ($dev -and $dev.PersistedGuid) { 'shared' } else { 'Windows' }) } }
    foreach ($d in $state) { $i = [string]$d.InstanceId; if (-not $d.BusId -or $i -notmatch $idForm -or $seen[$i] -or -not ($d.IsForced -or $d.ClientIPAddress)) { continue }      # Windows cannot see into these now
      $n = & $PastName $i; if ($n) { [pscustomobject]@{ Id = $i; Look = Get-Look $n; Kind = 'usb'; Now = $(if ($d.ClientIPAddress) { 'Linux' } else { 'shared' }) } } })
  foreach ($g in $all | Group-Object Look | Where-Object Count -gt 1) { $n = 0; foreach ($x in $g.Group) { $n++; $x.Look += " no. $n" } }
  $all }
function ConvertFrom-Choice([string]$s, [int]$count) {      # "" = all, "n" = none, "1,3" = these. $null = not understood
  $s = $s.Trim(); if ($s -eq '') { return , @(1..$count) }; if ($s -match '^n(o|one)?$') { return , @() }; if ($s -notmatch '^\d{1,3}([ ,]+\d{1,3})*$') { return $null }
  $l = @($s -split '[ ,]+' | ForEach-Object { [int]$_ } | Sort-Object -Unique); if ($l[0] -lt 1 -or $l[-1] -gt $count) { return $null }; , $l }

function Merge-Wish([string]$old, [string[]]$take, [string[]]$keep) {      # the tray app's wish file: drives that stay in Windows are named there before the lock-out starts
  $l = @($old -replace "`r", '' -split "`n"); $sw = if ($l[0] -ceq 'OTL1' -and $l[1] -cmatch '^lockout (on|off)$') { $l[1] } else { 'lockout on' }; $d = [ordered]@{}
  if ($l[0] -ceq 'OTL1') { foreach ($x in $l) { if ($x -cmatch '^drive (windows|linux) (.+)$') { $to = $Matches[1]; $i = $Matches[2]; if ($i -cmatch $idForm) { $d[$i] = $to } } } }
  foreach ($i in $take) { if ($d[$i] -eq 'windows') { $d.Remove($i) } }; foreach ($i in $keep) { if ($i -cmatch $idForm) { $d[$i] = 'windows' } }
  (@('OTL1', $sw) + @($d.Keys | ForEach-Object { "drive $($d[$_]) $_" }) -join "`n") + "`n" }
function Merge-WslConfig([string]$old) {      # adds the two "keep running" lines to .wslconfig when they are missing; everything else stays as it is. $null = nothing to change
  $l = New-Object Collections.ArrayList; if ($old) { $l.AddRange(@(($old -replace "`r", '').TrimEnd("`n") -split "`n")) }; $new = $false
  foreach ($w in @('wsl2', 'vmIdleTimeout'), @('general', 'instanceIdleTimeout')) { if (@($l | Where-Object { $_ -match "^\s*$($w[1])\s*=" }).Count) { continue }; $new = $true
    $at = -1; for ($i = 0; $i -lt $l.Count; $i++) { if ($l[$i] -match "^\s*\[$($w[0])\]\s*$") { $at = $i; break } }
    if ($at -ge 0) { $l.Insert($at + 1, "$($w[1])=-1") } else { [void]$l.Add("[$($w[0])]"); [void]$l.Add("$($w[1])=-1") } }
  if ($new) { ($l -join "`r`n") + "`r`n" } }
function Get-ReleasePlan($state, [scriptblock]$IsOptical) {      # what -Undo ends: every share of an optical drive, plugged in or not. Nothing else that usbipd shares
  foreach ($d in $state) { $i = [string]$d.InstanceId; if ($i -notmatch $idForm -or -not ($d.PersistedGuid -or $d.ClientIPAddress) -or -not (& $IsOptical $i)) { continue }
    [pscustomobject]@{ Id = $i; Bus = [string]$d.BusId; Guid = [string]$d.PersistedGuid; InLinux = [bool]$d.ClientIPAddress } } }

# --- doing ---
function Invoke-Console([string]$exe, [string]$line) { (Start-Process -FilePath $exe -ArgumentList $line -NoNewWindow -Wait -PassThru).ExitCode }      # in this window, so that it can ask you something
function Invoke-Admin([string]$what, [string]$action, $data) {      # one administrator prompt, said before. -> $true when it was allowed and worked
  if ($WhatIf) { Say "WOULD ASK Windows for administrator rights, to $what"; return $true }
  Say "Windows asks for administrator rights now. They are for this: $what"; $f = [IO.Path]::GetTempFileName(); [IO.File]::WriteAllText($f, ($data | ConvertTo-Json -Depth 4))
  try { $p = Start-Process -FilePath $ps -Verb RunAs -Wait -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$here\setup.ps1`" -Elevated $action -Job `"$f`"" ; $code = $p.ExitCode } catch { Warn "Not allowed or not possible: $($_.Exception.Message)"; $code = 1 }
  if (Test-Path "$f.log") { Get-Content "$f.log" | ForEach-Object { Say "   $_" } }; Remove-Item $f, "$f.log" -ErrorAction SilentlyContinue; $code -eq 0 }

function Invoke-Elevated {      # runs in the administrator window. The job file is data: drives are looked up again and must be optical
  $j = Get-Content -LiteralPath $Job -Raw | ConvertFrom-Json; $log = "$Job.log"; $script:code = 0
  try { & { switch ($Elevated) {
    wsl { 'Installing WSL with Ubuntu. This downloads a few hundred MB.'; $x = Invoke-Console $wsl '--install -d Ubuntu --no-launch'; if ($x) { throw "wsl --install ended with $x" }; 'WSL and Ubuntu are installed' }
    hand { if ((Get-Service usbipd).Status -ne 'Running') { Start-Service usbipd }
      foreach ($d in Find-Drives @(Get-CdRoms) (Get-UsbState) { param($i) Get-PastName $i }) { if (@($j.Take) -cnotcontains $d.Id -or $d.Now -ne 'Windows' -or ($d.Kind -ne 'plain' -and ($j.Tray -or $d.Kind -ne 'usb'))) { continue }
        $bus = [string]@(Get-UsbState | ForEach-Object { $_ } | Where-Object InstanceId -eq $d.Id)[0].BusId; $r = Invoke-Quiet $u @('bind', '--busid', $bus); if ($r.Code) { "could not be shared: $($d.Look): $($r.Out)" } else { "shared: $($d.Look)" } }
      if ($j.Tray) { $old = try { [IO.File]::ReadAllText('C:\ProgramData\OpticalToLinux\wish.txt') } catch { '' }
        & "$here\tray\install.ps1" -User $j.User -Wish (Merge-Wish $old @($j.Take) @($j.Keep)); 'lock-out and tray app installed' } }
    undo { if (Get-ScheduledTask OpticalToLinux, OpticalTray -ErrorAction SilentlyContinue) { & "$here\tray\uninstall.ps1"; 'lock-out and tray app removed' }
      foreach ($d in @(Get-ReleasePlan (Get-UsbState) { param($i) [bool](Get-PastName $i) })) { $how = if ($d.Bus) { @('--busid', $d.Bus) } else { @('--guid', $d.Guid) }
        if ($d.Guid) { $r = Invoke-Quiet $u (@('unbind') + $how); if ($r.Code) { "not given back: $($r.Out)"; $script:code = 1 } }
        $left = @(Get-UsbState | ForEach-Object { $_ } | Where-Object InstanceId -eq $d.Id)[0]; if ($left.BusId -and $left.ClientIPAddress) { [void](Invoke-Quiet $u @('detach', '--busid', $left.BusId)) }
        "given back to Windows: $(Get-Look (Get-PastName $d.Id))" } } } } 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log } catch { "FAILED: $_" | Tee-Object -FilePath $log -Append; $script:code = 1 }
  exit $script:code }

function Show-Drives($drives) {
  $text = @{ internal = 'internal (SATA/IDE): cannot be used, only USB drives can go to Linux'; virtual = 'not a real drive (a mounted image)'; combined = 'shares its USB device with something else: cannot be handed over alone' }; $n = 0
  foreach ($d in $drives) { if ($text[$d.Kind]) { Say "    -  $($d.Look): $($text[$d.Kind])" } else { $n++; Say ("  {0,3}  {1}: {2}" -f $n, $d.Look, $(switch ($d.Now) { Linux { 'in Linux' } shared { 'shared with Linux' } default { 'in Windows' } })) } }
  if (-not $drives) { Say '  no optical drive found' } }

function Test-Linux([string]$d) {      # one line per thing that works or not. -> number of drives in Linux
  $r = Invoke-Wsl @('-d', $d, '-e', 'bash', '-c', '~/dvdrip/lx/lxstat.sh'); $n = 0
  foreach ($l in $r.Out) { $f = $l -split '\|'; if ($f[0] -ne 'DRV' -or $f.Count -lt 9) { continue }; $ok = $f[2] -ne '-' -and $f[3] -eq 'active'; if ($ok) { $n++ }
    Say "  $(if ($ok) { 'ok ' } else { '-- ' })  $($f[8]): $(if ($f[2] -eq '-') { 'not in Linux' } else { "in Linux, ripper $($f[3]), $($f[5])" })" }
  $n }
function Show-Check([string]$d) {
  $s = Get-Service usbipd -ErrorAction SilentlyContinue; Say "  $(if ($s.Status -eq 'Running') { 'ok ' } else { '-- ' })  USB sharing (usbipd): $(if ($s) { $s.Status } else { 'not installed' })"
  $b = Get-Beat; Say "  $(if ($null -ne $b -and $b -lt 90) { 'ok ' } else { '-- ' })  lock-out service: $(if ($null -eq $b) { 'not installed' } elseif ($b -lt 90) { 'running' } else { 'does not answer' })"
  if (-not $d) { Say '  --   Linux: not set up'; return 0 }; Test-Linux $d }

function Select-Distro {      # -> name of the Linux to use, or $null after saying what to do
  $l = @(Get-Distros); $pick = if ($Distro) { @($l | Where-Object Name -eq $Distro)[0] } else { $x = @($l | Where-Object { $_.Name -notlike 'docker-desktop*' }); @(@($x | Where-Object Default) + @($x | Where-Object Name -like 'Ubuntu*') + $x)[0] }
  if (-not $pick) { return }
  if ($pick.Version -ne 2) { Warn "$($pick.Name) is WSL version 1. Change it with:  wsl --set-version $($pick.Name) 2   and run this again."; return }
  if (-not $pick.Default) { if (-not (Ask "Make $($pick.Name) your default Linux? The drives and the tray app use the default one.")) { return }; if (-not $WhatIf) { [void](Invoke-Wsl @('--set-default', $pick.Name)) } }
  $pick.Name }

function Invoke-Setup {      # -> 0 done, 1 stopped, 3 restart Windows and run this again
  if ($WhatIf) { Say 'DRY RUN: nothing is changed.' }
  Step '1 of 7: this PC'
  $pc = Get-PC; Say "  Windows build $($pc.Build), $($pc.Arch), $($pc.FreeGB) GB free on drive $env:SystemDrive"
  if ($pc.Arch -ne 'AMD64') { Warn 'This needs a PC with an Intel or AMD processor (64 bit): the MakeMKV image is made for those only.'; return 1 }
  if ($pc.Build -lt 19041) { Warn 'Windows is too old for WSL 2. Update Windows first.'; return 1 }; if ($pc.Build -lt 22000) { Warn 'This was made and used on Windows 11 only. Windows 10 may work, nobody has tried.' }
  if (-not $pc.Virtual) { Warn 'Virtualisation is off. Turn it on in the BIOS/UEFI settings of the PC (Intel: VT-x, AMD: SVM), then run this again.'; return 1 }
  if ($pc.FreeGB -lt 80) { Warn 'New rips wait while drive C: has less than 60 GB free. Make room, or set NEEDC and NEEDGB in config.env later.' }

  Step '2 of 7: your optical drives'
  $drives = @(Find-Drives @(Get-CdRoms) (Get-UsbState) { param($i) Get-PastName $i }); Show-Drives $drives; $usb = @($drives | Where-Object { $_.Kind -in 'usb', 'plain' }); $take = @(); $keep = @()
  Say ''; Say 'A drive that is handed over works only in Linux. Windows and its programs cannot use it until you give it back (tray app, or setup.ps1 -Undo).'
  if (-not $NoTray) { Say 'USB optical drives that you plug in later are handed over by themselves too. You can give each one back in the tray app.' }
  if ($usb.Count -gt 8) { Warn 'Linux has 16 USB places: 8 for USB 2 and 8 for USB 3 devices. Drives above that do not attach.' }
  if ($usb) { if ($WhatIf) { Say 'WOULD ASK: hand over which drives?'; $c = @(1..$usb.Count) } elseif ($Yes) { $c = @(1..$usb.Count) } else { do { $c = ConvertFrom-Choice (Read-Answer 'Hand over which drives? Enter = all, numbers such as 1,3, or n = none') $usb.Count } while ($null -eq $c) }
    for ($i = 0; $i -lt $usb.Count; $i++) { if ($c -contains ($i + 1)) { $take += $usb[$i].Id; Say "  to Linux:         $($usb[$i].Look)" } else { $keep += $usb[$i].Id; Say "  stays in Windows: $($usb[$i].Look)" } } }
  elseif (-not (Ask 'No USB optical drive is connected. Set everything up anyway?')) { return 1 }
  if (Get-Process makemkv, makemkvcon, makemkvcon64 -ErrorAction SilentlyContinue) { Warn 'MakeMKV is open in Windows. It holds every drive: close it, or the drives cannot go to Linux.' }

  Step '3 of 7: Windows Subsystem for Linux (WSL)'
  $d = Select-Distro
  if (-not $d) { if (@(Get-Distros | Where-Object Name -notlike 'docker-desktop*')) { if ($Distro) { Warn "There is no usable Linux named $Distro." }; return 1 }
    if (-not (Ask 'WSL with Ubuntu Linux is missing. Install it? It comes from Microsoft and Canonical.')) { return 1 }
    if (-not (Invoke-Admin 'install WSL and Ubuntu (wsl --install)' 'wsl' @{})) { return 1 }
    if ($WhatIf) { $d = 'Ubuntu' } else { $d = Select-Distro; if (-not $d -or (Invoke-Wsl @('-d', $d, '-u', 'root', '-e', 'true')).Code) { Warn 'Restart Windows now, then run setup.ps1 again. It goes on from here.'; return 3 } } }
  Say "  Linux: $d"; $fresh = $WhatIf -and -not @(Get-Distros | Where-Object Name -eq $d)
  if (-not $fresh) {
    if ((Invoke-Wsl @('-d', $d, '-e', 'id', '-u')).Out[0] -eq '0') { Say '  Linux needs a user of its own. It asks for a name and a password now (remember the password, it is asked again below). Then type:  exit'
      if (-not $WhatIf) { [void](Invoke-Console $wsl "-d $d"); if ((Invoke-Wsl @('-d', $d, '-e', 'id', '-u')).Out[0] -eq '0') { Warn "Linux still has no normal user. Start '$d' from the Start menu, make one, then run this again."; return 1 } } }
    if ((Invoke-Wsl @('-d', $d, '-e', 'sh', '-c', 'command -v apt-get')).Code) { Warn "$d has no apt-get. This needs Ubuntu: wsl --install -d Ubuntu, then setup.ps1 -Distro Ubuntu"; return 1 }
    if ((Invoke-Wsl @('-d', $d, '-e', 'test', '-d', '/run/systemd/system')).Code) { Warn "systemd is off in $d. Put the lines [boot] and systemd=true into its /etc/wsl.conf, run 'wsl --shutdown', then run this again."; return 1 } }

  Step '4 of 7: usbipd-win, hands USB devices to Linux'
  if (-not (Test-Usbipd)) {
    if (-not (Ask 'usbipd-win is missing. Install it with winget? It is open source (GPL), by dorssel. Windows asks for administrator rights for its installer.')) { return 1 }
    if ($WhatIf) { Say 'WOULD RUN: winget install --exact --id dorssel.usbipd-win' } else { $w = Get-Command winget.exe -ErrorAction SilentlyContinue; if (-not $w) { Warn 'winget is missing. Get the .msi from https://github.com/dorssel/usbipd-win/releases, install it, then run this again.'; return 1 }
      [void](Invoke-Console $w.Source 'install --exact --id dorssel.usbipd-win --accept-package-agreements --accept-source-agreements'); if (-not (Test-Usbipd)) { Warn 'usbipd-win is still not there. If its installer asked for a restart, restart Windows and run this again.'; return 3 } } }
  $v = Get-UsbipdVersion; if ($v) { Say "  usbipd-win $v"; if ([version]$v -le [version]'5.3.0') { Warn 'usbipd-win up to 5.3.0 crashed here with 14 drives reading at once. With many drives, see "usbipd-win 5.3.0" in the README.' } }

  Step '5 of 7: keep Linux running'
  $f = "$env:USERPROFILE\.wslconfig"; $old = Read-File $f; $new = Merge-WslConfig $old
  if (-not $new) { Say '  already set' } elseif (Ask 'Windows stops Linux when no window is open. Add two lines to your .wslconfig so that it keeps running? This restarts Linux once and ends everything that runs in it.') {
    if ($WhatIf) { Say "WOULD add vmIdleTimeout=-1 and instanceIdleTimeout=-1 to $f and restart Linux" } else { if ($old) { [IO.File]::WriteAllText("$f.before-dvdrip", $old) }; [IO.File]::WriteAllText($f, $new); [void](Invoke-Wsl @('--shutdown')) } } else { Warn 'Rips can then stop when you close the last Linux window.' }

  Step '6 of 7: the rippers in Linux'
  $out = $Output; if (-not $out) { $def = "$env:USERPROFILE\Videos\Rips"; if ($WhatIf) { Say "WOULD ASK: folder for finished discs (Enter = $def)"; $out = $def } elseif ($Yes) { $out = $def } else { $out = (Read-Answer "Folder for finished discs (Enter = $def)").Trim(' "'); if (-not $out) { $out = $def } } }
  $q = { param($p) '"' + ($p -replace '\\', '/').TrimEnd('/') + '"' }; $a = '--later --output ' + (& $q $out)
  if ($KeyFile) { $a += ' --key-file ' + (& $q (Resolve-Path -LiteralPath $KeyFile).Path) }; if ($Yes) { $a += ' --yes' }; if ($AcceptMakeMKV) { $a += ' --makemkv' }
  $copy = 'rm -f ~/dvdrip/noattach; rm -rf ~/dvdrip/src; mkdir -p ~/dvdrip/src && cp -r *.sh *.py *.c Dockerfile.cyanrip offsets.txt config.env.example systemd ~/dvdrip/src/ && cd ~/dvdrip/src && sed -i ''s/\r$//'' *.* systemd/* && chmod +x *.sh'
  if ($WhatIf) { Say "WOULD copy the scripts to ~/dvdrip in $d and run there: install.sh $a"; Say '  It asks before it installs Docker and small tools, says where MakeMKV comes from and asks before it is downloaded, asks for your key, and builds the CD image.' }
  else { $r = Invoke-Wsl @('-d', $d, '--cd', $here, '-e', 'bash', '-c', $copy); if ($r.Code) { Warn "The scripts could not be copied into Linux: $($r.Out)"; return 1 }
    Say '  Linux may ask for your Linux password (sudo).'; $code = Invoke-Console $wsl "-d $d --cd ~ -e bash dvdrip/src/install.sh $a"
    if ($code -eq 10) { if (-not (Ask 'Linux has to start again once, for Docker. This ends everything that runs in it. Now?')) { return 1 }; [void](Invoke-Wsl @('--terminate', $d)); $code = Invoke-Console $wsl "-d $d --cd ~ -e bash dvdrip/src/install.sh $a" }
    if ($code) { Warn "The Linux part stopped ($code). See the line starting with STOP above, then run setup.ps1 again."; return 1 } }

  Step '7 of 7: hand over the drives, lock-out and tray app'
  $tray = -not $NoTray
  if ($tray) { if ($WhatIf) { Say 'WOULD build the tray app here with the C# compiler of Windows' } elseif (Invoke-Console $ps "-NoProfile -ExecutionPolicy Bypass -File `"$here\tray\build.ps1`"") { Warn 'The tray app could not be built.'; return 1 } }
  $what = if ($tray) { "hand $($take.Count) optical drive(s) to Linux, and install the lock-out service and the tray app" } else { "share $($take.Count) optical drive(s) with Linux" }
  if (-not (Invoke-Admin $what 'hand' @{ User = [Security.Principal.WindowsIdentity]::GetCurrent().Name; Take = $take; Keep = $keep; Tray = $tray })) { return 1 }
  if ($WhatIf) { Say ''; Say 'DRY RUN finished: nothing was changed.'; return 0 }

  Step 'Check'; if ($take) { Say '  waiting for the drives, up to 90 seconds'; foreach ($i in 1..18) { $n = Count-InLinux $d; if ($n -ge $take.Count) { break }; Start-Sleep 5 } }
  $n = Show-Check $d; Say ''; if ($n -ge $take.Count) { Say "Ready: $n drive(s) wait for discs. Finished discs go to $out" } else { Warn "$n of $($take.Count) drives are in Linux. The others keep trying by themselves; look at the tray app, and at Problems in the README." }
  0 }
function Test-Usbipd { Test-Path $u }
function Get-UsbipdVersion { if ((Test-Usbipd) -and (Invoke-Quiet $u @('--version')).Out[0] -match '^(\d+\.\d+\.\d+)') { $Matches[1] } }
function Read-File([string]$f) { try { [IO.File]::ReadAllText($f) } catch { '' } }
function Count-InLinux([string]$d) { @((Invoke-Wsl @('-d', $d, '-e', 'bash', '-c', '~/dvdrip/lx/lxstat.sh')).Out | Where-Object { $_ -match '^DRV\|[^|]*\|sr\d+\|active\|' }).Count }

function Invoke-Undo {
  Step 'Give the drives back to Windows'; $l = @(Get-Distros | Where-Object { $_.Name -notlike 'docker-desktop*' }); $d = if ($Distro) { $Distro } else { [string]@($l | Where-Object Default)[0].Name }
  if ($d) { $busy = @((Invoke-Wsl @('-d', $d, '-e', 'bash', '-c', '~/dvdrip/lx/lxstat.sh')).Out | Where-Object { $_ -match '^DRV\|[^|]*\|[^|]*\|[^|]*\|[^|]*\|(ripping|checking|reading)\|' })
    if ($busy) { foreach ($b in $busy) { $f = $b -split '\|'; Say "  $($f[8]) is working on: $($f[6])" }; if (-not (Ask 'These discs are not finished. Stop them anyway? They must be done again.')) { return 1 } }
    if ($WhatIf) { Say "WOULD stop the rippers in $d (lxundo.sh)" } else { $r = Invoke-Wsl @('-d', $d, '-e', 'bash', '-c', 'test ! -e ~/dvdrip/lx/lxundo.sh || ~/dvdrip/lx/lxundo.sh'); if ($r.Code) { Warn "The rippers could not be stopped: $($r.Out)"; return 1 }; Say '  rippers stopped' } }
  if (-not (Invoke-Admin 'remove the lock-out and the tray app, and end the sharing of all optical drives' 'undo' @{})) { return 1 }
  Say ''; Say 'The drives belong to Windows again. If one does not show up, restart Windows once.'
  Say 'Still there, because you may want to keep it: finished discs, ~/dvdrip in Linux with your settings and MakeMKV key, Docker, the two lines in .wslconfig, usbipd-win, WSL. The README says how to remove each.'; 0 }

if ($Library) { return }
if ($Elevated) { Invoke-Elevated }
if ($Check) { Step 'Your optical drives'; Show-Drives @(Find-Drives @(Get-CdRoms) (Get-UsbState) { param($i) Get-PastName $i }); Step 'What works'
  $l = @(Get-Distros | Where-Object { $_.Name -notlike 'docker-desktop*' }); $d = if ($Distro) { $Distro } else { [string]@($l | Where-Object Default)[0].Name }; [void](Show-Check $d); exit 0 }
if ($Undo) { exit (Invoke-Undo) }
exit (Invoke-Setup)
