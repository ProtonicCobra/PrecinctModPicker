param([string]$ModPickerDir = (Join-Path $PSScriptRoot "..\src"), [string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:TEMP ('pmp-test-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
$env:PMP_DATADIR = Join-Path $root 'data'
# Nexus answers are shared between test runs (same freshness rules as the app), so running the tests
# again soon after sends no requests at all. PMP_TEST_FRESH=1 starts with an empty cache.
$sharedCache = Join-Path $env:TEMP 'pmp-test-cache'
if ($env:PMP_TEST_FRESH -ne '1' -and (Test-Path $sharedCache)) { New-Item -ItemType Directory -Force "$env:PMP_DATADIR\cache" | Out-Null; Copy-Item "$sharedCache\*" "$env:PMP_DATADIR\cache" -Force }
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
$lc = $r.Mods | Group-Object Loaders | ForEach-Object { "$(if ($_.Name) { $_.Name } else { 'none' })=$($_.Count)" }
"   loaders: $($lc -join ', ')"
# live data: authors change what their mods support (100 went from BepInEx to both on 2026-12-14), so only 103 is pinned
Check "loader detection from requirements (103 both, some BepInEx-only)" ((($r.Mods | Where-Object ModId -eq 103).Loaders -eq 'Both') -and @($r.Mods | Where-Object Loaders -eq 'BepInEx').Count -gt 0)
Check "loader rules" ((Get-PmpModLoaders 'BepInEx 6 https://builds.bepinex.dev' 'works with melonloader too') -eq 'BepInEx' -and (Get-PmpModLoaders '' 'Needs MelonLoader 0.7') -eq 'MelonLoader' -and (Get-PmpModLoaders 'Free Roam' 'a texture pack') -eq '')
Check "loader filter" ((Test-PmpLoaderFilter 'Both' 'MelonLoader') -and (Test-PmpLoaderFilter 'Both' 'BepInEx') -and -not (Test-PmpLoaderFilter 'BepInEx' 'MelonLoader') -and (Test-PmpLoaderFilter '' 'None') -and -not (Test-PmpLoaderFilter 'Both' 'None') -and (Test-PmpLoaderFilter '' 'All'))
Check "installed mod loader" ((Get-PmpEntryLoader ([pscustomobject]@{ Files = @('Mods\a.dll', 'BepInEx\plugins\b.dll') })) -eq 'Both' -and (Get-PmpEntryLoader ([pscustomobject]@{ Files = @('BepInEx\plugins\b.dll') })) -eq 'BepInEx' -and (Get-PmpEntryLoader ([pscustomobject]@{ Files = @('Precinct_Data\x.bundle') })) -eq '')
$bb = ConvertFrom-PmpBBCode "[size=5][b]Title[/b][/size]`n<br />Intro`n<br />[list]`n<br />[*]One[/*]`n<br />[*]Two [url=https://x.y]guide[/url][/*]`n<br />[/list]After"
Check "BBCode to text" ($bb -eq "Title`nIntro`n  - One`n  - Two guide (https://x.y)`n`nAfter")
Check "mods carry full descriptions" ((($r.Mods | Where-Object ModId -eq 103).Description.Length -gt 2000) -and -not (($r.Mods | Where-Object ModId -eq 103).Description -match '\[/?(b|list|size)\]|<br'))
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

# --- conflicts + resolver (1.1.0)
function New-TestMod([string]$Name, [string]$Shared, [int]$ModId = 0) {
    $d = New-PmpStagingDir; Set-Content "$d\Shared.dll" $Shared; Set-Content "$d\$Name.dll" $Name
    return (Install-PmpMod $game (Get-PmpInstallPlan $d) @{ Name = $Name; Version = '1'; ModId = $ModId; FileId = 0; FileName = "$Name.zip" })
}
$x = New-TestMod 'ModX' 'X'; $y = New-TestMod 'ModY' 'Y'
$fc = @((Get-PmpConflicts $game) | Where-Object Kind -eq 'Files')
Check "file conflict found" ($fc.Count -eq 1 -and $fc[0].Files -contains 'Mods\Shared.dll' -and $fc[0].Mods.Count -eq 2)
Check "both copies kept in versions" ((Get-Content (Get-PmpVersionPath $x.Id 'Mods\Shared.dll')) -eq 'X' -and (Get-Content (Get-PmpVersionPath $y.Id 'Mods\Shared.dll')) -eq 'Y')
$r = Set-PmpFileWinner $game $x.Id @('Mods\Shared.dll')
Check "resolver puts X's copy back" ((Get-Content "$game\Mods\Shared.dll") -eq 'X' -and $r.Changed -eq 1)
Check "conflict text shows X in use" (((Get-PmpConflicts $game) | Where-Object Kind -eq 'Files').Detail -like '*in use: ModX*')
$n = Set-PmpModEnabled $game $y.Id $false
Check "disable Y leaves X's shared dll alone" ($n -eq 1 -and (Test-Path "$game\Mods\Shared.dll") -and -not (Test-Path "$game\Mods\ModY.dll"))
[void](Set-PmpModEnabled $game $y.Id $true)
$u = Uninstall-PmpMod $game $x.Id
Check "uninstall winner X brings Y's copy back" ((Get-Content "$game\Mods\Shared.dll") -eq 'Y' -and $u.Restored -eq 1)
$u = Uninstall-PmpMod $game $y.Id
Check "uninstall Y restores ORIGINAL" ((Get-Content "$game\Mods\Shared.dll") -eq 'ORIGINAL')
Check "versions + backups cleaned" (@(Get-ChildItem "$env:PMP_DATADIR\versions" -ErrorAction SilentlyContinue).Count -eq 0 -and @(Get-ChildItem "$env:PMP_DATADIR\backups").Count -eq 0)

# 1.0.0 installs had no versions folder: the checker rebuilds it from the disk + backups
$x = New-TestMod 'ModX' 'X' 5; $y = New-TestMod 'ModY' 'Y' 5
Remove-Item -Recurse -Force "$env:PMP_DATADIR\versions"
$all = Get-PmpConflicts $game
Check "duplicate Nexus mod found" (@($all | Where-Object Kind -eq 'Duplicate').Count -eq 1)
Check "versions rebuilt for old installs" ((Get-Content (Get-PmpVersionPath $x.Id 'Mods\Shared.dll')) -eq 'X')
[void](Set-PmpFileWinner $game $x.Id @('Mods\Shared.dll'))
Check "rebuilt copy can be chosen" ((Get-Content "$game\Mods\Shared.dll") -eq 'X')
Check "MelonLoader missing reported" (@($all | Where-Object { $_.Kind -eq 'Loader' -and $_.Title -like 'MelonLoader*' }).Count -eq 1)
[void](Uninstall-PmpMod $game $y.Id); [void](Uninstall-PmpMod $game $x.Id)
Check "back to ORIGINAL after both" ((Get-Content "$game\Mods\Shared.dll") -eq 'ORIGINAL' -and (Get-PmpManifest).Count -eq 0)

# duplicate managed assemblies (one installed by the app, one dropped in by hand)
$asm = Join-Path $root 'asm'; New-Item -ItemType Directory -Force $asm | Out-Null
Add-Type -TypeDefinition 'public class PmpDupTest { }' -OutputAssembly "$asm\DupLib.dll"
$st = New-PmpStagingDir; Copy-Item "$asm\DupLib.dll" $st
$dm = Install-PmpMod $game (Get-PmpInstallPlan $st) @{ Name = 'Dup Mod'; Version = '1'; ModId = 0; FileId = 0; FileName = 'x' }
New-Item -ItemType Directory -Force "$game\UserLibs" | Out-Null; Copy-Item "$asm\DupLib.dll" "$game\UserLibs\DupLib-copy.dll"
$ac = @((Get-PmpConflicts $game) | Where-Object Kind -eq 'Assembly')
Check "duplicate assembly found" ($ac.Count -eq 1 -and $ac[0].Files.Count -eq 2)
$done = Disable-PmpDuplicateDlls $game 'Mods\DupLib.dll' $ac[0].Files
Check "loose duplicate disabled" ((Test-Path "$game\UserLibs\DupLib-copy.dll.disabled") -and (Test-Path "$game\Mods\DupLib.dll") -and $done.Count -eq 1)
Remove-Item "$game\UserLibs" -Recurse -Force; [void](Uninstall-PmpMod $game $dm.Id)

# both loaders
Set-Content "$game\version.dll" 'x'; New-Item -ItemType Directory -Force "$game\BepInEx\core" | Out-Null; Set-Content "$game\winhttp.dll" 'x'
$li = Get-PmpLoaderInfo $game
Check "loader detection" ($li.MelonLoader.Installed -and $li.BepInEx.Installed)
Check "both loaders reported" (@((Get-PmpConflicts $game) | Where-Object Kind -eq 'Loaders').Count -eq 1)

# BepInEx-style archive: a plugins\ folder is merged into BepInEx\plugins
$bsrc = Join-Path $root 'bsrc'; New-Item -ItemType Directory -Force "$bsrc\plugins" | Out-Null; Set-Content "$bsrc\plugins\Lights.dll" 'L'; Set-Content "$bsrc\Loose.dll" 'L2'
$bplan = Get-PmpInstallPlan $bsrc 'BepInEx'
Check "BepInEx defaults" ((($bplan | Where-Object Name -eq 'plugins').Destination -eq 'BepInEx plugins') -and (($bplan | Where-Object Name -eq 'Loose.dll').Destination -eq 'BepInEx plugins'))
$be = Install-PmpMod $game $bplan @{ Name = 'Lights'; Version = '1'; ModId = 0; FileId = 0; FileName = 'x' }
Check "BepInEx install paths" ((Test-Path "$game\BepInEx\plugins\Lights.dll") -and (Test-Path "$game\BepInEx\plugins\Loose.dll"))
Check "plan overlap detection" ((Get-PmpPlanItemOverlaps $game ($bplan | Where-Object Name -eq 'Loose.dll') (Get-PmpManifest)) -contains 'Lights')
[void](Uninstall-PmpMod $game $be.Id)
Check "preferred loader from file name" ((Get-PmpPreferredLoader $game 'Cool Mod - BepInEx') -eq 'BepInEx' -and (Get-PmpPreferredLoader $game 'Cool - MelonLoader') -eq 'MelonLoader')
Remove-Item "$game\BepInEx", "$game\winhttp.dll", "$game\version.dll" -Recurse -Force

# --- requirements from Nexus (mod 100 lists a Nexus mod and an off-site BepInEx link)
$req = Get-NexusModRequirements 100
"   requirements of 100: " + (($req | ForEach-Object { "$($_.Name) [$($_.Source)]" }) -join '; ')
Check "nexus requirement" (@($req | Where-Object { $_.Source -eq 'Nexus' -and $_.ModId -gt 0 -and $_.Url -like 'https://www.nexusmods.com/theprecinct/mods/*' }).Count -ge 1)
Check "off-site requirement with url" (@($req | Where-Object { $_.Source -eq 'Off-site' -and $_.Url -like 'http*' -and $_.Loader -eq 'BepInEx' }).Count -ge 1)
$st = Get-PmpRequirementStatus ($req | Where-Object Source -eq 'Nexus' | Select-Object -First 1) (Get-PmpManifest) (Get-PmpLoaderInfo $game)
Check "missing nexus requirement" ($st.State -eq 'Missing')

# --- portable mode (temp folders instead of the real %APPDATA% / exe folder)
$saved = @($script:PmpAppDir, $script:PmpPortableDir, $script:PmpRoamingDir, $script:PmpDataOverride)
$script:PmpAppDir = Join-Path $root 'app'; $script:PmpPortableDir = Join-Path $script:PmpAppDir 'PrecinctModPicker-data'
$script:PmpRoamingDir = Join-Path $root 'roaming'; $script:PmpDataOverride = $false
New-Item -ItemType Directory -Force "$($script:PmpRoamingDir)\backups\abc", "$($script:PmpRoamingDir)\downloads", $script:PmpAppDir | Out-Null
Set-Content "$($script:PmpRoamingDir)\config.json" '{"Theme":"Dark"}'; Set-Content "$($script:PmpRoamingDir)\backups\abc\f.dll" 'b'; Set-Content "$($script:PmpRoamingDir)\downloads\big.zip" 'z'
$savedData = $script:PmpDataDir; $savedPortable = $script:PmpIsPortable
$pe = Enable-PmpPortableMode
Check "portable: data moved next to the app" ($pe.Files -eq 3 -and -not $pe.AlreadyDone -and (Test-Path "$($script:PmpPortableDir)\backups\abc\f.dll") -and (Test-Path "$($script:PmpPortableDir)\downloads\big.zip"))
Check "portable: nothing left behind" (-not (Test-Path $script:PmpRoamingDir))
Check "portable: app uses the moved data at once" ($script:PmpDataDir -eq $script:PmpPortableDir)
$pe2 = Enable-PmpPortableMode
Check "portable: already done, nothing moved again" ($pe2.AlreadyDone -and $pe2.Files -eq 0)
Set-Content "$($script:PmpPortableDir)\config.json" '{"Theme":"Light"}'
# an interrupted earlier move: an older copy already in %APPDATA% must not win
New-Item -ItemType Directory -Force $script:PmpRoamingDir | Out-Null
Set-Content "$($script:PmpRoamingDir)\config.json" '{"Theme":"Old"}'; (Get-Item "$($script:PmpRoamingDir)\config.json").LastWriteTime = (Get-Date).AddDays(-1)
$pd = Disable-PmpPortableMode
Check "portable off: data moved back, newer copy kept" (((Get-Content "$($script:PmpRoamingDir)\config.json") -like '*Light*') -and (Test-Path "$($script:PmpRoamingDir)\backups\abc\f.dll"))
Check "portable off: empty portable folder removed" (-not (Test-Path $script:PmpPortableDir) -and -not $pd.OldFolder)
$script:PmpAppDir, $script:PmpPortableDir, $script:PmpRoamingDir, $script:PmpDataOverride = $saved
$script:PmpDataDir = $savedData; $script:PmpIsPortable = $savedPortable

# --- rate limits: caching, batching and the guard (simulated - Nexus is never pushed near a limit)
$rs = Get-PmpRateState
$before = [int]$rs.HourCount
$m2 = Get-NexusMods $null
Check "mod list served from cache (no new requests)" ($m2.Mods.Count -gt 20 -and [int]$rs.HourCount -eq $before)
[void](Get-NexusRequirementNodes @(100, 103, 12, 73))
$afterBatch = [int]$rs.HourCount
[void](Get-NexusRequirementNodes @(100, 103, 12, 73))
Check "requirements: 4 mods in <= 1 request, then cached" (($afterBatch - $before) -le 1 -and [int]$rs.HourCount -eq $afterBatch)
"   $(Get-PmpRateSummary)"
# own cap reached: refused without contacting Nexus
$savedCap = $script:PmpRateCaps.Hour; $capAt = [int]$rs.HourCount; $script:PmpRateCaps.Hour = $capAt
$threw = $false; try { [void](Invoke-NexusGraphQL -Query '{ mod(modId: "12", gameId: "7731") { name } }') } catch { $threw = [bool]$_.Exception.Data['RateLimited'] }
Check "own hourly cap refuses the request (nothing sent)" ($threw -and [int]$rs.HourCount -eq $capAt)
$script:PmpRateCaps.Hour = $savedCap
# Nexus reports the allowance nearly used: normal requests stop, a download link still goes through the guard
$rs.DailyRemaining = 5; $rs.HourlyRemaining = 5; $rs.ReportDayKey = $rs.DayKey; $rs.ReportHourKey = $rs.HourKey
$threw = $false; try { Assert-PmpRateBudget } catch { $threw = [bool]$_.Exception.Data['RateLimited'] }
$ess = $true; try { Assert-PmpRateBudget -Essential } catch { $ess = $false }
Check "low Nexus allowance: browsing stops, downloads allowed" ($threw -and $ess)
$rs.DailyRemaining = $null; $rs.HourlyRemaining = $null
# a 429 from Nexus: blocked until Retry-After, saved data used meanwhile
Update-PmpRateFromResponse @{ 'Retry-After' = '600'; 'X-RL-Hourly-Remaining' = '0'; 'X-RL-Daily-Remaining' = '0' } 429
$threw = $false; try { Assert-PmpRateBudget } catch { $threw = $_.Exception.Message -like '*will not contact Nexus again until*' }
Check "429 blocks further requests" ($threw -and [int64]$rs.BlockedUntil -gt (Get-PmpUnixNow) + 500)
$m3 = Get-NexusMods $null -Refresh
Check "while blocked, the saved mod list is shown" ($m3.Mods.Count -gt 20 -and $m3.Warning -like '*last saved list*')
$threw = $false; try { [void](Get-NexusModInfo 99999 $null) } catch { $threw = $true }
Check "rate state saved to disk" ((Get-Content -Raw (Join-Path $env:PMP_DATADIR 'ratelimit.json')) -match 'BlockedUntil')
$rs.BlockedUntil = 0; $rs.Consecutive429 = 0; $rs.DailyRemaining = $null; $rs.HourlyRemaining = $null; Save-PmpRateState

# Cloudflare 429 (error 1015, retry_after in the JSON body): readable message, wait doubles 30/60/120..., stops after 5
$cfBody = '{"type":"https://developers.cloudflare.com/support/troubleshooting/http-status-codes/cloudflare-1xxx-errors/error-1015/","title":"Error 1015: You are being rate limited","status":429,"detail":"You are being rate-limited by the website owner.","error_code":1015,"error_name":"rate_limited","cloudflare_error":true,"retry_after":30}'
$ei = Get-PmpErrorInfo $cfBody
Check "Cloudflare body: retry_after and title read" ($ei.RetryAfter -eq 30 -and $ei.Cloudflare -and $ei.Message -eq 'Error 1015: You are being rate limited')
$ei2 = Get-PmpErrorInfo ('<html><head><title>502 Bad Gateway</title></head><body>' + ('x' * 5000) + '</body></html>')
Check "HTML error page summarised" ($ei2.Message -eq '502 Bad Gateway')
$waits = @()
foreach ($i in 1..5) {
    Update-PmpRateFromResponse @{} 429 -RetryAfterSeconds 30 -Cloudflare
    $waits += [int64]$rs.BlockedUntil - (Get-PmpUnixNow)
}
$nextHourUnix = ([DateTimeOffset]([DateTime]::UtcNow.Date.AddHours([DateTime]::UtcNow.Hour + 1))).ToUnixTimeSeconds()
"   waits after each 429: $($waits -join ', ') s"
Check "429 backoff doubles (30, 60, 120, 240)" ([Math]::Abs($waits[0] - 30) -le 2 -and [Math]::Abs($waits[1] - 60) -le 2 -and [Math]::Abs($waits[2] - 120) -le 2 -and [Math]::Abs($waits[3] - 240) -le 2)
Check "5 limits in a row: waits until the next hour at least" ([int64]$rs.BlockedUntil -ge $nextHourUnix -and $waits[4] -ge 478)
$threw = ''; try { Assert-PmpRateBudget } catch { $threw = $_.Exception.Message }
Check "blocked message is plain English" ($threw -like '*Cloudflare*internet connection*will not contact Nexus again until*doubles*')
Update-PmpRateFromResponse @{} 200
Check "a good answer resets the backoff" ([int]$rs.Consecutive429 -eq 0)
$rs.BlockedUntil = 0; $rs.BlockReason = ''; Save-PmpRateState

# a real HTTP 429 with that body (local fake server standing in for api.nexusmods.com): no raw JSON in the error
$tcp = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0); $tcp.Start(); $port = $tcp.LocalEndpoint.Port
$srv = [PowerShell]::Create().AddScript({
    param($l, $body)
    $c = $l.AcceptTcpClient(); $st = $c.GetStream()
    $buf = New-Object byte[] 8192; [void]$st.Read($buf, 0, $buf.Length)
    $b = [Text.Encoding]::UTF8.GetBytes($body)
    $h = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 429 Too Many Requests`r`nContent-Type: application/json`r`nContent-Length: $($b.Length)`r`nConnection: close`r`n`r`n")
    $st.Write($h, 0, $h.Length); $st.Write($b, 0, $b.Length); $st.Flush(); Start-Sleep -Milliseconds 200; $c.Close()
}).AddArgument($tcp).AddArgument($cfBody)
$job = $srv.BeginInvoke()
$savedHost = $script:PmpApiHost; $script:PmpApiHost = '127.0.0.1'
$err = $null; try { [void](Invoke-PmpHttp -Uri "http://127.0.0.1:$port/v2/graphql") } catch { $err = $_.Exception }
$script:PmpApiHost = $savedHost
$tcp.Stop()   # unblocks the fake server if no request reached it
[void]$job.AsyncWaitHandle.WaitOne(5000); $srv.Dispose()
"   429 message: $($err.Message)"
Check "HTTP 429 -> rate-limit error, retry_after honoured, no raw JSON" ($err -and $err.Data['RateLimited'] -and $err.Message -notmatch '[{}]' -and [Math]::Abs(([int64]$rs.BlockedUntil - (Get-PmpUnixNow)) - 30) -le 3)
$rs.BlockedUntil = 0; $rs.Consecutive429 = 0; $rs.BlockReason = ''; Save-PmpRateState

# bursts: no more than PerMinute requests in 60 seconds
$nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
foreach ($i in 1..$script:PmpRateCaps.PerMinute) { $script:PmpRecentMs.Add($nowMs) }
$threw = $false; try { Assert-PmpRateBudget } catch { $threw = $_.Exception.Data['RateLimited'] -and $_.Exception.Message -like '*last minute*' }
Check "per-minute burst cap" $threw
$script:PmpRecentMs.Clear()

# --- mod updates (1.2.0): versions, "changed since install" hint, picking the new file (no requests)
Check "version compare" ((Compare-PmpVersion '1.10' '1.9') -eq 1 -and (Compare-PmpVersion 'v1.2' '1.2.0') -eq 0 -and (Compare-PmpVersion '1.0' '1.0-beta') -eq 1 -and (Compare-PmpVersion '0.9' '1.0') -eq -1)
$ue = [pscustomobject]@{ Id = 'u1'; ModId = 5; FileId = 10; Version = '1.0'; InstalledAt = '2026-11-01 10:00'; FileName = 'Cool Mod v1.0.zip' }
Check "update hints" ((Get-PmpUpdateHint $ue ([pscustomobject]@{ ModId = 5; Version = '1.1'; Updated = [DateTime]'2026-12-01' })).State -eq 'Newer' -and
    (Get-PmpUpdateHint $ue ([pscustomobject]@{ ModId = 5; Version = '1.0'; Updated = [DateTime]'2026-12-01' })).State -eq 'Changed' -and
    (Get-PmpUpdateHint $ue ([pscustomobject]@{ ModId = 5; Version = '1.0'; Updated = [DateTime]'2026-11-01 10:30' })).State -eq 'Current')
$uf = @((New-PmpFile 10 'Cool Mod MelonLoader v1.0' '1.0' 'OLD_VERSION' '' 1 ([DateTime]'2026-10-30') $null),
    (New-PmpFile 11 'Cool Mod MelonLoader v1.1' '1.1' 'MAIN' '' 1 ([DateTime]'2026-11-30') $null),
    (New-PmpFile 12 'Cool Mod BepInEx v1.1' '1.1' 'MAIN' '' 1 ([DateTime]'2026-11-30') $null),
    (New-PmpFile 13 'Extra textures' '1.0' 'OPTIONAL' '' 1 ([DateTime]'2026-12-02') $null))
Check "new file matched to the installed one (MelonLoader build)" ((Find-PmpUpdateFile $ue $uf).FileId -eq 11)
$ue2 = [pscustomobject]@{ Id = 'u2'; ModId = 6; FileId = 20; Version = '1.0'; InstalledAt = '2026-12-05 10:00'; FileName = 'x.zip' }
Check "an unrelated misc upload is not an update" (-not (Find-PmpUpdateFile $ue2 @((New-PmpFile 20 'Thing v1.0' '1.0' 'MAIN' '' 1 ([DateTime]'2026-12-01') $null), (New-PmpFile 21 'Thing readme' '1.0' 'MISCELLANEOUS' '' 1 ([DateTime]'2026-12-06') $null))))
# --- 1.3.2: an update keeps the loader the mod was installed for
$bxE = [pscustomobject]@{ Id = 'b1'; ModId = 7; FileId = 30; Version = '1.0'; InstalledAt = '2026-11-01 10:00'; FileName = 'Free Roam.zip'; Files = @('BepInEx\plugins\FreeRoam\FreeRoam.dll') }
$frF = @((New-PmpFile 30 'Free Roam' '1.0' 'OLD_VERSION' '' 1 ([DateTime]'2026-10-30') $null),
    (New-PmpFile 31 'Free Roam - MelonLoader' '1.1' 'MAIN' '' 1 ([DateTime]'2026-12-02') $null),
    (New-PmpFile 32 'Free Roam - BepInEx' '1.1' 'MAIN' '' 1 ([DateTime]'2026-12-01') $null))
Check "BepInEx install updates to the BepInEx file (renamed, older upload)" ((Find-PmpUpdateFile $bxE $frF).FileId -eq 32)
$mlE = [pscustomobject]@{ Id = 'm1'; ModId = 7; FileId = 0; Version = '1.0'; InstalledAt = '2026-11-01 10:00'; FileName = 'found in Mods (installed by hand)'; Files = @('Mods\FreeRoam.dll') }
Check "mod added by hand (no file name) gets the MelonLoader file" ((Find-PmpUpdateFile $mlE $frF).FileId -eq 31)
Check "only the other loader's file is new: no automatic update" (-not (Find-PmpUpdateFile $bxE @($frF[0], $frF[1])))
Check "file loader read from name, else a description naming one loader" ((Get-PmpFileLoader $frF[2]) -eq 'BepInEx' -and (Get-PmpFileLoader (New-PmpFile 1 'Main file' '1' 'MAIN' 'Requires MelonLoader 0.7' 1 $null $null)) -eq 'MelonLoader' -and
    (Get-PmpFileLoader (New-PmpFile 1 'Main file' '1' 'MAIN' 'Use the BepInEx build, or MelonLoader build below' 1 $null $null)) -eq '')
$stB = New-PmpStagingDir
New-Item -ItemType Directory -Force "$stB\Free Roam (BepInEx)\plugins", "$stB\Free Roam (MelonLoader)\Mods" | Out-Null
Set-Content "$stB\Free Roam (BepInEx)\plugins\a.dll" 'x'; Set-Content "$stB\Free Roam (MelonLoader)\Mods\a.dll" 'x'
$pB = Get-PmpInstallPlan $stB 'BepInEx'
Check "download with both builds: the other loader's build is skipped" ((($pB | Where-Object Name -like '*MelonLoader*').Destination -eq 'Skip') -and (($pB | Where-Object Name -like '*BepInEx*').Destination -ne 'Skip'))
$stC = New-PmpStagingDir; New-Item -ItemType Directory -Force "$stC\BepInEx\plugins" | Out-Null; Set-Content "$stC\BepInEx\plugins\a.dll" 'x'
Check "a single-loader download is never skipped, whatever loader is guessed" (((Get-PmpInstallPlan $stC 'MelonLoader') | Where-Object Name -eq 'BepInEx').Destination -ne 'Skip')
Check "update date: last update, else install" ((Get-PmpEntryUpdatedAt ([pscustomobject]@{ InstalledAt = '2026-01-01 10:00'; UpdatedAt = '2026-12-01 10:00' })) -eq '2026-12-01 10:00' -and (Get-PmpEntryUpdatedAt $bxE) -eq '2026-11-01 10:00')
Check "after an update, the hint compares with the update date" ((Get-PmpUpdateHint ([pscustomobject]@{ ModId = 7; Version = '1.1'; InstalledAt = '2026-01-01 10:00'; UpdatedAt = '2026-12-05 10:00' }) ([pscustomobject]@{ ModId = 7; Version = '1.1'; Updated = [DateTime]'2026-12-02' })).State -eq 'Current')
Check "program update check is on (releases are public)" ($script:PmpAppUpdateEnabled)
$script:PmpAppUpdateEnabled = $false
Check "program update check can be switched off" ((Get-PmpAppUpdate).Message -like '*not available yet*')
$script:PmpAppUpdateEnabled = $true

# --- endorsements (1.2.1): read from the saved list (no request), plain-English refusals
Set-PmpCachedText 'endorsements' '[{"mod_id":12,"domain_name":"theprecinct","status":"Endorsed","version":"1.0"},{"mod_id":5,"domain_name":"theprecinct","status":"Abstained"},{"mod_id":12,"domain_name":"othergame","status":"Endorsed"}]'
$rsE = Get-PmpRateState; $beforeE = [int]$rsE.HourCount
$en = Get-NexusEndorsements 'fake-key-not-sent'
Check "endorsements read from the saved list, other games ignored" ($en[12] -eq 'Endorsed' -and $en[5] -eq 'Abstained' -and $en.Count -eq 2 -and [int]$rsE.HourCount -eq $beforeE)
Check "no API key: no endorsements, no request" ((Get-NexusEndorsements $null).Count -eq 0)
$threw = $false; try { [void](Set-NexusEndorsement 12 '1.0' $true $null) } catch { $threw = $_.Exception.Message -like '*API key*' }
Check "endorsing without a key is refused before contacting Nexus" $threw
Check "endorse refusals in plain words" ((ConvertTo-PmpEndorseMessage 'NOT_DOWNLOADED_MOD') -like '*downloaded*' -and (ConvertTo-PmpEndorseMessage 'TOO_SOON_AFTER_DOWNLOAD') -like '*few minutes*' -and (ConvertTo-PmpEndorseMessage 'IS_OWN_MOD') -like '*own mod*')
Remove-Item -LiteralPath (Get-PmpCachePath 'endorsements') -Force

# --- Refresh install folder (1.2.0): mods installed by hand and list entries whose files are gone
$savedMan = Get-PmpManifest; Save-PmpManifest @()   # this section uses its own game folder
$g2 = Join-Path $root 'Game2'
New-Item -ItemType Directory -Force "$g2\Mods", "$g2\BepInEx\plugins\FolderMod", "$g2\BepInEx\plugins\Tracked" | Out-Null
Set-Content "$g2\Precinct.exe" 'x'
Set-Content "$g2\Mods\HandMod.dll" 'x'; Set-Content "$g2\Mods\OffMod.dll.disabled" 'x'; Set-Content "$g2\Mods\notes.txt" 'x'
Set-Content "$g2\BepInEx\plugins\FolderMod\FolderMod.dll" 'x'; Set-Content "$g2\BepInEx\plugins\FolderMod\readme.txt" 'x'
$stT = New-PmpStagingDir; New-Item -ItemType Directory -Force "$stT\plugins\Tracked" | Out-Null; Set-Content "$stT\plugins\Tracked\Tracked.dll" 'x'
$trk = Install-PmpMod $g2 (Get-PmpInstallPlan $stT 'BepInEx') @{ Name = 'Tracked'; Version = '1'; ModId = 0; FileId = 0; FileName = 't.zip' }
Set-Content "$g2\BepInEx\plugins\Tracked\Tracked.cfg" 'written at runtime'
$stG = New-PmpStagingDir; Set-Content "$stG\GoneMod.dll" 'x'
$gone = Install-PmpMod $g2 (Get-PmpInstallPlan $stG) @{ Name = 'Gone Mod'; Version = '1'; ModId = 0; FileId = 0; FileName = 'g.dll' }
Remove-Item "$g2\Mods\GoneMod.dll"
$fakeMods = @([pscustomobject]@{ ModId = 77; Name = 'Hand Mod' }, [pscustomobject]@{ ModId = 78; Name = 'Totally Different' })
$scan = Find-PmpUntrackedMods $g2 $fakeMods
"   found: $(@($scan.Found | ForEach-Object { "$($_.Name) [$($_.Where); $($_.Files -join ',')]" }) -join '; ')"
Check "hand-installed DLLs and plugin folders found, tracked ones skipped" ($scan.Found.Count -eq 3 -and
    @($scan.Found | Where-Object Name -eq 'FolderMod').Files.Count -eq 2 -and -not @($scan.Found | Where-Object Name -eq 'Tracked').Count)
Check "disabled DLL found as a disabled mod" (@($scan.Found | Where-Object { $_.Name -eq 'OffMod' -and -not $_.Enabled -and $_.Files[0] -eq 'Mods\OffMod.dll' }).Count -eq 1)
Check "found DLL matched to its Nexus mod" (($scan.Found | Where-Object Name -eq 'HandMod').Match.ModId -eq 77)
Check "entry with deleted files reported" ($scan.Missing.Count -eq 1 -and $scan.Missing[0].Id -eq $gone.Id)
$added = Add-PmpFoundMods $scan.Found
$rescan = Find-PmpUntrackedMods $g2 $fakeMods
Check "after adding, nothing new is found and nothing moved" ($added.Count -eq 3 -and $rescan.Found.Count -eq 0 -and (Test-Path "$g2\Mods\HandMod.dll") -and
    ((Get-PmpManifest) | ForEach-Object { $_ } | Where-Object Name -eq 'Hand Mod').ModId -eq 77)
[void](Set-PmpModEnabled $g2 ($added | Where-Object Name -eq 'OffMod').Id $true)
Check "a found disabled mod can be enabled" ((Test-Path "$g2\Mods\OffMod.dll") -and -not (Test-Path "$g2\Mods\OffMod.dll.disabled"))
[void](Uninstall-PmpMod $g2 ($added | Where-Object Name -eq 'FolderMod').Id)
Check "uninstalling a found folder mod removes the folder" (-not (Test-Path "$g2\BepInEx\plugins\FolderMod"))
foreach ($x in (Get-PmpManifest).ToArray()) { [void](Uninstall-PmpMod $g2 $x.Id) }
Save-PmpManifest $savedMan

# --- mod settings editor (1.2.0): MelonPreferences (TOML) and BepInEx .cfg, only edited lines change
New-Item -ItemType Directory -Force "$g2\UserData", "$g2\BepInEx\config" | Out-Null
$melon = "[CoolMod]`r`n# Turns the cool feature on`r`nEnabled = true`r`nSpeed = 1.5`r`nGreeting = `"Hello`" # inline`r`n`"Key With Space`" = 3`r`nList = [ 1, 2 ]`r`n`r`n[Other]`r`nEnabled = false`r`n"
[IO.File]::WriteAllText("$g2\UserData\MelonPreferences.cfg", $melon)
$bep = "## Settings file was created by plugin FolderMod v1.0.0`n`n[General]`n`n## How many units`n# Setting type: Int32`n# Default value: 4`n# Acceptable value range: From 1 to 20`nUnits = 6`n`n## Difficulty`n# Setting type: Difficulty`n# Default value: Normal`n# Acceptable values: Easy, Normal, Hard`nPreset = Hard`n"
[IO.File]::WriteAllText("$g2\BepInEx\config\com.test.foldermod.cfg", $bep)
Set-Content "$g2\UserData\Extra.json" '{"a": 1}'
$cf = Get-PmpConfigFiles $g2
Check "config files found (MelonPreferences, BepInEx, other)" ((@($cf | ForEach-Object { $_.Kind }) -join ',') -eq 'Melon,BepInEx,Text')
$ms = Read-PmpConfigSettings "$g2\UserData\MelonPreferences.cfg" 'Melon'
$sp = $ms | Where-Object Key -eq 'Speed'; $gr = $ms | Where-Object Key -eq 'Greeting'
Check "MelonPreferences parsed (types, quotes, description, sections)" ($ms.Count -eq 6 -and ($ms | Where-Object { $_.Key -eq 'Enabled' -and $_.Section -eq 'CoolMod' }).Type -eq 'Bool' -and
    $sp.Type -eq 'Float' -and $gr.Quoted -and $gr.Value -eq 'Hello' -and ($ms | Where-Object Key -eq 'Key With Space').Type -eq 'Int' -and
    ($ms | Where-Object Key -eq 'List').Type -eq 'Raw' -and ($ms | Where-Object { $_.Key -eq 'Enabled' -and $_.Section -eq 'CoolMod' }).Description -eq 'Turns the cool feature on')
$bk = Save-PmpConfigSettings "$g2\UserData\MelonPreferences.cfg" $ms @{ ([string]$sp.Line) = '2.25'; ([string]$gr.Line) = 'Say "hi"' }
$after = [IO.File]::ReadAllText("$g2\UserData\MelonPreferences.cfg")
Check "MelonPreferences saved: only edited lines changed, CRLF kept, backup made" ($after -eq $melon.Replace('Speed = 1.5', 'Speed = 2.25').Replace('Greeting = "Hello" # inline', 'Greeting = "Say \"hi\""') -and (Test-Path $bk))
$bs = Read-PmpConfigSettings "$g2\BepInEx\config\com.test.foldermod.cfg" 'BepInEx'
$un = $bs | Where-Object Key -eq 'Units'; $pr = $bs | Where-Object Key -eq 'Preset'
Check "BepInEx cfg parsed (type, default, range, choices)" ($un.Type -eq 'Int' -and $un.Default -eq '4' -and $un.Min -eq '1' -and $un.Max -eq '20' -and $pr.Type -eq 'Enum' -and ($pr.Allowed -join ',') -eq 'Easy,Normal,Hard' -and $un.Description -eq 'How many units')
$threw = $false; try { [void](Save-PmpConfigSettings "$g2\BepInEx\config\com.test.foldermod.cfg" $bs @{ ([string]$un.Line) = '99' }) } catch { $threw = $_.Exception.Message -like '*between 1 and 20*' }
Check "out-of-range value refused, file untouched" ($threw -and [IO.File]::ReadAllText("$g2\BepInEx\config\com.test.foldermod.cfg") -eq $bep)
[void](Save-PmpConfigSettings "$g2\BepInEx\config\com.test.foldermod.cfg" $bs @{ ([string]$un.Line) = '12'; ([string]$pr.Line) = 'Easy' })
Check "BepInEx cfg saved, LF kept" ([IO.File]::ReadAllText("$g2\BepInEx\config\com.test.foldermod.cfg") -eq $bep.Replace('Units = 6', 'Units = 12').Replace('Preset = Hard', 'Preset = Easy'))
$threw = $false; try { [void](Save-PmpConfigText "$g2\UserData\Extra.json" '{"a": ') } catch { $threw = $true }
Check "invalid JSON is not saved" ($threw -and (Get-Content -Raw "$g2\UserData\Extra.json") -match '"a": 1')

# --- Play button: Steam app id from the library manifest (the game is not started here)
$lib = Join-Path $root 'SteamLib\steamapps'; New-Item -ItemType Directory -Force "$lib\common\The Precinct" | Out-Null
Set-Content "$lib\appmanifest_490110.acf" "`"AppState`"`n{`n`t`"appid`"`t`t`"490110`"`n`t`"name`"`t`t`"The Precinct`"`n`t`"installdir`"`t`t`"The Precinct`"`n}"
Check "steam app id from manifest" ((Get-PmpSteamAppId "$lib\common\The Precinct") -eq '490110')
Check "no app id outside a Steam library" (-not (Get-PmpSteamAppId $game))

# --- settings of one installed mod (1.3.0): which settings pages belong to which mod
$cfAll = Get-PmpConfigFiles $g2
$bfile = $cfAll.ToArray() | Where-Object Kind -eq 'BepInEx'
$mfile = $cfAll.ToArray() | Where-Object Kind -eq 'Melon'
Check "BepInEx cfg names the plugin that wrote it" ($bfile.Plugin -eq 'FolderMod')
$eFolder = [pscustomobject]@{ Name = 'Police Units Plus'; ModId = 0; Files = @('BepInEx\plugins\FolderMod\FolderMod.dll') }
$eCool = [pscustomobject]@{ Name = 'Cool Mod'; ModId = 0; Files = @('Mods\CoolMod.dll') }
$eOther = [pscustomobject]@{ Name = 'Unrelated Thing'; ModId = 0; Files = @('Mods\Zzz.dll') }
$kF = Get-PmpModNameKeys $eFolder @(); $kC = Get-PmpModNameKeys $eCool @(); $kO = Get-PmpModNameKeys $eOther @()
Check "BepInEx cfg matched to its mod by plugin folder" (Test-PmpConfigForMod $bfile $null $eFolder $kF)
Check "MelonPreferences category matched to its mod, other categories not" ((Test-PmpConfigForMod $mfile 'CoolMod' $eCool $kC) -and -not (Test-PmpConfigForMod $mfile 'Other' $eCool $kC))
Check "an unrelated mod gets no settings" (-not (Test-PmpConfigForMod $bfile $null $eOther $kO) -and -not (Test-PmpConfigForMod $mfile 'CoolMod' $eOther $kO))
Check "short names only match exactly" (-not (Test-PmpNameKeyMatch 'mod' 'coolmod') -and (Test-PmpNameKeyMatch 'coolmod' 'coolmodpatch'))

# --- BepInEx plugin IDs (1.3.1): the settings file is BepInEx\config\<plugin id>.cfg, whatever the mod is called
$plugDir = Join-Path $root 'plugbuild'; New-Item -ItemType Directory -Force $plugDir | Out-Null
$plugDll = Join-Path $plugDir 'CameraViews.dll'
Add-Type -OutputAssembly $plugDll -OutputType Library -TypeDefinition @'
using System;
[AttributeUsage(AttributeTargets.Class)] public class BepInPlugin : Attribute { public BepInPlugin(string guid, string name, string version) { } }
[BepInPlugin("precinct.camera.views", "Ultimate Camera", "1.5.8")] public class CameraPlugin { }
'@
$helperDll = Join-Path $plugDir 'Helper.dll'
Add-Type -OutputAssembly $helperDll -OutputType Library -TypeDefinition 'public class HelperOnly { public string S = "1.0.0"; }'
$pl = @(Get-PmpBepInPlugins $plugDll)
Check "plugin id, name and version read from the DLL" ($pl.Count -eq 1 -and $pl[0].Guid -eq 'precinct.camera.views' -and $pl[0].Name -eq 'Ultimate Camera' -and $pl[0].Version -eq '1.5.8')
Check "a helper library declares no plugin" (@(Get-PmpBepInPlugins $helperDll).Count -eq 0)
$g4 = Join-Path $root 'Game4'; New-Item -ItemType Directory -Force "$g4\BepInEx\core" | Out-Null; Set-Content "$g4\Precinct.exe" 'x'
Check "loader not installed" ((Get-PmpLoaderRunState $g4 'BepInEx') -eq 'NotInstalled')
Set-Content "$g4\winhttp.dll" 'x'
Check "BepInEx installed but never run (no settings can exist yet)" ((Get-PmpLoaderRunState $g4 'BepInEx') -eq 'NotRunYet')
$savedMan = Get-PmpManifest; Save-PmpManifest @()
$stP = New-PmpStagingDir; New-Item -ItemType Directory -Force "$stP\FirstThirdPersonCamera" | Out-Null
Copy-Item $plugDll "$stP\FirstThirdPersonCamera\FirstThirdPersonCamera.dll"; Copy-Item $helperDll "$stP\FirstThirdPersonCamera\NVorbis.dll"
Set-Content "$stP\com.shipped.default.cfg" '[General]'
New-Item -ItemType Directory -Force "$stP\config" | Out-Null; Set-Content "$stP\config\extra.cfg" '[A]'
$planP = Get-PmpInstallPlan $stP 'BepInEx' $g4
$dest = @{}; foreach ($it in $planP) { $dest[$it.Name] = $it.Destination }
Check "BepInEx download: .cfg and a config folder go to BepInEx\config" ($dest['com.shipped.default.cfg'] -eq 'BepInEx config' -and $dest['config'] -eq 'BepInEx config' -and $dest['FirstThirdPersonCamera'] -eq 'BepInEx plugins')
$cam = Install-PmpMod $g4 $planP @{ Name = 'Ultimate First and Third Person Camera'; Version = '1.5.8'; ModId = 0; FileId = 0; FileName = 'cam.zip' }
Check "config folder merged into BepInEx\config (not config\config)" ((Test-Path "$g4\BepInEx\config\extra.cfg") -and (Test-Path "$g4\BepInEx\config\com.shipped.default.cfg"))
$planP2 = Get-PmpInstallPlan $stP 'BepInEx' $g4
Check "an update keeps a settings file you already have" (($planP2 | Where-Object Name -eq 'com.shipped.default.cfg').Destination -eq 'Skip')
$ep = @(Get-PmpEntryPlugins $g4 $cam)
Check "installed mod's plugins found (helper DLLs ignored)" ($ep.Count -eq 1 -and $ep[0].Guid -eq 'precinct.camera.views')
Set-Content "$g4\BepInEx\LogOutput.log" 'x'
[IO.File]::WriteAllText("$g4\BepInEx\config\precinct.camera.views.cfg", "[Views]`n`n## Start view`n# Setting type: String`n# Default value: TopDown`nStartView = TopDown`n")
Check "BepInEx has run" ((Get-PmpLoaderRunState $g4 'BepInEx') -eq 'Ran')
$camCfg = (Get-PmpConfigFiles $g4).ToArray() | Where-Object { $_.Path -like '*precinct.camera.views.cfg' }
$camKeys = Get-PmpModNameKeys $cam @()
Check "settings file matched by plugin id, not by name" (-not (Test-PmpConfigForMod $camCfg $null $cam $camKeys) -and (Test-PmpConfigForMod $camCfg $null $cam $camKeys @($ep[0].Guid)))
[void](Uninstall-PmpMod $g4 $cam.Id)
$cam2 = Install-PmpMod $g4 $planP2 @{ Name = 'Camera'; Version = '1.6'; ModId = 0; FileId = 0; FileName = 'cam.zip'; FirstInstalledAt = '2026-01-02 03:04' }
Check "an update keeps the first-install date and records the update date" ($cam2.InstalledAt -eq '2026-01-02 03:04' -and $cam2.UpdatedAt -eq (Get-Date).ToString('yyyy-MM-dd HH:mm') -and ((Get-PmpManifest) | Where-Object Id -eq $cam2.Id).UpdatedAt)
[void](Uninstall-PmpMod $g4 $cam2.Id)
Save-PmpManifest $savedMan

# --- shared asset files (draft): one store for originals and mod copies, game updates noticed
$savedMan = Get-PmpManifest; Save-PmpManifest @()
$g3 = "$lib\common\The Precinct"
function Set-Build([string]$B) { Set-Content "$lib\appmanifest_490110.acf" "`"AppState`"`n{`n`t`"appid`"`t`t`"490110`"`n`t`"installdir`"`t`t`"The Precinct`"`n`t`"buildid`"`t`t`"$B`"`n}" }
Set-Build '100'
New-Item -ItemType Directory -Force "$g3\Precinct_Data" | Out-Null; Set-Content "$g3\Precinct.exe" 'x'
$asset = "$g3\Precinct_Data\sharedassets0.assets"
function Get-Asset { [IO.File]::ReadAllText($asset) }
[IO.File]::WriteAllText($asset, ('ORIGINAL-1 ' * 500))
$script:PmpSharedAssetsOn = $true
Check "asset files recognised" ((Test-PmpSharedAsset 'Precinct_Data\sharedassets0.assets') -and (Test-PmpSharedAsset 'Precinct_Data\resources.assets.resS') -and
    (Test-PmpSharedAsset 'Precinct_Data\level3') -and (Test-PmpSharedAsset 'Precinct_Data\StreamingAssets\aa\StandaloneWindows64\cars.bundle') -and
    -not (Test-PmpSharedAsset 'Mods\x.assets') -and -not (Test-PmpSharedAsset 'Precinct_Data\Managed\Assembly-CSharp.dll'))
$sa = New-PmpStagingDir; [IO.File]::WriteAllText("$sa\sharedassets0.assets", 'MOD-A')
$planA = Get-PmpInstallPlan $sa
Check "a loose asset file goes to the game's data folder" ($planA[0].Destination -eq 'Game data')
$a1 = Install-PmpMod $g3 $planA @{ Name = 'Texture A'; Version = '1'; ModId = 0; FileId = 0; FileName = 'a.zip' }
$idx = Get-PmpAssetIndex; $o1 = $idx['precinct_data\sharedassets0.assets']
Check "asset mod installed; original kept once in the store with the build id, no per-mod copy" ((Get-Asset) -eq 'MOD-A' -and $o1.BuildId -eq '100' -and
    (Test-Path (Get-PmpAssetBlobPath $o1.Hash)) -and -not (Test-Path "$env:PMP_DATADIR\backups\$($a1.Id)") -and @($a1.Assets).Count -eq 1)
$sb = New-PmpStagingDir; [IO.File]::WriteAllText("$sb\sharedassets0.assets", 'MOD-B')
$a2 = Install-PmpMod $g3 (Get-PmpInstallPlan $sb) @{ Name = 'Texture B'; Version = '1'; ModId = 0; FileId = 0; FileName = 'b.zip' }
Check "second asset mod: the first mod's copy is backed up by reference, not copied again" ((Get-Asset) -eq 'MOD-B' -and $a2.Backups[0].Store -eq $a1.Assets[0].Hash -and (Get-PmpAssetStoreInfo).Files -eq 3)
[void](Set-PmpModEnabled $g3 $a2.Id $false); $offB = Get-Asset
[void](Set-PmpModEnabled $g3 $a2.Id $true)
Check "disable puts the previous file back, enable the mod's copy" ($offB -eq 'MOD-A' -and (Get-Asset) -eq 'MOD-B')
$ok = Test-PmpSharedAssets $g3
Check "check: nothing replaced" (@($ok | Where-Object State -ne 'OK').Count -eq 0 -and $ok.Count -eq 1)
# a game update: Steam puts a new original back and the build id changes
Set-Build '101'; [IO.File]::WriteAllText($asset, ('ORIGINAL-2 ' * 600))
$res = Test-PmpSharedAssets $g3
$o2 = (Get-PmpAssetIndex)['precinct_data\sharedassets0.assets']
Check "check: game update noticed and the new original saved" (@($res | Where-Object { $_.State -eq 'Replaced' -and $_.GameUpdated -and $_.Entry.Name -eq 'Texture B' }).Count -eq 1 -and
    $o2.BuildId -eq '101' -and $o2.Hash -ne $o1.Hash)
Check "mod copy put back on request" ((Restore-PmpModAssets $g3 @($res)) -eq 1 -and (Get-Asset) -eq 'MOD-B' -and @((Test-PmpSharedAssets $g3).ToArray() | Where-Object State -ne 'OK').Count -eq 0)
[void](Uninstall-PmpMod $g3 $a2.Id)
Check "uninstalling the top mod puts the one below back" ((Get-Asset) -eq 'MOD-A')
[void](Uninstall-PmpMod $g3 $a1.Id)
Check "uninstalling the last asset mod restores the newest original; unused stored files deleted" ((Get-Asset) -eq ('ORIGINAL-2 ' * 600) -and (Get-PmpAssetStoreInfo).Files -eq 1)
$a3 = Install-PmpMod $g3 (Get-PmpInstallPlan $sa) @{ Name = 'Texture A'; Version = '1'; ModId = 0; FileId = 0; FileName = 'a.zip' }
$off = Restore-PmpAssetOriginals $g3
Check "restore originals disables the asset mods and puts the game's file back" (@($off).Count -eq 1 -and (Get-Asset) -eq ('ORIGINAL-2 ' * 600) -and -not ((Get-PmpManifest).ToArray() | Where-Object Id -eq $a3.Id).Enabled)
[void](Uninstall-PmpMod $g3 $a3.Id)
$script:PmpSharedAssetsOn = $false
$sc = New-PmpStagingDir; [IO.File]::WriteAllText("$sc\sharedassets0.assets", 'MOD-C')
$a4 = Install-PmpMod $g3 (Get-PmpInstallPlan $sc) @{ Name = 'Texture C'; Version = '1'; ModId = 0; FileId = 0; FileName = 'c.zip' }
Check "with the option off, asset files use the normal per-mod backup" (-not @(Get-PmpEntryAssets $a4).Count -and (Test-Path "$env:PMP_DATADIR\backups\$($a4.Id)\Precinct_Data\sharedassets0.assets"))
[void](Uninstall-PmpMod $g3 $a4.Id)
Save-PmpManifest $savedMan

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
if (Test-Path "$env:PMP_DATADIR\cache") { New-Item -ItemType Directory -Force $sharedCache | Out-Null; Copy-Item "$env:PMP_DATADIR\cache\*" $sharedCache -Force }
Remove-Item -Recurse -Force $root
"`n$fail failure(s)"
if ($fail) { exit 1 }
