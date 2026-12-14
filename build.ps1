# Builds dist\PrecinctModPicker.exe - a single file with the scripts embedded - and
# dist\PrecinctModPicker-<version>.zip: the exe with LICENSE.txt (GPL-3.0) and a short README.txt.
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
[assembly: AssemblyDescription("Mod browser and installer for The Precinct (MelonLoader and BepInEx mods from Nexus Mods)")]
[assembly: AssemblyCopyright("Copyright (C) 2026 ProtonicCobra. Licensed under the GNU GPL v3 or later.")]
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

# The exe in a zip with the licence and a short readme: the GPL travels with the program.
$zipName = "PrecinctModPicker-$Version.zip"
$zipPath = Join-Path $dist $zipName
$stage = Join-Path $dist 'zip-staging'
$appRoot = Join-Path $stage 'PrecinctModPicker'
if (Test-Path $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $appRoot | Out-Null
Copy-Item -LiteralPath $out -Destination (Join-Path $appRoot 'PrecinctModPicker.exe')
$readme = @(
    "Precinct Mod Picker $Version",
    'A mod browser and installer for The Precinct (MelonLoader and BepInEx mods from Nexus Mods).',
    '',
    'To run it:',
    '  1. Extract the PrecinctModPicker folder anywhere you can write to (not Program Files).',
    '  2. Double-click PrecinctModPicker.exe. That one file is the whole app.',
    '',
    'Settings, your API key and the list of installed mods are kept in %APPDATA%\PrecinctModPicker',
    '(or in PrecinctModPicker-data next to the exe in portable mode).',
    '',
    'There is no support for pirated copies of The Precinct.',
    'Source code, help and issues: https://github.com/ProtonicCobra/PrecinctModPicker',
    '',
    'Copyright (C) 2026 ProtonicCobra',
    'This program is free software: you can redistribute it and/or modify it under the terms of the',
    'GNU General Public License as published by the Free Software Foundation, either version 3 of the',
    'License, or (at your option) any later version. It comes with ABSOLUTELY NO WARRANTY; see LICENSE.txt.',
    'The source code is at the address above.'
) -join "`r`n"
[IO.File]::WriteAllText((Join-Path $appRoot 'README.txt'), $readme + "`r`n")
$lic = Join-Path $root 'LICENSE'
if (-not (Test-Path $lic)) { throw 'LICENSE not found: the zip must carry the licence.' }
[IO.File]::WriteAllText((Join-Path $appRoot 'LICENSE.txt'), (([IO.File]::ReadAllText($lic)) -replace "`r?`n", "`r`n"))
if (Test-Path $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
# entries written one by one: .NET Framework's CreateFromDirectory stores "\" in names, which breaks the zip standard
$fs = [IO.File]::Open($zipPath, 'CreateNew')
$za = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
try {
    $base = [IO.Path]::GetFullPath($stage).TrimEnd('\') + '\'
    foreach ($f in (Get-ChildItem -LiteralPath $stage -Recurse -File | Sort-Object FullName)) {
        $name = $f.FullName.Substring($base.Length).Replace('\', '/')
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($za, $f.FullName, $name, [IO.Compression.CompressionLevel]::Optimal)
    }
} finally { $za.Dispose(); $fs.Dispose() }
Remove-Item -LiteralPath $stage -Recurse -Force
"Built $zipPath ($([Math]::Round((Get-Item $zipPath).Length / 1KB)) KB)"
