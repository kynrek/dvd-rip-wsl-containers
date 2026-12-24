# Tests for setup.ps1 with made-up PCs and drives: nothing is installed, no real drive is asked. Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests\setup.ps1
$root = Split-Path $PSScriptRoot; . "$root\setup.ps1" -Library
$tmp = Join-Path $env:TEMP "dvdrip-setup-test-$PID"; New-Item -ItemType Directory -Force $tmp | Out-Null; $env:USERPROFILE = $tmp; $bad = 0
function Test($name, $got, $want) { if ("$got" -ceq "$want") { "ok   $name" } else { $script:bad++; "FAIL $name`n     got  $got`n     want $want" } }
function Usb($n) { "USB\VID_0000&PID_000$n\0000000$n" }
function Rom($n, $name, $letter, [string[]]$kids = @("USBSTOR\CDROM&VEN_X\$n")) { [pscustomobject]@{ Id = "USBSTOR\CDROM&VEN_X\$n"; Name = $name; Letter = $letter; Parents = @((Usb $n), 'USB\VID_1111&PID_1111\HUB', 'USB\ROOT_HUB30\1'); Children = $kids } }
function Dev($n, [switch]$Forced, [switch]$Linux, [switch]$Shared) { [pscustomobject]@{ BusId = "1-$n"; InstanceId = Usb $n; PersistedGuid = $(if ($Forced -or $Linux -or $Shared) { "g$n" }); IsForced = [bool]$Forced; ClientIPAddress = $(if ($Linux) { 'yes' }) } }

# names and kinds
Test 'name LG' (Get-Look 'HL-DT-ST DVDRAM GH24NSC0 USB Device') 'LG DVD drive GH24NSC0'
Test 'name Blu-ray' (Get-Look 'HL-DT-ST BD-RE BU40N USB Device') 'LG Blu-ray drive BU40N'
Test 'name Pioneer' (Get-Look 'PIONEER DVD-RW  DVR-S21 USB Device') 'Pioneer DVD drive DVR-S21'
Test 'name CD' (Get-Look 'ACME CD-ROM 52X') 'ACME CD drive 52X'
$sata = [pscustomobject]@{ Id = 'SCSI\CDROM&VEN_ASUS\4'; Name = 'ASUS DRW-24D5MT'; Letter = 'D:'; Parents = @('PCI\VEN_8086&DEV_0000\3', 'ACPI\PNP0A08\0'); Children = @() }
$iso = [pscustomobject]@{ Id = 'SCSI\CDROM&VEN_MSFT&PROD_VIRTUAL_DVD-ROM\2'; Name = 'Microsoft Virtual DVD-ROM'; Letter = 'E:'; Parents = @('ROOT\VMWVMCIHOSTDEV\0'); Children = @() }
$uas = [pscustomobject]@{ Id = 'SCSI\CDROM&VEN_X\9'; Name = 'ACME DVD 9'; Letter = 'H:'; Parents = @((Usb 9), 'USB\ROOT_HUB30\1'); Children = @('SCSI\CDROM&VEN_X\9') }
$mi = [pscustomobject]@{ Id = 'USBSTOR\CDROM&VEN_X\8'; Name = 'ACME DVD 8'; Letter = 'I:'; Parents = @('USB\VID_0000&PID_0008&MI_00\6', (Usb 8), 'USB\ROOT_HUB30\1'); Children = @('USB\VID_0000&PID_0008&MI_00\6', 'USB\VID_0000&PID_0008&MI_01\6') }
$past = { param($i) if ($i -eq (Usb 5)) { 'HL-DT-ST BD-RE BU40N' } elseif ($i -eq (Usb 6)) { 'PIONEER DVD-RW DVR-S21' } }
$f = @(Find-Drives @((Rom 1 'PIONEER DVD-RW DVR-S21 USB Device' 'F:'), $sata, $iso, $uas, $mi, (Rom 2 'ACME DVD 2' 'J:' @('USBSTOR\CDROM&VEN_X\2', 'USBSTOR\DISK&VEN_X\2'))) @((Dev 1), (Dev 5 -Forced -Linux), (Dev 6 -Forced), (Dev 7 -Forced -Linux), (Dev 3)) $past)
Test 'kinds of drives' (($f | ForEach-Object { "$($_.Kind):$($_.Now)" }) -join ' ') 'usb:Windows internal:Windows virtual:Windows plain:Windows combined:Windows combined:Windows usb:Linux usb:shared'
Test 'a locked device that is no optical drive is not listed' @($f | Where-Object Id -eq (Usb 7)).Count 0
Test 'a combined device: the device itself, not one half' $f[4].Id (Usb 8)
Test 'letter in the name' $f[0].Look 'Pioneer DVD drive DVR-S21 (F:)'
$g = @(Find-Drives @() @((Dev 5 -Linux), (Dev 6 -Linux)) { 'ACME DVD 1' }); Test 'two of the same model get numbers' (($g.Look) -join ', ') 'ACME DVD drive 1 no. 1, ACME DVD drive 1 no. 2'
Test 'no drives at all' @(Find-Drives @() $null $past).Count 0

