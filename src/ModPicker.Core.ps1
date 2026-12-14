# Precinct Mod Picker - core functions (no UI).
# Dot-sourced by ModPicker.ps1. Keep this file ASCII-only (PowerShell 5.1 reads BOM-less scripts as ANSI).

Set-StrictMode -Off
Add-Type -AssemblyName System.Security
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$script:PmpGameDomain   = 'theprecinct'
$script:PmpGameId       = 7731
$script:PmpAppName      = 'PrecinctModPicker'
$script:PmpAppVersion   = '0.0.0-dev'
if ($global:PmpExePath) { try { $script:PmpAppVersion = (Get-Item -LiteralPath $global:PmpExePath).VersionInfo.ProductVersion } catch { } }
# the script download (no exe) carries its version in version.txt next to the scripts
elseif (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'version.txt')) { try { $v = ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'version.txt'))).Trim(); if ($v -match '^\d+(\.\d+){0,3}$') { $script:PmpAppVersion = $v } } catch { } }
$script:PmpUserAgent    = "PrecinctModPicker/$($script:PmpAppVersion) (Windows; PowerShell)"
$script:PmpGameExe      = 'Precinct.exe'
$script:PmpScriptDir    = $PSScriptRoot
# Set by PrecinctModPicker.exe when the scripts run embedded in it; empty when run as .ps1.
if (-not (Get-Variable -Name PmpExePath -Scope Global -ErrorAction SilentlyContinue)) { $global:PmpExePath = $null }
# Portable mode: when a PrecinctModPicker-data folder sits next to the exe (next to src\ when run as .ps1), all data lives there.
$script:PmpAppDir       = if ($global:PmpExePath) { Split-Path -Parent $global:PmpExePath } else { Split-Path -Parent $PSScriptRoot }
$script:PmpPortableDir  = Join-Path $script:PmpAppDir 'PrecinctModPicker-data'
$script:PmpRoamingDir   = Join-Path $env:APPDATA 'PrecinctModPicker'
$script:PmpDataOverride = [bool]$env:PMP_DATADIR
$script:PmpIsPortable   = (-not $script:PmpDataOverride) -and (Test-Path -LiteralPath $script:PmpPortableDir -PathType Container)
$script:PmpDataDir      = if ($env:PMP_DATADIR) { $env:PMP_DATADIR } elseif ($script:PmpIsPortable) { $script:PmpPortableDir } else { $script:PmpRoamingDir }
$script:PmpEntropy      = [Text.Encoding]::UTF8.GetBytes('PrecinctModPicker.apikey.v1')
$script:PmpDestinations = @('Mods', 'UserData', 'UserLibs', 'Plugins', 'BepInEx plugins', 'BepInEx config', 'Game data', 'Game folder', 'Skip')
$script:PmpMergeDirs    = @('Mods', 'UserData', 'UserLibs', 'Plugins', 'MelonLoader', 'BepInEx', 'Precinct_Data')
$script:PmpLoaderLinks  = @(
    @{ Loader = 'MelonLoader'; Text = 'MelonLoader releases (GitHub)';                    Url = 'https://github.com/LavaGang/MelonLoader/releases' }
    @{ Loader = 'MelonLoader'; Text = 'MelonLoader wiki and install guide';               Url = 'https://melonwiki.xyz' }
    @{ Loader = 'BepInEx';     Text = 'BepInEx 6 bleeding-edge builds (pick Unity IL2CPP x64)'; Url = 'https://builds.bepinex.dev/projects/bepinex_be' }
    @{ Loader = 'BepInEx';     Text = 'BepInEx on GitHub';                                Url = 'https://github.com/BepInEx/BepInEx' }
)
$script:PmpDocExts      = @('.txt', '.md', '.pdf', '.url', '.htm', '.html', '.rtf', '.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.nfo', '.lnk')
$script:PmpConfigExts   = @('.cfg', '.toml', '.json', '.ini', '.xml', '.yaml', '.yml')
$script:PmpArchiveExts  = @('.zip', '.7z', '.rar')

# ---------------------------------------------------------------- storage

function Initialize-PmpData {
    foreach ($d in @('', 'downloads', 'staging', 'backups', 'queue')) {
        $p = Join-Path $script:PmpDataDir $d
        if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Force -Path $p | Out-Null }
    }
}

function Write-PmpText([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false)))
}

function Get-PmpConfig {
    $cfg = @{
        GamePath           = $null
        Theme              = $null
        PreviousNxmHandler = $null
        PreviousNxmIcon    = $null
        PreviousNxmSource  = $null
        UserName           = $null
        IsPremium          = $false
        ShowAdult          = $false
        LoaderFilter       = 'All'
        KeyCheckedAt       = 0
        CheckModUpdates    = $true
        CheckAppUpdates    = $true
        AppUpdateCheckedAt = 0
        SharedAssets       = $false
    }
    $p = Join-Path $script:PmpDataDir 'config.json'
    if (Test-Path -LiteralPath $p) {
        try {
            $j = ConvertFrom-Json ([IO.File]::ReadAllText($p))
            foreach ($prop in $j.PSObject.Properties) { $cfg[$prop.Name] = $prop.Value }
        } catch { }
    }
    return $cfg
}

function Save-PmpConfig([hashtable]$Config) {
    Initialize-PmpData
    Write-PmpText (Join-Path $script:PmpDataDir 'config.json') (ConvertTo-Json -InputObject $Config -Depth 5)
}

# API key, encrypted with DPAPI (CurrentUser scope) - only this Windows account can decrypt it.
function Set-PmpApiKey([string]$Key) {
    Initialize-PmpData
    $bytes = [Text.Encoding]::UTF8.GetBytes($Key.Trim())
    $enc = [Security.Cryptography.ProtectedData]::Protect($bytes, $script:PmpEntropy, [Security.Cryptography.DataProtectionScope]::CurrentUser)
    Write-PmpText (Join-Path $script:PmpDataDir 'apikey.dat') ([Convert]::ToBase64String($enc))
}

function Get-PmpApiKey {
    $p = Join-Path $script:PmpDataDir 'apikey.dat'
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try {
        $enc = [Convert]::FromBase64String([IO.File]::ReadAllText($p).Trim())
        $bytes = [Security.Cryptography.ProtectedData]::Unprotect($enc, $script:PmpEntropy, [Security.Cryptography.DataProtectionScope]::CurrentUser)
        return [Text.Encoding]::UTF8.GetString($bytes)
    } catch { return $null }
}

function Remove-PmpApiKey {
    $p = Join-Path $script:PmpDataDir 'apikey.dat'
    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
}

# ---------------------------------------------------------------- portable mode

# Moves the data folder's files (not staging or the nxm queue, which are only for the running app).
# A file that is already at the destination ("already done", e.g. an earlier move was interrupted) is not moved
# again: the newer of the two copies is kept. Empty folders left behind are removed. Returns the number moved.
function Move-PmpDataTree([string]$From, [string]$To) {
    New-Item -ItemType Directory -Force -Path $To | Out-Null
    if (-not (Test-Path -LiteralPath $From)) { return 0 }
    $root = [IO.Path]::GetFullPath($From).TrimEnd('\') + '\'
    $n = 0
    foreach ($f in @(Get-ChildItem -LiteralPath $From -Recurse -Force -File)) {
        $rel = $f.FullName.Substring($root.Length)
        if ($rel -like 'staging\*' -or $rel -like 'queue\*') { continue }
        $dst = Join-Path $To $rel
        New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($dst)) | Out-Null
        try {
            if (Test-Path -LiteralPath $dst) {
                if ((Get-Item -LiteralPath $dst).LastWriteTimeUtc -ge $f.LastWriteTimeUtc) { Remove-Item -LiteralPath $f.FullName -Force; continue }
                Remove-Item -LiteralPath $dst -Force
            }
            Move-Item -LiteralPath $f.FullName -Destination $dst -ErrorAction Stop
            $n++
        } catch { }   # in use: left where it is (a later switch moves it)
    }
    # remove the folders that are now empty (deepest first)
    foreach ($d in @(Get-ChildItem -LiteralPath $From -Recurse -Force -Directory | Sort-Object { $_.FullName.Length } -Descending)) {
        if (-not @(Get-ChildItem -LiteralPath $d.FullName -Force).Count) { Remove-Item -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue }
    }
    if (-not @(Get-ChildItem -LiteralPath $From -Force).Count) { Remove-Item -LiteralPath $From -Force -ErrorAction SilentlyContinue }
    return $n
}

