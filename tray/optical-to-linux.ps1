# optical-to-linux.ps1 : keeps Windows out of USB optical drives. Runs as a scheduled task (SYSTEM, at startup), installed by install.ps1.
# Default: a USB device whose Windows children are ONLY optical drives (USBSTOR\CDROM...) is shared by force with usbipd: Windows cannot use it any more.
# Linux attaches it by itself (dvdrip-attach.timer, every 10 s). Everything else is left alone.
# A drive that is in Linux (maybe ripping) is touched only when the user asked for it in the tray app (OpticalTray.exe): give it to Windows, or restart it.
#
# Wish file, written by the tray app, untrusted: C:\ProgramData\OpticalToLinux\wish.txt
#   OTL1
#   lockout on|off
#   drive windows|linux USB\VID_xxxx&PID_xxxx\INSTANCE
# Missing or not exactly in this form: lock-out on, and drives given to Windows by the last good file stay there (wish.last). A wish can only ever move optical drives between Windows and Linux.
# lockout off: drives are shared the normal way, so Linux still takes them but Windows sees them for a moment. "drive linux" locks that one anyway.
# Restart request, also from the tray app: restart.txt beside the wish file, one line "OTL1 restart 2026-12-24T01:30:00Z" (UTC, at most 60 s old). It restarts the service usbipd,
# which frees a drive that the USB sharing holds on to. At most once a minute. The tray app warns when a drive is ripping; the user may force it.
# Restart of single drives: restart-drive.txt, at most 16 lines "OTL1 restart-drive 2026-12-24T01:30:00Z USB\VID_xxxx&PID_xxxx\INSTANCE", optical drives only, same freshness. For that drive only:
# detach it from Linux, look what sits on its USB port, and when usbipd does not list the drive, restart the device on exactly that port (pnputil). Never a hub, never another device.
# ports.txt (own folder) remembers each drive's last port: InstanceId|bus|location path. The result goes to status.json (restarts), drives that hang in the USB sharing too (stuck).
# Kept in the script's own (administrators only) folder: known.txt = devices seen as optical, status.json = heartbeat for the tray app, the log.
# Linux reports a locked device that turns out not to be optical (a disk dock in an old drive's port) in $NotOptical; it is given back to Windows.
param([switch]$DryRun, [switch]$Once, [switch]$Library,
  [string]$Wish = 'C:\ProgramData\OpticalToLinux\wish.txt', [string]$NotOptical = 'C:\ProgramData\OpticalToLinux\not-optical', [string]$Data = $PSScriptRoot)
$u = 'C:\Program Files\usbipd-win\usbipd.exe'; $log = Join-Path $Data 'optical-to-linux.log'; $knownFile = Join-Path $Data 'known.txt'; $statusFile = Join-Path $Data 'status.json'; $portsFile = Join-Path $Data 'ports.txt'
$idForm = '^USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}\\[A-Za-z0-9&._#-]{1,100}$'; $busForm = '^[0-9]{1,3}-[0-9]{1,3}$'

function Log($s) { $l = "$(Get-Date -Format 'MM-dd HH:mm:ss') $s"; if ($DryRun) { return $l }
  if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -gt 2MB) { Move-Item -Force -LiteralPath $log "$log.old" }; Add-Content -LiteralPath $log $l }

