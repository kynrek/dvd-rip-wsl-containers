# test.ps1 : tests the decisions of optical-to-linux.ps1 with made-up devices and wishes. Never calls usbipd to change anything. Run with Windows PowerShell.
$tmp = Join-Path ([IO.Path]::GetTempPath()) "otl-test-$PID"; New-Item -ItemType Directory $tmp | Out-Null
. "$PSScriptRoot\optical-to-linux.ps1" -Library -Data $tmp -Wish "$tmp\wish.txt" -NotOptical "$tmp\no"
$script:bad = 0; function Test($name, $got, $want) { $ok = "$got" -ceq "$want"; if (-not $ok) { $script:bad++ }; "$(if ($ok) { 'ok  ' } else { 'FAIL' }) $name$(if (-not $ok) { ": got '$got' want '$want'" })" }
function Dev($bus, $id, [switch]$Linux, [switch]$Forced, [switch]$Shared) {
  [pscustomobject]@{ BusId = $bus; InstanceId = "USB\VID_1111&PID_2222\$id"; ClientIPAddress = $(if ($Linux) { '127.0.0.1' }); IsForced = [bool]$Forced; PersistedGuid = $(if ($Linux -or $Forced -or $Shared) { '11111111-1111-1111-1111-111111111111' }) } }
$I = 'USB\VID_1111&PID_2222\'
function Plan($dev, $text, $known = @(), $no = @()) {
  $k = @{}; $known | ForEach-Object { $k["$I$_"] = 1 }
  @(Get-Plan @($dev) (ConvertFrom-Wish $text) $k $no { param($i) if ($i -match 'DISK') { 'other' } elseif ($i -match 'NEW') { 'unknown' } else { 'optical' } } { param($i) if ($i -match 'DISK') { 'other' } elseif ($i -match 'NEW|HAND') { 'unknown' } else { 'optical' } } | ForEach-Object { "$($_.Do) $($_.BusId)" }) -join ', ' }
$on = "OTL1`nlockout on`n"; $off = "OTL1`nlockout off`n"

