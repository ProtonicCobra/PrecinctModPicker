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
if (Test-Path $OutDir) { Remove-Item -Recurse -Force $OutDir }
New-Item -ItemType Directory -Force $OutDir | Out-Null
$code = Invoke-App @('-GamePath', $game, '-ScreenshotDir', $OutDir, '-PreviewArchive', $zip)
if (Test-Path "$OutDir\selftest.log") { Get-Content "$OutDir\selftest.log" }
"exit: $code"
Get-ChildItem $OutDir | Select-Object Name, Length | Format-Table -AutoSize | Out-String
Remove-Item -Recurse -Force $root