function Read-Small([string]$path, [int]$max) {      # text of a small ordinary file, or $null
  try { $i = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    if ($i.PSIsContainer -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
    $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite,Delete')
    try { $b = New-Object byte[] ($max + 1); $n = 0; while ($n -le $max -and ($r = $fs.Read($b, $n, $max + 1 - $n)) -gt 0) { $n += $r } } finally { $fs.Close() }
    if ($n -gt $max) { return $null }; [Text.Encoding]::ASCII.GetString($b, 0, $n) } catch { $null } }

function ConvertFrom-Wish($text) {      # -> Lockout, Drives (InstanceId -> windows|linux), Ok. One bad line makes the whole file invalid
  $bad = [pscustomobject]@{ Lockout = $true; Drives = @{}; Ok = $false }
  if (-not $text) { return $bad }
  $l = @(($text -replace "`r`n", "`n").TrimEnd("`n") -split "`n"); if ($l.Count -lt 2 -or $l.Count -gt 66 -or $l[0] -cne 'OTL1' -or $l[1] -cnotmatch '^lockout (on|off)$') { return $bad }
  $on = $Matches[1] -ceq 'on'; $d = @{}
  for ($i = 2; $i -lt $l.Count; $i++) {
    if ($l[$i] -cnotmatch '^drive (windows|linux) (.{10,140})$') { return $bad }
    $w = $Matches[1]; $id = $Matches[2]; if ($id -cnotmatch $idForm -or $d.ContainsKey($id)) { return $bad }; $d[$id] = $w }
  [pscustomobject]@{ Lockout = $on; Drives = $d; Ok = $true } }

function Get-Wish {
  $keep = Join-Path $Data 'wish.last'; $text = Read-Small $Wish 8192; $w = ConvertFrom-Wish $text
  if (-not $w.Ok) { Start-Sleep -Milliseconds 300; $text = Read-Small $Wish 8192; $w = ConvertFrom-Wish $text }      # maybe just being replaced
  if ($w.Ok) { if (-not $DryRun -and $text -cne (Read-Small $keep 8192)) { [IO.File]::WriteAllText($keep, $text) }; return $w }
  $old = ConvertFrom-Wish (Read-Small $keep 8192); foreach ($k in @($old.Drives.Keys)) { if ($old.Drives[$k] -eq 'windows') { $w.Drives[$k] = 'windows' } }; $w }

function Get-Kind([string]$id) {      # what Windows says is behind this USB device now: optical | other | unknown (no storage child)
  $c = @((Get-PnpDeviceProperty -InstanceId $id -KeyName DEVPKEY_Device_Children -ErrorAction SilentlyContinue).Data | Where-Object { $_ })
  if (-not $c) { return 'unknown' }
  if (@($c | Where-Object { $_ -notlike 'USBSTOR\CDROM*' }).Count) { 'other' } else { 'optical' } }

function Get-Record([string]$id) {      # the same from Windows' own records, for a device Windows cannot see into now (it is in Linux)
  $enum = 'HKLM:\SYSTEM\CurrentControlSet\Enum'; $prefix = (Get-ItemProperty -LiteralPath "$enum\$id" -ErrorAction SilentlyContinue).ParentIdPrefix
  $start = if ($prefix) { "$prefix&" } else { "$(($id -split '\\')[-1])&" }; $cd = 0; $other = 0
  foreach ($k in Get-ChildItem "$enum\USBSTOR" -ErrorAction SilentlyContinue) { foreach ($s in $k.GetSubKeyNames()) {
    if ($s.StartsWith($start, [StringComparison]::OrdinalIgnoreCase)) { if ($k.PSChildName -like 'CdRom&*') { $cd++ } else { $other++ } } } }
  if ($other) { 'other' } elseif ($cd) { 'optical' } else { 'unknown' } }

# The decisions, without doing anything. State = usbipd's devices, Known = set of instance IDs, KindOf/RecordOf = the two functions above.
# Do: lock (bind --force) | give (detach, unbind) | giveaway (unbind by GUID, not plugged in) | unlock (unbind, normal bind) | notoptical (unbind)
function Get-Plan($State, $W, $Known, [string[]]$NotOpt, [scriptblock]$KindOf, [scriptblock]$RecordOf) {
  foreach ($x in $State) {
    $id = [string]$x.InstanceId; if ($id -notmatch $idForm) { continue }
    $act = { param($do) [pscustomobject]@{ Do = $do; BusId = [string]$x.BusId; InstanceId = $id; Guid = [string]$x.PersistedGuid } }
    $isKnown = $Known.ContainsKey($id) -or (($x.IsForced -or $W.Drives[$id] -eq 'windows') -and (& $RecordOf $id) -eq 'optical'); $want = $W.Drives[$id]
    if (-not $x.BusId) {      # not plugged in, but usbipd remembers it: forget it when Windows shall have it
      if ($want -eq 'windows' -and $x.PersistedGuid -and $isKnown) { & $act 'giveaway' }; continue }
    if ($x.BusId -notmatch $busForm) { continue }
    if ($want -eq 'windows') {
      if (($x.ClientIPAddress -or $x.PersistedGuid) -and $isKnown) { & $act 'give' }; continue }
    if ($x.ClientIPAddress) { continue }      # in Linux now, and nobody asked for it
    if ($x.IsForced) {
      if (-not $isKnown) { continue }      # locked by hand, and never seen as optical
      if ($NotOpt -ccontains $x.BusId) { & $act 'notoptical' } elseif (-not $W.Lockout -and $want -ne 'linux') { & $act 'unlock' }; continue }
    if (-not $W.Lockout -and $want -ne 'linux') { continue }
    if ((& $KindOf $id) -eq 'optical') { & $act 'lock' } } }

function Get-Usb { try { $j = (& $u state 2>$null | Out-String | ConvertFrom-Json); if ($null -eq $j.Devices) { return $null }; , @($j.Devices) } catch { $null } }
function Read-Known { $k = @{}; foreach ($l in ([string](Read-Small $knownFile 65536) -split "`r?`n")) { if ($l -match $idForm) { $k[$l] = 1 } }; $k }
function Save-Known($k) { if (-not $DryRun) { @($k.Keys | Sort-Object) | Set-Content -LiteralPath $knownFile -Encoding ascii } }
function Invoke-Usbipd([string[]]$a) { $o = (& $u @a 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -notmatch 'info:' }) -join ' '; if ($LASTEXITCODE) { Log "  $($a[0]) failed ($LASTEXITCODE): $o"; $false } else { $true } }