$n0 = [DateTime]'2026-12-24T01:30:30Z'; $n0 = $n0.ToUniversalTime(); $old = [DateTime]::MinValue
Test 'restart: fresh request' (Test-Restart "OTL1 restart 2026-12-24T01:30:00Z`n" $n0 $old) 'True'
Test 'restart: too old' (Test-Restart "OTL1 restart 2026-12-24T01:28:00Z`n" $n0 $old) 'False'
Test 'restart: from the future' (Test-Restart "OTL1 restart 2026-12-24T01:35:00Z`n" $n0 $old) 'False'
Test 'restart: twice within a minute' (Test-Restart "OTL1 restart 2026-12-24T01:30:00Z`n" $n0 $n0.AddSeconds(-20)) 'False'
Test 'restart: extra text' (Test-Restart "OTL1 restart 2026-12-24T01:30:00Z; calc`n" $n0 $old) 'False'
Test 'restart: not a date' (Test-Restart "OTL1 restart 2026-99-24T01:30:00Z`n" $n0 $old) 'False'
Test 'restart: empty' (Test-Restart $null $n0 $old) 'False'
Test 'no wish file: drive in Windows is locked' (Plan (Dev '1-1' 'A' -Shared) $null) 'lock 1-1'
Test 'no wish file: attached drive untouched' (Plan (Dev '1-1' 'A' -Linux) $null) ''
Test 'disk is never locked' (Plan (Dev '1-1' 'DISK') $null) ''
Test 'unknown device is never locked' (Plan (Dev '1-1' 'NEW') $null) ''
Test 'disk wished to Linux: nothing' (Plan (Dev '1-1' 'DISK') "$on`drive linux ${I}DISK") ''
Test 'shared disk wished to Windows: nothing' (Plan (Dev '1-1' 'DISK' -Linux) "$on`drive windows ${I}DISK") ''
Test 'off: drive in Windows left alone' (Plan (Dev '1-1' 'A' -Shared) $off) ''
Test 'off: attached drive untouched' (Plan (Dev '1-1' 'A' -Linux -Forced) $off @('A')) ''
Test 'off: locked free drive is shared normally' (Plan (Dev '1-1' 'A' -Forced) $off @('A')) 'unlock 1-1'
Test 'off, one drive wished to Linux: locked' (Plan (Dev '1-1' 'A' -Shared) "$off`drive linux ${I}A") 'lock 1-1'
Test 'windows wish: only that drive leaves' (Plan @((Dev '1-1' 'A' -Linux), (Dev '1-2' 'B' -Linux), (Dev '1-3' 'C')) "$on`drive windows ${I}B") 'give 1-2, lock 1-3'
Test 'windows wish done: nothing more' (Plan (Dev '1-2' 'B') "$on`drive windows ${I}B") ''
Test 'windows wish, not plugged in' (Plan (Dev $null 'B' -Shared) "$on`drive windows ${I}B") 'giveaway '
Test 'not plugged in, no wish' (Plan (Dev $null 'B' -Shared) $on) ''
Test 'back to Linux: locked again' (Plan (Dev '1-2' 'B') $on) 'lock 1-2'
Test 'Linux says not optical' (Plan (Dev '1-1' 'A' -Forced) $on @('A') @('1-1')) 'notoptical 1-1'
Test 'not optical, but still attached: untouched' (Plan (Dev '1-1' 'A' -Linux -Forced) $on @('A') @('1-1')) ''
Test 'device locked by hand: untouched' (Plan (Dev '1-1' 'HAND' -Forced) $off @() @('1-1')) ''
Test 'bad bus number: ignored' (Plan (Dev '1-1 --all' 'A') $on) ''
foreach ($g in @{ garbage = 'hello'; header = "OTL2`nlockout on"; value = "OTL1`nlockout maybe"; nolockout = "OTL1`ndrive windows ${I}A"; word = "$off`drive eject ${I}A"; inject = "$off`drive windows ${I}A --all"; path = "$off`drive windows ${I}..\B"
    twice = "$off`drive linux ${I}A`ndrive windows ${I}A"; short = 'OTL1'; many = $off + ((1..70 | ForEach-Object { "drive windows ${I}Q$_" }) -join "`n") }.GetEnumerator()) {
  $w = ConvertFrom-Wish $g.Value; Test "bad wish ($($g.Key)): lock-out on, no wishes" "$($w.Ok) $($w.Lockout) $($w.Drives.Count)" 'False True 0' }
$w = ConvertFrom-Wish "OTL1`r`nlockout off`r`ndrive windows ${I}8&1A2B3C4D&0&1`r`n"; Test 'good wish with Windows line ends' "$($w.Ok) $($w.Lockout) $($w.Drives.Count)" 'True False 1'

[IO.File]::WriteAllText("$tmp\wish.txt", "$on`drive windows ${I}A`ndrive linux ${I}B`n"); $w = Get-Wish; Test 'wish file read' "$($w.Ok) $($w.Drives.Count)" 'True 2'
[IO.File]::WriteAllText("$tmp\wish.txt", 'broken'); $w = Get-Wish; Test 'then broken: given drive stays given' "$($w.Ok) $($w.Lockout) $($w.Drives["${I}A"]) $($w.Drives.Count)" 'False True windows 1'
[IO.File]::WriteAllText("$tmp\wish.txt", $off + ('x' * 9000)); Test 'oversized file is not read' ($null -eq (Read-Small "$tmp\wish.txt" 8192)) 'True'
Test 'folder instead of file' ($null -eq (Read-Small $tmp 8192)) 'True'
$s = Get-Usb; $n = @($s | Where-Object { $_.BusId -and $_.PersistedGuid }); Test 'real usbipd state is read' ($n.Count -gt 0) 'True'
Test 'real shared drives: all recorded as optical' (@($n | Where-Object { (Get-Record $_.InstanceId) -ne 'optical' }).Count) '0'
Test 'other real USB devices: none recorded as optical' (@($s | Where-Object { $_.BusId -and -not $_.PersistedGuid -and (Get-Record $_.InstanceId) -eq 'optical' }).Count) '0'
Write-Status (ConvertFrom-Wish $on) $s @{ "$($n[0].InstanceId)" = 1 }; $j = Get-Content "$tmp\status.json" -Raw | ConvertFrom-Json; Test 'status file' "$($j.lockout) $($j.drives.Count) $($j.usbipd)" 'True 1 True'

