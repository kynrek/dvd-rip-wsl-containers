# build.ps1 : builds OpticalTray.exe with the C# compiler that ships with Windows
Set-Location $PSScriptRoot
& "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /optimize /warn:4 /out:OpticalTray.exe /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Core.dll /r:System.Web.Extensions.dll OpticalTray.cs
exit $LASTEXITCODE