function Invoke-Plan($p, $known) {      # one action. The device is looked up again right before, so a changed port is never hit
  $what = "$($p.BusId) $($p.InstanceId -replace '\\[^\\]*$', '')"
  if ($DryRun) { Log "WOULD $($p.Do) $what"; return }
  $now = @(Get-Usb | ForEach-Object { $_ } | Where-Object InstanceId -eq $p.InstanceId)[0]
  if (-not $now -or [string]$now.BusId -ne $p.BusId -or ($p.Do -ne 'give' -and $now.ClientIPAddress)) { return }
  $b = @('--busid', $p.BusId)
  switch ($p.Do) {
    lock { $known[$p.InstanceId] = 1; Save-Known $known; if (Invoke-Usbipd (@('bind', '--force') + $b)) { Log "LOCKED $what" } }
    unlock { if ((Invoke-Usbipd (@('unbind') + $b)) -and (Invoke-Usbipd (@('bind') + $b))) { Log "UNLOCKED $what (lock-out is off)" } }
    notoptical { if (Invoke-Usbipd (@('unbind') + $b)) { $known.Remove($p.InstanceId); Save-Known $known; Remove-Item -LiteralPath $NotOptical -Force -ErrorAction SilentlyContinue; Log "NOT OPTICAL ${what}: given back to Windows" } }
    giveaway { if ($p.Guid -match '^[0-9a-fA-F-]{36}$' -and (Invoke-Usbipd @('unbind', '--guid', $p.Guid))) { Log "GIVEN TO WINDOWS (not plugged in) $what" } }
    give { $known[$p.InstanceId] = 1; Save-Known $known
      # unbind first asks usbipd to forget the share, so the Linux timer cannot take the drive back in between; detach ends a connection that is left
      $ok = Invoke-Usbipd (@('unbind') + $b)
      $left = @(Get-Usb | ForEach-Object { $_ } | Where-Object InstanceId -eq $p.InstanceId)[0]
      if ($left -and $left.BusId -and $left.ClientIPAddress) { [void](Invoke-Usbipd (@('detach', '--busid', $left.BusId))) }
      Log "GIVEN TO WINDOWS $what$(if (-not $ok) { ' (not finished, tried again)' })" } } }