# --- restart of one drive ---
$z = '2026-12-24T01:30:00Z'; function Ask($text) { @(ConvertFrom-DriveRestart $text $n0).Count }
Test 'drive restart: one' (Ask "OTL1 restart-drive $z ${I}A`n") '1'
Test 'drive restart: two' (Ask "OTL1 restart-drive $z ${I}A`r`nOTL1 restart-drive $z ${I}B`r`n") '2'
foreach ($g in @{ stale = "OTL1 restart-drive 2026-12-24T01:20:00Z ${I}A"; future = "OTL1 restart-drive 2026-12-24T01:40:00Z ${I}A"; garbage = 'hello'; empty = ''; noid = "OTL1 restart-drive $z"; inject = "OTL1 restart-drive $z ${I}A /reboot"; hubid = "OTL1 restart-drive $z USB\ROOT_HUB30\5&1A2B3C4D&0&0"
    path = "OTL1 restart-drive $z ${I}..\B"; mixed = "OTL1 restart-drive $z ${I}A`nxx"; twice = "OTL1 restart-drive $z ${I}A`nOTL1 restart-drive $z ${I}A"; service = "OTL1 restart $z"; many = ((1..17 | ForEach-Object { "OTL1 restart-drive $z ${I}Q$_" }) -join "`n") }.GetEnumerator()) {
  Test "bad drive restart ($($g.Key)): ignored" (Ask $g.Value) '0' }
function Node($bus, $id, $path, $service = 'VBoxUSB') { [pscustomobject]@{ Id = $id; Bus = $bus; Path = $path; Service = $service } }
$cafe = 'USB\VID_80EE&PID_CAFE\'; $p1 = 'PCIROOT(0)#USBROOT(0)#USB(1)'; $p2 = 'PCIROOT(0)#USBROOT(0)#USB(2)'; $port = @{ Bus = '1-1'; Path = $p1 }
function Step($state, $nodes, $port, $first = $true) { $s = Get-RestartStep "${I}A" @($state) @($nodes) $port $first { param($i) $script:kind }; "$($s.Do) $($s.Node)$(if ($s.Why) { "($($s.Why))" })" }
$script:kind = 'optical'; $lost = Dev $null 'A' -Shared; $other = Dev '1-2' 'B' -Linux; $other | Add-Member StubInstanceId "${cafe}B"; $nB = Node '1-2' "${cafe}B" $p2
Test 'drive in Linux: detach first' (Step @((Dev '1-1' 'A' -Linux), $other) @((Node '1-1' "${cafe}A" $p1), $nB) $port) 'detach '
Test 'after detach, listed again: done' (Step @((Dev '1-1' 'A' -Forced), $other) @($nB) $port $false) 'back '
Test 'after detach, Linux took it again: done, not touched' (Step (Dev '1-1' 'A' -Linux) @() $port $false) 'back '
Test 'after detach, stuck placeholder on its port' (Step @($lost, $other) @((Node '1-1' "${cafe}A" $p1), $nB) $port $false) "node ${cafe}A"
Test 'stuck placeholder, port not remembered' (Step @($lost, $other) @((Node '1-1' "${cafe}A" $p1), $nB) $null) "node ${cafe}A"
Test 'stuck placeholder, port numbers changed after a reboot' (Step @($lost, $other) @((Node '9-1' "${cafe}A" $p1), $nB) $port) "node ${cafe}A"
Test 'missing, nothing on its port' (Step @($lost, $other) @($nB) $port) 'scan '
Test 'missing, port not remembered' (Step @($lost, $other) @($nB) $null) 'scan '
Test 'another drive in Linux sits on its port' (Step @($lost, $other) @($nB) @{ Bus = '1-2'; Path = $p2 }) 'refuse (another device is on its port)'
Test 'a hub with devices sits on its port' (Step @($lost, $other) @((Node '1-1' "${I}HUB" $p1 'USBHUB3'), (Node '5-1' "${I}MOUSE" "$p1#USB(1)" 'HidUsb')) $port) 'refuse (a hub is on its port)'
Test 'device with others under it, whatever its driver' (Step @($lost, $other) @((Node '1-1' "${cafe}A" $p1), (Node '5-1' "${I}MOUSE" "$p1#USB(1)" 'HidUsb')) $port) 'refuse (a hub is on its port)'
Test 'a keyboard sits on its port' (Step @($lost, $other) @(Node '1-1' "${I}KEYS" $p1 'usbccgp') $port) 'refuse (another device is on its port)'
Test "placeholder of a different drive on its port" (Step @($lost, (Dev $null 'C' -Shared)) @(Node '1-1' "${cafe}C" $p1) $port) 'refuse (another device is on its port)'
Test 'drive idle in Windows: its own device' (Step (Dev '1-1' 'A') @(Node '1-1' "${I}A" $p1 'USBSTOR') $port) "node ${I}A"
$script:kind = 'other'; Test 'now a disk on that adapter: refused' (Step (Dev '1-1' 'A') @(Node '1-1' "${I}A" $p1 'USBSTOR') $port) 'refuse (not an optical drive now)'