# answers
foreach ($c in @('', '1 2 3'), @('2', '2'), @('3, 1', '1 3'), @('n', ''), @('1,1', '1')) { Test "choice '$($c[0])'" ((ConvertFrom-Choice $c[0] 3) -join ' ') $c[1] }
foreach ($c in '4', '0', 'x', '1-3', '1;2') { Test "choice '$c': asked again" ($null -eq (ConvertFrom-Choice $c 3)) 'True' }

# files
Test 'wish: first time' (Merge-Wish '' @((Usb 1)) @((Usb 2))) "OTL1`nlockout on`ndrive windows $(Usb 2)`n"
Test 'wish: earlier choices stay' (Merge-Wish "OTL1`r`nlockout off`r`ndrive linux $(Usb 3)`r`ndrive windows $(Usb 1)`r`n" @((Usb 1)) @((Usb 2))) "OTL1`nlockout off`ndrive linux $(Usb 3)`ndrive windows $(Usb 2)`n"
Test 'wish: a bad ID is not written' (Merge-Wish '' @() @("x`ndrive linux y")) "OTL1`nlockout on`n"
Test '.wslconfig: new' (Merge-WslConfig '') "[wsl2]`r`nvmIdleTimeout=-1`r`n[general]`r`ninstanceIdleTimeout=-1`r`n"
Test '.wslconfig: own settings stay' (Merge-WslConfig "# mine`n[wsl2]`nmemory=16GB`n") "# mine`r`n[wsl2]`r`nvmIdleTimeout=-1`r`nmemory=16GB`r`n[general]`r`ninstanceIdleTimeout=-1`r`n"
Test '.wslconfig: a value of your own is not changed' (Merge-WslConfig "[wsl2]`nvmIdleTimeout=60000`n[general]`ninstanceIdleTimeout=-1") ''
$r = @(Get-ReleasePlan @((Dev 1 -Forced -Linux), (Dev 2 -Shared), (Dev 3), (Dev 7 -Shared), [pscustomobject]@{ BusId = $null; InstanceId = Usb 4; PersistedGuid = 'g4' }) { param($i) $i -ne (Usb 7) })
Test 'undo: shared optical drives only, also those not plugged in' (($r | ForEach-Object { "$($_.Bus)/$($_.Guid)/$($_.InLinux)" }) -join ' ') '1-1/g1/True 1-2/g2/False /g4/False'

# whole runs on made-up PCs
function Say([string]$s) { $script:said += "$s`n" }; function Step([string]$s) { Say "== $s" }; function Warn([string]$s) { Say "! $s" }; function Start-Sleep { }; function Get-Process { }
function Get-PC { $script:pc }; function Get-CdRoms { $script:cds }; function Get-UsbState { , @($script:state) }; function Get-PastName($i) { & $past $i }; function Test-Usbipd { $script:usbipd }; function Get-UsbipdVersion { if ($script:usbipd) { '5.3.1' } }
function Get-Distros { $script:distros }; function Read-Answer($q) { $script:asked += "$q`n"; if ($script:answers.Count) { $a = $script:answers[0]; $script:answers = @($script:answers | Select-Object -Skip 1); $a } elseif ($q -match '^Hand over|^Folder') { '' } else { 'y' } }
function Invoke-Wsl([string[]]$a) { $l = $a -join ' '; $out = @(); $code = 0
  if ($l -match 'id -u$') { $out = @("$script:uid") } elseif ($l -match 'command -v|test -d|-e true') { $code = [int]$script:broken } elseif ($l -match 'lxstat') { $out = $script:stat } else { $script:did += "wsl $($l -replace ' -c .*', ' COPY')" }; [pscustomobject]@{ Code = $code; Out = $out } }