# --- restart of single drives ---
function ConvertFrom-DriveRestart($text, [DateTime]$now) {      # -> InstanceIds asked for. One bad or old line makes the whole file invalid
  if (-not $text) { return }
  $l = @(($text -replace "`r`n", "`n").TrimEnd("`n") -split "`n"); if ($l.Count -gt 16) { return }; $ids = @()
  foreach ($x in $l) {
    if ($x -cnotmatch '\AOTL1 restart-drive (\S{20}) (.{10,140})\z') { return }; $time = $Matches[1]; $id = $Matches[2]
    if ($id -cnotmatch $idForm -or $ids -contains $id -or -not (Test-Restart "OTL1 restart $time" $now ([DateTime]::MinValue))) { return }; $ids += $id }
  $ids }

# Asked from Windows directly: Get-PnpDeviceProperty with many devices at once now and then leaves some out without an error.
Add-Type -Namespace Otl -Name Dev -MemberDefinition @"
[StructLayout(LayoutKind.Sequential)] struct Key { public Guid G; public uint Id; }
[DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)] static extern int CM_Locate_DevNodeW(out uint node, string id, uint flags);
[DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)] static extern int CM_Get_DevNode_PropertyW(uint node, ref Key key, out uint type, byte[] data, ref uint size, uint flags);
public static string[] Get(string id, uint[] keys) {      // first string of each property, null = the device is not present
  uint n; if (CM_Locate_DevNodeW(out n, id, 0) != 0) return null; var r = new string[keys.Length];
  for (int i = 0; i < keys.Length; i++) { var k = new Key { G = new Guid("a45c254e-df1c-4efd-8020-67d146a850e0"), Id = keys[i] }; uint t, s = 8192; var b = new byte[s];
    r[i] = CM_Get_DevNode_PropertyW(n, ref k, out t, b, ref s, 0) == 0 ? System.Text.Encoding.Unicode.GetString(b, 0, (int)s).Split('\0')[0] : ""; }
  return r; }
"@
function Get-Nodes {      # every USB device present in Windows: Id, Bus (as usbipd numbers it: hub-port), Path (stays the same after a reboot), Service. Reads only
  foreach ($i in @(Get-CimInstance Win32_PnPEntity -Filter "PNPDeviceID LIKE 'USB\\%' AND Present=TRUE" -ErrorAction Stop | ForEach-Object PNPDeviceID)) {
    if ($i -match '&MI_\d\d') { continue }; $q = [Otl.Dev]::Get($i, @(15, 37, 6)); if (-not $q) { continue }
    $bus = if ($q[0] -match '^Port_#(\d+)\.Hub_#(\d+)$') { "$([int]$Matches[2])-$([int]$Matches[1])" } else { '' }
    [pscustomobject]@{ Id = $i; Bus = $bus; Path = $q[1]; Service = $q[2] } } }

function Test-Hub($n, $nodes) { $n.Service -match 'hub' -or $n.Id -match 'ROOT_HUB' -or ($n.Path -and @($nodes | Where-Object { $_.Path -and $_.Path.StartsWith("$($n.Path)#USB(", [StringComparison]::OrdinalIgnoreCase) }).Count) }
function Get-Tail([string]$id) { ($id -split '\\')[-1] }