# the whole run with a stand-in for usbipd, pnputil and the device list
$save = ${function:Get-Usb}, ${function:Get-Nodes}, ${function:Invoke-Usbipd}, ${function:Invoke-Many}, ${function:Get-Kind}, ${function:Get-Record}
function Get-Usb { , @($script:world) }; function Get-Nodes { $script:nodes }; function Get-Kind { 'optical' }; function Start-Sleep {}
function Get-Record($i) { if ($i -match 'DISK') { 'other' } else { 'optical' } }
function Invoke-Usbipd($a) { $script:did += "usbipd $($a -join ' ')"; if ($a[0] -eq 'detach') { $script:world = @($lost, $other) }; $true }
function Invoke-Pnp($a) { $script:did += "pnp $($a -join ' ')"; if ($a[0] -eq '/restart-device' -and $script:heals) { $script:world = @((Dev '1-1' 'A' -Shared), $other) } }
function Invoke-Many($exe, $lists) { foreach ($a in $lists) { if ($exe -like "*usbipd*") { [void](Invoke-Usbipd $a) } else { Invoke-Pnp $a }; 0 } }
Update-Ports @((Dev '1-1' 'A' -Linux), $other) @((Node '1-1' "${cafe}A" $p1), $nB) @{ "${I}A" = 1 }; Test 'port remembered, only for known drives' ((Get-Content "$tmp\ports.txt") -join ';') "${I}A|1-1|$p1"
function Run($heals, $text) { $script:heals = $heals; $script:did = @(); $script:world = @((Dev '1-1' 'A' -Linux), $other); $script:nodes = @((Node '1-1' "${cafe}A" $p1), $nB); $script:restarts = @{}
  [IO.File]::WriteAllText("$tmp\restart-drive.txt", $text); [void](Invoke-DriveRestarts); "$(@($script:restarts.Values | ForEach-Object result)) | $($script:did -join '; ')" }
