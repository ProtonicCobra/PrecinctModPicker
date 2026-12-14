param([string]$ModPickerDir = (Join-Path $PSScriptRoot "..\src"), [string]$OutDir = (Join-Path $env:TEMP "pmp-shots"), [string]$Exe)
$ErrorActionPreference = 'Stop'
# Runs the app (the exe when -Exe is given, otherwise ModPicker.ps1) and waits for it to exit.
function Invoke-App([string[]]$AppArgs) {
    $quoted = @($AppArgs | ForEach-Object { if ($_ -match '[\s&]') { '"' + $_ + '"' } else { $_ } })
    if ($Exe) { $p = Start-Process -FilePath $Exe -ArgumentList $quoted -Wait -PassThru }
    else {
        $ps = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', ('"' + (Join-Path $ModPickerDir 'ModPicker.ps1') + '"'))
        $p = Start-Process powershell -ArgumentList ($ps + $quoted) -Wait -PassThru
    }
    return $p.ExitCode
}
$root = Join-Path $env:TEMP 'pmp-gui-test'
if (Test-Path $root) { Remove-Item -Recurse -Force $root }
$env:PMP_DATADIR = Join-Path $root 'data'
# reuse Nexus answers saved by earlier test runs (see Test-Core.ps1), so the self-test sends few or no requests
$sharedCache = Join-Path $env:TEMP 'pmp-test-cache'
if ($env:PMP_TEST_FRESH -ne '1' -and (Test-Path $sharedCache)) { New-Item -ItemType Directory -Force "$env:PMP_DATADIR\cache" | Out-Null; Copy-Item "$sharedCache\*" "$env:PMP_DATADIR\cache" -Force }
. (Join-Path $ModPickerDir 'ModPicker.Core.ps1')
# fake game folder with MelonLoader markers + one installed mod
$game = Join-Path $root 'The Precinct'
New-Item -ItemType Directory -Force "$game\Mods", "$game\MelonLoader" | Out-Null
Set-Content "$game\Precinct.exe" 'x'; Set-Content "$game\version.dll" 'x'
$src = Join-Path $root 'src\CoolMod-2.0'
New-Item -ItemType Directory -Force "$src\UserData" | Out-Null
Set-Content "$src\CoolMod.dll" 'x'; Set-Content "$src\README.txt" 'x'; Set-Content "$src\UserData\CoolMod.cfg" 'x'; Set-Content "$src\config.toml" 'x'
$zip = Join-Path $root 'CoolMod-55-2-0-1782230766.zip'
[IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $root 'src'), $zip)
$st = New-PmpStagingDir; Expand-PmpArchive $zip $st
$plan = Get-PmpInstallPlan (Get-PmpContentRoot $st)
[void](Install-PmpMod $game $plan @{ Name = 'Cool Mod'; Version = '2.0'; ModId = 55; FileId = 1; FileName = 'CoolMod.zip' })
$st2 = New-PmpStagingDir; Set-Content "$st2\Trainer.dll" 'x'
$e2 = Install-PmpMod $game (Get-PmpInstallPlan $st2) @{ Name = 'Manual Trainer'; Version = ''; ModId = 0; FileId = 0; FileName = 'Trainer.dll' }
[void](Set-PmpModEnabled $game $e2.Id $false)
# a second mod that overwrites CoolMod.dll, so the conflict resolver has something to show
$st3 = New-PmpStagingDir; Set-Content "$st3\CoolMod.dll" 'patched'
[void](Install-PmpMod $game (Get-PmpInstallPlan $st3) @{ Name = 'Cool Mod Patch'; Version = '1.1'; ModId = 56; FileId = 2; FileName = 'patch.zip' })
# mods installed by hand (for Refresh install folder), one mod whose files were deleted by hand
Set-Content "$game\Mods\HandMod.dll" 'x'
New-Item -ItemType Directory -Force "$game\BepInEx\plugins\FolderMod" | Out-Null
Set-Content "$game\BepInEx\plugins\FolderMod\FolderMod.dll" 'x'; Set-Content "$game\BepInEx\plugins\FolderMod\readme.txt" 'x'
$st4 = New-PmpStagingDir; Set-Content "$st4\GoneMod.dll" 'x'
$gone = Install-PmpMod $game (Get-PmpInstallPlan $st4) @{ Name = 'Gone Mod'; Version = '1.0'; ModId = 0; FileId = 0; FileName = 'GoneMod.dll' }
Remove-Item "$game\Mods\GoneMod.dll"
# BepInEx installed but never run, and a BepInEx mod whose settings file does not exist yet
New-Item -ItemType Directory -Force "$game\BepInEx\core" | Out-Null; Set-Content "$game\winhttp.dll" 'x'
$st5 = New-PmpStagingDir; New-Item -ItemType Directory -Force "$st5\CameraViews" | Out-Null
Set-Content "$st5\README.txt" "CAMERA VIEWS`r`n`r`nF5 cycles the views.`r`nStartView = TopDown | ThirdPerson | FirstPerson (in BepInEx\config\precinct.camera.views.cfg)" 
Add-Type -OutputAssembly "$st5\CameraViews\CameraViews.dll" -OutputType Library -TypeDefinition @'
using System;
[AttributeUsage(AttributeTargets.Class)] public class BepInPlugin : Attribute { public BepInPlugin(string guid, string name, string version) { } }
[BepInPlugin("precinct.camera.views", "Camera Views", "1.5.8")] public class CameraPlugin { }
'@
[void](Install-PmpMod $game (Get-PmpInstallPlan $st5 'BepInEx') @{ Name = 'Camera Views'; Version = '1.5.8'; ModId = 0; FileId = 0; FileName = 'cam.zip' })
# settings files for the config editor
Set-Content "$game\UserData\MelonPreferences.cfg" -Encoding ASCII -Value @'
[CoolMod]
# Turns the cool feature on
Enabled = true
Speed = 1.5
Greeting = "Hello"

[MelonLoader]
DebugMode = false
'@
New-Item -ItemType Directory -Force "$game\BepInEx\config" | Out-Null
Set-Content "$game\BepInEx\config\com.test.foldermod.cfg" -Encoding ASCII -Value @'
## Settings file was created by plugin FolderMod v1.0.0
## Plugin GUID: com.test.foldermod

[General]

## How many police units to spawn
# Setting type: Int32
# Default value: 4
# Acceptable value range: From 1 to 20
Units = 6

## Difficulty preset
# Setting type: Difficulty
# Default value: Normal
# Acceptable values: Easy, Normal, Hard
Preset = Hard
'@
if (Test-Path $OutDir) { Remove-Item -Recurse -Force $OutDir }
New-Item -ItemType Directory -Force $OutDir | Out-Null
$code = Invoke-App @('-GamePath', $game, '-ScreenshotDir', $OutDir, '-PreviewArchive', $zip)
if (Test-Path "$OutDir\selftest.log") { Get-Content "$OutDir\selftest.log" }
"exit: $code"
Get-ChildItem $OutDir | Select-Object Name, Length | Format-Table -AutoSize | Out-String
if (Test-Path "$env:PMP_DATADIR\cache") { New-Item -ItemType Directory -Force $sharedCache | Out-Null; Copy-Item "$env:PMP_DATADIR\cache\*" $sharedCache -Force }
if (Test-Path "$env:PMP_DATADIR\ratelimit.json") { $rl = ConvertFrom-Json (Get-Content -Raw "$env:PMP_DATADIR\ratelimit.json"); "Nexus requests made by the GUI self-test: $($rl.HourCount)" }
Remove-Item -Recurse -Force $root