function Get-Stuck($state, $nodes) {      # the sharing's placeholders (driver VBoxUSB) that usbipd does not list: Id = the drive's InstanceId when usbipd still remembers it
  $live = @($state | Where-Object BusId)
  foreach ($n in $nodes) { if ($n.Service -ne 'VBoxUSB' -or -not $n.Bus -or @($live | Where-Object { $_.BusId -eq $n.Bus -or $_.StubInstanceId -eq $n.Id -or $_.InstanceId -eq $n.Id }).Count) { continue }
    $o = @($state | Where-Object { -not $_.BusId -and (Get-Tail $_.InstanceId) -eq (Get-Tail $n.Id) })
    [pscustomobject]@{ Node = $n.Id; Bus = $n.Bus; Id = $(if ($o.Count -eq 1) { [string]$o[0].InstanceId } else { '' }) } } }

# What to do next for one drive, without doing it. Port = @{ Bus; Path } remembered, or $null. First = nothing done yet.
# Do: detach | back (usbipd lists it, nothing to do) | node (restart the device Node) | scan (nothing on the port) | refuse (Why)
function Get-RestartStep([string]$id, $state, $nodes, $port, [bool]$First, [scriptblock]$KindOf) {
  $r = { param($do, $node, $why) [pscustomobject]@{ Do = $do; Bus = $(if ($dev) { [string]$dev.BusId } elseif ($n) { $n.Bus } else { '' }); Node = [string]$node; Why = $why } }
  $n = $null; $dev = @($state | Where-Object { $_.BusId -and $_.InstanceId -eq $id })[0]
  if ($dev) {
    if ($dev.BusId -notmatch $busForm) { return & $r 'refuse' '' 'bad bus number' }
    if (-not $First) { return & $r 'back' }
    if ($dev.ClientIPAddress) { return & $r 'detach' }
    if (-not $dev.IsForced -and (& $KindOf $id) -eq 'other') { return & $r 'refuse' '' 'not an optical drive now' }
    $n = @($nodes | Where-Object { $_.Bus -eq $dev.BusId -and ($_.Id -eq $id -or $_.Id -eq $dev.StubInstanceId) })[0]
    if (-not $n) { return & $r 'scan' }
    if (Test-Hub $n $nodes) { return & $r 'refuse' '' 'a hub' }
    return & $r 'node' $n.Id }
  # usbipd does not list it: first the remembered port (by its path, else its number), then a placeholder that carries the drive's own number
  $at = if ($port) { @($nodes | Where-Object { if ($port.Path) { $_.Path -eq $port.Path } else { $_.Bus -eq $port.Bus } })[0] }
  $stuck = @(Get-Stuck $state $nodes); $mine = @($stuck | Where-Object { $_.Id -eq $id }); $why = ''
  if ($at) { $n = $at
    if (Test-Hub $at $nodes) { $why = 'a hub is on its port' }
    elseif (@($state | Where-Object { $_.BusId -and ($_.BusId -eq $at.Bus -or $_.StubInstanceId -eq $at.Id -or $_.InstanceId -eq $at.Id) }).Count) { $why = 'another device is on its port' }
    elseif ($at.Id -eq $id -and (& $KindOf $id) -eq 'other') { $why = 'not an optical drive now' }
    elseif ($at.Id -eq $id -or @($stuck | Where-Object { $_.Node -eq $at.Id -and (-not $_.Id -or $_.Id -eq $id) }).Count) { return & $r 'node' $at.Id }
    else { $why = 'another device is on its port' } }
  if ($mine.Count -eq 1) { $n = @($nodes | Where-Object Id -eq $mine[0].Node)[0]; if (-not (Test-Hub $n $nodes)) { return & $r 'node' $n.Id } }
  if ($why) { return & $r 'refuse' '' $why }
  & $r 'scan' }

