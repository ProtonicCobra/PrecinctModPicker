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
Check "loader detection from requirements (103 both, 100 BepInEx)" ((($r.Mods | Where-Object ModId -eq 103).Loaders -eq 'Both') -and (($r.Mods | Where-Object ModId -eq 100).Loaders -eq 'BepInEx'))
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
$pe = Enable-PmpPortableMode
Check "portable: data copied next to the app" ($pe.Files -eq 2 -and (Test-Path "$($script:PmpPortableDir)\backups\abc\f.dll") -and -not (Test-Path "$($script:PmpPortableDir)\downloads\big.zip"))
Set-Content "$($script:PmpPortableDir)\config.json" '{"Theme":"Light"}'
$pd = Disable-PmpPortableMode
Check "portable off: data copied back, folder renamed" (((Get-Content "$($script:PmpRoamingDir)\config.json") -like '*Light*') -and -not (Test-Path $script:PmpPortableDir) -and (Test-Path $pd.OldFolder))
$script:PmpAppDir, $script:PmpPortableDir, $script:PmpRoamingDir, $script:PmpDataOverride = $saved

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

# --- Play button: Steam app id from the library manifest (the game is not started here)
$lib = Join-Path $root 'SteamLib\steamapps'; New-Item -ItemType Directory -Force "$lib\common\The Precinct" | Out-Null
Set-Content "$lib\appmanifest_490110.acf" "`"AppState`"`n{`n`t`"appid`"`t`t`"490110`"`n`t`"name`"`t`t`"The Precinct`"`n`t`"installdir`"`t`t`"The Precinct`"`n}"
Check "steam app id from manifest" ((Get-PmpSteamAppId "$lib\common\The Precinct") -eq '490110')
Check "no app id outside a Steam library" (-not (Get-PmpSteamAppId $game))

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