# Moves %APPDATA%\PrecinctModPicker next to the app (nothing is left behind to get out of date).
# If the portable folder already exists, the move was done before: it is used as it is.
# The app must restart; until then it keeps working with the moved data.
function Enable-PmpPortableMode {
    if ($script:PmpDataOverride) { throw 'PMP_DATADIR is set, so portable mode is not available.' }
    if (Test-Path -LiteralPath $script:PmpPortableDir) { return [pscustomobject]@{ Path = $script:PmpPortableDir; Files = 0; AlreadyDone = $true } }
    $probe = Join-Path $script:PmpAppDir ('.pmp-write-test-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    try { Write-PmpText $probe 'x'; Remove-Item -LiteralPath $probe -Force }
    catch { throw "Cannot write to $($script:PmpAppDir). Move PrecinctModPicker.exe to a folder you can write to (not Program Files) and try again." }
    $n = Move-PmpDataTree $script:PmpRoamingDir $script:PmpPortableDir
    $script:PmpDataDir = $script:PmpPortableDir; $script:PmpIsPortable = $true
    return [pscustomobject]@{ Path = $script:PmpPortableDir; Files = $n; AlreadyDone = $false }
}

# Moves the portable data back to %APPDATA%; the emptied portable folder is removed. Files that could not be moved
# (in use) stay in the portable folder, which is then renamed so the app does not start in portable mode.
function Disable-PmpPortableMode {
    if (-not (Test-Path -LiteralPath $script:PmpPortableDir)) { return [pscustomobject]@{ Path = $script:PmpRoamingDir; Files = 0; OldFolder = $null } }
    $n = Move-PmpDataTree $script:PmpPortableDir $script:PmpRoamingDir
    $old = $null
    if (Test-Path -LiteralPath $script:PmpPortableDir) {
        $old = 'PrecinctModPicker-data.off-' + (Get-Date).ToString('yyyyMMdd-HHmmss')
        Rename-Item -LiteralPath $script:PmpPortableDir -NewName $old
        $old = Join-Path $script:PmpAppDir $old
    }
    $script:PmpDataDir = $script:PmpRoamingDir; $script:PmpIsPortable = $false
    return [pscustomobject]@{ Path = $script:PmpRoamingDir; Files = $n; OldFolder = $old }
}

# Command line that starts this app again (used after switching portable mode).
function Get-PmpRestartCommand {
    if ($global:PmpExePath) { return @{ Exe = $global:PmpExePath; Arguments = '' } }
    $ps = Join-Path $PSHOME 'powershell.exe'
    return @{ Exe = $ps; Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$(Join-Path $script:PmpScriptDir 'ModPicker.ps1')`"" }
}

# ---------------------------------------------------------------- game folder detection

function Test-PmpGameFolder([string]$Path) {
    return [bool]($Path -and (Test-Path -LiteralPath (Join-Path $Path $script:PmpGameExe)))
}

# Looks for The Precinct in every Steam library (libraryfolders.vdf), then a few common spots.
function Find-PmpGameFolder {
    $libs = New-Object System.Collections.ArrayList
    foreach ($rk in @('HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam')) {
        $p = Get-ItemProperty -LiteralPath $rk -ErrorAction SilentlyContinue
        foreach ($v in @($p.SteamPath, $p.InstallPath)) {
            if (-not $v) { continue }
            $steam = $v.Replace('/', '\')
            if (-not ($libs -contains $steam)) { [void]$libs.Add($steam) }
            $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
            if (Test-Path -LiteralPath $vdf) {
                foreach ($m in [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"')) {
                    $lib = $m.Groups[1].Value.Replace('\\', '\')
                    if (-not ($libs -contains $lib)) { [void]$libs.Add($lib) }
                }
            }
        }
    }
    foreach ($lib in $libs) {
        $c = Join-Path $lib 'steamapps\common\The Precinct'
        if (Test-PmpGameFolder $c) { return $c }
    }
    foreach ($drive in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
        foreach ($rel in @('SteamLibrary\steamapps\common\The Precinct', 'Steam\steamapps\common\The Precinct', 'Games\The Precinct',
                'Program Files (x86)\Steam\steamapps\common\The Precinct', 'Program Files\Epic Games\ThePrecinct', 'GOG Games\The Precinct')) {
            $c = Join-Path $drive.Root $rel
            if (Test-PmpGameFolder $c) { return $c }
        }
    }
    return $null
}

# Steam app id of the install, from the appmanifest_<id>.acf next to steamapps\common\<installdir>.
function Get-PmpSteamAppId([string]$GamePath) {
    if (-not $GamePath) { return $null }
    $full = [IO.Path]::GetFullPath($GamePath).TrimEnd('\')
    $common = Split-Path -Parent $full
    if ((Split-Path -Leaf $common) -ne 'common') { return $null }
    $apps = Split-Path -Parent $common
    $dir = Split-Path -Leaf $full
    foreach ($f in (Get-ChildItem -LiteralPath $apps -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue)) {
        $c = [IO.File]::ReadAllText($f.FullName)
        $m = [regex]::Match($c, '"installdir"\s+"([^"]+)"')
        if ($m.Success -and $m.Groups[1].Value -ieq $dir) {
            $id = [regex]::Match($c, '"appid"\s+"(\d+)"')
            if ($id.Success) { return $id.Groups[1].Value }
            return ([regex]::Match($f.Name, '\d+')).Value
        }
    }
    return $null
}

# Starts the game: through Steam when it is a Steam install (keeps Steam, the overlay and the loaders happy), else Precinct.exe.
function Start-PmpGame([string]$GamePath) {
    if (-not (Test-PmpGameFolder $GamePath)) { throw "Precinct.exe was not found in the game folder: $GamePath" }
    $id = Get-PmpSteamAppId $GamePath
    if ($id) { Start-Process "steam://rungameid/$id"; return "Starting The Precinct through Steam (app $id)..." }
    Start-Process -FilePath (Join-Path $GamePath $script:PmpGameExe) -WorkingDirectory $GamePath
    return 'Starting The Precinct...'
}
# ---------------------------------------------------------------- HTTP

# ---------------------------------------------------------------- Nexus API rate limits
#
# Nexus allows 20,000 API requests a day per account (reset 00:00 GMT), then 500 an hour (reset on the hour),
# and reports what is left in X-RL-* response headers (v1). GraphQL v2 sends no such headers, so the app also
# limits itself: every request to api.nexusmods.com is counted here and refused well before any real limit.
# A 429 answer blocks further requests until Nexus says to try again; nothing is ever retried in a loop.

$script:PmpApiHost  = 'api.nexusmods.com'
#  PerMinute: Cloudflare in front of the API also limits bursts per internet connection, so requests are spaced
#  (MinGapMs) and at most PerMinute go out in any 60 seconds. Backoff*: a 429 waits Nexus's retry_after (30 s if
#  none), doubling on each 429 in a row (30, 60, 120 ...) up to BackoffMaxSec; after BackoffStopAfter in a row it
#  waits for the next hour.
$script:PmpRateCaps = @{ Hour = 250; Day = 2500; Reserve = 25; EssentialExtra = 50; MinGapMs = 400; PerMinute = 30
    BackoffBaseSec = 30; BackoffMaxSec = 1800; BackoffStopAfter = 5 }
$script:PmpRate     = $null
$script:PmpRecentMs = New-Object Collections.Generic.List[long]

function Get-PmpUnixNow { return [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }

function Get-PmpRateState {
    if ($script:PmpRate) { return $script:PmpRate }
    $s = @{ HourKey = ''; HourCount = 0; DayKey = ''; DayCount = 0; LastMs = 0; BlockedUntil = 0; Consecutive429 = 0; BlockReason = ''
        HourlyRemaining = $null; HourlyLimit = $null; DailyRemaining = $null; DailyLimit = $null; ReportHourKey = ''; ReportDayKey = '' }
    $p = Join-Path $script:PmpDataDir 'ratelimit.json'
    if (Test-Path -LiteralPath $p) {
        try { $j = ConvertFrom-Json ([IO.File]::ReadAllText($p)); foreach ($prop in $j.PSObject.Properties) { $s[$prop.Name] = $prop.Value } } catch { }
    }
    $script:PmpRate = $s
    return $s
}

function Save-PmpRateState {
    try { Initialize-PmpData; Write-PmpText (Join-Path $script:PmpDataDir 'ratelimit.json') (ConvertTo-Json -InputObject $script:PmpRate) } catch { }
}

# Starts new hour / day counters when the clock (UTC, like Nexus) has moved on.
function Update-PmpRateWindow($State) {
    $now = [DateTime]::UtcNow
    $hk = $now.ToString('yyyyMMddHH'); $dk = $now.ToString('yyyyMMdd')
    if ($State.HourKey -ne $hk) { $State.HourKey = $hk; $State.HourCount = 0 }
    if ($State.DayKey -ne $dk) { $State.DayKey = $dk; $State.DayCount = 0 }
}

function New-PmpRateError([string]$Text) {
    $ex = New-Object Exception($Text)
    $ex.Data['RateLimited'] = $true
    return $ex
}

# Throws (without contacting Nexus) when a request now could get near a limit. Essential = a download link the user asked for.
function Assert-PmpRateBudget([switch]$Essential) {
    $s = Get-PmpRateState
    Update-PmpRateWindow $s
    $now = Get-PmpUnixNow
    if ([int64]$s.BlockedUntil -gt $now) {
        throw (New-PmpRateError "$(Get-PmpBlockText $s) Saved data is shown meanwhile.")
    }
    $c = $script:PmpRateCaps
    # bursts: no more than PerMinute requests in any 60 seconds (in this run of the app)
    $nowMs0 = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    [void]$script:PmpRecentMs.RemoveAll([Predicate[long]]{ param($t) $t -lt ($nowMs0 - 60000) })
    $perMin = if ($Essential) { $c.PerMinute + 5 } else { $c.PerMinute }
    if ($script:PmpRecentMs.Count -ge $perMin) {
        $secs = [int][Math]::Ceiling((60000 - ($nowMs0 - $script:PmpRecentMs[0])) / 1000)
        throw (New-PmpRateError "This app already asked Nexus $($script:PmpRecentMs.Count) times in the last minute and is pausing to avoid a rate limit. Try again in about $secs seconds; saved data is shown meanwhile.")
    }
    $extra = if ($Essential) { $c.EssentialExtra } else { 0 }
    $nextHour = [DateTime]::UtcNow.Date.AddHours([DateTime]::UtcNow.Hour + 1).ToLocalTime().ToString('HH:mm')
    if ([int]$s.HourCount -ge ($c.Hour + $extra)) {
        throw (New-PmpRateError "This app already made $($s.HourCount) Nexus requests this hour and pauses at $($c.Hour) to stay far below Nexus's limits. Try again after $nextHour.")
    }
    if ([int]$s.DayCount -ge ($c.Day + $extra)) {
        throw (New-PmpRateError "This app already made $($s.DayCount) Nexus requests today and pauses at $($c.Day). Try again after midnight GMT.")
    }
    # What Nexus reported: only a problem when the daily allowance AND this hour's allowance are both nearly used.
    $reserve = if ($Essential) { 3 } else { $c.Reserve }
    $dayLow = ($s.ReportDayKey -eq $s.DayKey) -and ($null -ne $s.DailyRemaining) -and ([int]$s.DailyRemaining -le $reserve)
    $hourLow = ($s.ReportHourKey -eq $s.HourKey) -and ($null -ne $s.HourlyRemaining) -and ([int]$s.HourlyRemaining -le $reserve)
    if ($dayLow -and $hourLow) {
        throw (New-PmpRateError "Your Nexus API allowance is almost used up ($($s.DailyRemaining) left today, $($s.HourlyRemaining) this hour). Try again after $nextHour.")
    }
    # keep requests spaced out
    $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $wait = [int64]$c.MinGapMs - ($nowMs - [int64]$s.LastMs)
    if ($wait -gt 0 -and $wait -le $c.MinGapMs) { Start-Sleep -Milliseconds $wait }
}

# Counts the request and stores what Nexus reported (X-RL-* headers; Retry-After on 429).
# RetryAfterSeconds: the retry_after value from a 429 body (Cloudflare sends it there, not as a header).
function Update-PmpRateFromResponse($Headers, [int]$Status, [int]$RetryAfterSeconds = 0, [switch]$Cloudflare) {
    $s = Get-PmpRateState
    Update-PmpRateWindow $s
    $s.HourCount = [int]$s.HourCount + 1; $s.DayCount = [int]$s.DayCount + 1
    $s.LastMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $script:PmpRecentMs.Add([long]$s.LastMs)
    if ($Status -ge 200 -and $Status -lt 400) { $s.Consecutive429 = 0; $s.BlockReason = '' }
    if ($Headers) {
        $v = 0
        if ([int]::TryParse([string]$Headers['X-RL-Hourly-Remaining'], [ref]$v)) { $s.HourlyRemaining = $v; $s.ReportHourKey = $s.HourKey }
        if ([int]::TryParse([string]$Headers['X-RL-Hourly-Limit'], [ref]$v)) { $s.HourlyLimit = $v }
        if ([int]::TryParse([string]$Headers['X-RL-Daily-Remaining'], [ref]$v)) { $s.DailyRemaining = $v; $s.ReportDayKey = $s.DayKey }
        if ([int]::TryParse([string]$Headers['X-RL-Daily-Limit'], [ref]$v)) { $s.DailyLimit = $v }
    }
    if ($Status -eq 429) {
        $c = $script:PmpRateCaps
        $now = Get-PmpUnixNow
        $nextHour = ([DateTimeOffset]([DateTime]::UtcNow.Date.AddHours([DateTime]::UtcNow.Hour + 1))).ToUnixTimeSeconds()
        $s.Consecutive429 = [int]$s.Consecutive429 + 1
        $n = [int]$s.Consecutive429
        $ra = $RetryAfterSeconds
        $h = 0
        if ($ra -le 0 -and $Headers -and [int]::TryParse([string]$Headers['Retry-After'], [ref]$h)) { $ra = $h }
        if ($ra -le 0) { $ra = $c.BackoffBaseSec }
        # wait what Nexus asked, doubled for every 429 in a row (30, 60, 120 ...)
        $wait = [Math]::Min([double]$c.BackoffMaxSec, $ra * [Math]::Pow(2, [Math]::Min($n - 1, 10)))
        $until = $now + [int64]$wait
        # the account's hourly allowance is used up: Nexus says when it resets
        $resetAt = 0
        if ($Headers -and $Headers['X-RL-Hourly-Reset'] -and [string]$Headers['X-RL-Hourly-Remaining'] -eq '0') {
            try { $resetAt = ([DateTimeOffset]::Parse([string]$Headers['X-RL-Hourly-Reset'])).ToUnixTimeSeconds() } catch { }
        }
        if ($resetAt -gt $until) { $until = $resetAt }
        if ($n -ge $c.BackoffStopAfter -and $until -lt $nextHour) { $until = $nextHour }
        $s.BlockedUntil = $until
        $s.BlockReason = if ($Cloudflare) { 'cloudflare' } else { 'nexus' }
    }
    Save-PmpRateState
}

# "Nexus is limiting ... until 14:05:30 (about 60 seconds)."
function Get-PmpBlockText($State) {
    $left = [int64]$State.BlockedUntil - (Get-PmpUnixNow)
    $at = [DateTimeOffset]::FromUnixTimeSeconds([int64]$State.BlockedUntil).LocalDateTime.ToString('HH:mm:ss')
    $span = if ($left -lt 120) { "about $left seconds" } else { "about $([int][Math]::Ceiling($left / 60)) minutes" }
    $who = 'Nexus Mods asked this app to slow down (rate limit).'
    if ($State.BlockReason -eq 'cloudflare') { $who = 'Nexus Mods (through its Cloudflare protection) is limiting requests from your internet connection.' }
    $more = if ([int]$State.Consecutive429 -gt 1) { " That was $($State.Consecutive429) limits in a row, so the wait doubles each time." } else { '' }
    return "$who The app will not contact Nexus again until $at ($span).$more"
}

# One line for Settings / the status bar.
function Get-PmpRateSummary {
    $s = Get-PmpRateState
    Update-PmpRateWindow $s
    $c = $script:PmpRateCaps
    $t = "This app made $($s.HourCount) Nexus API request(s) this hour and $($s.DayCount) today (it stops itself at $($c.Hour) an hour and $($c.Day) a day)."
    $parts = @()
    if ($s.ReportDayKey -eq $s.DayKey -and $null -ne $s.DailyRemaining) { $parts += "$($s.DailyRemaining) of $($s.DailyLimit) left today" }
    if ($s.ReportHourKey -eq $s.HourKey -and $null -ne $s.HourlyRemaining) { $parts += "$($s.HourlyRemaining) of $($s.HourlyLimit) left this hour" }
    if ($parts.Count) { $t += " Nexus reports $($parts -join ', ')." }
    if ([int64]$s.BlockedUntil -gt (Get-PmpUnixNow)) { $t += ' ' + (Get-PmpBlockText $s) }
    return $t
}

# ---------------------------------------------------------------- response cache (keeps repeat views and restarts off the API)

function Get-PmpCachePath([string]$Key) { return (Join-Path $script:PmpDataDir ('cache\' + (Get-PmpSafeFileName $Key) + '.json')) }

# Text cached under Key if younger than MaxAgeMinutes (any age with -AllowStale), else $null.
function Get-PmpCachedText([string]$Key, [int]$MaxAgeMinutes, [switch]$AllowStale) {
    $p = Get-PmpCachePath $Key
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    $age = ([DateTime]::UtcNow - (Get-Item -LiteralPath $p).LastWriteTimeUtc).TotalMinutes
    if ($AllowStale -or $age -le $MaxAgeMinutes) { return [IO.File]::ReadAllText($p) }
    return $null
}

function Set-PmpCachedText([string]$Key, [string]$Text) {
    $p = Get-PmpCachePath $Key
    New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($p)) | Out-Null
    Write-PmpText $p $Text
}

# Short readable text from an error body (JSON message / Cloudflare title, never a raw page), plus retry_after if given.
function Get-PmpErrorInfo([string]$Text) {
    $r = @{ Message = ''; RetryAfter = 0; Cloudflare = $false }
    $t = if ($Text) { $Text.Trim() } else { '' }
    if ($t.StartsWith('{')) {
        try {
            $j = ConvertFrom-Json $t
            $ra = 0
            if ($null -ne $j.retry_after -and [int]::TryParse([string]$j.retry_after, [ref]$ra)) { $r.RetryAfter = $ra }
            if ($j.error_code -or $j.cloudflare_error -or ([string]$j.error_name) -match '^\d{4}$') { $r.Cloudflare = $true }
            foreach ($f in 'message', 'title', 'detail', 'error') {
                $v = $j.$f
                if ($v -is [string] -and $v) { $r.Message = $v; break }
            }
        } catch { }
    }
    if (-not $r.Message -and $t -match '(?is)<title>(.*?)</title>') { $r.Message = $Matches[1].Trim() }
    if (-not $r.Message -and $t -and -not $t.StartsWith('{') -and -not $t.StartsWith('<')) { $r.Message = $t }
    if ($t -match '(?i)cloudflare') { $r.Cloudflare = $true }
    $r.Message = ($r.Message -replace '\s+', ' ').Trim()
    if ($r.Message.Length -gt 200) { $r.Message = $r.Message.Substring(0, 200) + '...' }
    if (-not $r.Message) { $r.Message = 'no details were given' }
    return $r
}

function Invoke-PmpHttp {
    param([string]$Uri, [string]$Method = 'GET', [hashtable]$Headers = @{}, [string]$Body, [switch]$Essential)
    $isApi = ([Uri]$Uri).Host -eq $script:PmpApiHost
    if ($isApi) { Assert-PmpRateBudget -Essential:$Essential }
    $req = [Net.HttpWebRequest]::Create($Uri)
    $req.Method = $Method
    $req.UserAgent = $script:PmpUserAgent
    $req.Accept = 'application/json'
    $req.Timeout = 30000
    $req.AutomaticDecompression = [Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
    $req.Headers['Application-Name'] = $script:PmpAppName
    $req.Headers['Application-Version'] = $script:PmpAppVersion
    foreach ($k in $Headers.Keys) { if ($Headers[$k]) { $req.Headers[$k] = [string]$Headers[$k] } }
    if ($Body) {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Body)
        $req.ContentType = 'application/json'
        $req.ContentLength = $bytes.Length
        $rs = $req.GetRequestStream(); $rs.Write($bytes, 0, $bytes.Length); $rs.Close()
    }
    try {
        $resp = $req.GetResponse()
        if ($isApi) { Update-PmpRateFromResponse $resp.Headers ([int]$resp.StatusCode) }
    } catch {
        $we = $_.Exception
        while ($we -and -not ($we -is [Net.WebException])) { $we = $we.InnerException }
        if ($we -and $we.Response) {
            $code = [int]$we.Response.StatusCode
            $text = ''
            try { $text = (New-Object IO.StreamReader($we.Response.GetResponseStream())).ReadToEnd() } catch { }
            $info = Get-PmpErrorInfo $text
            if ($isApi) { Update-PmpRateFromResponse $we.Response.Headers $code -RetryAfterSeconds $info.RetryAfter -Cloudflare:$info.Cloudflare }
            if ($code -eq 429) {
                $ex = New-PmpRateError "$(Get-PmpBlockText (Get-PmpRateState)) Saved data is shown meanwhile."
                $ex.Data['StatusCode'] = 429
                throw $ex
            }
            $ex = New-Object Exception("Nexus Mods returned an error (HTTP $code): $($info.Message)")
            $ex.Data['StatusCode'] = $code
            throw $ex
        }
        if ($isApi) { Update-PmpRateFromResponse $null 0 }   # network error: still counts as an attempt
        throw
    }
    try {
        $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
        return $sr.ReadToEnd()
    } finally { $resp.Close() }
}

function Invoke-NexusV1([string]$Path, [string]$ApiKey, [switch]$Essential) {
    if (-not $ApiKey) { throw 'A Nexus API key is required for this request.' }
    $json = Invoke-PmpHttp -Uri ("https://api.nexusmods.com/v1/" + $Path) -Headers @{ apikey = $ApiKey } -Essential:$Essential
    return (ConvertFrom-Json $json)
}

# CacheKey + MaxAgeMinutes: answer from the disk cache while it is fresh; -Refresh skips it.
# If Nexus cannot be reached (or the rate limit guard stops the request), an older cached answer is used instead.
$script:PmpUsedStaleCache = $false
# -AllowPartial: return the data that came back even if part of the query failed (e.g. one mod of a batch was removed).
function Invoke-NexusGraphQL([string]$Query, [hashtable]$Variables = @{}, [string]$ApiKey, [string]$CacheKey, [int]$MaxAgeMinutes = 0, [switch]$Refresh, [switch]$AllowPartial) {
    $text = $null
    if ($CacheKey -and -not $Refresh) { $text = Get-PmpCachedText $CacheKey $MaxAgeMinutes }
    if (-not $text) {
        $body = ConvertTo-Json -Compress -Depth 10 -InputObject @{ query = $Query; variables = $Variables }
        $h = @{}
        if ($ApiKey) { $h['apikey'] = $ApiKey }
        try {
            $text = Invoke-PmpHttp -Uri 'https://api.nexusmods.com/v2/graphql' -Method 'POST' -Headers $h -Body $body
            $chk = ConvertFrom-Json $text
            if ($chk.errors -and -not ($AllowPartial -and $chk.data)) { throw ('GraphQL error: ' + (($chk.errors | ForEach-Object { $_.message }) -join '; ')) }
            if ($CacheKey) { Set-PmpCachedText $CacheKey $text }
        } catch {
            $stale = if ($CacheKey) { Get-PmpCachedText $CacheKey 0 -AllowStale } else { $null }
            if (-not $stale) { throw }
            $script:PmpUsedStaleCache = $true
            $script:PmpStaleReason = if ($_.Exception.Data['RateLimited']) { $_.Exception.Message -replace ' Saved data is shown meanwhile\.$', '' } else { '' }
            $text = $stale
        }
    }
    $resp = ConvertFrom-Json $text
    if ($resp.errors -and -not ($AllowPartial -and $resp.data)) { throw ('GraphQL error: ' + (($resp.errors | ForEach-Object { $_.message }) -join '; ')) }
    return $resp.data
}

# ---------------------------------------------------------------- text helpers

function ConvertTo-PmpPlainText([string]$Html) {
    if (-not $Html) { return '' }
    $t = $Html -replace '(?i)<br\s*/?>', "`n" -replace '(?i)</p>', "`n" -replace '<[^>]+>', ''
    $t = [Net.WebUtility]::HtmlDecode($t)
    $t = $t -replace "`r", '' -replace "[ `t]+`n", "`n" -replace "`n{3,}", "`n`n"
    return $t.Trim()
}

# Nexus mod descriptions are BBCode mixed with HTML line breaks. Turns them into readable plain text:
# list items become "- item", links keep their address, images and formatting tags are dropped.
function ConvertFrom-PmpBBCode([string]$Text) {
    if (-not $Text) { return '' }
    # Nexus stores each line break twice (a newline and a <br />): keep one of them
    $t = if ($Text -match '(?i)<br') { ($Text -replace '\r?\n', '') -replace '(?i)<br\s*/?>', "`n" } else { $Text -replace '\r', '' }
    $t = $t -replace '(?is)\[img[^\]]*\].*?\[/img\]', '' -replace '(?is)\[youtube\].*?\[/youtube\]', ''
    # [url=X]text[/url] -> "text (X)", or just X when the text is empty or the address itself
    $t = [regex]::Replace($t, '(?is)\[url=([^\]]+)\](.*?)\[/url\]', {
        param($m)
        $u = $m.Groups[1].Value.Trim('"', "'", ' '); $x = ($m.Groups[2].Value -replace '\[[^\]]*\]', '').Trim()
        if (-not $x -or $x -eq $u) { return $u }
        return "$x ($u)"
    })
    $t = $t -replace '(?is)\[url\](.*?)\[/url\]', '$1'
    $t = $t -replace '(?i)\[/\*\]', '' -replace '(?i)\n?[ \t]*\[\*\]', "`n  - " -replace '(?i)\n?\[list(=[^\]]*)?\]', '' -replace '(?i)\[/list\]', "`n`n"
    $t = $t -replace '(?i)\[/?(spoiler|quote|code)(=[^\]]*)?\]', "`n"
    $t = $t -replace '(?i)\[/?(b|i|u|s|size|color|font|center|left|right|heading|line|hr|sup|sub|style)(=[^\]]*)?\]', ''
    return (ConvertTo-PmpPlainText $t)
}

function ConvertFrom-PmpUnixTime($Seconds) {
    if (-not $Seconds) { return $null }
    return ([DateTimeOffset]::FromUnixTimeSeconds([int64]$Seconds)).LocalDateTime
}

function Format-PmpSize($Bytes) {
    if ($null -eq $Bytes -or $Bytes -eq '') { return '' }
    $b = [double]$Bytes
    if ($b -ge 1GB) { return '{0:N2} GB' -f ($b / 1GB) }
    if ($b -ge 1MB) { return '{0:N1} MB' -f ($b / 1MB) }
    if ($b -ge 1KB) { return '{0:N0} KB' -f ($b / 1KB) }
    return "$b B"
}

function Get-PmpSafeFileName([string]$Name) {
    foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $Name = $Name.Replace([string]$c, '_') }
    if (-not $Name) { $Name = 'download' }
    return $Name
}

# ---------------------------------------------------------------- Nexus: mods

# Which loader a mod is for: 'MelonLoader', 'BepInEx', 'Both' or '' (none listed, e.g. texture packs).
# The mod page's requirements are the best signal; without loader requirements, the description is used.
function Get-PmpModLoaders([string]$RequirementText, [string]$Text) {
    $src = if ($RequirementText -match '(?i)melon|bepinex') { $RequirementText } else { $Text }
    $m = $src -match '(?i)melon'; $b = $src -match '(?i)bepinex'
    if ($m -and $b) { return 'Both' }
    if ($m) { return 'MelonLoader' }
    if ($b) { return 'BepInEx' }
    return ''
}

# Filter: All / MelonLoader / BepInEx / Both / None.  A mod for both loaders shows under MelonLoader and BepInEx too.
function Test-PmpLoaderFilter([string]$Loaders, [string]$Filter) {
    switch ($Filter) {
        'MelonLoader' { return ($Loaders -eq 'MelonLoader' -or $Loaders -eq 'Both') }
        'BepInEx'     { return ($Loaders -eq 'BepInEx' -or $Loaders -eq 'Both') }
        'Both'        { return ($Loaders -eq 'Both') }
        'None'        { return (-not $Loaders) }
        default       { return $true }
    }
}

function New-PmpMod($ModId, $Name, $Summary, $Author, $Version, $Adult, $Thumb, $Picture, $Endorse, $Downloads, $Updated, $Source, [string]$Loaders = '', [string]$Description = '') {
    [pscustomobject]@{
        Loaders = $Loaders; Description = $Description
        ModId = [int]$ModId; Name = [string]$Name; Summary = (ConvertTo-PmpPlainText $Summary); Author = [string]$Author
        Version = [string]$Version; Adult = [bool]$Adult; Thumbnail = $Thumb; Picture = $Picture
        Endorsements = [int]$Endorse; Downloads = [int]$Downloads; Updated = $Updated; Source = $Source
    }
}

# Cached for 15 minutes (Refresh reloads). 60 mods = 2 requests.
function Get-NexusModsV2([string]$ApiKey, [switch]$Refresh) {
    $q = @'
query ($offset: Int, $count: Int) {
  mods(filter: { gameDomainName: [{ value: "theprecinct", op: EQUALS }] }, offset: $offset, count: $count,
       sort: [{ endorsements: { direction: DESC } }]) {
    totalCount
    nodes { modId name summary description author version adultContent thumbnailUrl pictureUrl endorsements downloads updatedAt status modRequirements { nexusRequirements { nodes { modName url } } } }
  }
}
'@
    $list = New-Object System.Collections.ArrayList
    $offset = 0; $total = 1
    while ($offset -lt $total) {
        $d = Invoke-NexusGraphQL -Query $q -Variables @{ offset = $offset; count = 50 } -ApiKey $ApiKey -CacheKey ("mods-$offset-" + $(if ($ApiKey) { 'k' } else { 'n' })) -MaxAgeMinutes 15 -Refresh:$Refresh
        $total = [int]$d.mods.totalCount
        $nodes = @($d.mods.nodes)
        if ($nodes.Count -eq 0) { break }
        foreach ($n in $nodes) {
            if ($n.status -and $n.status -ne 'published') { continue }
            $upd = $null; if ($n.updatedAt) { $upd = ([DateTime]$n.updatedAt).ToLocalTime() }
            $thumb = if ($n.thumbnailUrl) { $n.thumbnailUrl } else { $n.pictureUrl }
            $reqText = (@($n.modRequirements.nexusRequirements.nodes) | ForEach-Object { "$($_.modName) $($_.url)" }) -join ' '
            $loaders = Get-PmpModLoaders $reqText "$($n.name) $($n.summary) $($n.description)"
            [void]$list.Add((New-PmpMod $n.modId $n.name $n.summary $n.author $n.version $n.adultContent $thumb $n.pictureUrl $n.endorsements $n.downloads $upd 'v2' $loaders (ConvertFrom-PmpBBCode $n.description)))
        }
        $offset += $nodes.Count
    }
    return , $list
}

# v1 cannot list every mod of a game, so walk mod ids 1..highest (from latest_added), cached for 24h.
function Get-NexusModsV1([string]$ApiKey) {
    $cachePath = Join-Path $script:PmpDataDir 'v1-mods-cache.json'
    $cache = @{}
    if (Test-Path -LiteralPath $cachePath) {
        try {
            $c = ConvertFrom-Json ([IO.File]::ReadAllText($cachePath))
            foreach ($p in $c.PSObject.Properties) { $cache[$p.Name] = $p.Value }
        } catch { }
    }
    $base = "games/$($script:PmpGameDomain)/mods"
    $latest = @(Invoke-NexusV1 "$base/latest_added.json" $ApiKey)
    $maxId = ($latest | Measure-Object -Property mod_id -Maximum).Maximum
    if (-not $maxId) { $maxId = 0 }
    $updatedIds = @{}
    try { foreach ($u in @(Invoke-NexusV1 "$base/updated.json?period=1w" $ApiKey)) { $updatedIds[[string]$u.mod_id] = $true } } catch { }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $budget = 150   # at most this many requests per load; the rest is fetched on a later load
    for ($id = 1; $id -le $maxId; $id++) {
        $k = [string]$id
        $hit = $cache[$k]
        if ($hit -and -not $updatedIds[$k] -and ($now - [int64]$hit.fetched) -lt 86400) { continue }
        if ($budget-- -le 0) { break }
        try {
            $m = Invoke-NexusV1 "$base/$id.json" $ApiKey
            $cache[$k] = [pscustomobject]@{ fetched = $now; mod = $m }
        } catch {
            # stop at once on a rate limit; whatever was read so far is kept in the cache
            if ($_.Exception.Data['StatusCode'] -eq 429 -or $_.Exception.Data['RateLimited']) { break }
            $cache[$k] = [pscustomobject]@{ fetched = $now; mod = $null }
        }
    }
    Write-PmpText $cachePath (ConvertTo-Json -InputObject $cache -Depth 6 -Compress)
    $list = New-Object System.Collections.ArrayList
    foreach ($k in $cache.Keys) {
        $m = $cache[$k].mod
        if (-not $m -or $m.status -ne 'published' -or $m.available -eq $false) { continue }
        [void]$list.Add((New-PmpMod $m.mod_id $m.name $m.summary $m.author $m.version $m.contains_adult_content $m.picture_url $m.picture_url $m.endorsement_count $m.mod_downloads (ConvertFrom-PmpUnixTime $m.updated_timestamp) 'v1' (Get-PmpModLoaders '' "$($m.name) $($m.summary) $($m.description)") (ConvertFrom-PmpBBCode $m.description)))
    }
    $sorted = New-Object System.Collections.ArrayList
    foreach ($m in ($list | Sort-Object Endorsements -Descending)) { [void]$sorted.Add($m) }
    return , $sorted
}

# Returns @{ Mods = ArrayList; Source = 'v2'|'v1'; Warning = string }
function Get-NexusMods([string]$ApiKey, [switch]$Refresh) {
    $script:PmpUsedStaleCache = $false
    $script:PmpStaleReason = ''
    try {
        $mods = Get-NexusModsV2 $ApiKey -Refresh:$Refresh
        $w = $null
        if ($script:PmpUsedStaleCache) {
            $w = 'Nexus could not be reached, showing the last saved list'
            if ($script:PmpStaleReason) { $w = "Showing the last saved list. $($script:PmpStaleReason)" }
        }
        return @{ Mods = $mods; Source = 'GraphQL v2'; Warning = $w }
    } catch {
        # never fall back to the much heavier v1 walk because of a rate limit
        if ($_.Exception.Data['RateLimited']) { throw }
        $err = $_.Exception.Message
        if (-not $ApiKey) { throw "GraphQL v2 failed ($err) and the v1 fallback needs an API key." }
        return @{ Mods = (Get-NexusModsV1 $ApiKey); Source = 'REST v1'; Warning = "GraphQL v2 failed, using v1: $err" }
    }
}

# ---------------------------------------------------------------- Nexus: files

$script:PmpCategoryOrder = @{ MAIN = 0; OPTIONAL = 1; UPDATE = 2; MISCELLANEOUS = 3; OLD_VERSION = 4; ARCHIVED = 5 }
$script:PmpCategoryLabel = @{ MAIN = 'Main'; OPTIONAL = 'Optional'; UPDATE = 'Update'; MISCELLANEOUS = 'Misc'; OLD_VERSION = 'Old version'; ARCHIVED = 'Archived' }

function New-PmpFile($FileId, $Name, $Version, $Category, $Description, $Size, $Date, $FileName) {
    $cat = ([string]$Category).ToUpperInvariant() -replace ' ', '_'
    if ($cat -eq 'MISC') { $cat = 'MISCELLANEOUS' }
    $order = if ($script:PmpCategoryOrder.ContainsKey($cat)) { $script:PmpCategoryOrder[$cat] } else { 6 }
    $label = if ($script:PmpCategoryLabel.ContainsKey($cat)) { $script:PmpCategoryLabel[$cat] } elseif ($cat) { $cat } else { 'Other' }
    [pscustomobject]@{
        FileId = [int]$FileId; Name = [string]$Name; Version = [string]$Version; Category = $cat; CategoryLabel = $label
        Order = $order; Description = (ConvertTo-PmpPlainText $Description); Size = $Size; Date = $Date; FileName = $FileName
        IsOld = ($order -ge 4)
    }
}

# Cached for 30 minutes.
function Get-NexusModFiles([int]$ModId, [string]$ApiKey, [switch]$Refresh) {
    $list = New-Object System.Collections.ArrayList
    try {
        $q = 'query ($modId: ID!, $gameId: ID!) { modFiles(modId: $modId, gameId: $gameId) { fileId name version category description size sizeInBytes date uri } }'
        $d = Invoke-NexusGraphQL -Query $q -Variables @{ modId = "$ModId"; gameId = "$($script:PmpGameId)" } -ApiKey $ApiKey -CacheKey "files-$ModId" -MaxAgeMinutes 30 -Refresh:$Refresh
        foreach ($f in @($d.modFiles)) {
            if (-not $f) { continue }
            $size = if ($f.sizeInBytes) { [int64]$f.sizeInBytes } elseif ($f.size) { [int64]$f.size * 1024 } else { $null }
            [void]$list.Add((New-PmpFile $f.fileId $f.name $f.version $f.category $f.description $size (ConvertFrom-PmpUnixTime $f.date) $null))
        }
    } catch {
        if (-not $ApiKey -or $_.Exception.Data['RateLimited']) { throw }
        $r = Invoke-NexusV1 "games/$($script:PmpGameDomain)/mods/$ModId/files.json" $ApiKey
        foreach ($f in @($r.files)) {
            [void]$list.Add((New-PmpFile $f.file_id $f.name $f.version $f.category_name $f.description $f.size_in_bytes (ConvertFrom-PmpUnixTime $f.uploaded_timestamp) $f.file_name))
        }
    }
    $sorted = New-Object System.Collections.ArrayList
    foreach ($f in ($list | Sort-Object Order, @{ Expression = 'Date'; Descending = $true })) { [void]$sorted.Add($f) }
    return , $sorted
}

function Get-NexusModInfo([int]$ModId, [string]$ApiKey) {
    try {
        $q = 'query ($modId: ID!, $gameId: ID!) { mod(modId: $modId, gameId: $gameId) { modId name version } }'
        $d = Invoke-NexusGraphQL -Query $q -Variables @{ modId = "$ModId"; gameId = "$($script:PmpGameId)" } -CacheKey "info-$ModId" -MaxAgeMinutes 60
        $n = $d.mod
        if ($n) { return [pscustomobject]@{ ModId = $ModId; Name = $n.name; Version = $n.version } }
    } catch { }
    if ($ApiKey) {
        try { $m = Invoke-NexusV1 "games/$($script:PmpGameDomain)/mods/$ModId.json" $ApiKey; return [pscustomobject]@{ ModId = $ModId; Name = $m.name; Version = $m.version } } catch { }
    }
    return [pscustomobject]@{ ModId = $ModId; Name = "Nexus mod #$ModId"; Version = '' }
}

function Test-NexusApiKey([string]$ApiKey) {
    $u = Invoke-NexusV1 'users/validate.json' $ApiKey
    return [pscustomobject]@{ Name = $u.name; IsPremium = [bool]$u.is_premium; UserId = $u.user_id }
}

# ---------------------------------------------------------------- Nexus: endorsements (needs the API key)
#
# Your endorsements for this game: one request, saved for an hour. Endorse / withdraw is one POST each, made only
# when you click. Nexus only accepts endorsements for mods you have downloaded (and not right after the download).

# mod id -> 'Endorsed' | 'Abstained'
function Get-NexusEndorsements([string]$ApiKey, [switch]$Refresh) {
    $map = @{}
    if (-not $ApiKey) { return $map }
    $text = if ($Refresh) { $null } else { Get-PmpCachedText 'endorsements' 60 }
    if (-not $text) {
        try {
            $text = Invoke-PmpHttp -Uri 'https://api.nexusmods.com/v1/user/endorsements.json' -Headers @{ apikey = $ApiKey }
            Set-PmpCachedText 'endorsements' $text
        } catch {
            $text = Get-PmpCachedText 'endorsements' 0 -AllowStale
            if (-not $text) { throw }
        }
    }
    foreach ($e in @(ConvertFrom-Json $text)) {
        foreach ($x in @($e)) {
            if ($x -and $x.domain_name -eq $script:PmpGameDomain) { $map[[int]$x.mod_id] = [string]$x.status }
        }
    }
    return $map
}

# Plain words for Nexus's endorsement refusals.
function ConvertTo-PmpEndorseMessage([string]$Text) {
    switch -Regex ($Text) {
        'NOT_DOWNLOADED_MOD|must download'  { return 'Nexus only accepts endorsements for mods you have downloaded with this account.' }
        'TOO_SOON_AFTER_DOWNLOAD|too soon'  { return 'Nexus asks you to try the mod for a while first: endorsing works a few minutes after the download.' }
        'IS_OWN_MOD|own mod'                { return 'You cannot endorse your own mod.' }
        default                              { return $Text }
    }
}

# Endorse = $true endorses, $false withdraws (Nexus calls it abstain). Returns the new status.
function Set-NexusEndorsement([int]$ModId, [string]$Version, [bool]$Endorse, [string]$ApiKey) {
    if (-not $ApiKey) { throw 'Endorsing needs your Nexus API key (Settings > Set API key...).' }
    $action = if ($Endorse) { 'endorse' } else { 'abstain' }
    $body = ConvertTo-Json -Compress -InputObject @{ Version = [string]$Version }
    try {
        $r = ConvertFrom-Json (Invoke-PmpHttp -Uri "https://api.nexusmods.com/v1/games/$($script:PmpGameDomain)/mods/$ModId/$action.json" -Method 'POST' -Headers @{ apikey = $ApiKey } -Body $body)
    } catch {
        if ($_.Exception.Data['RateLimited']) { throw }
        $ex = New-Object Exception((ConvertTo-PmpEndorseMessage ($_.Exception.Message -replace '^Nexus Mods returned an error \(HTTP \d+\): ', '')))
        throw $ex
    }
    $status = if ($r.status) { [string]$r.status } elseif ($Endorse) { 'Endorsed' } else { 'Abstained' }
    # keep the saved list in step without asking Nexus again
    $p = Get-PmpCachePath 'endorsements'
    if (Test-Path -LiteralPath $p) {
        try {
            $list = New-Object System.Collections.ArrayList
            foreach ($e in @(ConvertFrom-Json ([IO.File]::ReadAllText($p)))) { foreach ($x in @($e)) { if ($x -and -not ($x.domain_name -eq $script:PmpGameDomain -and [int]$x.mod_id -eq $ModId)) { [void]$list.Add($x) } } }
            [void]$list.Add([pscustomobject]@{ mod_id = $ModId; domain_name = $script:PmpGameDomain; status = $status; version = $Version })
            Set-PmpCachedText 'endorsements' (ConvertTo-Json -InputObject @($list) -Depth 4 -Compress)
        } catch { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
    }
    return $status
}

function Get-NexusFilePageUrl([int]$ModId, [int]$FileId) {
    # nmm=1 opens the "Mod Manager Download" page for that file (the slow-download page for free accounts).
    return "https://www.nexusmods.com/$($script:PmpGameDomain)/mods/${ModId}?tab=files&file_id=${FileId}&nmm=1"
}

function Get-NexusModPageUrl([int]$ModId) { return "https://www.nexusmods.com/$($script:PmpGameDomain)/mods/$ModId" }

# Premium accounts: call with no Key/Expires. Free accounts: Key/Expires must come from an nxm:// link.
function Get-NexusDownloadUri([int]$ModId, [int]$FileId, [string]$ApiKey, [string]$Key, [string]$Expires) {
    $path = "games/$($script:PmpGameDomain)/mods/$ModId/files/$FileId/download_link.json"
    if ($Key) { $path += '?key=' + [Uri]::EscapeDataString($Key) + '&expires=' + [Uri]::EscapeDataString($Expires) }
    $links = @(Invoke-NexusV1 $path $ApiKey -Essential)
    if ($links.Count -eq 0 -or -not $links[0].URI) { throw 'Nexus returned no download link.' }
    return [string]$links[0].URI
}

function Invoke-PmpDownload {
    param([string]$Uri, [string]$OutDir, [scriptblock]$Progress)
    $req = [Net.HttpWebRequest]::Create($Uri)
    $req.UserAgent = $script:PmpUserAgent
    $req.Timeout = 60000
    $resp = $req.GetResponse()
    try {
        $name = $null
        $cd = $resp.Headers['Content-Disposition']
        if ($cd -and $cd -match 'filename\*?=(?:UTF-8'''')?"?([^";]+)"?') { $name = [Uri]::UnescapeDataString($Matches[1]) }
        if (-not $name) { $name = [Uri]::UnescapeDataString(([Uri]$resp.ResponseUri).Segments[-1]) }
        $name = Get-PmpSafeFileName $name
        $out = Join-Path $OutDir $name
        $total = $resp.ContentLength
        $in = $resp.GetResponseStream()
        $fs = [IO.File]::Create($out)
        try {
            $buf = New-Object byte[] 81920
            $done = 0L; $tick = 0
            while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
                $fs.Write($buf, 0, $n); $done += $n
                if ($Progress -and (++$tick % 8 -eq 0)) { & $Progress $done $total }
            }
            if ($Progress) { & $Progress $done $total }
        } finally { $fs.Close(); $in.Close() }
        return $out
    } finally { $resp.Close() }
}

# Nexus' image CDN serves WebP even for .png URLs; GDI+ cannot read WebP, so fall back to WIC (WPF) and re-encode as PNG.
$script:PmpImageCache = @{}
function Get-PmpImage([string]$Url) {
    if ($script:PmpImageCache.ContainsKey($Url)) { return $script:PmpImageCache[$Url] }
    $req = [Net.HttpWebRequest]::Create($Url)
    $req.UserAgent = $script:PmpUserAgent
    $req.Timeout = 15000
    $resp = $req.GetResponse()
    try {
        $ms = New-Object IO.MemoryStream
        $resp.GetResponseStream().CopyTo($ms)
    } finally { $resp.Close() }
    $img = $null
    try { $ms.Position = 0; $tmp = [Drawing.Image]::FromStream($ms); $img = New-Object Drawing.Bitmap($tmp); $tmp.Dispose() } catch { }
    if (-not $img) {
        Add-Type -AssemblyName PresentationCore, WindowsBase
        $ms.Position = 0
        $dec = [Windows.Media.Imaging.BitmapDecoder]::Create($ms, [Windows.Media.Imaging.BitmapCreateOptions]::None, [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
        $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add($dec.Frames[0])
        $png = New-Object IO.MemoryStream
        $enc.Save($png); $png.Position = 0
        $tmp = [Drawing.Image]::FromStream($png); $img = New-Object Drawing.Bitmap($tmp); $tmp.Dispose()
    }
    $script:PmpImageCache[$Url] = $img
    return $img
}

# ---------------------------------------------------------------- nxm:// links and handler

function ConvertFrom-NxmLink([string]$Link) {
    $m = [regex]::Match($Link.Trim(), '^nxm://([^/]+)/mods/(\d+)/files/(\d+)/?(?:\?(.*))?$', 'IgnoreCase')
    if (-not $m.Success) {
        $d = [regex]::Match($Link.Trim(), '^nxm://([^/?]+)', 'IgnoreCase')
        return [pscustomobject]@{ Valid = $false; Domain = $(if ($d.Success) { $d.Groups[1].Value.ToLowerInvariant() } else { '' }); Link = $Link }
    }
    $query = @{}
    if ($m.Groups[4].Success) {
        foreach ($pair in $m.Groups[4].Value.Split('&')) {
            if (-not $pair) { continue }
            $kv = $pair.Split(@('='), 2, [StringSplitOptions]::None)
            $query[[Uri]::UnescapeDataString($kv[0])] = if ($kv.Count -gt 1) { [Uri]::UnescapeDataString($kv[1]) } else { '' }
        }
    }
    [pscustomobject]@{
        Valid = $true; Link = $Link; Domain = $m.Groups[1].Value.ToLowerInvariant()
        ModId = [int]$m.Groups[2].Value; FileId = [int]$m.Groups[3].Value
        Key = $query['key']; Expires = $query['expires']; UserId = $query['user_id']
    }
}

$script:NxmKeyHkcu = 'HKCU:\Software\Classes\nxm'
$script:NxmKeyHklm = 'HKLM:\Software\Classes\nxm'

function Get-PmpHandlerCommand {
    if ($global:PmpExePath) { return "`"$($global:PmpExePath)`" -Nxm `"%1`"" }
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $main = Join-Path $script:PmpScriptDir 'ModPicker.ps1'
    return "`"$ps`" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$main`" -Nxm `"%1`""
}

function Test-PmpOwnHandler([string]$Command) {
    return [bool]($Command -and ($Command -like '*ModPicker.ps1*' -or $Command -like '*PrecinctModPicker.exe*'))
}

# If the exe/script was moved since registering, point the handler at the current location.
function Update-PmpHandlerPath {
    $info = Get-NxmHandlerInfo
    if ($info.IsOurs -and $info.Hkcu -and $info.Hkcu -ne (Get-PmpHandlerCommand)) {
        Set-Item -LiteralPath "$($script:NxmKeyHkcu)\shell\open\command" -Value (Get-PmpHandlerCommand)
        return $true
    }
    return $false
}

function Get-NxmHandlerInfo {
    $hkcu = (Get-ItemProperty -LiteralPath "$($script:NxmKeyHkcu)\shell\open\command" -ErrorAction SilentlyContinue).'(default)'
    $hklm = (Get-ItemProperty -LiteralPath "$($script:NxmKeyHklm)\shell\open\command" -ErrorAction SilentlyContinue).'(default)'
    $effective = if ($hkcu) { $hkcu } else { $hklm }
    [pscustomobject]@{
        Hkcu = $hkcu; Hklm = $hklm; Effective = $effective
        IsOurs = (Test-PmpOwnHandler $effective)
    }
}

function Register-PmpNxmHandler([hashtable]$Config) {
    $info = Get-NxmHandlerInfo
    if (-not $info.IsOurs) {
        if ($info.Hkcu) {
            $Config.PreviousNxmHandler = $info.Hkcu
            $Config.PreviousNxmIcon = (Get-ItemProperty -LiteralPath "$($script:NxmKeyHkcu)\DefaultIcon" -ErrorAction SilentlyContinue).'(default)'
            $Config.PreviousNxmSource = 'HKCU'
        } elseif ($info.Hklm) {
            $Config.PreviousNxmHandler = $info.Hklm; $Config.PreviousNxmIcon = $null; $Config.PreviousNxmSource = 'HKLM'
        } else {
            $Config.PreviousNxmHandler = $null; $Config.PreviousNxmIcon = $null; $Config.PreviousNxmSource = 'none'
        }
        Save-PmpConfig $Config
    }
    $k = $script:NxmKeyHkcu
    New-Item -Path "$k\shell\open\command" -Force | Out-Null
    New-Item -Path "$k\DefaultIcon" -Force | Out-Null
    Set-Item -LiteralPath $k -Value 'URL:NXM Protocol'
    New-ItemProperty -LiteralPath $k -Name 'URL Protocol' -Value '' -PropertyType String -Force | Out-Null
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Set-Item -LiteralPath "$k\DefaultIcon" -Value "`"$ps`",0"
    Set-Item -LiteralPath "$k\shell\open\command" -Value (Get-PmpHandlerCommand)
}

function Unregister-PmpNxmHandler([hashtable]$Config) {
    $k = $script:NxmKeyHkcu
    if ($Config.PreviousNxmSource -eq 'HKCU' -and $Config.PreviousNxmHandler) {
        Set-Item -LiteralPath "$k\shell\open\command" -Value $Config.PreviousNxmHandler
        if ($Config.PreviousNxmIcon) { Set-Item -LiteralPath "$k\DefaultIcon" -Value $Config.PreviousNxmIcon }
    } elseif (Test-Path -LiteralPath $k) {
        Remove-Item -LiteralPath $k -Recurse -Force
    }
}

# Splits a registry command line like  "C:\X\Vortex.exe" -d "%1"  into exe + arguments with the link substituted.
function Split-PmpHandlerCommand([string]$Command, [string]$Link) {
    $c = $Command.Trim()
    if ($c -match '^"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; $rest = $Matches[2] }
    elseif ($c -match '^(\S+)\s*(.*)$') { $exe = $Matches[1]; $rest = $Matches[2] }
    else { throw "Cannot parse handler command: $Command" }
    if ($rest -match '%1') { $rest = $rest.Replace('%1', $Link) } else { $rest = ($rest + " `"$Link`"").Trim() }
    [pscustomobject]@{ Exe = [Environment]::ExpandEnvironmentVariables($exe); Arguments = $rest }
}

function Invoke-PreviousNxmHandler([hashtable]$Config, [string]$Link) {
    $cmd = $Config.PreviousNxmHandler
    if (-not $cmd -or (Test-PmpOwnHandler $cmd)) { throw "No previous nxm:// handler is saved, so this link cannot be forwarded:`n$Link" }
    $p = Split-PmpHandlerCommand $cmd $Link
    Start-Process -FilePath $p.Exe -ArgumentList $p.Arguments
}

# A second instance drops links here; the running window picks them up on a timer.
function Add-PmpQueuedLink([string]$Text) {
    Initialize-PmpData
    $name = '{0}-{1}.nxm' -f [DateTime]::UtcNow.Ticks, ([guid]::NewGuid().ToString('N').Substring(0, 6))
    Write-PmpText (Join-Path $script:PmpDataDir "queue\$name") $Text
}

function Get-PmpQueuedLinks {
    $dir = Join-Path $script:PmpDataDir 'queue'
    $out = @()
    if (-not (Test-Path -LiteralPath $dir)) { return $out }
    foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter '*.nxm' | Sort-Object Name)) {
        try { $out += [IO.File]::ReadAllText($f.FullName).Trim(); Remove-Item -LiteralPath $f.FullName -Force } catch { }
    }
    return $out
}

# ---------------------------------------------------------------- archives

function Find-Pmp7Zip {
    foreach ($rk in @('HKLM:\SOFTWARE\7-Zip', 'HKCU:\SOFTWARE\7-Zip', 'HKLM:\SOFTWARE\WOW6432Node\7-Zip')) {
        $p = Get-ItemProperty -LiteralPath $rk -ErrorAction SilentlyContinue
        foreach ($v in @($p.Path64, $p.Path)) { if ($v -and (Test-Path -LiteralPath (Join-Path $v '7z.exe'))) { return (Join-Path $v '7z.exe') } }
    }
    foreach ($c in @("$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe", "$env:ProgramW6432\7-Zip\7z.exe")) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    $cmd = Get-Command 7z.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Expand-PmpArchive([string]$Archive, [string]$Dest) {
    New-Item -ItemType Directory -Force -Path $Dest | Out-Null
    $destFull = [IO.Path]::GetFullPath($Dest).TrimEnd('\') + '\'
    $ext = [IO.Path]::GetExtension($Archive).ToLowerInvariant()
    if ($ext -eq '.zip') {
        $zip = [IO.Compression.ZipFile]::OpenRead($Archive)
        try {
            foreach ($e in $zip.Entries) {
                $rel = $e.FullName.Replace('/', '\').TrimStart('\')
                if (-not $rel) { continue }
                $target = [IO.Path]::GetFullPath((Join-Path $destFull $rel))
                if (-not $target.StartsWith($destFull, [StringComparison]::OrdinalIgnoreCase)) { throw "Unsafe path in archive: $($e.FullName)" }
                if ($rel.EndsWith('\')) { New-Item -ItemType Directory -Force -Path $target | Out-Null; continue }
                New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($target)) | Out-Null
                [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $target, $true)
            }
        } finally { $zip.Dispose() }
    } elseif ($ext -eq '.7z' -or $ext -eq '.rar') {
        $sz = Find-Pmp7Zip
        if (-not $sz) { throw "This is a $ext archive. Install 7-Zip (7-zip.org) to extract it, or extract it yourself and install the files manually." }
        $out = & $sz x -y -bd "-o$Dest" -- $Archive 2>&1
        if ($LASTEXITCODE -ne 0) { throw "7-Zip failed (exit $LASTEXITCODE):`n$($out -join "`n")" }
    } else {
        # A bare file (e.g. a .dll downloaded on its own): stage it as-is.
        Copy-Item -LiteralPath $Archive -Destination (Join-Path $Dest ([IO.Path]::GetFileName($Archive))) -Force
    }
}

function Test-PmpDocFile([string]$Name) {
    $ext = [IO.Path]::GetExtension($Name).ToLowerInvariant()
    return ($script:PmpDocExts -contains $ext) -or ($Name -match '^(readme|license|licence|changelog|credits|install)')
}

# Descends through single wrapper folders ("MyMod-1.2\...") so the preview shows the real content.
function Get-PmpContentRoot([string]$Dir) {
    $cur = $Dir
    for ($i = 0; $i -lt 5; $i++) {
        $items = @(Get-ChildItem -LiteralPath $cur -Force)
        $dirs = @($items | Where-Object { $_.PSIsContainer })
        $files = @($items | Where-Object { -not $_.PSIsContainer -and -not (Test-PmpDocFile $_.Name) })
        if ($dirs.Count -eq 1 -and $files.Count -eq 0 -and ($script:PmpMergeDirs -notcontains $dirs[0].Name)) { $cur = $dirs[0].FullName } else { break }
    }
    return $cur
}

# Loader: 'MelonLoader' (default) or 'BepInEx' - where loose .dll files go.
function Get-PmpDefaultDestination($Item, [bool]$HasDllSibling, [string]$Loader = 'MelonLoader') {
    $modDest = if ($Loader -eq 'BepInEx') { 'BepInEx plugins' } else { 'Mods' }
    if ($Item.PSIsContainer) {
        if ($script:PmpMergeDirs -contains $Item.Name) { return 'Game folder' }
        # a BepInEx mod's "config" folder holds settings files for BepInEx\config
        if ($Loader -eq 'BepInEx' -and $Item.Name -ieq 'config') { return 'BepInEx config' }
        return $modDest
    }
    $ext = $Item.Extension.ToLowerInvariant()
    if ($ext -eq '.dll') { return $modDest }
    # a loose Unity asset file (sharedassets0.assets, resources.assets.resS, ...) replaces the game's own one
    if (Test-PmpSharedAsset ('Precinct_Data\' + $Item.Name)) { return 'Game data' }
    if (Test-PmpDocFile $Item.Name) { return 'Skip' }
    if ($script:PmpConfigExts -contains $ext) {
        # BepInEx reads plugin settings (.cfg) from BepInEx\config; other files (json, ...) are read next to the plugin
        if ($Loader -eq 'BepInEx') { if ($ext -eq '.cfg') { return 'BepInEx config' } return $modDest }
        return 'UserData'
    }
    if ($ext -eq '.exe' -or $ext -eq '.bat' -or $ext -eq '.cmd') { return 'Skip' }
    if ($HasDllSibling) { return $modDest }
    return 'Skip'
}

# Guesses the loader a download is built for: from its file name, else from what is installed in the game folder.
function Get-PmpPreferredLoader([string]$GamePath, [string]$Hint) {
    if ($Hint -match '(?i)bepinex|\bbie\b') { return 'BepInEx' }
    if ($Hint -match '(?i)melon') { return 'MelonLoader' }
    $l = Get-PmpLoaderInfo $GamePath
    if ($l.BepInEx.Installed -and -not $l.MelonLoader.Installed) { return 'BepInEx' }
    return 'MelonLoader'
}

# Returns the top-level items of the extracted content, each with a suggested destination.
# GamePath (optional): a settings file for BepInEx\config that is already there is skipped, so an update keeps your settings.
function Get-PmpInstallPlan([string]$ContentRoot, [string]$Loader = 'MelonLoader', [string]$GamePath = '') {
    $items = @(Get-ChildItem -LiteralPath $ContentRoot -Force | Sort-Object @{ Expression = { -not $_.PSIsContainer } }, Name)
    $hasDll = [bool]($items | Where-Object { -not $_.PSIsContainer -and $_.Extension -ieq '.dll' })
    $plan = New-Object System.Collections.ArrayList
    foreach ($it in $items) {
        $detail = if ($it.PSIsContainer) {
            $n = @(Get-ChildItem -LiteralPath $it.FullName -Recurse -Force -File).Count
            "folder, $n file(s)"
        } else { Format-PmpSize $it.Length }
        $dest = Get-PmpDefaultDestination $it $hasDll $Loader
        # a bare "plugins" folder from a BepInEx mod goes under BepInEx\
        if ($it.PSIsContainer -and $it.Name -ieq 'plugins' -and $Loader -eq 'BepInEx') { $dest = 'BepInEx plugins'; $detail += ' (contents)' }
        if ($it.PSIsContainer -and $dest -eq 'BepInEx config') { $detail += ' (contents)' }
        if (-not $it.PSIsContainer -and $dest -eq 'BepInEx config' -and $GamePath -and (Test-Path -LiteralPath (Join-Path $GamePath "BepInEx\config\$($it.Name)"))) {
            $dest = 'Skip'; $detail += ' (you already have this settings file: kept)'
        }
        [void]$plan.Add([pscustomobject]@{
            Name = $it.Name; Path = $it.FullName; IsDir = [bool]$it.PSIsContainer; Detail = $detail; Destination = $dest
            Loader = (Get-PmpPlanItemLoader $it)
        })
    }
    # a download with a build for each loader: only the one for your loader is installed
    $kinds = @($plan | ForEach-Object { $_.Loader } | Where-Object { $_ } | Sort-Object -Unique)
    if ($kinds.Count -gt 1 -and $kinds -contains $Loader) {
        foreach ($p in $plan) {
            if ($p.Loader -and $p.Loader -ne $Loader -and $p.Destination -ne 'Skip') { $p.Destination = 'Skip'; $p.Detail += " ($($p.Loader) build: you use $Loader)" }
        }
    }
    return , $plan
}

# The loader a top-level folder of a download belongs to, from its name ("BepInEx", "Mods", "Free Roam (MelonLoader)").
function Get-PmpPlanItemLoader($Item) {
    if (-not $Item.PSIsContainer) { return '' }
    if ($Item.Name -match '^(?i)(Mods|Plugins|UserLibs|UserData|MelonLoader)$') { return 'MelonLoader' }
    if ($Item.Name -ieq 'BepInEx') { return 'BepInEx' }
    $k = Get-PmpLoaderKind $Item.Name
    if ($k) { return $k }
    return ''
}

function Get-PmpDestinationBase([string]$GamePath, [string]$Destination) {
    switch ($Destination) {
        'Mods'            { return (Join-Path $GamePath 'Mods') }
        'UserData'        { return (Join-Path $GamePath 'UserData') }
        'UserLibs'        { return (Join-Path $GamePath 'UserLibs') }
        'Plugins'         { return (Join-Path $GamePath 'Plugins') }
        'BepInEx plugins' { return (Join-Path $GamePath 'BepInEx\plugins') }
        'BepInEx config'  { return (Join-Path $GamePath 'BepInEx\config') }
        'Game data'       { return (Join-Path $GamePath 'Precinct_Data') }
        'Game folder'     { return $GamePath }
        default           { return $null }
    }
}

# Every file a plan item would write: list of @(source, destination-full-path).
function Get-PmpPlanItemTargets([string]$GamePath, $Item) {
    $pairs = New-Object System.Collections.ArrayList
    $base = Get-PmpDestinationBase $GamePath $Item.Destination
    if (-not $base) { return , $pairs }
    if ($Item.IsDir) {
        # a "plugins" folder sent to BepInEx plugins is merged (not nested as plugins\plugins)
        $target = if (($Item.Destination -eq 'BepInEx plugins' -and $Item.Name -ieq 'plugins') -or ($Item.Destination -eq 'BepInEx config' -and $Item.Name -ieq 'config')) { $base } else { Join-Path $base $Item.Name }
        $srcRoot = [IO.Path]::GetFullPath($Item.Path).TrimEnd('\') + '\'
        foreach ($f in (Get-ChildItem -LiteralPath $Item.Path -Recurse -Force -File)) {
            [void]$pairs.Add(@($f.FullName, (Join-Path $target $f.FullName.Substring($srcRoot.Length))))
        }
    } else {
        [void]$pairs.Add(@($Item.Path, (Join-Path $base $Item.Name)))
    }
    return , $pairs
}

# Installed mods whose files this plan item would overwrite (names, distinct).
function Get-PmpPlanItemOverlaps([string]$GamePath, $Item, $Manifest) {
    $names = New-Object System.Collections.ArrayList
    if (-not $GamePath -or -not $Manifest -or $Manifest.Count -eq 0) { return , $names }
    $owners = Get-PmpFileOwners $Manifest
    foreach ($pair in (Get-PmpPlanItemTargets $GamePath $Item)) {
        try { $rel = Get-PmpRelativePath $GamePath $pair[1] } catch { continue }
        $o = $owners[$rel.ToLowerInvariant()]
        if ($o) { foreach ($e in $o.Owners) { if (-not ($names -contains [string]$e.Name)) { [void]$names.Add([string]$e.Name) } } }
    }
    return , $names
}

# ---------------------------------------------------------------- manifest / install / uninstall

function Get-PmpManifest {
    $p = Join-Path $script:PmpDataDir 'installed.json'
    $list = New-Object System.Collections.ArrayList
    if (Test-Path -LiteralPath $p) {
        $j = ConvertFrom-Json ([IO.File]::ReadAllText($p))
        foreach ($e in $j) { if ($e) { [void]$list.Add($e) } }
    }
    return , $list
}

function Save-PmpManifest($List) {
    Initialize-PmpData
    Write-PmpText (Join-Path $script:PmpDataDir 'installed.json') (ConvertTo-Json -InputObject @($List) -Depth 8)
}

function Get-PmpRelativePath([string]$GamePath, [string]$Full) {
    $root = [IO.Path]::GetFullPath($GamePath).TrimEnd('\') + '\'
    $f = [IO.Path]::GetFullPath($Full)
    if (-not $f.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { throw "Refusing to write outside the game folder: $Full" }
    return $f.Substring($root.Length)
}

<#
  Plan: items from Get-PmpInstallPlan (Destination possibly changed by the user).
  Info: @{ Name; Version; ModId; FileId; FileName }
  Files shared with mods installed earlier are recorded in data\versions\<id>\ so the conflict resolver can switch between them.
#>
function Install-PmpMod([string]$GamePath, $Plan, [hashtable]$Info) {
    if (-not (Test-Path -LiteralPath $GamePath)) { throw "Game folder not found: $GamePath" }
    Initialize-PmpData
    $id = [guid]::NewGuid().ToString('N')
    $backupRoot = Join-Path $script:PmpDataDir "backups\$id"
    $files = New-Object System.Collections.ArrayList
    $backups = New-Object System.Collections.ArrayList
    $dirs = New-Object System.Collections.ArrayList
    $pairs = New-Object System.Collections.ArrayList
    $assets = New-Object System.Collections.ArrayList
    $man = Get-PmpManifest
    $owners = Get-PmpFileOwners $man

    foreach ($it in $Plan) { foreach ($pair in (Get-PmpPlanItemTargets $GamePath $it)) { [void]$pairs.Add($pair) } }
    if ($pairs.Count -eq 0) { throw 'Nothing to install: every item is set to Skip.' }

    foreach ($pair in $pairs) {
        $src = $pair[0]; $dst = [IO.Path]::GetFullPath($pair[1])
        $rel = Get-PmpRelativePath $GamePath $dst
        # record directories we create so uninstall can remove them
        $parent = [IO.Path]::GetDirectoryName($dst)
        $missing = @()
        while (-not (Test-Path -LiteralPath $parent)) { $missing = , $parent + $missing; $parent = [IO.Path]::GetDirectoryName($parent) }
        foreach ($m in $missing) {
            New-Item -ItemType Directory -Force -Path $m | Out-Null
            $mr = Get-PmpRelativePath $GamePath $m
            if (-not ($dirs -contains $mr)) { [void]$dirs.Add($mr) }
        }
        $shared = $owners[$rel.ToLowerInvariant()]
        if ($shared) {
            # keep the current winner's copy so it can be chosen again later; the newest install wins for now
            $eff = Get-PmpEffectiveOwner $shared.Owners $rel
            $disk = Get-PmpDiskPath $GamePath $rel
            if ($disk -and -not (Test-Path -LiteralPath (Get-PmpVersionPath $eff.Id $rel))) { [void](Save-PmpVersion $eff.Id $rel $disk) }
            foreach ($o in $shared.Owners) { Set-PmpProp $o 'Prefer' @(@($o.Prefer) | Where-Object { $_ -and -not $_.Equals($rel, [StringComparison]::OrdinalIgnoreCase) }) }
        }
        $isAsset = $script:PmpSharedAssetsOn -and (Test-PmpSharedAsset $rel)
        if ($isAsset -and (Test-Path -LiteralPath $dst) -and -not ($backups | Where-Object { $_.Path -eq $rel })) {
            # the game's original (no mod owns it yet) or the previous mod's copy: kept once, in the asset store
            $h = if ($shared) { Save-PmpAssetBlob $dst } else { Set-PmpAssetOriginal $GamePath $rel }
            [void]$backups.Add([pscustomobject]@{ Path = $rel; Backup = $null; Store = $h })
        }
        if ((Test-Path -LiteralPath $dst) -and -not ($backups | Where-Object { $_.Path -eq $rel })) {
            $bk = Join-Path $backupRoot $rel
            New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($bk)) | Out-Null
            Copy-Item -LiteralPath $dst -Destination $bk -Force
            [void]$backups.Add([pscustomobject]@{ Path = $rel; Backup = $rel })
        }
        # a disabled copy from another mod would otherwise sit next to the new file
        if ($shared -and (Test-Path -LiteralPath "$dst.disabled")) { Remove-Item -LiteralPath "$dst.disabled" -Force }
        Copy-Item -LiteralPath $src -Destination $dst -Force
        if ($isAsset) { [void]$assets.Add((New-PmpAssetRecord $GamePath $rel (Save-PmpAssetBlob $src))) }
        if ($shared) { [void](Save-PmpVersion $id $rel $src) }
        if (-not ($files -contains $rel)) { [void]$files.Add($rel) }
    }

    $entry = [pscustomobject]@{
        Id = $id; Name = $Info.Name; Version = $Info.Version; ModId = $Info.ModId; FileId = $Info.FileId
        FileName = $Info.FileName; InstalledAt = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Enabled = $true
        Files = @($files); Backups = @($backups); Dirs = @($dirs); Prefer = @()
    }
    # an update keeps the date the mod was first installed and records when it was updated
    if ($Info.FirstInstalledAt) {
        $entry.InstalledAt = [string]$Info.FirstInstalledAt
        $entry | Add-Member -NotePropertyName UpdatedAt -NotePropertyValue ((Get-Date).ToString('yyyy-MM-dd HH:mm'))
    }
    if ($assets.Count) { $entry | Add-Member -NotePropertyName Assets -NotePropertyValue @($assets) }
    try { $rd = @(Save-PmpReadmes $id $Plan); if ($rd.Count) { $entry | Add-Member -NotePropertyName Readmes -NotePropertyValue $rd } } catch { }   # never fails an install
    [void]$man.Add($entry)
    Save-PmpManifest $man
    return $entry
}

function Test-PmpEntryHasFile($Entry, [string]$Rel) {
    foreach ($f in @($Entry.Files)) { if ($f -and $f.Equals($Rel, [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    return $false
}

# Sets a property on a manifest entry (entries read from JSON may lack newer properties such as Prefer).
function Set-PmpProp($Obj, [string]$Name, $Value) {
    if ($Obj.PSObject.Properties[$Name]) { $Obj.$Name = $Value } else { $Obj | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

# lower-case relative path -> @{ Rel; Owners (entries in install order) }
function Get-PmpFileOwners($Manifest) {
    $map = @{}
    foreach ($e in $Manifest) {
        foreach ($f in @($e.Files)) {
            if (-not $f) { continue }
            $k = $f.ToLowerInvariant()
            if (-not $map.ContainsKey($k)) { $map[$k] = @{ Rel = $f; Owners = (New-Object System.Collections.ArrayList) } }
            if (-not ($map[$k].Owners -contains $e)) { [void]$map[$k].Owners.Add($e) }
        }
    }
    return $map
}

function Test-PmpEntryPrefers($Entry, [string]$Rel) {
    foreach ($f in @($Entry.Prefer)) { if ($f -and $f.Equals($Rel, [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    return $false
}

# The mod whose copy of a shared file is on disk: the one chosen in the resolver, else the last one installed.
function Get-PmpEffectiveOwner($Owners, [string]$Rel) {
    foreach ($o in $Owners) { if (Test-PmpEntryPrefers $o $Rel) { return $o } }
    return $Owners[$Owners.Count - 1]
}

function Get-PmpVersionPath([string]$Id, [string]$Rel) { return (Join-Path $script:PmpDataDir "versions\$Id\$Rel") }

function Save-PmpVersion([string]$Id, [string]$Rel, [string]$Source) {
    if (-not $Source -or -not (Test-Path -LiteralPath $Source)) { return $false }
    $to = Get-PmpVersionPath $Id $Rel
    New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($to)) | Out-Null
    Copy-Item -LiteralPath $Source -Destination $to -Force
    return $true
}

# The file on disk for a relative path: itself, or its .disabled twin.
function Get-PmpDiskPath([string]$GamePath, [string]$Rel) {
    $full = Join-Path $GamePath $Rel
    if (Test-Path -LiteralPath $full) { return $full }
    if (Test-Path -LiteralPath "$full.disabled") { return "$full.disabled" }
    return $null
}

# Puts a copy of Source at Rel; a .dll of a disabled mod goes in as .dll.disabled.
function Set-PmpDiskFile([string]$GamePath, [string]$Rel, [string]$Source, [bool]$Enabled) {
    $full = Join-Path $GamePath $Rel
    $tmp = Join-Path $script:PmpDataDir ('staging\swap-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($tmp)) | Out-Null
    Copy-Item -LiteralPath $Source -Destination $tmp -Force   # Source may be the file we are about to delete
    foreach ($p in @($full, "$full.disabled")) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } }
    $to = if (-not $Enabled -and $Rel.EndsWith('.dll', [StringComparison]::OrdinalIgnoreCase)) { "$full.disabled" } else { $full }
    New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($to)) | Out-Null
    Move-Item -LiteralPath $tmp -Destination $to -Force
}

# Fills data\versions for shared files installed before 1.1.0: the file on disk belongs to the winner,
# and each later mod's backup holds the copy of the mod installed just before it.
function Update-PmpVersionStore([string]$GamePath, $Manifest) {
    $owners = Get-PmpFileOwners $Manifest
    foreach ($k in $owners.Keys) {
        $o = $owners[$k]; $list = $o.Owners
        if ($list.Count -lt 2) { continue }
        $rel = $o.Rel
        $eff = Get-PmpEffectiveOwner $list $rel
        if (-not (Test-Path -LiteralPath (Get-PmpVersionPath $eff.Id $rel))) { [void](Save-PmpVersion $eff.Id $rel (Get-PmpDiskPath $GamePath $rel)) }
        for ($i = 1; $i -lt $list.Count; $i++) {
            $prev = $list[$i - 1]
            if (Test-Path -LiteralPath (Get-PmpVersionPath $prev.Id $rel)) { continue }
            $bk = @($list[$i].Backups) | Where-Object { $_ -and $_.Path -eq $rel } | Select-Object -First 1
            $bf = Get-PmpBackupFile $list[$i].Id $bk
            if ($bf -and (Test-Path -LiteralPath $bf)) { [void](Save-PmpVersion $prev.Id $rel $bf) }
        }
    }
}

function Uninstall-PmpMod([string]$GamePath, [string]$Id) {
    $man = Get-PmpManifest
    $idx = -1
    for ($i = 0; $i -lt $man.Count; $i++) { if ($man[$i].Id -eq $Id) { $idx = $i } }
    if ($idx -lt 0) { throw "Mod $Id is not in the manifest." }
    $e = $man[$idx]
    $backupRoot = Join-Path $script:PmpDataDir "backups\$Id"
    $owners = Get-PmpFileOwners $man
    $kept = 0; $restored = 0

    foreach ($rel in @($e.Files)) {
        if (-not $rel) { continue }
        $bk = @($e.Backups) | Where-Object { $_ -and $_.Path -eq $rel } | Select-Object -First 1
        $all = $owners[$rel.ToLowerInvariant()].Owners
        $others = @($all | Where-Object { $_.Id -ne $Id })
        if ($others.Count -eq 0) {
            $full = Join-Path $GamePath $rel
            foreach ($p in @($full, "$full.disabled")) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } }
            if ($bk) {
                $src = Get-PmpBackupFile $Id $bk
                # an asset file: the newest stored original (refreshed when a game update replaced the file)
                $orig = if ($bk.PSObject.Properties['Store'] -and $bk.Store) { (Get-PmpAssetIndex)[$rel.ToLowerInvariant()] } else { $null }
                if ($orig -and (Test-Path -LiteralPath (Get-PmpAssetBlobPath $orig.Hash))) { $src = Get-PmpAssetBlobPath $orig.Hash }
                if ($src -and (Test-Path -LiteralPath $src)) {
                    New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($full)) | Out-Null
                    Copy-Item -LiteralPath $src -Destination $full -Force
                }
            }
            continue
        }
        # Other mods use this file too.
        $wasWinner = ((Get-PmpEffectiveOwner $all $rel).Id -eq $Id)
        $next = $null
        for ($j = $idx + 1; $j -lt $man.Count; $j++) { if (Test-PmpEntryHasFile $man[$j] $rel) { $next = $man[$j]; break } }
        $fallback = $null
        if ($next) {
            # our backup is what was there before us: it becomes the backup of the next mod that installed this file
            $nextBkRoot = Join-Path $script:PmpDataDir "backups\$($next.Id)"
            $nextBk = @($next.Backups) | Where-Object { $_ -and $_.Path -eq $rel } | Select-Object -First 1
            if ($nextBk -and $nextBk.Backup) { Remove-Item -LiteralPath (Join-Path $nextBkRoot $nextBk.Backup) -Force -ErrorAction SilentlyContinue }
            $next.Backups = @(@($next.Backups) | Where-Object { $_ -and $_.Path -ne $rel })
            if ($bk -and $bk.PSObject.Properties['Store'] -and $bk.Store) {
                $next.Backups = @($next.Backups) + $bk   # stored once in the asset store: only the record moves
            } elseif ($bk -and (Test-Path -LiteralPath (Join-Path $backupRoot $bk.Backup))) {
                $to = Join-Path $nextBkRoot $rel
                New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($to)) | Out-Null
                Move-Item -LiteralPath (Join-Path $backupRoot $bk.Backup) -Destination $to -Force
                $next.Backups = @($next.Backups) + [pscustomobject]@{ Path = $rel; Backup = $rel }
            }
        } elseif ($bk) {
            $fallback = Get-PmpBackupFile $Id $bk   # we were the last: our backup is the previous mod's copy
        }
        if (-not $wasWinner) { $kept++; continue }
        $newWinner = Get-PmpEffectiveOwner $others $rel
        $src = Get-PmpVersionPath $newWinner.Id $rel
        if (-not (Test-Path -LiteralPath $src) -and $fallback -and $newWinner.Id -eq $others[$others.Count - 1].Id) { $src = $fallback }
        $wa = Get-PmpEntryAssets $newWinner | Where-Object { $_.Path -eq $rel } | Select-Object -First 1
        if ($wa -and (Test-Path -LiteralPath (Get-PmpAssetBlobPath $wa.Hash))) { $src = Get-PmpAssetBlobPath $wa.Hash }
        if (Test-Path -LiteralPath $src) { Set-PmpDiskFile $GamePath $rel $src ([bool]$newWinner.Enabled); $restored++ } else { $kept++ }
    }

    # Remove directories we created, deepest first, if empty. Non-empty ones still used by a later mod are handed to it.
    foreach ($d in (@($e.Dirs) | Where-Object { $_ } | Sort-Object Length -Descending)) {
        $full = Join-Path $GamePath $d
        if (-not (Test-Path -LiteralPath $full)) { continue }
        if (@(Get-ChildItem -LiteralPath $full -Force).Count -eq 0) { Remove-Item -LiteralPath $full -Force; continue }
        for ($j = $man.Count - 1; $j -ge 0; $j--) {
            if ($j -eq $idx) { continue }
            $o = $man[$j]
            if (@($o.Files) | Where-Object { $_ -and $_.StartsWith($d + '\', [StringComparison]::OrdinalIgnoreCase) }) {
                if (-not (@($o.Dirs) -contains $d)) { $o.Dirs = @($o.Dirs) + $d }
                break
            }
        }
    }

    foreach ($dir in @($backupRoot, (Join-Path $script:PmpDataDir "versions\$Id"), (Get-PmpReadmeDir $Id))) {
        if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    }
    $man.RemoveAt($idx)
    Save-PmpManifest $man
    if (@(Get-PmpEntryAssets $e).Count) { [void](Remove-PmpUnusedAssetBlobs) }
    return [pscustomobject]@{ Name = $e.Name; KeptForLaterMods = $kept; Restored = $restored }
}

# Enable/Disable renames every .dll the mod installed to .dll.disabled (MelonLoader and BepInEx only load *.dll).
# A shared .dll is only renamed when this mod's copy is the one on disk.
function Set-PmpModEnabled([string]$GamePath, [string]$Id, [bool]$Enabled) {
    $man = Get-PmpManifest
    $e = $man | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $e) { throw "Mod $Id is not in the manifest." }
    $owners = Get-PmpFileOwners $man
    $count = 0
    # asset files: Disable puts back what was there before the mod (the original), Enable the mod's copy
    foreach ($a in (Get-PmpEntryAssets $e)) {
        $o = $owners[$a.Path.ToLowerInvariant()]
        if ($o -and $o.Owners.Count -gt 1 -and (Get-PmpEffectiveOwner $o.Owners $a.Path).Id -ne $Id) { continue }
        if ($Enabled) { Set-PmpAssetFile $GamePath $a.Path $a.Hash; $fi = Get-Item -LiteralPath (Join-Path $GamePath $a.Path); $a.Size = $fi.Length; $a.Time = $fi.LastWriteTimeUtc.Ticks; $count++; continue }
        $bk = @($e.Backups) | Where-Object { $_ -and $_.Path -eq $a.Path } | Select-Object -First 1
        $bf = Get-PmpBackupFile $Id $bk
        if ($bf -and (Test-Path -LiteralPath $bf)) {
            $full = Join-Path $GamePath $a.Path
            Copy-Item -LiteralPath $bf -Destination "$full.pmp-tmp" -Force
            if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Force }
            Move-Item -LiteralPath "$full.pmp-tmp" -Destination $full
            $count++
        }
    }
    foreach ($rel in @($e.Files)) {
        if (-not $rel -or -not $rel.EndsWith('.dll', [StringComparison]::OrdinalIgnoreCase)) { continue }
        $o = $owners[$rel.ToLowerInvariant()]
        if ($o.Owners.Count -gt 1 -and (Get-PmpEffectiveOwner $o.Owners $rel).Id -ne $Id) { continue }
        $on = Join-Path $GamePath $rel; $off = "$on.disabled"
        if ($Enabled -and (Test-Path -LiteralPath $off)) {
            if (Test-Path -LiteralPath $on) { Remove-Item -LiteralPath $on -Force }
            Move-Item -LiteralPath $off -Destination $on; $count++
        } elseif (-not $Enabled -and (Test-Path -LiteralPath $on)) {
            if (Test-Path -LiteralPath $off) { Remove-Item -LiteralPath $off -Force }
            Move-Item -LiteralPath $on -Destination $off; $count++
        }
    }
    $e.Enabled = $Enabled
    Save-PmpManifest $man
    return $count
}

# Loader an installed mod is for, from where its files went: Mods/Plugins/UserLibs = MelonLoader, BepInEx\ = BepInEx.
function Get-PmpEntryLoader($Entry) {
    $files = @($Entry.Files | Where-Object { $_ })
    $m = [bool]($files | Where-Object { $_ -match '^(Mods|Plugins|UserLibs|MelonLoader)\\' })
    $b = [bool]($files | Where-Object { $_ -match '^BepInEx\\' })
    if ($m -and $b) { return 'Both' }
    if ($m) { return 'MelonLoader' }
    if ($b) { return 'BepInEx' }
    return ''
}

function Get-PmpDllCount($Entry) {
    return @(@($Entry.Files) | Where-Object { $_ -and $_.EndsWith('.dll', [StringComparison]::OrdinalIgnoreCase) }).Count
}

# ---------------------------------------------------------------- shared asset files (draft, off unless turned on in Settings)
#
# Some mods replace the game's own Unity asset files (Precinct_Data\sharedassets0.assets, resources.assets, .resS,
# level files, bundles) instead of adding a DLL. Those files are large, replaced whole, and put back by Steam when
# the game updates or its files are verified. With this on:
#   - the game's originals and each mod's copies go in one store, data\asset-store\<sha256>.bin, so a file is kept
#     once however many mods or backups refer to it (no per-mod copies of a 500 MB file);
#   - data\asset-store\index.json records each original with the game's Steam build id;
#   - each mod's entry records its copies (Assets: Path, Hash, Size, Time), so a check can tell when a game update or
#     "Verify integrity of game files" replaced them, refresh the stored original and offer to put the mod's copy back;
#   - Disable puts the original back, Enable the mod's copy; uninstall restores the original from the store.

$script:PmpSharedAssetsOn = $false
$script:PmpAssetPattern = '^(?i)Precinct_Data\\(?:[^\\]+\.(?:assets|ress|resource)|level\d+|globalgamemanagers|data\.unity3d|StreamingAssets\\.+\.bundle)$'

function Test-PmpSharedAsset([string]$Rel) { return [bool]($Rel -match $script:PmpAssetPattern) }

function Get-PmpAssetStoreDir { return (Join-Path $script:PmpDataDir 'asset-store') }

function Get-PmpAssetBlobPath([string]$Hash) { return (Join-Path (Get-PmpAssetStoreDir) "$Hash.bin") }

function Get-PmpFileSha256([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $fs = [IO.File]::OpenRead($Path)
    try { return (-join ($sha.ComputeHash($fs) | ForEach-Object { $_.ToString('x2') })) } finally { $fs.Dispose(); $sha.Dispose() }
}

# Puts a file in the store (once) and returns its hash.
function Save-PmpAssetBlob([string]$Path) {
    $hash = Get-PmpFileSha256 $Path
    $to = Get-PmpAssetBlobPath $hash
    if (-not (Test-Path -LiteralPath $to)) {
        New-Item -ItemType Directory -Force -Path (Get-PmpAssetStoreDir) | Out-Null
        $tmp = "$to.tmp"
        Copy-Item -LiteralPath $Path -Destination $tmp -Force
        Move-Item -LiteralPath $tmp -Destination $to -Force
    }
    return $hash
}

function Get-PmpAssetIndex {
    $p = Join-Path (Get-PmpAssetStoreDir) 'index.json'
    $idx = @{}
    if (Test-Path -LiteralPath $p) {
        try { foreach ($prop in (ConvertFrom-Json ([IO.File]::ReadAllText($p))).PSObject.Properties) { $idx[$prop.Name] = $prop.Value } } catch { }
    }
    return $idx
}

function Save-PmpAssetIndex([hashtable]$Index) {
    New-Item -ItemType Directory -Force -Path (Get-PmpAssetStoreDir) | Out-Null
    Write-PmpText (Join-Path (Get-PmpAssetStoreDir) 'index.json') (ConvertTo-Json ([pscustomobject]$Index) -Depth 5)
}

# Records the file now at Rel as the game's original (after a game update this replaces the older original).
function Set-PmpAssetOriginal([string]$GamePath, [string]$Rel) {
    $full = Join-Path $GamePath $Rel
    $hash = Save-PmpAssetBlob $full
    $idx = Get-PmpAssetIndex
    $idx[$Rel.ToLowerInvariant()] = [pscustomobject]@{ Path = $Rel; Hash = $hash; Size = (Get-Item -LiteralPath $full).Length
        BuildId = (Get-PmpSteamBuildId $GamePath); SavedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm') }
    Save-PmpAssetIndex $idx
    return $hash
}

# Steam build id of the installed game (changes with every game update), or $null for other stores.
function Get-PmpSteamBuildId([string]$GamePath) {
    $id = Get-PmpSteamAppId $GamePath
    if (-not $id) { return $null }
    $acf = Join-Path (Split-Path -Parent (Split-Path -Parent ([IO.Path]::GetFullPath($GamePath).TrimEnd('\')))) "appmanifest_$id.acf"
    if (-not (Test-Path -LiteralPath $acf)) { return $null }
    $m = [regex]::Match([IO.File]::ReadAllText($acf), '"buildid"\s+"(\d+)"')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

# The file a backup record points to: the asset store, or data\backups\<id>\.
function Get-PmpBackupFile([string]$Id, $Bk) {
    if (-not $Bk) { return $null }
    if ($Bk.PSObject.Properties['Store'] -and $Bk.Store) { return (Get-PmpAssetBlobPath $Bk.Store) }
    if (-not $Bk.Backup) { return $null }
    return (Join-Path $script:PmpDataDir "backups\$Id\$($Bk.Backup)")
}

# Copies a stored file over the game's file (through a temp file, so a failed copy never leaves half a file).
function Set-PmpAssetFile([string]$GamePath, [string]$Rel, [string]$Hash) {
    $src = Get-PmpAssetBlobPath $Hash
    if (-not (Test-Path -LiteralPath $src)) { throw "The stored copy of $Rel is missing from $(Get-PmpAssetStoreDir)." }
    $full = Join-Path $GamePath $Rel
    New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($full)) | Out-Null
    Copy-Item -LiteralPath $src -Destination "$full.pmp-tmp" -Force
    if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Force }
    Move-Item -LiteralPath "$full.pmp-tmp" -Destination $full
}

# Records a mod copy just installed at Rel: @{ Path; Hash; Size; Time }.
function New-PmpAssetRecord([string]$GamePath, [string]$Rel, [string]$Hash) {
    $fi = Get-Item -LiteralPath (Join-Path $GamePath $Rel)
    return [pscustomobject]@{ Path = $Rel; Hash = $Hash; Size = $fi.Length; Time = $fi.LastWriteTimeUtc.Ticks }
}

function Get-PmpEntryAssets($Entry) {
    if (-not $Entry.PSObject.Properties['Assets']) { return @() }
    return @($Entry.Assets | Where-Object { $_ })
}

<#
  Checks the asset files of enabled mods against what was installed. Returns one item per file:
    @{ Path; Entry (the mod); State = 'OK' | 'Replaced' | 'Missing'; GameUpdated (Steam build id changed since the original was saved) }
  'Replaced': the game put its own file back (game update or verify). The new original is saved to the store right away,
  so the backup is never older than the game. Size and time are compared first; files are only hashed when they changed.
#>
function Test-PmpSharedAssets([string]$GamePath) {
    $out = New-Object System.Collections.ArrayList
    $man = Get-PmpManifest
    $owners = Get-PmpFileOwners $man
    $build = Get-PmpSteamBuildId $GamePath
    $idx = Get-PmpAssetIndex
    $changed = $false
    foreach ($e in $man) {
        if (-not $e.Enabled) { continue }
        foreach ($a in (Get-PmpEntryAssets $e)) {
            $o = $owners[$a.Path.ToLowerInvariant()]
            if ($o -and $o.Owners.Count -gt 1 -and (Get-PmpEffectiveOwner $o.Owners $a.Path).Id -ne $e.Id) { continue }
            $full = Join-Path $GamePath $a.Path
            $orig = $idx[$a.Path.ToLowerInvariant()]
            $gameUpd = [bool]($build -and $orig -and $orig.BuildId -and $orig.BuildId -ne $build)
            $state = 'OK'
            if (-not (Test-Path -LiteralPath $full)) { $state = 'Missing' }
            else {
                $fi = Get-Item -LiteralPath $full
                if ($fi.Length -ne [long]$a.Size -or $fi.LastWriteTimeUtc.Ticks -ne [long]$a.Time) {
                    if ((Get-PmpFileSha256 $full) -ne $a.Hash) {
                        $state = 'Replaced'
                        [void](Set-PmpAssetOriginal $GamePath $a.Path); $changed = $true
                        $gameUpd = $true
                    } else { $a.Size = $fi.Length; $a.Time = $fi.LastWriteTimeUtc.Ticks; $changed = $true }   # same content, touched
                }
            }
            [void]$out.Add([pscustomobject]@{ Path = $a.Path; Entry = $e; State = $state; GameUpdated = $gameUpd })
        }
    }
    if ($changed) { Save-PmpManifest $man }
    return , $out
}

# Puts the mods' copies back after the game replaced them (State Replaced or Missing).
function Restore-PmpModAssets([string]$GamePath, $Items) {
    $man = Get-PmpManifest
    $n = 0
    foreach ($it in @($Items)) {
        if ($it.State -eq 'OK') { continue }
        $e = $man | Where-Object { $_.Id -eq $it.Entry.Id } | Select-Object -First 1
        $a = Get-PmpEntryAssets $e | Where-Object { $_.Path -eq $it.Path } | Select-Object -First 1
        if (-not $a) { continue }
        Set-PmpAssetFile $GamePath $a.Path $a.Hash
        $fi = Get-Item -LiteralPath (Join-Path $GamePath $a.Path)
        $a.Size = $fi.Length; $a.Time = $fi.LastWriteTimeUtc.Ticks
        $n++
    }
    Save-PmpManifest $man
    return $n
}

# Puts the game's original asset files back by disabling every mod that replaced one. Returns the mods disabled.
function Restore-PmpAssetOriginals([string]$GamePath) {
    $man = Get-PmpManifest
    $names = @()
    foreach ($e in @($man | Where-Object { $_.Enabled -and @(Get-PmpEntryAssets $_).Count })) {
        [void](Set-PmpModEnabled $GamePath $e.Id $false)
        $names += $e.Name
    }
    return $names
}

# Store size, for Settings: @{ Files; Bytes; Originals }.
function Get-PmpAssetStoreInfo {
    $d = Get-PmpAssetStoreDir
    $files = @(Get-ChildItem -LiteralPath $d -Filter '*.bin' -File -ErrorAction SilentlyContinue)
    $bytes = 0; foreach ($f in $files) { $bytes += $f.Length }
    return @{ Files = $files.Count; Bytes = $bytes; Originals = (Get-PmpAssetIndex).Count }
}

# Deletes stored files nothing refers to any more (no original, no backup record, no mod copy).
function Remove-PmpUnusedAssetBlobs {
    $used = New-Object 'Collections.Generic.HashSet[string]'
    foreach ($v in (Get-PmpAssetIndex).Values) { [void]$used.Add([string]$v.Hash) }
    foreach ($e in (Get-PmpManifest)) {
        foreach ($b in @($e.Backups)) { if ($b -and $b.PSObject.Properties['Store'] -and $b.Store) { [void]$used.Add([string]$b.Store) } }
        foreach ($a in (Get-PmpEntryAssets $e)) { [void]$used.Add([string]$a.Hash) }
    }
    $n = 0
    foreach ($f in @(Get-ChildItem -LiteralPath (Get-PmpAssetStoreDir) -Filter '*.bin' -File -ErrorAction SilentlyContinue)) {
        if (-not $used.Contains($f.BaseName)) { Remove-Item -LiteralPath $f.FullName -Force; $n++ }
    }
    return $n
}

# ---------------------------------------------------------------- mod updates
#
# Like the Nexus site: an installed mod is out of date when the mod's version on Nexus is newer than the installed
# one, or when the mod was updated after you installed it. Step 1 uses the saved mod list (no requests). Step 2 asks
# for the file list of only those mods (cached 30 minutes) to find the new file that replaces yours: the page date
# also changes when the author only edits the description, so a mod is only reported once a newer file is found.

# -1 / 0 / 1. Numeric parts compare as numbers ("1.10" > "1.9"); a leading v and build suffixes (+abc, -beta) are handled.
function Compare-PmpVersion([string]$A, [string]$B) {
    $norm = { param($v) ([string]$v).Trim() -replace '^[vV]\.?\s*', '' -replace '\+.*$', '' }
    $a = & $norm $A; $b = & $norm $B
    if ($a -eq $b) { return 0 }
    $pa = @($a -split '[.\-_ ]' | Where-Object { $_ -ne '' }); $pb = @($b -split '[.\-_ ]' | Where-Object { $_ -ne '' })
    for ($i = 0; $i -lt [Math]::Max($pa.Count, $pb.Count); $i++) {
        $x = if ($i -lt $pa.Count) { $pa[$i] } else { '0' }
        $y = if ($i -lt $pb.Count) { $pb[$i] } else { '0' }
        $nx = 0L; $ny = 0L
        $isX = [int64]::TryParse($x, [ref]$nx); $isY = [int64]::TryParse($y, [ref]$ny)
        if ($isX -and $isY) { if ($nx -ne $ny) { return [Math]::Sign($nx - $ny) } ; continue }
        # 1.0 > 1.0-beta: a text part after the numbers means a pre-release
        if ($isX -and -not $isY) { return 1 }
        if ($isY -and -not $isX) { return -1 }
        $c = [string]::Compare($x, $y, $true)
        if ($c) { return [Math]::Sign($c) }
    }
    return 0
}

# When the installed files last changed: the last update, else the install. Update checks compare against this.
function Get-PmpEntryUpdatedAt($Entry) {
    if ($Entry.PSObject.Properties['UpdatedAt'] -and $Entry.UpdatedAt) { return [string]$Entry.UpdatedAt }
    return [string]$Entry.InstalledAt
}

function ConvertFrom-PmpInstalledAt([string]$Text) {
    $d = [DateTime]::MinValue
    if ([DateTime]::TryParseExact($Text, 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$d)) { return $d }
    if ([DateTime]::TryParse($Text, [ref]$d)) { return $d }
    return $null
}

# "Cool Mod v1.2 (MelonLoader)" -> "coolmodmelonloader": file names without versions, to match a file to its newer upload.
function Get-PmpFileStem([string]$Name) {
    return (([string]$Name).ToLowerInvariant() -replace 'v?\d+(\.\d+)+[a-z]?', '' -replace '[^a-z]', '')
}

# Step 1 (no requests). Returns @{ State = 'Newer' | 'Changed' | 'Current' | 'Unknown'; NexusVersion; NexusUpdated }.
#   Newer   - Nexus lists a higher version than the installed one
#   Changed - same or unknown version, but the mod page was updated after the install: check the files
function Get-PmpUpdateHint($Entry, $Mod) {
    $r = @{ State = 'Unknown'; NexusVersion = ''; NexusUpdated = $null }
    if (-not $Mod -or -not $Entry -or -not [int]$Entry.ModId) { return $r }
    $r.NexusVersion = [string]$Mod.Version; $r.NexusUpdated = $Mod.Updated
    $installed = ConvertFrom-PmpInstalledAt (Get-PmpEntryUpdatedAt $Entry)
    if ($Mod.Version -and $Entry.Version -and (Compare-PmpVersion $Mod.Version $Entry.Version) -gt 0) { $r.State = 'Newer'; return $r }
    # an hour of slack: the install itself often happens right after the upload
    if ($installed -and $Mod.Updated -and ([DateTime]$Mod.Updated) -gt $installed.AddHours(1)) { $r.State = 'Changed'; return $r }
    $r.State = 'Current'
    return $r
}

# Step 2: the newer file that replaces the installed one, or $null. Files = Get-NexusModFiles output.
# A mod installed for one loader only ever updates to a file for that loader: a file for the other loader is never
# picked, and one that names your loader beats one that names none.
function Find-PmpUpdateFile($Entry, $Files) {
    $files = @($Files | Where-Object { $_ })
    $want = Get-PmpEntryUpdateLoader $Entry
    if ($want) {
        $other = if ($want -eq 'BepInEx') { 'MelonLoader' } else { 'BepInEx' }
        $files = @($files | Where-Object { $_.FileId -eq [int]$Entry.FileId -or (Get-PmpFileLoader $_) -ne $other })
    }
    if (-not $files.Count) { return $null }
    $mine = $files | Where-Object { $_.FileId -eq [int]$Entry.FileId } | Select-Object -First 1
    $installed = ConvertFrom-PmpInstalledAt (Get-PmpEntryUpdatedAt $Entry)
    $since = if ($mine -and $mine.Date) { [DateTime]$mine.Date } elseif ($installed) { $installed.AddHours(1) } else { [DateTime]::MinValue }
    $cat = if ($mine -and -not $mine.IsOld) { $mine.Category } else { 'MAIN' }
    $stem = Get-PmpFileStem $(if ($mine) { $mine.Name } else { $Entry.FileName })
    $newer = @($files | Where-Object { -not $_.IsOld -and $_.FileId -ne [int]$Entry.FileId -and $_.Date -and ([DateTime]$_.Date) -gt $since })
    if (-not $newer.Count) {
        # the author moved your file to Old versions / Archived: the current main file replaces it
        if ($mine -and $mine.IsOld) { $newer = @($files | Where-Object { -not $_.IsOld -and $_.Category -eq 'MAIN' }) }
        if (-not $newer.Count) { return $null }
    }
    # best match: same file name without versions, then same category, then the newest
    $pick = $newer | Sort-Object @{ Expression = { if ($stem -and (Get-PmpFileStem $_.Name) -eq $stem) { 0 } else { 1 } } },
        @{ Expression = { if ($want -and (Get-PmpFileLoader $_) -eq $want) { 0 } else { 1 } } },
        @{ Expression = { if ($_.Category -eq $cat) { 0 } else { 1 } } }, @{ Expression = { [DateTime]$_.Date }; Descending = $true } | Select-Object -First 1
    # an optional/misc upload with a different name is not an update of a main file
    if ($stem -and (Get-PmpFileStem $pick.Name) -ne $stem -and $pick.Category -ne $cat) { return $null }
    if ($pick.Version -and $Entry.Version -and (Compare-PmpVersion $pick.Version $Entry.Version) -lt 0) { return $null }
    return $pick
}

# Both steps for every installed Nexus mod. Mods = the saved mod list; at most MaxFileChecks file lists are requested.
# Returns entry Id -> @{ State = 'Update' | 'Current' | 'Unknown' | 'NotChecked'; File; NexusVersion; Note }
function Get-PmpModUpdates($Manifest, $Mods, [string]$ApiKey, [int]$MaxFileChecks = 10) {
    $out = @{}
    $byId = @{}
    foreach ($m in @($Mods)) { if ($m) { $byId[[int]$m.ModId] = $m } }
    $checks = 0
    foreach ($e in @($Manifest)) {
        if (-not $e -or -not [int]$e.ModId) { continue }
        $hint = Get-PmpUpdateHint $e $byId[[int]$e.ModId]
        $res = @{ State = 'Current'; File = $null; NexusVersion = $hint.NexusVersion; Note = '' }
        if ($hint.State -eq 'Unknown') { $res.State = 'Unknown'; $res.Note = 'Not in the Nexus mod list (removed or hidden?)' }
        elseif ($hint.State -ne 'Current') {
            if ($checks -ge $MaxFileChecks) { $res.State = 'NotChecked'; $res.Note = 'Not checked yet (limit per check reached)' }
            else {
                $checks++
                try {
                    $f = Find-PmpUpdateFile $e (Get-NexusModFiles ([int]$e.ModId) $ApiKey)
                    if ($f) { $res.State = 'Update'; $res.File = $f; $res.Note = "New file: $($f.Name) v$($f.Version) ($(([DateTime]$f.Date).ToString('yyyy-MM-dd')))" }
                    elseif ($hint.State -eq 'Newer') {
                        $lw = Get-PmpEntryUpdateLoader $e
                        $res.State = 'Update'; $res.Note = "Nexus lists v$($hint.NexusVersion); pick the $(if ($lw) { "$lw " })file on the mod page"
                    }
                } catch {
                    if ($_.Exception.Data['RateLimited']) { $res.State = 'NotChecked'; $res.Note = 'Paused (Nexus rate limit)'; $checks = $MaxFileChecks }
                    elseif ($hint.State -eq 'Newer') { $res.State = 'Update'; $res.Note = "Nexus lists v$($hint.NexusVersion)" }
                    else { $res.State = 'NotChecked'; $res.Note = $_.Exception.Message }
                }
            }
        }
        $out[[string]$e.Id] = $res
    }
    return $out
}

# ---------------------------------------------------------------- mods installed by hand ("Refresh install folder")
#
# Each top-level .dll (or .dll.disabled) and each folder holding a .dll in these loader folders counts as one mod.
# Anything already in the installed list - or a folder holding any listed file (configs a mod wrote at runtime) - is
# skipped. UserData is left alone so settings are never adopted (and later deleted by an uninstall) by mistake.
$script:PmpScanDirs = @('Mods', 'Plugins', 'UserLibs', 'BepInEx\plugins', 'BepInEx\patchers')

function Get-PmpTrackedSet($Manifest) {
    $set = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($e in @($Manifest)) { foreach ($f in @($e.Files)) { if ($f) { [void]$set.Add($f) } } }
    return , $set
}

# Rel path as the manifest stores it: a disabled .dll is listed under its enabled name.
function Get-PmpEnabledRel([string]$Rel) {
    if ($Rel.EndsWith('.dll.disabled', [StringComparison]::OrdinalIgnoreCase)) { return $Rel.Substring(0, $Rel.Length - '.disabled'.Length) }
    return $Rel
}

# "CoolMod_ML" / "Cool-Mod.dll" -> "coolmod"
function Get-PmpNameKey([string]$Name) {
    $n = ([string]$Name).ToLowerInvariant() -replace '\.dll(\.disabled)?$', '' -replace '(melonloader|bepinex|il2cpp|[-_ ]ml|[-_ ]bie)$', ''
    return ($n -replace '[^a-z0-9]', '')
}

# Same mod by name: equal keys, or one contains the other (the shorter one at least 5 letters long).
function Test-PmpNameKeyMatch([string]$A, [string]$B) {
    if ($A.Length -lt 3 -or $B.Length -lt 3) { return $false }
    if ($A -eq $B) { return $true }
    $short = [Math]::Min($A.Length, $B.Length)
    return ($short -ge 5 -and ($A.Contains($B) -or $B.Contains($A)))
}

# Name keys of an installed mod: its name, its Nexus name, and the names of its DLLs and plugin folders.
function Get-PmpModNameKeys($Entry, $Mods) {
    $keys = New-Object 'Collections.Generic.HashSet[string]'
    [void]$keys.Add((Get-PmpNameKey $Entry.Name))
    if ([int]$Entry.ModId) { $m = @($Mods) | Where-Object { $_ -and [int]$_.ModId -eq [int]$Entry.ModId } | Select-Object -First 1; if ($m) { [void]$keys.Add((Get-PmpNameKey $m.Name)) } }
    foreach ($f in @($Entry.Files)) {
        if (-not $f) { continue }
        if ($f -match '(?i)\.dll$') { [void]$keys.Add((Get-PmpNameKey ([IO.Path]::GetFileName($f)))) }
        if ($f -match '^(?i)BepInEx\\plugins\\([^\\]+)\\') { [void]$keys.Add((Get-PmpNameKey $Matches[1])) }
    }
    return @($keys | Where-Object { $_.Length -ge 3 })
}

# Does a settings page (a config file, plus the category for MelonPreferences) belong to the installed mod?
# Guids: the mod's BepInEx plugin IDs (BepInEx\config\<id>.cfg is that plugin's settings file).
function Test-PmpConfigForMod($File, [string]$Section, $Entry, [string[]]$Keys, [string[]]$Guids = @()) {
    if ($File.Kind -eq 'BepInEx' -and @($Guids | Where-Object { $_ -and $_ -ieq [IO.Path]::GetFileNameWithoutExtension($File.Path) }).Count) { return $true }
    $cands = @()
    switch ($File.Kind) {
        'Text' {
            if (Test-PmpEntryHasFile $Entry $File.Rel) { return $true }
            $cands = @([IO.Path]::GetFileNameWithoutExtension($File.Path))
            if ($File.Rel -match '^(?i)UserData\\([^\\]+)\\') { $cands += $Matches[1] }
        }
        'Melon' { $cands = @($Section) }
        default {
            $base = [IO.Path]::GetFileNameWithoutExtension($File.Path)
            $cands = @($base, ($base -split '\.')[-1], $File.Plugin)
        }
    }
    foreach ($c in $cands) {
        if (-not $c) { continue }
        $ck = Get-PmpNameKey $c
        foreach ($k in $Keys) { if (Test-PmpNameKeyMatch $ck $k) { return $true } }
    }
    return $false
}

# The Nexus mod a found DLL most likely belongs to, or $null. Only a clear match: same name, or one name contains
# the other (at least 6 letters) and no other mod matches as well.
function Find-PmpNexusMatch([string]$Name, $Mods) {
    $k = Get-PmpNameKey $Name
    if ($k.Length -lt 3) { return $null }
    $exact = @($Mods | Where-Object { $_ -and (Get-PmpNameKey $_.Name) -eq $k })
    if ($exact.Count -eq 1) { return $exact[0] }
    if ($exact.Count -gt 1) { return $null }
    if ($k.Length -lt 6) { return $null }
    $part = @($Mods | Where-Object { $_ -and ($mk = Get-PmpNameKey $_.Name) -and $mk.Length -ge 6 -and ($mk.Contains($k) -or $k.Contains($mk)) })
    if ($part.Count -eq 1) { return $part[0] }
    return $null
}

<#
  Returns @{ Found = list of @{ Name; Version; Loader; Files (rel, enabled names); Dirs; Enabled; Date; Where; Match };
             Missing = installed-list entries none of whose files are in the game folder any more }
#>
function Find-PmpUntrackedMods([string]$GamePath, $Mods) {
    $found = New-Object System.Collections.ArrayList
    $missing = New-Object System.Collections.ArrayList
    if (-not $GamePath -or -not (Test-Path -LiteralPath $GamePath)) { return @{ Found = $found; Missing = $missing } }
    $man = Get-PmpManifest
    $tracked = Get-PmpTrackedSet $man
    foreach ($d in $script:PmpScanDirs) {
        $dir = Join-Path $GamePath $d
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        $loader = if ($d -like 'BepInEx*') { 'BepInEx' } else { 'MelonLoader' }
        foreach ($item in (Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
            if ($item.PSIsContainer) {
                $all = @(Get-ChildItem -LiteralPath $item.FullName -Recurse -Force -File -ErrorAction SilentlyContinue)
                $rels = @($all | ForEach-Object { Get-PmpEnabledRel (Get-PmpRelativePath $GamePath $_.FullName) })
                if (-not $rels.Count) { continue }
                if (@($rels | Where-Object { $tracked.Contains($_) }).Count) { continue }
                $dlls = @($all | Where-Object { $_.Name -match '(?i)\.dll(\.disabled)?$' })
                if (-not $dlls.Count) { continue }
                $main = $dlls | Where-Object { (Get-PmpNameKey $_.Name) -eq (Get-PmpNameKey $item.Name) } | Select-Object -First 1
                if (-not $main) { $main = $dlls | Sort-Object Length -Descending | Select-Object -First 1 }
                [void]$found.Add([pscustomobject]@{
                    Name = $item.Name; Version = [string](Get-PmpFileVersion $main.FullName); Loader = $loader
                    Files = $rels; Dirs = @(Get-PmpRelativePath $GamePath $item.FullName)
                    Enabled = [bool]@($dlls | Where-Object { $_.Extension -eq '.dll' }).Count
                    Date = ($all | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
                    Where = $d; Match = (Find-PmpNexusMatch $item.Name $Mods) })
            } elseif ($item.Name -match '(?i)\.dll(\.disabled)?$') {
                $rel = Get-PmpEnabledRel (Get-PmpRelativePath $GamePath $item.FullName)
                if ($tracked.Contains($rel)) { continue }
                # a .dll and its .dll.disabled twin are one mod
                if (@($found | Where-Object { $_.Files.Count -eq 1 -and $_.Files[0] -eq $rel }).Count) { continue }
                $base = [IO.Path]::GetFileNameWithoutExtension((Get-PmpEnabledRel $item.Name))
                [void]$found.Add([pscustomobject]@{
                    Name = $base; Version = [string](Get-PmpFileVersion $item.FullName); Loader = $loader
                    Files = @($rel); Dirs = @(); Enabled = ($item.Extension -eq '.dll'); Date = $item.LastWriteTime
                    Where = $d; Match = (Find-PmpNexusMatch $base $Mods) })
            }
        }
    }
    foreach ($e in $man) {
        $files = @(@($e.Files) | Where-Object { $_ })
        if (-not $files.Count) { continue }
        $present = @($files | Where-Object { (Test-Path -LiteralPath (Join-Path $GamePath $_)) -or (Test-Path -LiteralPath ((Join-Path $GamePath $_) + '.disabled')) })
        if (-not $present.Count) { [void]$missing.Add($e) }
    }
    return @{ Found = $found; Missing = $missing }
}

# Adds found mods to the installed list. Nothing in the game folder is changed (no backups: there was no "before").
function Add-PmpFoundMods($Found) {
    $man = Get-PmpManifest
    $added = New-Object System.Collections.ArrayList
    foreach ($f in @($Found)) {
        $m = $f.Match
        $e = [pscustomobject]@{
            Id = [guid]::NewGuid().ToString('N'); Name = $(if ($m) { $m.Name } else { $f.Name }); Version = $f.Version
            ModId = $(if ($m) { [int]$m.ModId } else { 0 }); FileId = 0
            FileName = "found in $($f.Where) (installed by hand)"; InstalledAt = ([DateTime]$f.Date).ToString('yyyy-MM-dd HH:mm')
            Enabled = [bool]$f.Enabled; Files = @($f.Files); Backups = @(); Dirs = @($f.Dirs); Prefer = @(); Found = $true
        }
        [void]$man.Add($e); [void]$added.Add($e)
    }
    Save-PmpManifest $man
    return , $added
}

# ---------------------------------------------------------------- mod settings (config editor)
#
# MelonLoader keeps every mod's settings in UserData\MelonPreferences.cfg (TOML, one [Category] per mod).
# BepInEx writes one BepInEx\config\<plugin>.cfg per plugin, with "## description", "# Setting type:",
# "# Default value:", "# Acceptable values:" / "# Acceptable value range:" comments above each setting.
# Saving changes only the lines of settings that were edited; comments, order and everything else stay as they are,
# and the old file is copied to data\config-backups first. Other config files in UserData get a plain text editor.

function Get-PmpConfigBackupDir { return (Join-Path $script:PmpDataDir 'config-backups') }

# True when the game is running (both loaders write their config files back when the game closes).
function Test-PmpGameRunning { return [bool](Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($script:PmpGameExe)) -ErrorAction SilentlyContinue) }

# Settings files: @{ Kind = 'Melon' | 'BepInEx' | 'Text'; Path; Rel; Title }
function Get-PmpConfigFiles([string]$GamePath) {
    $out = New-Object System.Collections.ArrayList
    if (-not $GamePath -or -not (Test-Path -LiteralPath $GamePath)) { return , $out }
    $mp = Join-Path $GamePath 'UserData\MelonPreferences.cfg'
    if (Test-Path -LiteralPath $mp) { [void]$out.Add(@{ Kind = 'Melon'; Path = $mp; Rel = 'UserData\MelonPreferences.cfg'; Title = 'MelonLoader mods' }) }
    $bc = Join-Path $GamePath 'BepInEx\config'
    if (Test-Path -LiteralPath $bc) {
        foreach ($f in (Get-ChildItem -LiteralPath $bc -Filter '*.cfg' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $title = [IO.Path]::GetFileNameWithoutExtension($f.Name)
            if ($title -eq 'BepInEx') { $title = 'BepInEx (loader)' }
            # "## Settings file was created by plugin Cool Mod v1.0.0": the plugin's name, to match the file to its mod
            $plugin = ''
            # (a StreamReader closed in finally: breaking out of ReadLines in PowerShell leaves the file open)
            $sr = $null
            try {
                $sr = New-Object IO.StreamReader($f.FullName)
                for ($n = 0; $n -lt 20 -and -not $sr.EndOfStream; $n++) {
                    $l = $sr.ReadLine()
                    if ($l -match '^##\s*Settings file was created by plugin\s+(.+?)\s+v[\d.]+') { $plugin = $Matches[1]; break }
                    if ($l -match '^\[') { break }
                }
            } catch { } finally { if ($sr) { $sr.Dispose() } }
            [void]$out.Add(@{ Kind = 'BepInEx'; Path = $f.FullName; Rel = (Get-PmpRelativePath $GamePath $f.FullName); Title = $title; Plugin = $plugin })
        }
    }
    $ud = Join-Path $GamePath 'UserData'
    if (Test-Path -LiteralPath $ud) {
        foreach ($f in (Get-ChildItem -LiteralPath $ud -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(json|toml|cfg|ini|xml|yaml|yml|txt)$' -and $_.Length -lt 2MB } | Sort-Object FullName)) {
            $rel = Get-PmpRelativePath $GamePath $f.FullName
            if ($rel -ieq 'UserData\MelonPreferences.cfg') { continue }
            [void]$out.Add(@{ Kind = 'Text'; Path = $f.FullName; Rel = $rel; Title = $rel.Substring('UserData\'.Length) })
        }
    }
    return , $out
}

function Read-PmpLines([string]$Path) {
    $t = [IO.File]::ReadAllText($Path)
    return @{ Lines = [Collections.Generic.List[string]]@($t -split '\r?\n'); Crlf = ($t -match '\r\n') }
}

# Parses a MelonPreferences.cfg (TOML) or BepInEx .cfg. Returns a list of settings:
#   @{ Section; Key; Value (as in the file); Line; Type = 'Bool' | 'Int' | 'Float' | 'Enum' | 'Text' | 'Raw';
#      Quoted; Default; Allowed; Min; Max; Description }
function Read-PmpConfigSettings([string]$Path, [string]$Kind) {
    $doc = Read-PmpLines $Path
    $list = New-Object System.Collections.ArrayList
    $section = ''; $desc = @(); $meta = @{}
    for ($i = 0; $i -lt $doc.Lines.Count; $i++) {
        $line = $doc.Lines[$i]; $tr = $line.Trim()
        if (-not $tr) { if ($Kind -eq 'Melon') { $desc = @(); $meta = @{} }; continue }
        if ($tr -match '^\[(.+)\]$') { $section = $Matches[1].Trim().Trim('"'); $desc = @(); $meta = @{}; continue }
        if ($tr.StartsWith('#')) {
            $c = $tr.TrimStart('#').Trim()
            if ($c -match '^Setting type:\s*(.+)$') { $meta.Type = $Matches[1].Trim() }
            elseif ($c -match '^Default value:\s*(.*)$') { $meta.Default = $Matches[1].Trim() }
            elseif ($c -match '^Acceptable values:\s*(.+)$') { $meta.Allowed = @($Matches[1] -split ',\s*' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
            elseif ($c -match '^Acceptable value range:\s*From\s+(\S+)\s+to\s+(\S+)') { $meta.Min = $Matches[1]; $meta.Max = $Matches[2] }
            elseif ($c -match '^Multiple values can be set') { $meta.Flags = $true }
            elseif ($c) { $desc += $c }
            continue
        }
        if ($tr -match '^("?)([^"=]+?)\1\s*=\s*(.*)$') {
            $key = $Matches[2].Trim(); $raw = $Matches[3].Trim()
            # a TOML comment after the value
            if ($Kind -eq 'Melon' -and -not $raw.StartsWith('"') -and $raw -match '^(.*?)\s+#') { $raw = $Matches[1] }
            $s = @{ Section = $section; Key = $key; Value = $raw; Line = $i; Quoted = $false; Default = $meta.Default; Allowed = $meta.Allowed
                Min = $meta.Min; Max = $meta.Max; Description = ($desc -join "`n"); Type = 'Text' }
            $st = [string]$meta.Type
            if ($Kind -eq 'Melon') {
                if ($raw -match '^"((?:[^"\\]|\\.)*)"\s*(#.*)?$') { $s.Quoted = $true; $s.Value = ($Matches[1] -replace '\\"', '"' -replace '\\\\', '\') }
                elseif ($raw -match '^(true|false)$') { $s.Type = 'Bool' }
                elseif ($raw -match '^[+-]?\d+$') { $s.Type = 'Int' }
                elseif ($raw -match '^[+-]?(\d+\.\d*|\.\d+|\d+)([eE][+-]?\d+)?$') { $s.Type = 'Float' }
                elseif ($raw -match '^[\[{]') { $s.Type = 'Raw' }
            } else {
                if ($st -eq 'Boolean') { $s.Type = 'Bool' }
                elseif ($st -match '^(Int32|Int64|Int16|Byte|SByte|UInt16|UInt32|UInt64)$') { $s.Type = 'Int' }
                elseif ($st -match '^(Single|Double|Decimal)$') { $s.Type = 'Float' }
                elseif ($meta.Allowed -and -not $meta.Flags) { $s.Type = 'Enum' }
                elseif (-not $st -and $raw -match '^(true|false)$') { $s.Type = 'Bool' }
            }
            [void]$list.Add($s)
            $desc = @(); $meta = @{}
            continue
        }
    }
    return , $list
}

# Text written back for a setting.
function Format-PmpConfigValue($Setting, [string]$Value) {
    switch ($Setting.Type) {
        'Bool'  { return $(if ($Value -match '^(?i)true$') { 'true' } else { 'false' }) }
        'Int'   { $n = 0L; if (-not [int64]::TryParse($Value.Trim(), [ref]$n)) { throw "'$($Setting.Key)' needs a whole number." }
                  if ($Setting.Min -and $Setting.Max -and ($n -lt [double]$Setting.Min -or $n -gt [double]$Setting.Max)) { throw "'$($Setting.Key)' must be between $($Setting.Min) and $($Setting.Max)." }
                  return [string]$n }
        'Float' { $d = 0.0; if (-not [double]::TryParse($Value.Trim(), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { throw "'$($Setting.Key)' needs a number (use a dot for decimals)." }
                  if ($Setting.Min -and $Setting.Max -and ($d -lt [double]::Parse($Setting.Min, [Globalization.CultureInfo]::InvariantCulture) -or $d -gt [double]::Parse($Setting.Max, [Globalization.CultureInfo]::InvariantCulture))) { throw "'$($Setting.Key)' must be between $($Setting.Min) and $($Setting.Max)." }
                  return $Value.Trim() }
    }
    if ($Setting.Quoted) { return '"' + ($Value -replace '\\', '\\' -replace '"', '\"') + '"' }
    return $Value
}

# Changes = @{ <line number> = <new value as the user typed it> }. Backs the file up first. Returns the backup path.
function Save-PmpConfigSettings([string]$Path, $Settings, [hashtable]$Changes) {
    $doc = Read-PmpLines $Path
    foreach ($ln in $Changes.Keys) {
        $s = $Settings | Where-Object { $_.Line -eq [int]$ln } | Select-Object -First 1
        if (-not $s) { continue }
        $new = Format-PmpConfigValue $s ([string]$Changes[$ln])
        $old = $doc.Lines[[int]$ln]
        if ($old -notmatch '^(\s*"?[^"=]+?"?\s*=\s*)') { throw "Line $([int]$ln + 1) of $Path changed on disk; reload and try again." }
        $doc.Lines[[int]$ln] = $Matches[1] + $new
    }
    $bk = Backup-PmpConfigFile $Path
    $nl = if ($doc.Crlf) { "`r`n" } else { "`n" }
    [IO.File]::WriteAllText($Path, ($doc.Lines -join $nl), (New-Object Text.UTF8Encoding($false)))
    return $bk
}

function Backup-PmpConfigFile([string]$Path) {
    $dir = Get-PmpConfigBackupDir
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $bk = Join-Path $dir ("{0}.{1}.bak" -f [IO.Path]::GetFileName($Path), (Get-Date).ToString('yyyyMMdd-HHmmss'))
    Copy-Item -LiteralPath $Path -Destination $bk -Force
    # keep the last 10 backups of each file
    Get-ChildItem -LiteralPath $dir -Filter ([IO.Path]::GetFileName($Path) + '.*.bak') | Sort-Object Name -Descending | Select-Object -Skip 10 | Remove-Item -Force -ErrorAction SilentlyContinue
    return $bk
}

function Save-PmpConfigText([string]$Path, [string]$Text) {
    if ($Path -match '(?i)\.json$') { try { [void](ConvertFrom-Json $Text) } catch { throw "This is not valid JSON, so it was not saved: $($_.Exception.Message)" } }
    $bk = Backup-PmpConfigFile $Path
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false)))
    return $bk
}

# ---------------------------------------------------------------- readmes (MelonLoader and BepInEx mods alike)
#
# Authors explain their settings and keys in the readme. A copy of each mod's readmes is kept with its install record
# (data\readmes\<id>\), including the loose ones the install skips (every mod's "README.txt" in Mods\ would overwrite
# the last one). For mods installed before that, readmes they put in the game folder are used.

$script:PmpReadmePattern = '(?i)(read[ _-]?me|instructions|usage|manual|how[ _-]?to)'

function Test-PmpReadmeFile([string]$Name) {
    $ext = [IO.Path]::GetExtension($Name).ToLowerInvariant()
    return [bool](($Name -match $script:PmpReadmePattern) -and ($ext -in @('.txt', '.md', '.markdown', '.nfo', '')))
}

function Get-PmpReadmeDir([string]$Id) { return (Join-Path $script:PmpDataDir "readmes\$Id") }

# Copies the readmes of an install plan: from what is installed, and loose files at the top that are skipped.
function Save-PmpReadmes([string]$Id, $Plan) {
    $saved = New-Object System.Collections.ArrayList
    $dir = Get-PmpReadmeDir $Id
    foreach ($it in @($Plan)) {
        if ($it.IsDir -and $it.Destination -eq 'Skip') { continue }   # e.g. the build for the other loader
        $files = if ($it.IsDir) { @(Get-ChildItem -LiteralPath $it.Path -Recurse -File -Force | Where-Object { Test-PmpReadmeFile $_.Name }) }
                 elseif (Test-PmpReadmeFile $it.Name) { @(Get-Item -LiteralPath $it.Path) } else { @() }
        foreach ($f in $files) {
            if ($saved.Count -ge 10 -or $f.Length -gt 1MB) { continue }
            $name = $f.Name; $n = 2
            while ($saved -contains $name) { $name = "$([IO.Path]::GetFileNameWithoutExtension($f.Name)) ($n)$($f.Extension)"; $n++ }
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $dir $name) -Force
            [void]$saved.Add($name)
        }
    }
    return @($saved)
}

# Readmes of an installed mod: @{ Title; Path }. Copies kept at install first, then readmes it installed in the game.
function Get-PmpEntryReadmes([string]$GamePath, $Entry) {
    $out = New-Object System.Collections.ArrayList
    $seen = @{}
    $dir = Get-PmpReadmeDir $Entry.Id
    if (Test-Path -LiteralPath $dir) {
        foreach ($f in (Get-ChildItem -LiteralPath $dir -File | Sort-Object Name)) {
            [void]$out.Add([pscustomobject]@{ Title = $f.Name; Path = $f.FullName }); $seen["$($f.Name.ToLowerInvariant())|$($f.Length)"] = $true
        }
    }
    if ($GamePath) {
        foreach ($rel in @($Entry.Files)) {
            if (-not $rel -or -not (Test-PmpReadmeFile ([IO.Path]::GetFileName($rel)))) { continue }
            $p = Join-Path $GamePath $rel
            if (-not (Test-Path -LiteralPath $p)) { continue }
            $fi = Get-Item -LiteralPath $p
            $k = "$($fi.Name.ToLowerInvariant())|$($fi.Length)"
            if ($seen.ContainsKey($k)) { continue }
            $seen[$k] = $true
            [void]$out.Add([pscustomobject]@{ Title = $rel; Path = $fi.FullName })
        }
    }
    return @($out)
}

# ---------------------------------------------------------------- BepInEx plugins and their settings files
#
# BepInEx names a plugin's settings file after the plugin's ID: BepInEx\config\<id>.cfg, created the first time the
# plugin loads. The ID is in the plugin DLL's [BepInPlugin("id", "name", "version")] attribute, so reading it tells
# which settings file belongs to which mod even when the names have nothing in common (precinct.camera.views.cfg).

$script:PmpPluginCache = @{}

# Plugins declared in a DLL: @{ Guid; Name; Version } (none for helper libraries). Read without loading the DLL:
# a custom attribute's arguments are stored as 01 00, then length-prefixed UTF-8 strings, then 00 00.
function Get-PmpBepInPlugins([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @() }
    $fi = Get-Item -LiteralPath $Path
    $key = "$($fi.FullName)|$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)"
    if ($script:PmpPluginCache.ContainsKey($key)) { return $script:PmpPluginCache[$key] }
    $out = New-Object System.Collections.ArrayList
    $b = [IO.File]::ReadAllBytes($fi.FullName)
    for ($i = 0; $i -lt $b.Length - 8; $i++) {
        if ($b[$i] -ne 1 -or $b[$i + 1] -ne 0) { continue }
        $p = $i + 2; $strs = @(); $ok = $true
        for ($k = 0; $k -lt 3; $k++) {
            if ($p -ge $b.Length) { $ok = $false; break }
            $len = [int]$b[$p]
            if ($len -lt 1 -or $len -gt 127 -or $p + 1 + $len -gt $b.Length) { $ok = $false; break }
            $s = [Text.Encoding]::UTF8.GetString($b, $p + 1, $len)
            if ($s -notmatch '^[\x20-\x7e]+$') { $ok = $false; break }
            $strs += $s; $p += 1 + $len
        }
        if (-not $ok -or $p + 1 -ge $b.Length -or $b[$p] -ne 0 -or $b[$p + 1] -ne 0) { continue }
        if ($strs[0] -match '\s' -or $strs[2] -notmatch '^\d+(\.\d+){1,3}') { continue }
        if (@($out | Where-Object { $_.Guid -eq $strs[0] }).Count) { continue }
        [void]$out.Add([pscustomobject]@{ Guid = $strs[0]; Name = $strs[1]; Version = $strs[2] })
        $i = $p + 1
    }
    $res = @($out)
    $script:PmpPluginCache[$key] = $res
    return $res
}

# The BepInEx plugins an installed mod brought (from its DLLs under BepInEx\plugins, enabled or not).
function Get-PmpEntryPlugins([string]$GamePath, $Entry) {
    $out = New-Object System.Collections.ArrayList
    if (-not $GamePath) { return @() }
    foreach ($f in @($Entry.Files)) {
        if (-not $f -or $f -notmatch '^(?i)BepInEx\\(plugins|patchers)\\.+\.dll$') { continue }
        $disk = Get-PmpDiskPath $GamePath $f
        foreach ($pl in (Get-PmpBepInPlugins $disk)) { if (-not @($out | Where-Object { $_.Guid -eq $pl.Guid }).Count) { [void]$out.Add($pl) } }
    }
    return @($out)
}

# Has the loader ever run in this game folder? 'NotInstalled', 'NotRunYet' or 'Ran'. Loaders and mods only write
# their settings files when the game runs, so before the first start there is nothing to edit.
function Get-PmpLoaderRunState([string]$GamePath, [string]$Loader) {
    if (-not $GamePath -or -not (Test-Path -LiteralPath $GamePath)) { return 'NotInstalled' }
    $j = { param($r) Test-Path -LiteralPath (Join-Path $GamePath $r) }
    if ($Loader -eq 'BepInEx') {
        if (-not ((& $j 'BepInEx\core') -and (& $j 'winhttp.dll'))) { return 'NotInstalled' }
        if ((& $j 'BepInEx\LogOutput.log') -or (& $j 'BepInEx\config\BepInEx.cfg') -or (& $j 'BepInEx\interop')) { return 'Ran' }
        return 'NotRunYet'
    }
    if (-not ((& $j 'MelonLoader') -and (& $j 'version.dll'))) { return 'NotInstalled' }
    if ((& $j 'MelonLoader\Latest.log') -or (& $j 'UserData\MelonPreferences.cfg') -or (& $j 'MelonLoader\Il2CppAssemblies')) { return 'Ran' }
    return 'NotRunYet'
}

# ---------------------------------------------------------------- program updates (GitHub releases)
#
# The repository's releases are public, so no GitHub login is needed (a private repository would answer 404, which is
# shown as "no published release"). Set PmpAppUpdateEnabled to $false to hide the check. The check only reads the latest release
# (GitHub allows 60 such requests an hour per connection); the app checks at most once a day and never downloads or
# replaces itself - it links to the release page.
$script:PmpAppUpdateEnabled = $true
$script:PmpAppRepo          = 'ProtonicCobra/PrecinctModPicker'

# @{ Available; Latest; Url; Message }
function Get-PmpAppUpdate {
    $r = @{ Available = $false; Latest = ''; Url = "https://github.com/$($script:PmpAppRepo)/releases"; Message = '' }
    if (-not $script:PmpAppUpdateEnabled) {
        $r.Message = 'Update checks for the program are not available yet (the releases are not public). You are on version ' + $script:PmpAppVersion + '.'
        return $r
    }
    try {
        $req = [Net.HttpWebRequest]::Create("https://api.github.com/repos/$($script:PmpAppRepo)/releases/latest")
        $req.UserAgent = $script:PmpUserAgent; $req.Accept = 'application/vnd.github+json'; $req.Timeout = 15000
        $resp = $req.GetResponse()
        try { $j = ConvertFrom-Json (New-Object IO.StreamReader($resp.GetResponseStream())).ReadToEnd() } finally { $resp.Close() }
    } catch {
        $code = 0; $we = $_.Exception; while ($we -and -not ($we -is [Net.WebException])) { $we = $we.InnerException }
        if ($we -and $we.Response) { $code = [int]$we.Response.StatusCode }
        $r.Message = if ($code -eq 404) { 'No published release was found (the repository may be private).' } elseif ($code -eq 403 -or $code -eq 429) { 'GitHub asked to slow down; try again later.' } else { "Could not reach GitHub: $($_.Exception.Message)" }
        return $r
    }
    $r.Latest = ([string]$j.tag_name) -replace '^v', ''
    if ($j.html_url) { $r.Url = [string]$j.html_url }
    $r.Available = ($script:PmpAppVersion -notlike '*dev*') -and (Compare-PmpVersion $r.Latest $script:PmpAppVersion) -gt 0
    $r.Message = if ($r.Available) { "Version $($r.Latest) is available (you have $($script:PmpAppVersion))." } else { "You have the latest version ($($script:PmpAppVersion))." }
    return $r
}

# ---------------------------------------------------------------- mod loaders

function Get-PmpFileVersion([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $v = (Get-Item -LiteralPath $Path).VersionInfo
        $s = if ($v.ProductVersion) { $v.ProductVersion } else { $v.FileVersion }
        if ($s) { return ($s.Trim() -replace '\+[0-9a-f]{7,}$', '') }
    } catch { }
    return $null
}

# MelonLoader: version.dll proxy + MelonLoader\.  BepInEx 6: winhttp.dll (Doorstop) + BepInEx\core\.
function Get-PmpLoaderInfo([string]$GamePath) {
    $ml = [pscustomobject]@{ Name = 'MelonLoader'; Installed = $false; Version = $null }
    $bx = [pscustomobject]@{ Name = 'BepInEx'; Installed = $false; Version = $null }
    if ($GamePath -and (Test-Path -LiteralPath $GamePath)) {
        $ml.Installed = (Test-Path -LiteralPath (Join-Path $GamePath 'MelonLoader')) -and (Test-Path -LiteralPath (Join-Path $GamePath 'version.dll'))
        if ($ml.Installed) {
            foreach ($p in @('MelonLoader\net6\MelonLoader.dll', 'MelonLoader\net35\MelonLoader.dll', 'MelonLoader\MelonLoader.dll')) {
                $v = Get-PmpFileVersion (Join-Path $GamePath $p); if ($v) { $ml.Version = $v; break }
            }
        }
        $bx.Installed = (Test-Path -LiteralPath (Join-Path $GamePath 'BepInEx\core')) -and (Test-Path -LiteralPath (Join-Path $GamePath 'winhttp.dll'))
        if ($bx.Installed) {
            foreach ($p in @('BepInEx\core\BepInEx.Core.dll', 'BepInEx\core\BepInEx.Unity.IL2CPP.dll', 'BepInEx\core\BepInEx.dll')) {
                $v = Get-PmpFileVersion (Join-Path $GamePath $p); if ($v) { $bx.Version = $v; break }
            }
        }
    }
    return [pscustomobject]@{ MelonLoader = $ml; BepInEx = $bx }
}

function Get-PmpLoaderKind([string]$Text) {
    if ($Text -match '(?i)melon') { return 'MelonLoader' }
    if ($Text -match '(?i)bepinex|\bbie\b') { return 'BepInEx' }
    return $null
}

# Which loader a Nexus file is for: 'MelonLoader', 'BepInEx', 'Both' or '' (not said). The file's name counts first;
# the description only when it names exactly one loader ("needs BepInEx; the MelonLoader build is separate" says nothing).
function Get-PmpFileLoader($File) {
    if (-not $File) { return '' }
    $said = {
        param([string]$t)
        $m = $t -match '(?i)melon'; $b = $t -match '(?i)bepinex|\bbie\b'
        if ($m -and $b) { 'Both' } elseif ($m) { 'MelonLoader' } elseif ($b) { 'BepInEx' } else { '' }
    }
    $n = & $said "$($File.Name) $($File.FileName)"
    if ($n) { return $n }
    $d = & $said ([string]$File.Description)
    if ($d -eq 'MelonLoader' -or $d -eq 'BepInEx') { return $d }
    return ''
}

# The loader an installed mod was installed for: from its files, else from the name of the file it came from.
function Get-PmpEntryUpdateLoader($Entry) {
    $l = Get-PmpEntryLoader $Entry
    if ($l -eq 'MelonLoader' -or $l -eq 'BepInEx') { return $l }
    if ($l -eq 'Both') { return '' }
    $k = Get-PmpLoaderKind "$($Entry.FileName)"
    if ($k) { return $k }
    return ''
}

# ---------------------------------------------------------------- conflicts

function New-PmpConflict([string]$Kind, [string]$Severity, [string]$Title, [string]$Detail, $Mods, $Files) {
    [pscustomobject]@{ Kind = $Kind; Severity = $Severity; Title = $Title; Detail = $Detail; Mods = @($Mods); Files = @($Files) }
}

# Managed .dll files in the loader folders, by assembly name. Native DLLs are skipped.
function Get-PmpAssemblies([string]$GamePath) {
    $list = New-Object System.Collections.ArrayList
    foreach ($d in @('Mods', 'Plugins', 'UserLibs', 'BepInEx\plugins', 'BepInEx\patchers')) {
        $dir = Join-Path $GamePath $d
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($f in (Get-ChildItem -LiteralPath $dir -Recurse -Force -File -Filter '*.dll' -ErrorAction SilentlyContinue)) {
            if ($f.Extension -ne '.dll') { continue }
            try { $an = [Reflection.AssemblyName]::GetAssemblyName($f.FullName) } catch { continue }
            [void]$list.Add([pscustomobject]@{ Name = $an.Name; Version = [string]$an.Version; Path = $f.FullName; Rel = (Get-PmpRelativePath $GamePath $f.FullName) })
        }
    }
    return , $list
}

<#
  Kinds:
    Files     - several installed mods wrote the same file (only one copy can be on disk)
    Duplicate - the same Nexus mod is installed more than once
    Assembly  - two enabled .dll files contain the same assembly (the loader loads one, or both clash)
    Loaders   - MelonLoader and BepInEx are both installed
    Loader    - a mod's files are in a loader folder but that loader is not installed
#>
function Get-PmpConflicts([string]$GamePath) {
    $out = New-Object System.Collections.ArrayList
    $man = Get-PmpManifest
    if ($GamePath -and (Test-Path -LiteralPath $GamePath)) { Update-PmpVersionStore $GamePath $man }
    $owners = Get-PmpFileOwners $man

    # shared files, one conflict per set of mods
    $groups = [ordered]@{}
    foreach ($k in ($owners.Keys | Sort-Object)) {
        $o = $owners[$k]
        if ($o.Owners.Count -lt 2) { continue }
        $key = (@($o.Owners | ForEach-Object { $_.Id }) -join '|')
        if (-not $groups.Contains($key)) { $groups[$key] = @{ Mods = $o.Owners; Files = (New-Object System.Collections.ArrayList) } }
        [void]$groups[$key].Files.Add($o.Rel)
    }
    foreach ($g in $groups.Values) {
        $names = @($g.Mods | ForEach-Object { "'$($_.Name)'" }) -join ' and '
        $lines = foreach ($rel in $g.Files) { "  $rel   (in use: $((Get-PmpEffectiveOwner $g.Mods $rel).Name))" }
        [void]$out.Add((New-PmpConflict 'Files' 'Warning' "$($g.Files.Count) file(s) installed by $names" (
            "These mods install the same file(s); only one copy can be in the game folder:`r`n" + ($lines -join "`r`n") +
            "`r`n`r`nPick the mod whose files should be used. The other copies are kept and can be switched back.") $g.Mods $g.Files))
    }

    # same Nexus mod installed twice
    foreach ($grp in ($man | Where-Object { [int]$_.ModId -gt 0 } | Group-Object { [int]$_.ModId })) {
        if ($grp.Count -lt 2) { continue }
        $lines = foreach ($e in $grp.Group) { "  $($e.Name) v$($e.Version)  (installed $($e.InstalledAt))" }
        [void]$out.Add((New-PmpConflict 'Duplicate' 'Warning' "Nexus mod #$($grp.Name) is installed $($grp.Count) times" (
            "More than one copy of the same mod is installed:`r`n" + ($lines -join "`r`n") + "`r`n`r`nKeep one and uninstall the others.") $grp.Group @()))
    }

    if ($GamePath -and (Test-Path -LiteralPath $GamePath)) {
        # duplicate assemblies on disk (also catches copies this app did not install)
        foreach ($grp in ((Get-PmpAssemblies $GamePath) | Group-Object Name)) {
            if ($grp.Count -lt 2) { continue }
            $mods = New-Object System.Collections.ArrayList
            $lines = foreach ($a in $grp.Group) {
                $o = $owners[$a.Rel.ToLowerInvariant()]
                $who = if ($o) { (Get-PmpEffectiveOwner $o.Owners $a.Rel).Name } else { 'not installed by this app' }
                if ($o) { $w = Get-PmpEffectiveOwner $o.Owners $a.Rel; if (-not ($mods -contains $w)) { [void]$mods.Add($w) } }
                "  $($a.Rel)   v$($a.Version)   ($who)"
            }
            [void]$out.Add((New-PmpConflict 'Assembly' 'Error' "Assembly '$($grp.Name)' is in $($grp.Count) DLLs" (
                "The loader can only use one copy of an assembly; the others fail to load or clash:`r`n" + ($lines -join "`r`n") +
                "`r`n`r`nKeep one copy and disable the others (they are renamed to .dll.disabled).") $mods @($grp.Group | ForEach-Object { $_.Rel })))
        }

        $loaders = Get-PmpLoaderInfo $GamePath
        if ($loaders.MelonLoader.Installed -and $loaders.BepInEx.Installed) {
            [void]$out.Add((New-PmpConflict 'Loaders' 'Error' 'MelonLoader and BepInEx are both installed' (
                "Both loaders are in the game folder (MelonLoader: version.dll + MelonLoader\, BepInEx: winhttp.dll + BepInEx\).`r`n" +
                "Mod authors for The Precinct say to use one loader only. Remove the one you do not use, and only install mod files built for the other.") @() @()))
        }
        $needs = @{ MelonLoader = (New-Object System.Collections.ArrayList); BepInEx = (New-Object System.Collections.ArrayList) }
        foreach ($e in $man) {
            if (-not $e.Enabled) { continue }
            $dlls = @(@($e.Files) | Where-Object { $_ -and $_.EndsWith('.dll', [StringComparison]::OrdinalIgnoreCase) })
            if ($dlls | Where-Object { $_ -match '^(Mods|Plugins|UserLibs)\\' }) { [void]$needs.MelonLoader.Add($e) }
            if ($dlls | Where-Object { $_ -match '^BepInEx\\(plugins|patchers)\\' }) { [void]$needs.BepInEx.Add($e) }
        }
        foreach ($l in @('MelonLoader', 'BepInEx')) {
            if ($needs[$l].Count -and -not $loaders.$l.Installed) {
                $names = @($needs[$l] | ForEach-Object { "  $($_.Name)" }) -join "`r`n"
                [void]$out.Add((New-PmpConflict 'Loader' 'Error' "$l is not installed but $($needs[$l].Count) mod(s) need it" (
                    "These mods put DLLs in $l folders, but $l is not in the game folder, so they will not load:`r`n$names`r`n`r`n" +
                    "Install $l (links are in Settings), or reinstall the mods' files for the loader you use.") $needs[$l] @()))
            }
        }
    }
    return , $out
}

# Resolver for 'Files': use the given mod's copy of each shared file.
function Set-PmpFileWinner([string]$GamePath, [string]$Id, [string[]]$Rels) {
    $man = Get-PmpManifest
    Update-PmpVersionStore $GamePath $man
    $win = $man | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $win) { throw "Mod $Id is not in the manifest." }
    $owners = Get-PmpFileOwners $man
    $changed = 0; $missing = New-Object System.Collections.ArrayList
    foreach ($rel in $Rels) {
        $o = $owners[$rel.ToLowerInvariant()]
        if (-not $o -or $o.Owners.Count -lt 2 -or -not ($o.Owners -contains $win)) { continue }
        $src = Get-PmpVersionPath $win.Id $rel
        if (-not (Test-Path -LiteralPath $src)) { [void]$missing.Add($rel); continue }
        $eff = Get-PmpEffectiveOwner $o.Owners $rel
        if ($eff.Id -ne $win.Id) {
            $disk = Get-PmpDiskPath $GamePath $rel
            if ($disk -and -not (Test-Path -LiteralPath (Get-PmpVersionPath $eff.Id $rel))) { [void](Save-PmpVersion $eff.Id $rel $disk) }
            Set-PmpDiskFile $GamePath $rel $src ([bool]$win.Enabled)
            $changed++
        }
        foreach ($x in $o.Owners) {
            $p = @(@($x.Prefer) | Where-Object { $_ -and -not $_.Equals($rel, [StringComparison]::OrdinalIgnoreCase) })
            if ($x.Id -eq $win.Id) { $p += $rel }
            Set-PmpProp $x 'Prefer' $p
        }
    }
    Save-PmpManifest $man
    return [pscustomobject]@{ Changed = $changed; Missing = @($missing) }
}

# Resolver for 'Assembly': keep one DLL, disable the others (a mod installed by this app is disabled as a whole).
function Disable-PmpDuplicateDlls([string]$GamePath, [string]$KeepRel, [string[]]$Rels) {
    $done = New-Object System.Collections.ArrayList
    foreach ($rel in $Rels) {
        if ($rel -eq $KeepRel) { continue }
        $man = Get-PmpManifest
        $o = (Get-PmpFileOwners $man)[$rel.ToLowerInvariant()]
        if ($o) {
            $e = Get-PmpEffectiveOwner $o.Owners $rel
            if ($e.Enabled) { [void](Set-PmpModEnabled $GamePath $e.Id $false); [void]$done.Add("disabled mod '$($e.Name)'") }
        } else {
            $full = Join-Path $GamePath $rel
            if (Test-Path -LiteralPath $full) {
                if (Test-Path -LiteralPath "$full.disabled") { Remove-Item -LiteralPath "$full.disabled" -Force }
                Move-Item -LiteralPath $full -Destination "$full.disabled"
                [void]$done.Add("renamed $rel to .disabled")
            }
        }
    }
    return , $done
}

# ---------------------------------------------------------------- requirements (from the mod page on Nexus)

# Both the Nexus requirements and the off-site ones (external links) that the author listed on the mod page.
$script:PmpReqFields = 'modId name modRequirements { nexusRequirements { nodes { modId modName url notes externalRequirement gameId } } }'

# Requirement data for many mods at once: from the cache (1 hour), the rest in batches of 20 mods per request.
# Returns @{ modId = node }.  When Nexus cannot be reached, older cached data is used if there is any.
function Get-NexusRequirementNodes([int[]]$ModIds, [switch]$Refresh) {
    $out = @{}
    $missing = New-Object System.Collections.ArrayList
    foreach ($id in ($ModIds | Select-Object -Unique)) {
        $txt = if ($Refresh) { $null } else { Get-PmpCachedText "req-$id" 60 }
        # "null" = Nexus said the mod does not exist (remembered too, so it is not asked again every time)
        if ($txt) { $o = ConvertFrom-Json $txt; if ($o) { $out[$id] = $o } } else { [void]$missing.Add($id) }
    }
    for ($i = 0; $i -lt $missing.Count; $i += 20) {
        $chunk = @($missing[$i..([Math]::Min($i + 19, $missing.Count - 1))])
        $parts = for ($j = 0; $j -lt $chunk.Count; $j++) { "m${j}: mod(modId: `"$($chunk[$j])`", gameId: `"$($script:PmpGameId)`") { $($script:PmpReqFields) }" }
        try {
            $d = Invoke-NexusGraphQL -Query ('{ ' + ($parts -join ' ') + ' }') -AllowPartial
            for ($j = 0; $j -lt $chunk.Count; $j++) {
                $node = $d."m$j"
                if ($node) { Set-PmpCachedText "req-$($chunk[$j])" (ConvertTo-Json -InputObject $node -Depth 8 -Compress); $out[$chunk[$j]] = $node }
            }
        } catch {
            $err = $_
            if ($err.Exception.Message -like 'GraphQL error:*' -and $chunk.Count -gt 1) {
                # one mod in the batch is gone (removed / hidden): ask for the others one by one, skip the missing ones
                foreach ($id in $chunk) {
                    try {
                        $one = Invoke-NexusGraphQL -Query "{ m0: mod(modId: `"$id`", gameId: `"$($script:PmpGameId)`") { $($script:PmpReqFields) } }"
                        if ($one.m0) { Set-PmpCachedText "req-$id" (ConvertTo-Json -InputObject $one.m0 -Depth 8 -Compress); $out[$id] = $one.m0 }
                    } catch { if ($_.Exception.Data['RateLimited']) { throw }; if ($_.Exception.Message -like 'GraphQL error:*') { Set-PmpCachedText "req-$id" 'null' } }
                }
                continue
            }
            $any = $false
            foreach ($id in $chunk) { $txt = Get-PmpCachedText "req-$id" 0 -AllowStale; if ($txt) { $out[$id] = ConvertFrom-Json $txt; $any = $true } }
            if (-not $any) { throw $err }
        }
    }
    return $out
}

function Get-NexusModRequirements([int]$ModId, [switch]$Refresh) {
    $d = [pscustomobject]@{ mod = (Get-NexusRequirementNodes @($ModId) -Refresh:$Refresh)[$ModId] }
    $list = New-Object System.Collections.ArrayList
    foreach ($r in @($d.mod.modRequirements.nexusRequirements.nodes)) {
        if (-not $r) { continue }
        $ext = [bool]$r.externalRequirement
        $gid = 0; [void][int]::TryParse([string]$r.gameId, [ref]$gid)
        $mid = 0; [void][int]::TryParse([string]$r.modId, [ref]$mid)
        $url = [string]$r.url
        if (-not $ext -and $mid -gt 0) {
            $url = if ($gid -eq 0 -or $gid -eq $script:PmpGameId) { Get-NexusModPageUrl $mid } else { "https://www.nexusmods.com/mods/${mid}?game_id=$gid" }
        }
        [void]$list.Add([pscustomobject]@{
            Name = [string]$r.modName; ModId = $(if ($ext) { 0 } else { $mid }); GameId = $gid; Url = $url
            Notes = (ConvertTo-PmpPlainText ([string]$r.notes)); External = $ext; Source = $(if ($ext) { 'Off-site' } else { 'Nexus' })
            Loader = (Get-PmpLoaderKind "$($r.modName) $url"); ForModId = $ModId; ForName = [string]$d.mod.name
        })
    }
    return , $list
}

# State: Installed / Disabled / Missing / Unknown (off-site downloads this app cannot detect).
function Get-PmpRequirementStatus($Req, $Manifest, $Loaders) {
    if ($Req.Loader) {
        $l = $Loaders.($Req.Loader)
        if ($l.Installed) { return [pscustomobject]@{ State = 'Installed'; Text = 'Installed' + $(if ($l.Version) { " ($($l.Version))" } else { '' }) } }
        return [pscustomobject]@{ State = 'Missing'; Text = 'Not installed' }
    }
    if (-not $Req.External -and $Req.ModId -gt 0 -and ($Req.GameId -eq 0 -or $Req.GameId -eq $script:PmpGameId)) {
        $e = @($Manifest | Where-Object { [int]$_.ModId -eq $Req.ModId })
        if (-not $e.Count) { return [pscustomobject]@{ State = 'Missing'; Text = 'Not installed' } }
        if ($e | Where-Object { $_.Enabled -or (Get-PmpDllCount $_) -eq 0 }) { return [pscustomobject]@{ State = 'Installed'; Text = "Installed (v$($e[0].Version))" } }
        return [pscustomobject]@{ State = 'Disabled'; Text = 'Installed but disabled' }
    }
    return [pscustomobject]@{ State = 'Unknown'; Text = 'Check yourself' }
}

function New-PmpStagingDir {
    Initialize-PmpData
    $d = Join-Path $script:PmpDataDir ('staging\' + [guid]::NewGuid().ToString('N').Substring(0, 12))
    New-Item -ItemType Directory -Force -Path $d | Out-Null
    return $d
}

function Clear-PmpStaging {
    $d = Join-Path $script:PmpDataDir 'staging'
    if (Test-Path -LiteralPath $d) { Get-ChildItem -LiteralPath $d -Force | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
}