function Read-Ports { $h = @{}; foreach ($l in ([string](Read-Small $portsFile 65536) -split "`r?`n")) { $f = $l -split '\|'; if ($f.Count -eq 3 -and $f[0] -match $idForm -and $f[1] -match $busForm) { $h[$f[0]] = @{ Bus = $f[1]; Path = $f[2] } } }; $h }
function Update-Ports($state, $nodes, $known) {      # remember where each optical drive is now
  $h = Read-Ports; $new = $false
  foreach ($x in $state) { $i = [string]$x.InstanceId; if (-not $x.BusId -or $x.BusId -notmatch $busForm -or $i -notmatch $idForm -or -not ($known.ContainsKey($i) -or $script:optical[$i])) { continue }
    $path = [string]@($nodes | Where-Object Bus -eq $x.BusId)[0].Path; if (-not $path) { continue }
    if (-not $h[$i] -or $h[$i].Bus -ne $x.BusId -or $h[$i].Path -ne $path) { $h[$i] = @{ Bus = $x.BusId; Path = $path }; $new = $true } }
  if ($new -and -not $DryRun) { @($h.Keys | Sort-Object | ForEach-Object { "$_|$($h[$_].Bus)|$($h[$_].Path)" }) | Set-Content -LiteralPath $portsFile -Encoding ascii } }

function Invoke-Pnp([string[]]$a) { $o = (& "$env:SystemRoot\System32\pnputil.exe" @a 2>&1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ -and $_ -notmatch '^Microsoft PnP' }) -join ' '; Log "  pnputil $($a[0]): exit $LASTEXITCODE. $o" }
function Wait-Listed([string]$id, [int]$seconds) {      # usbipd's record of the drive as soon as it lists it with a bus number
  $end = [DateTime]::UtcNow.AddSeconds($seconds); do { Start-Sleep -Milliseconds 700; $x = @(Get-Usb | ForEach-Object { $_ } | Where-Object { $_.BusId -and $_.InstanceId -eq $id })[0]; if ($x) { return $x } } while ([DateTime]::UtcNow -lt $end) }

function Invoke-DriveRestart([string]$id) {      # -> back | missing | refused | inlinux. Every step goes to the log
  $what = $id -replace '\\[^\\]*$', ''; $first = $true; $restartedNode = ''
  foreach ($try in 1..3) {
    $state = Get-Usb; if ($null -eq $state) { Log '  usbipd does not answer'; return 'missing' }
    $nodes = @(Get-Nodes); $s = Get-RestartStep $id $state $nodes (Read-Ports)[$id] $first { param($i) Get-Kind $i }
    Log "  step ${try}: $($s.Do) bus '$($s.Bus)' device '$($s.Node -replace '\\[^\\]*$', '')' $($s.Why)"
    switch ($s.Do) {
      back { return 'back' }
      refuse { return 'refused' }
      detach { $ok = Invoke-Usbipd @('detach', '--busid', $s.Bus); Start-Sleep -Milliseconds 1500
        $x = Wait-Listed $id 6; if (-not $ok -and $x -and $x.ClientIPAddress) { return 'inlinux' }
        Log "  after detach: $(if ($x) { "listed on $($x.BusId)" } else { 'not listed by usbipd' })" }
      node { # a placeholder that a restart did not free is taken out of Windows' list; the scan finds the drive on its port again
        Invoke-Pnp @($(if ($restartedNode -eq $s.Node -and $s.Node -match '^USB\\VID_80EE&PID_CAFE\\') { '/remove-device' } else { '/restart-device' }), $s.Node); $restartedNode = $s.Node; Invoke-Pnp @('/scan-devices'); $x = Wait-Listed $id 8; Log "  after restart: $(if ($x) { "listed on $($x.BusId)" } else { 'not listed by usbipd' })" }
      scan { Log '  nothing on its port'; Invoke-Pnp @('/scan-devices'); $x = Wait-Listed $id 8; if (-not $x) { return 'missing' } } }
    $first = $false }
  if (Wait-Listed $id 1) { 'back' } else { 'missing' } }