$now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'); [IO.File]::WriteAllText("$tmp\wish.txt", $on); Remove-Item "$tmp\known.txt" -ErrorAction SilentlyContinue
Test 'run: detach, stuck, restarted, back, locked' (Run $true "OTL1 restart-drive $now ${I}A`n") "back | usbipd detach --busid 1-1; pnp /restart-device ${cafe}A; pnp /scan-devices; usbipd bind --force --busid 1-1"
Test 'run: stays stuck' (Run $false "OTL1 restart-drive $now ${I}A`n") "missing | usbipd detach --busid 1-1; pnp /restart-device ${cafe}A; pnp /scan-devices; pnp /remove-device ${cafe}A; pnp /scan-devices"
$j = Get-Content "$tmp\status.json" -Raw | ConvertFrom-Json; Test 'status says missing and stuck' "$($j.restarts[0].result) $($j.stuck[0].id)" "missing ${I}A"
Test 'run: a disk is never restarted' (Run $true "OTL1 restart-drive $now ${I}DISK`n") ' | '
Test 'run: garbage' (Run $true 'garbage') ' | '
function Fix($world, $tries, $age) { $script:heals = $true; $script:did = @(); $script:world = $world; $script:nodes = @((Node '1-1' "${cafe}A" $p1), $nB); $script:restarts = @{}; $script:hang = @{}; Invoke-Scan; $script:did = @()
  [void](Repair-Stuck); if ($null -ne $tries -and $script:hang["${I}A"]) { $script:hang["${I}A"] = @{ Tries = $tries; Next = [DateTime]::UtcNow.AddSeconds(-$age) } }; [void](Repair-Stuck); "$(@($script:restarts.Values | ForEach-Object result)) | $($script:did -join '; ')" }
Test 'self repair: drive that hangs is repaired without being asked' (Fix @($lost, $other) 0 1) "back | pnp /restart-device ${cafe}A; pnp /scan-devices; usbipd bind --force --busid 1-1"
Test 'self repair: drives in Linux are left alone' (Fix @((Dev '1-1' 'A' -Linux), $other) 0 1) ' | '
Test 'self repair: not in the first 8 seconds' (Fix @($lost, $other)) ' | '
Test 'self repair: not more than three times' (Fix @($lost, $other) 3 1) ' | '
# three drives hang at once: one round for all of them
$l3 = 'A', 'C', 'D' | ForEach-Object { Dev $null $_ -Shared }; $script:nodes = @((Node '1-1' "${cafe}A" $p1), (Node '1-3' "${cafe}C" "${p1}3"), (Node '1-4' "${cafe}D" "${p1}4")); $script:world = $l3; $script:did = @(); $script:heals = $false; $script:restarts = @{}
function Invoke-Many($exe, $lists) { $script:did += "$(@($lists).Count)x $(@($lists)[0][0])"; if (@($lists)[0][0] -eq '/restart-device') { $script:world = @((Dev '1-1' 'A' -Forced), (Dev '1-3' 'C' -Forced), (Dev '1-4' 'D' -Forced)) }; foreach ($a in $lists) { 0 } }
$r3 = Restart-Drives @("${I}A", "${I}C", "${I}D"); Test 'three drives at the same time' "$(@($r3.Values) -join ' ') | $($script:did -join '; ')" 'back back back | 3x /restart-device; 1x /scan-devices'

# the service does not start: tried again
$script:svc = 'Stopped'; $script:fail = 2; function Get-Service { [pscustomobject]@{ Status = $script:svc; StartType = 'Automatic' } }; function Restart-Service { throw 'cannot start' }
function Start-Service { if ($script:fail-- -gt 0) { throw 'cannot start' }; $script:svc = 'Running' }
$script:restarted = [DateTime]::MinValue; [IO.File]::WriteAllText("$tmp\restart.txt", "OTL1 restart $([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'))`n"); Invoke-Restart; Test 'full restart fails twice, then starts' "$script:svc $script:fail" 'Running -1'
$script:svc = 'Stopped'; $script:fail = 0; $script:nextLook = [DateTime]::MinValue; Watch-Service; Test 'service found standing still: started' $script:svc 'Running'
Remove-Item function:Get-Service, function:Restart-Service, function:Start-Service
Test 'request file is gone afterwards' (@(Get-ChildItem $tmp -Filter 'restart-drive*').Count) '0'
${function:Get-Usb}, ${function:Get-Nodes}, ${function:Invoke-Usbipd}, ${function:Invoke-Many}, ${function:Get-Kind}, ${function:Get-Record} = $save; Remove-Item function:Start-Sleep

