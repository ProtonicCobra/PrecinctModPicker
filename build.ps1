# Builds dist\PrecinctModPicker.exe - a single file with the scripts embedded.
# Uses only what ships with Windows: the .NET Framework 4 C# compiler and PowerShell 5.1's System.Management.Automation.
#   .\build.ps1                 -> version 0.0.0-dev
#   .\build.ps1 -Version 1.2.0  -> stamps 1.2.0 into the exe (the release workflow passes the tag)
param([string]$Version = '0.0.0')
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$src = Join-Path $root 'src'
$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Force -Path $dist | Out-Null

$Version = $Version.TrimStart('v')
if ($Version -notmatch '^\d+(\.\d+){0,3}$') { throw "Version must look like 1.2.0 (got '$Version')." }
$parts = @($Version.Split('.')) + @('0', '0', '0')
$numeric = ($parts[0..3]) -join '.'

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if (-not (Test-Path $csc)) { throw 'csc.exe (.NET Framework 4) not found.' }
$sma = [PSObject].Assembly.Location
if (-not (Test-Path (Join-Path $src 'app.ico'))) { & (Join-Path $root 'tools\New-AppIcon.ps1') | Out-Null }

$info = Join-Path $dist 'AssemblyInfo.g.cs'
@"
using System.Reflection;
[assembly: AssemblyTitle("Precinct Mod Picker")]
[assembly: AssemblyDescription("Mod browser and installer for The Precinct (MelonLoader + Nexus Mods)")]
[assembly: AssemblyProduct("Precinct Mod Picker")]
[assembly: AssemblyVersion("$numeric")]
[assembly: AssemblyFileVersion("$numeric")]
[assembly: AssemblyInformationalVersion("$Version")]
"@ | Set-Content -LiteralPath $info -Encoding UTF8

$out = Join-Path $dist 'PrecinctModPicker.exe'
$cscArgs = @(
    '/nologo', '/target:winexe', '/platform:anycpu', '/optimize+',
    "/out:$out",
    "/win32icon:$(Join-Path $src 'app.ico')",
    "/win32manifest:$(Join-Path $src 'app.manifest')",
    "/reference:$sma", '/reference:System.Windows.Forms.dll', '/reference:System.Drawing.dll',
    "/resource:$(Join-Path $src 'ModPicker.Core.ps1'),ModPicker.Core.ps1",
    "/resource:$(Join-Path $src 'ModPicker.ps1'),ModPicker.ps1",
    (Join-Path $src 'Launcher.cs'), (Join-Path $src 'PmpNative.cs'), $info
)
& $csc @cscArgs
if ($LASTEXITCODE -ne 0) { throw "csc failed with exit code $LASTEXITCODE" }
Remove-Item -LiteralPath $info
$size = (Get-Item $out).Length
"Built $out v$Version ($([Math]::Round($size / 1KB)) KB)"