function Invoke-DriveRestarts {      # takes the request file away first, so that a request written meanwhile is not lost
  $f = Join-Path (Split-Path $Wish) 'restart-drive.txt'; if (-not [IO.File]::Exists($f)) { return $false }
  $g = "$f.taken"; [IO.File]::Delete($g); [IO.File]::Move($f, $g); $text = Read-Small $g 4096; [IO.File]::Delete($g)
  $ids = @(ConvertFrom-DriveRestart $text ([DateTime]::UtcNow)); if (-not $ids) { Log 'drive restart request ignored (not valid or too old)'; return $false }
  $known = Read-Known
  foreach ($id in $ids) {
    if (-not $known.ContainsKey($id) -and (Get-Record $id) -ne 'optical') { Log "drive restart ignored, not known as optical: $($id -replace '\\[^\\]*$', '')"; continue }
    Log "RESTART OF ONE DRIVE asked for in the tray app: $($id -replace '\\[^\\]*$', '')"
    $script:restarts[$id] = @{ id = $id; at = [DateTime]::UtcNow; result = 'working' }; Write-Status (Get-Wish) (Get-Usb) $known
    $r = try { Invoke-DriveRestart $id } catch { Log "  failed: $_"; 'missing' }
    $script:restarts[$id] = @{ id = $id; at = [DateTime]::UtcNow; result = [string]$r }; Log "  result: $r"
    try { Invoke-Scan } catch { Log "scan failed: $_" } }      # lock it as usual, before the next drive
  $true }

$script:restarts = @{}; $script:stuck = @()
function Write-Status($w, $state, $known) {      # read by the tray app; this folder is writable for administrators only, so no link can be planted here
  if ($DryRun) { return }
  $d = @(foreach ($x in $state) { $id = [string]$x.InstanceId; if ($id -match $idForm -and ($known.ContainsKey($id) -or $w.Drives.ContainsKey($id) -or $script:optical[$id])) { @{ id = $id; want = [string]$w.Drives[$id] } } })
  $t = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
  (@{ version = 1; heartbeat = $t; lockout = [bool]$w.Lockout; wishOk = [bool]$w.Ok; usbipd = ($null -ne $state); drives = $d; stuck = @($script:stuck)
      restarts = @($script:restarts.Values | Where-Object { ([DateTime]::UtcNow - $_.at).TotalMinutes -lt 30 } | ForEach-Object { @{ id = $_.id; at = $_.at.ToString('yyyy-MM-ddTHH:mm:ssZ'); result = $_.result } }) } | ConvertTo-Json -Compress -Depth 4) | Set-Content -LiteralPath "$statusFile.new" -Encoding ascii
  Move-Item -Force -LiteralPath "$statusFile.new" $statusFile }

