# install.ps1 (administrator) : copies the script and the tray app to a folder only administrators can change, starts the service task (SYSTEM) and the
# tray app (as the signed-in user, no admin rights, at every sign-in). Can be run again over an older version. Undo: uninstall.ps1
# Build the tray app first: build.ps1
param([string]$User = (Get-CimInstance Win32_ComputerSystem).UserName, [string]$Wish)      # Wish: text of the first wish file (setup.ps1), so that drives you keep in Windows are never locked
$ErrorActionPreference = 'Stop'; if (-not (Test-Path "$PSScriptRoot\OpticalTray.exe")) { throw 'Run build.ps1 first.' }
 $t = 'C:\Program Files\OpticalToLinux'; $d = 'C:\ProgramData\OpticalToLinux'
if (-not $User) { $User = [Security.Principal.WindowsIdentity]::GetCurrent().Name }
$sid = (New-Object Security.Principal.NTAccount $User).Translate([Security.Principal.SecurityIdentifier])
foreach ($n in 'OpticalToLinux', 'OpticalTray') { Stop-ScheduledTask $n -ErrorAction SilentlyContinue }
Get-Process OpticalTray -ErrorAction SilentlyContinue | Where-Object Path -eq "$t\OpticalTray.exe" | Stop-Process -Force; Start-Sleep 1
New-Item -ItemType Directory -Force $t | Out-Null
Copy-Item -Force "$PSScriptRoot\optical-to-linux.ps1", "$PSScriptRoot\uninstall.ps1", "$PSScriptRoot\OpticalTray.exe" $t

# the wish folder: only this user, administrators and SYSTEM can write or read
$i = New-Item -ItemType Directory -Force $d; if ((Get-Item $d -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "$d is a link" }
$acl = New-Object Security.AccessControl.DirectorySecurity; $acl.SetAccessRuleProtection($true, $false); $acl.SetOwner([Security.Principal.SecurityIdentifier]'S-1-5-32-544')
foreach ($r in @(@('S-1-5-18', 'FullControl'), @('S-1-5-32-544', 'FullControl'), @($sid.Value, 'Modify'))) {
  $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule ([Security.Principal.SecurityIdentifier]$r[0]), $r[1], 'ContainerInherit,ObjectInherit', 'None', 'Allow')) }
Set-Acl -LiteralPath $d -AclObject $acl
if ($Wish) { [IO.File]::WriteAllText("$d\wish.txt", $Wish, (New-Object Text.ASCIIEncoding)) }

$a = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$t\optical-to-linux.ps1`""
$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit 0 -RestartCount 99 -RestartInterval (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew
Register-ScheduledTask -Force -TaskName OpticalToLinux -Action $a -Trigger (New-ScheduledTaskTrigger -AtStartup) -Settings $s -Principal (New-ScheduledTaskPrincipal -UserId SYSTEM -RunLevel Highest) | Out-Null
Start-ScheduledTask OpticalToLinux
Register-ScheduledTask -Force -TaskName OpticalTray -Action (New-ScheduledTaskAction -Execute "$t\OpticalTray.exe") -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $User) -Settings $s -Principal (New-ScheduledTaskPrincipal -UserId $User -LogonType Interactive -RunLevel Limited) | Out-Null
Start-ScheduledTask OpticalTray