function Invoke-Console($exe, $line) { $n = Split-Path $exe -Leaf; $script:did += "$n $($line -replace '-File .*\\', '')"; if ($line -match 'winget|dorssel') { $script:usbipd = $true }; if ($line -match '^-d \S+$') { $script:uid = 1000 }; if ($line -match 'install\.sh') { $x = $script:codes[0]; $script:codes = @($script:codes | Select-Object -Skip 1); return [int]$x }; 0 }
function Invoke-Admin($what, $action, $data) { $script:did += "ADMIN ${action}: take $(@($data.Take | Where-Object { $_ }).Count), keep $(@($data.Keep | Where-Object { $_ }).Count), tray $($data.Tray)"; $script:data = $data; if ($action -eq 'wsl' -and -not $script:reboot) { $script:distros = @($ubuntu) }; $true }
function Show-Check { Say 'CHECK'; 2 }; function Count-InLinux { 2 }
$ubuntu = [pscustomobject]@{ Name = 'Ubuntu'; Default = $true; Version = 2 }; $docker = [pscustomobject]@{ Name = 'docker-desktop'; Default = $true; Version = 2 }
function World { $script:said = ''; $script:asked = ''; $script:did = @(); $script:answers = @(); $script:codes = @(0); $script:broken = 0; $script:reboot = $false; $script:stat = @(); $script:WhatIf = $false; $script:Yes = $false; $script:NoTray = $false; $script:Distro = ''; $script:Output = ''; $script:KeyFile = ''; $script:AcceptMakeMKV = $false
  $script:pc = [pscustomobject]@{ Build = 26100; Arch = 'AMD64'; Virtual = $true; FreeGB = 500 }; $script:cds = @((Rom 1 'PIONEER DVD-RW DVR-S21 USB Device' 'F:'), (Rom 2 'HL-DT-ST BD-RE BU40N USB Device' 'G:'), $sata); $script:state = @((Dev 1), (Dev 2)); $script:usbipd = $true; $script:distros = @($ubuntu); $script:uid = 1000; Remove-Item "$tmp\.wslconfig*" -ErrorAction SilentlyContinue }
