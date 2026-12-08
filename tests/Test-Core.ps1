param([string]$ModPickerDir = (Join-Path $PSScriptRoot "..\src"), [string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:TEMP ('pmp-test-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
$env:PMP_DATADIR = Join-Path $root 'data'
. (Join-Path $ModPickerDir 'ModPicker.Core.ps1')
$fail = 0
function Check($name, $cond) { if ($cond) { "PASS  $name" } else { "FAIL  $name"; $script:fail++ } }

# --- syntax of both scripts
foreach ($f in 'ModPicker.Core.ps1', 'ModPicker.ps1') {
    $p = Join-Path $ModPickerDir $f
    if (Test-Path $p) { $errs = $null; [void][Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$errs); Check "parse $f" ($errs.Count -eq 0); $errs | ForEach-Object { "   $($_.Extent.StartLineNumber): $($_.Message)" } }
}

# --- API (v2, no key)
$r = Get-NexusMods $null
Check "v2 mod list ($($r.Mods.Count) mods via $($r.Source))" ($r.Mods.Count -gt 20)
$m = $r.Mods | Where-Object ModId -eq 12
Check "mod 12 has name/thumb" ($m.Name -and $m.Thumbnail)
"   adult mods: $(@($r.Mods | Where-Object Adult).Count)"
$files = Get-NexusModFiles 12 $null
Check "files for mod 12 ($($files.Count)), first is Main" ($files[0].Category -eq 'MAIN')
"   first file: $($files[0].Name) v$($files[0].Version) $(Format-PmpSize $files[0].Size) $($files[0].Date)"
$info = Get-NexusModInfo 12 $null
Check "mod info 12 -> $($info.Name)" ($info.Name -like '*Mod Menu*')
Check "file page url" ((Get-NexusFilePageUrl 12 259) -eq 'https://www.nexusmods.com/theprecinct/mods/12?tab=files&file_id=259&nmm=1')

# --- nxm parsing / handler command splitting
$l = ConvertFrom-NxmLink 'nxm://TheePrecinct/mods/12/files/259?key=abc%2Bd&expires=1765000000&user_id=42'
Check "nxm parse" ($l.Valid -and $l.Domain -eq 'theeprecinct' -and $l.ModId -eq 12 -and $l.FileId -eq 259 -and $l.Key -eq 'abc+d' -and $l.Expires -eq '1765000000')
$l2 = ConvertFrom-NxmLink 'nxm://skyrimspecialedition/collections/abc/revisions/3'
Check "nxm collection link -> invalid, domain kept" ((-not $l2.Valid) -and $l2.Domain -eq 'skyrimspecialedition')
$s = Split-PmpHandlerCommand '"C:\Program Files\Black Tree Gaming Ltd\Vortex\Vortex.exe" -d "%1"' 'nxm://x/mods/1/files/2?key=a&expires=1'
Check "split vortex cmd" ($s.Exe -eq 'C:\Program Files\Black Tree Gaming Ltd\Vortex\Vortex.exe' -and $s.Arguments -eq '-d "nxm://x/mods/1/files/2?key=a&expires=1"')
$s = Split-PmpHandlerCommand 'C:\tools\mm.exe' 'nxm://x'
Check "split bare cmd" ($s.Exe -eq 'C:\tools\mm.exe' -and $s.Arguments -eq '"nxm://x"')
Check "handler command" ((Get-PmpHandlerCommand) -like '*-File "*ModPicker.ps1" -Nxm "%1"')

# --- DPAPI
Set-PmpApiKey '  fake-test-key-123 '
Check "dpapi roundtrip" ((Get-PmpApiKey) -eq 'fake-test-key-123')
Check "key not stored in plain text" (-not ((Get-Content -Raw (Join-Path $env:PMP_DATADIR 'apikey.dat')) -match 'fake-test'))
Remove-PmpApiKey
Check "key removed" ($null -eq (Get-PmpApiKey))

# --- queue
Add-PmpQueuedLink 'nxm://theprecinct/mods/1/files/2'; Add-PmpQueuedLink 'show'
$q = Get-PmpQueuedLinks
Check "queue order + drain" ($q.Count -eq 2 -and $q[0] -like 'nxm*' -and $q[1] -eq 'show' -and (Get-PmpQueuedLinks).Count -eq 0)

# --- config
$cfg = Get-PmpConfig; $cfg.ShowAdult = $true; Save-PmpConfig $cfg
Check "config roundtrip" ((Get-PmpConfig).ShowAdult -eq $true -and $null -eq (Get-PmpConfig).GamePath)

# --- fake game + archives
$game = Join-Path $root 'game'
New-Item -ItemType Directory -Force "$game\Mods", "$game\MelonLoader" | Out-Null
Set-Content "$game\Mods\Shared.dll" 'ORIGINAL'
$src = Join-Path $root 'src\TestMod-1.0'
New-Item -ItemType Directory -Force "$src\UserData", "$src\Assets\Sub" | Out-Null
Set-Content "$src\TestMod.dll" 'TESTMOD'; Set-Content "$src\Shared.dll" 'FROM-A'; Set-Content "$src\readme.txt" 'read me'
Set-Content "$src\UserData\TestMod.cfg" 'cfg'; Set-Content "$src\Assets\Sub\tex.bin" 'tex'; Set-Content "$src\settings.json" '{}'
$zip = Join-Path $root 'TestMod.zip'
[IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $root 'src'), $zip)

$stage = New-PmpStagingDir
Expand-PmpArchive $zip $stage
$croot = Get-PmpContentRoot $stage
Check "unwrap wrapper folder" ((Split-Path $croot -Leaf) -eq 'TestMod-1.0')
$plan = Get-PmpInstallPlan $croot
$plan | ForEach-Object { "   {0,-14} {1,-22} -> {2}" -f $_.Name, $_.Detail, $_.Destination }
$d = @{}; $plan | ForEach-Object { $d[$_.Name] = $_.Destination }
Check "defaults" ($d['TestMod.dll'] -eq 'Mods' -and $d['readme.txt'] -eq 'Skip' -and $d['UserData'] -eq 'Game folder' -and $d['Assets'] -eq 'Mods' -and $d['settings.json'] -eq 'UserData')
$a = Install-PmpMod $game $plan @{ Name = 'Mod A'; Version = '1.0'; ModId = 1; FileId = 10; FileName = 'TestMod.zip' }
Check "A installed files" ((Get-Content "$game\Mods\TestMod.dll") -eq 'TESTMOD' -and (Test-Path "$game\UserData\TestMod.cfg") -and (Test-Path "$game\Mods\Assets\Sub\tex.bin") -and -not (Test-Path "$game\Mods\readme.txt"))
Check "A overwrote Shared.dll with backup" ((Get-Content "$game\Mods\Shared.dll") -eq 'FROM-A' -and @($a.Backups).Count -eq 1)
"   A files: $(@($a.Files) -join ', ')"
"   A dirs:  $(@($a.Dirs) -join ', ')"

$n = Set-PmpModEnabled $game $a.Id $false
Check "disable renames $n dlls" ($n -eq 2 -and (Test-Path "$game\Mods\TestMod.dll.disabled") -and -not (Test-Path "$game\Mods\TestMod.dll"))
$n = Set-PmpModEnabled $game $a.Id $true
Check "enable restores" ($n -eq 2 -and (Test-Path "$game\Mods\TestMod.dll") -and ((Get-PmpManifest)[0].Enabled -eq $true))

# Mod B (a bare .dll, like a manual download) overwrites Shared.dll again
$bdir = Join-Path $root 'b'; New-Item -ItemType Directory -Force $bdir | Out-Null; Set-Content "$bdir\Shared.dll" 'FROM-B'
$stage2 = New-PmpStagingDir; Expand-PmpArchive "$bdir\Shared.dll" $stage2
$plan2 = Get-PmpInstallPlan (Get-PmpContentRoot $stage2)
$b = Install-PmpMod $game $plan2 @{ Name = 'Mod B'; Version = '2'; ModId = 2; FileId = 20; FileName = 'Shared.dll' }
Check "B overwrote" ((Get-Content "$game\Mods\Shared.dll") -eq 'FROM-B')

$u = Uninstall-PmpMod $game $a.Id
Check "uninstall A keeps B's Shared.dll" ($u.KeptForLaterMods -eq 1 -and (Get-Content "$game\Mods\Shared.dll") -eq 'FROM-B')
Check "uninstall A removed its files + created dirs" (-not (Test-Path "$game\Mods\TestMod.dll") -and -not (Test-Path "$game\UserData") -and -not (Test-Path "$game\Mods\Assets"))
$u = Uninstall-PmpMod $game $b.Id
Check "uninstall B restores ORIGINAL" ((Get-Content "$game\Mods\Shared.dll") -eq 'ORIGINAL')
Check "manifest empty, backups cleaned" ((Get-PmpManifest).Count -eq 0 -and @(Get-ChildItem "$env:PMP_DATADIR\backups").Count -eq 0)
Check "game folder back to start" (@(Get-ChildItem $game -Recurse -File).Count -eq 1)

# --- 7z via 7-Zip
$sz = Find-Pmp7Zip
"   7-Zip: $sz"
if ($sz) {
    $7 = Join-Path $root 'TestMod.7z'; & $sz a -bd $7 (Join-Path $root 'src\*') | Out-Null
    $stage3 = New-PmpStagingDir; Expand-PmpArchive $7 $stage3
    Check "7z extract" (Test-Path (Join-Path (Get-PmpContentRoot $stage3) 'TestMod.dll'))
}

# --- zip-slip protection
$evil = Join-Path $root 'evil.zip'
$fs = [IO.File]::Open($evil, 'Create'); $za = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
$en = $za.CreateEntry('../../escaped.txt'); $w = New-Object IO.StreamWriter($en.Open()); $w.Write('x'); $w.Close(); $za.Dispose(); $fs.Close()
$threw = $false; try { Expand-PmpArchive $evil (New-PmpStagingDir) } catch { $threw = $_.Exception.Message -like 'Unsafe path*' }
Check "zip-slip rejected" ($threw -and -not (Test-Path (Join-Path $env:PMP_DATADIR 'escaped.txt')))

Clear-PmpStaging
Remove-Item -Recurse -Force $root
"`n$fail failure(s)"
if ($fail) { exit 1 }