function Test-Restart($text, [DateTime]$now, [DateTime]$lastRestart) {      # is this a valid, fresh request, and is the last restart long enough ago?
  if ([string]$text -cnotmatch '\AOTL1 restart (\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ)\r?\n?\z') { return $false }
  $t = [DateTime]::MinValue; if (-not [DateTime]::TryParseExact($Matches[1], 'yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture, 'AssumeUniversal,AdjustToUniversal', [ref]$t)) { return $false }
  $age = ($now - $t).TotalSeconds; $age -ge -5 -and $age -le 60 -and ($now - $lastRestart).TotalSeconds -ge 60 }

function Invoke-Restart {
  $f = Join-Path (Split-Path $Wish) 'restart.txt'; if (-not [IO.File]::Exists($f)) { return }
  $text = Read-Small $f 200; [IO.File]::Delete($f); $now = [DateTime]::UtcNow
  if (-not (Test-Restart $text $now $script:restarted)) { Log 'restart request ignored (not valid, too old, or the last one was under a minute ago)'; return }
  $script:restarted = $now; Log 'RESTART of the USB sharing asked for in the tray app'
  try { Restart-Service usbipd -Force -ErrorAction Stop; $script:repairAt = [DateTime]::UtcNow.AddSeconds(25); Log "USB sharing restarted: $((Get-Service usbipd).Status)" } catch { Log "restart failed: $_"      # Windows sometimes gives up on the start at once (2026-12-23); without the service no drive is in Linux
    foreach ($i in 1..5) { Start-Sleep 3; try { Start-Service usbipd -ErrorAction Stop } catch { Log "  start ${i}: $_" }
      if ((Get-Service usbipd).Status -eq 'Running') { $script:repairAt = [DateTime]::UtcNow.AddSeconds(25); Log "  start ${i}: running"; break } } } }

# A restart of the USB sharing can leave drives hanging as placeholders (8 of 16 on 2026-12-23). They are in neither Windows nor Linux, so restarting them disturbs nothing.
function Repair-Stuck {
  if ($null -eq $script:repairAt -or [DateTime]::UtcNow -lt $script:repairAt) { return }; $script:repairAt = $null
  Invoke-Scan; $ids = @($script:stuck | ForEach-Object { $_.id }); Log "after the restart of the USB sharing: $($ids.Count) drives hang"
  foreach ($id in $ids) { if (@($script:stuck | ForEach-Object { $_.id }) -notcontains $id) { continue }      # came free meanwhile, maybe in Linux already: leave it alone
    $r = try { Invoke-DriveRestart $id } catch { Log "  failed: $_"; 'missing' }
    $script:restarts[$id] = @{ id = $id; at = [DateTime]::UtcNow; result = [string]$r }; Log "  repaired $($id -replace '\\[^\\]*$', ''): $r"; Invoke-Scan } }

$script:repairAt = $null; $script:restarted = [DateTime]::MinValue; $script:optical = @{}
function Invoke-Scan {
  $w = Get-Wish; $state = Get-Usb; $known = Read-Known
  if ($null -ne $state) {
    $no = @(([string](Read-Small $NotOptical 2048)) -split "`r?`n" | Where-Object { $_ -match $busForm })
    foreach ($p in @(Get-Plan $state $w $known $no { param($i) Get-Kind $i } { param($i) Get-Record $i })) { Invoke-Plan $p $known }
    foreach ($x in $state) { $i = [string]$x.InstanceId; if ($x.BusId -and $i -match $idForm -and -not $script:optical.ContainsKey($i)) { $script:optical[$i] = (Get-Record $i) -eq 'optical' } }
    $state = Get-Usb; $nodes = try { @(Get-Nodes) } catch { Log "device list: $_"; @() }
    if ($null -ne $state) { Update-Ports $state $nodes $known
      $script:stuck = @(Get-Stuck $state $nodes | Where-Object { $_.Id -match $idForm -and ($known.ContainsKey($_.Id) -or (Get-Record $_.Id) -eq 'optical') } | ForEach-Object { @{ id = $_.Id } }) } }
  Write-Status $w $state $known }

if ($Library) { return }
if ($Once -or $DryRun) { Invoke-Scan; return }
Log 'started'; Register-CimIndicationEvent -Query 'SELECT * FROM Win32_DeviceChangeEvent WHERE EventType = 2 OR EventType = 3' -SourceIdentifier usb -ErrorAction SilentlyContinue
$last = [DateTime]::MinValue; $stamp = $null
while ($true) {      # at once after a USB change or a new wish, else every 20 s (heartbeat)
  $ev = Wait-Event -SourceIdentifier usb -Timeout 1; if ($ev) { Start-Sleep -Milliseconds 700; Get-Event -SourceIdentifier usb -ErrorAction SilentlyContinue | Remove-Event }
  try { Invoke-Restart } catch { Log "restart request: $_" }
  try { Repair-Stuck } catch { Log "repair: $_" }
  try { if (Invoke-DriveRestarts) { $last = [DateTime]::UtcNow } } catch { Log "drive restart request: $_" }
  $s = try { [IO.File]::GetLastWriteTimeUtc($Wish) } catch { $null }
  if ($ev -or $s -ne $stamp -or ([DateTime]::UtcNow - $last).TotalSeconds -ge 20) { $stamp = $s; try { Invoke-Scan } catch { Log "scan failed: $_" }; $last = [DateTime]::UtcNow } }