$rest = 'wsl --shutdown; wsl -d Ubuntu --cd ' + $root + ' -e bash COPY; wsl.exe -d Ubuntu --cd ~ -e bash dvdrip/src/install.sh --later --output "X:/my rips"; powershell.exe -NoProfile -ExecutionPolicy Bypass build.ps1"; ADMIN hand: take 2, keep 0, tray True'
World; $script:usbipd = $false; $script:distros = @(); $script:uid = 0; $script:answers = '', 'y', 'y', 'y', 'X:\my rips\'; $code = Invoke-Setup
Test 'empty PC: everything, in order' "$code | $($script:did -join '; ')" "0 | ADMIN wsl: take 0, keep 0, tray ; wsl.exe -d Ubuntu; winget.exe install --exact --id dorssel.usbipd-win --accept-package-agreements --accept-source-agreements; $rest"
Test '  internal drive: said that it cannot be used' ($script:said -match 'ASUS DVD drive DRW-24D5MT \(D:\): internal') 'True'
Test '  drives are listed by name before the question' ($script:said.IndexOf('Pioneer DVD drive DVR-S21 (F:)') -gt 0 -and $script:asked.StartsWith('Hand over which drives?')) 'True'
World; $script:distros = @(); $script:reboot = $true; $script:answers = '', 'y'; $code = Invoke-Setup; Test 'WSL needs a restart of Windows: stops there and says so' "$code $($script:did.Count) $($script:said -match 'Restart Windows now, then run setup.ps1 again')" '3 1 True'
World; [IO.File]::WriteAllText("$tmp\.wslconfig", (Merge-WslConfig '')); $script:answers = 'x', '2', 'X:\my rips'; $code = Invoke-Setup
Test 'all there, one of two drives: asked again after a typo' "$code $(@($script:asked -split "`n" -match 'Hand over').Count) $($script:data.Take -join ',') $($script:data.Keep -join ',')" "0 2 $(Usb 2) $(Usb 1)"
Test '  nothing installed, Linux not restarted' ($script:did -join '; ' -match 'winget|shutdown|ADMIN wsl') 'False'
World; $script:codes = 10, 0; $script:answers = '', 'n', 'X:\r', 'y'; $code = Invoke-Setup; Test 'Docker group: Linux restarted, then goes on' "$code $(@($script:did -match 'install\.sh').Count) $($script:did -join ';' -match '--terminate Ubuntu')" '0 2 True'
World; $script:codes = @(1); $script:answers = '', 'n', 'X:\r'; $code = Invoke-Setup; Test 'Linux part fails: no drive is handed over' "$code $($script:did -join ';' -match 'ADMIN')" '1 False'
World; $script:pc.Virtual = $false; Test 'virtualisation off: stops before anything' "$(Invoke-Setup) $($script:did.Count) $($script:said -match 'BIOS/UEFI')" '1 0 True'
World; $script:pc.Arch = 'ARM64'; Test 'ARM: stops' "$(Invoke-Setup) $($script:did.Count)" '1 0'
World; $script:distros = @($docker, [pscustomobject]@{ Name = 'Ubuntu-24.04'; Default = $false; Version = 2 }); $script:answers = '', 'y', 'n', 'X:\r'; [void](Invoke-Setup); Test 'Docker Desktop is the default Linux: Ubuntu is used, and made the default after asking' $script:did[0] 'wsl --set-default Ubuntu-24.04'
World; $script:distros[0].Version = 1; Test 'WSL 1: says how to change it' "$(Invoke-Setup) $($script:said -match '--set-version Ubuntu 2')" '1 True'; $ubuntu.Version = 2
World; $script:answers = '', 'n', 'X:\r'; $script:NoTray = $true; [void](Invoke-Setup); Test 'without the tray app: drives are only shared' $script:did[-1] 'ADMIN hand: take 2, keep 0, tray False'
World; $script:cds = @($sata); $script:state = @(); $script:answers = @('n'); Test 'only an internal drive: asks whether to go on' "$(Invoke-Setup) $($script:did.Count)" '1 0'
World; $script:Yes = $true; [void](Invoke-Setup); Test '-Yes: no questions, but MakeMKV is not accepted for you' "$($script:asked) $(@($script:did -match 'install\.sh')[0] -match '--yes$')" ' True'
World; $script:stat = @('DRV|drive1|sr0|active|3|ripping|A Film|A_FILM|Pioneer DVD drive'); $script:answers = @('n'); Test 'undo while a disc is being ripped: named and asked first' "$(Invoke-Undo) $($script:did.Count) $($script:said -match 'Pioneer DVD drive is working on: A Film')" '1 0 True'
World; Test 'undo' "$(Invoke-Undo) $($script:did -join '; ')" "0 wsl -d Ubuntu -e bash COPY; ADMIN undo: take 0, keep 0, tray "

# dry run: the real functions that act must not be reached
. "$root\setup.ps1" -Library -WhatIf
function Say([string]$s) { $script:said += "$s`n" }; function Get-PC { $script:pc }; function Get-CdRoms { $script:cds }; function Get-UsbState { , @($script:state) }; function Get-PastName($i) { & $past $i }; function Get-Distros { $script:distros }; function Test-Usbipd { $script:usbipd }; function Read-File { '' }; function Step([string]$s) { Say "== $s" }; function Warn([string]$s) { Say "! $s" }
function Start-Process { $script:did += 'START' }; function Invoke-Console { $script:did += 'CONSOLE' }; function Read-Answer { $script:did += 'ASKED' }; function Invoke-Wsl([string[]]$a) { $script:did += "wsl $a"; [pscustomobject]@{ Code = 0; Out = @('1000') } }
World; $script:WhatIf = $true; $script:usbipd = $false; $script:distros = @(); $code = Invoke-Setup; Test 'dry run on an empty PC: all 7 steps, nothing done' "$code $(@($script:said -split "`n" -match '^== \d of 7').Count) $($script:did.Count) $(Test-Path "$tmp\.wslconfig")" '0 7 0 False'
World; $script:WhatIf = $true; $code = Invoke-Setup; Test 'dry run on a PC that has everything: only looks' "$code $(@($script:did -notmatch 'id -u|command -v|test -d').Count)" '0 0'
World; $script:WhatIf = $true; $code = Invoke-Undo; Test 'dry run of undo' "$code $(@($script:did -notmatch 'lxstat').Count)" '0 0'
Remove-Item -Recurse -Force $tmp; "$script:bad failed"; exit $script:bad