$c = @(Invoke-Many "$env:SystemRoot\System32\cmd.exe" @(, @("/c", "exit 0")) ); $sw = [Diagnostics.Stopwatch]::StartNew(); $c = @(Invoke-Many "$env:SystemRoot\System32\ping.exe" @(1..8 | ForEach-Object { , @("-n", "3", "127.0.0.1") })); Test "eight programs really run at the same time" "$($c.Count) $(@($c | Where-Object { $_ -ne 0 }).Count) $($sw.Elapsed.TotalSeconds -lt 6)" "8 0 True"

# the real machine, read only
$rs = Get-Usb; $rn = @(Get-Nodes); $li = @($rs | Where-Object BusId)
Test 'real: every device usbipd lists is found on its port' (@($li | Where-Object { $b = $_; -not @($rn | Where-Object { $_.Bus -eq $b.BusId -and ($_.Id -eq $b.InstanceId -or $_.Id -eq $b.StubInstanceId) }).Count }).Count) '0'
Test 'real: no listed drive counts as a hub' (@($li | Where-Object { $b = $_; Test-Hub @($rn | Where-Object Bus -eq $b.BusId)[0] $rn }).Count) '0'
Test 'real: every USB hub counts as one' (@($rn | Where-Object { $_.Service -eq 'USBHUB3' -and -not (Test-Hub $_ $rn) }).Count) '0'
"     real: $($li.Count) devices, $(@($rn | Where-Object { Test-Hub $_ $rn }).Count) hubs"
foreach ($x in Get-Stuck $rs $rn) { $q = Get-RestartStep $x.Id $rs $rn $null $true { param($i) 'optical' }; "     real: port $($x.Bus) hangs; the restart would do: $($q.Do) on bus $($q.Bus), $($q.Node -replace '\\[^\\]*$', '')" }
# the tray app's own full restart: only when a drive still hangs after the repairs and nothing at all is in use (needs build.ps1 first)
if (Test-Path "$PSScriptRoot\OpticalTray.exe") {
  $asm = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes("$PSScriptRoot\OpticalTray.exe")); $any = [Reflection.BindingFlags]'Public,NonPublic,Static,Instance'
  function Need([string]$state, [string]$result = 'missing', [bool]$known = $true, [bool]$others = $false) {
    $s = [Activator]::CreateInstance($asm.GetType('Snap')); $put = { param($o, $n, $v) $o.GetType().GetField($n, $any).SetValue($o, $v) }; foreach ($f in 'Service', 'UsbOk', 'LinuxOk') { & $put $s $f $true }; & $put $s 'Others' $others
    $h = [Activator]::CreateInstance($asm.GetType('Drive')); & $put $h 'Stuck' $true; & $put $h 'Restart' $result; $w = [Activator]::CreateInstance($asm.GetType('Drive')); & $put $w 'InLinux' $true; & $put $w 'LinuxKnown' $known; & $put $w 'State' $state
    $l = $s.GetType().GetField('Drives', $any).GetValue($s); [void]$l.Add($h); [void]$l.Add($w); $asm.GetType('Main').GetMethod('NeedsFull', $any).Invoke($null, @($s)) }
  Test 'own full restart: a drive still hangs, the other is empty' (Need 'empty') 'True'
  foreach ($x in 'ripping', 'checking', 'reading', 'left', 'byhand', 'hold') { Test "own full restart: not while a drive is '$x'" (Need $x) 'False' }
  Test 'own full restart: not before the repairs have failed' (Need 'empty' '') 'False'
  Test 'own full restart: not while a restart is going on' (Need 'empty' 'working') 'False'
  Test 'own full restart: not when it is unknown what a drive does' (Need 'empty' 'missing' $false) 'False'
  Test 'own full restart: not while another USB device is in Linux' (Need 'empty' 'missing' $true $true) 'False' }
else { '     the tray app is not built: its own tests were skipped' }
Remove-Item -Recurse -Force $tmp; "$script:bad failed"; exit $script:bad
