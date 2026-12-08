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
$script:PmpUserAgent    = "PrecinctModPicker/$($script:PmpAppVersion) (Windows; PowerShell)"
$script:PmpGameExe      = 'Precinct.exe'
$script:PmpScriptDir    = $PSScriptRoot
# Set by PrecinctModPicker.exe when the scripts run embedded in it; empty when run as .ps1.
if (-not (Get-Variable -Name PmpExePath -Scope Global -ErrorAction SilentlyContinue)) { $global:PmpExePath = $null }
$script:PmpDataDir      = if ($env:PMP_DATADIR) { $env:PMP_DATADIR } else { Join-Path $env:APPDATA 'PrecinctModPicker' }
$script:PmpEntropy      = [Text.Encoding]::UTF8.GetBytes('PrecinctModPicker.apikey.v1')
$script:PmpDestinations = @('Mods', 'UserData', 'UserLibs', 'Plugins', 'Game folder', 'Skip')
$script:PmpMergeDirs    = @('Mods', 'UserData', 'UserLibs', 'Plugins', 'MelonLoader', 'Precinct_Data')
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

# ---------------------------------------------------------------- HTTP

function Invoke-PmpHttp {
    param([string]$Uri, [string]$Method = 'GET', [hashtable]$Headers = @{}, [string]$Body)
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
    } catch {
        $we = $_.Exception
        while ($we -and -not ($we -is [Net.WebException])) { $we = $we.InnerException }
        if ($we -and $we.Response) {
            $code = [int]$we.Response.StatusCode
            $text = (New-Object IO.StreamReader($we.Response.GetResponseStream())).ReadToEnd()
            $msg = $text
            try { $j = ConvertFrom-Json $text; if ($j.message) { $msg = $j.message } elseif ($j.error) { $msg = $j.error } } catch { }
            $ex = New-Object Exception("Nexus returned HTTP ${code}: $msg")
            $ex.Data['StatusCode'] = $code
            throw $ex
        }
        throw
    }
    try {
        $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
        return $sr.ReadToEnd()
    } finally { $resp.Close() }
}

function Invoke-NexusV1([string]$Path, [string]$ApiKey) {
    if (-not $ApiKey) { throw 'A Nexus API key is required for this request.' }
    $json = Invoke-PmpHttp -Uri ("https://api.nexusmods.com/v1/" + $Path) -Headers @{ apikey = $ApiKey }
    return (ConvertFrom-Json $json)
}

function Invoke-NexusGraphQL([string]$Query, [hashtable]$Variables = @{}, [string]$ApiKey) {
    $body = ConvertTo-Json -Compress -Depth 10 -InputObject @{ query = $Query; variables = $Variables }
    $h = @{}
    if ($ApiKey) { $h['apikey'] = $ApiKey }
    $resp = ConvertFrom-Json (Invoke-PmpHttp -Uri 'https://api.nexusmods.com/v2/graphql' -Method 'POST' -Headers $h -Body $body)
    if ($resp.errors) { throw ('GraphQL error: ' + (($resp.errors | ForEach-Object { $_.message }) -join '; ')) }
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

function New-PmpMod($ModId, $Name, $Summary, $Author, $Version, $Adult, $Thumb, $Picture, $Endorse, $Downloads, $Updated, $Source) {
    [pscustomobject]@{
        ModId = [int]$ModId; Name = [string]$Name; Summary = (ConvertTo-PmpPlainText $Summary); Author = [string]$Author
        Version = [string]$Version; Adult = [bool]$Adult; Thumbnail = $Thumb; Picture = $Picture
        Endorsements = [int]$Endorse; Downloads = [int]$Downloads; Updated = $Updated; Source = $Source
    }
}

function Get-NexusModsV2([string]$ApiKey) {
    $q = @'
query ($offset: Int, $count: Int) {
  mods(filter: { gameDomainName: [{ value: "theprecinct", op: EQUALS }] }, offset: $offset, count: $count,
       sort: [{ endorsements: { direction: DESC } }]) {
    totalCount
    nodes { modId name summary author version adultContent thumbnailUrl pictureUrl endorsements downloads updatedAt status }
  }
}
'@
    $list = New-Object System.Collections.ArrayList
    $offset = 0; $total = 1
    while ($offset -lt $total) {
        $d = Invoke-NexusGraphQL -Query $q -Variables @{ offset = $offset; count = 50 } -ApiKey $ApiKey
        $total = [int]$d.mods.totalCount
        $nodes = @($d.mods.nodes)
        if ($nodes.Count -eq 0) { break }
        foreach ($n in $nodes) {
            if ($n.status -and $n.status -ne 'published') { continue }
            $upd = $null; if ($n.updatedAt) { $upd = ([DateTime]$n.updatedAt).ToLocalTime() }
            $thumb = if ($n.thumbnailUrl) { $n.thumbnailUrl } else { $n.pictureUrl }
            [void]$list.Add((New-PmpMod $n.modId $n.name $n.summary $n.author $n.version $n.adultContent $thumb $n.pictureUrl $n.endorsements $n.downloads $upd 'v2'))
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
    for ($id = 1; $id -le $maxId; $id++) {
        $k = [string]$id
        $hit = $cache[$k]
        if ($hit -and -not $updatedIds[$k] -and ($now - [int64]$hit.fetched) -lt 86400) { continue }
        try {
            $m = Invoke-NexusV1 "$base/$id.json" $ApiKey
            $cache[$k] = [pscustomobject]@{ fetched = $now; mod = $m }
        } catch {
            if ($_.Exception.Data['StatusCode'] -eq 429) { break }
            $cache[$k] = [pscustomobject]@{ fetched = $now; mod = $null }
        }
    }
    Write-PmpText $cachePath (ConvertTo-Json -InputObject $cache -Depth 6 -Compress)
    $list = New-Object System.Collections.ArrayList
    foreach ($k in $cache.Keys) {
        $m = $cache[$k].mod
        if (-not $m -or $m.status -ne 'published' -or $m.available -eq $false) { continue }
        [void]$list.Add((New-PmpMod $m.mod_id $m.name $m.summary $m.author $m.version $m.contains_adult_content $m.picture_url $m.picture_url $m.endorsement_count $m.mod_downloads (ConvertFrom-PmpUnixTime $m.updated_timestamp) 'v1'))
    }
    $sorted = New-Object System.Collections.ArrayList
    foreach ($m in ($list | Sort-Object Endorsements -Descending)) { [void]$sorted.Add($m) }
    return , $sorted
}

# Returns @{ Mods = ArrayList; Source = 'v2'|'v1'; Warning = string }
function Get-NexusMods([string]$ApiKey) {
    try {
        return @{ Mods = (Get-NexusModsV2 $ApiKey); Source = 'GraphQL v2'; Warning = $null }
    } catch {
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

function Get-NexusModFiles([int]$ModId, [string]$ApiKey) {
    $list = New-Object System.Collections.ArrayList
    try {
        $q = 'query ($modId: ID!, $gameId: ID!) { modFiles(modId: $modId, gameId: $gameId) { fileId name version category description size sizeInBytes date uri } }'
        $d = Invoke-NexusGraphQL -Query $q -Variables @{ modId = "$ModId"; gameId = "$($script:PmpGameId)" } -ApiKey $ApiKey
        foreach ($f in @($d.modFiles)) {
            if (-not $f) { continue }
            $size = if ($f.sizeInBytes) { [int64]$f.sizeInBytes } elseif ($f.size) { [int64]$f.size * 1024 } else { $null }
            [void]$list.Add((New-PmpFile $f.fileId $f.name $f.version $f.category $f.description $size (ConvertFrom-PmpUnixTime $f.date) $null))
        }
    } catch {
        if (-not $ApiKey) { throw }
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
        $d = Invoke-NexusGraphQL -Query $q -Variables @{ modId = "$ModId"; gameId = "$($script:PmpGameId)" } -ApiKey $ApiKey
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

function Get-NexusFilePageUrl([int]$ModId, [int]$FileId) {
    # nmm=1 opens the "Mod Manager Download" page for that file (the slow-download page for free accounts).
    return "https://www.nexusmods.com/$($script:PmpGameDomain)/mods/${ModId}?tab=files&file_id=${FileId}&nmm=1"
}

function Get-NexusModPageUrl([int]$ModId) { return "https://www.nexusmods.com/$($script:PmpGameDomain)/mods/$ModId" }

# Premium accounts: call with no Key/Expires. Free accounts: Key/Expires must come from an nxm:// link.
function Get-NexusDownloadUri([int]$ModId, [int]$FileId, [string]$ApiKey, [string]$Key, [string]$Expires) {
    $path = "games/$($script:PmpGameDomain)/mods/$ModId/files/$FileId/download_link.json"
    if ($Key) { $path += '?key=' + [Uri]::EscapeDataString($Key) + '&expires=' + [Uri]::EscapeDataString($Expires) }
    $links = @(Invoke-NexusV1 $path $ApiKey)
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

function Get-PmpDefaultDestination($Item, [bool]$HasDllSibling) {
    if ($Item.PSIsContainer) {
        if ($script:PmpMergeDirs -contains $Item.Name) { return 'Game folder' }
        return 'Mods'
    }
    $ext = $Item.Extension.ToLowerInvariant()
    if ($ext -eq '.dll') { return 'Mods' }
    if (Test-PmpDocFile $Item.Name) { return 'Skip' }
    if ($script:PmpConfigExts -contains $ext) { return 'UserData' }
    if ($ext -eq '.exe' -or $ext -eq '.bat' -or $ext -eq '.cmd') { return 'Skip' }
    if ($HasDllSibling) { return 'Mods' }
    return 'Skip'
}

# Returns the top-level items of the extracted content, each with a suggested destination.
function Get-PmpInstallPlan([string]$ContentRoot) {
    $items = @(Get-ChildItem -LiteralPath $ContentRoot -Force | Sort-Object @{ Expression = { -not $_.PSIsContainer } }, Name)
    $hasDll = [bool]($items | Where-Object { -not $_.PSIsContainer -and $_.Extension -ieq '.dll' })
    $plan = New-Object System.Collections.ArrayList
    foreach ($it in $items) {
        $detail = if ($it.PSIsContainer) {
            $n = @(Get-ChildItem -LiteralPath $it.FullName -Recurse -Force -File).Count
            "folder, $n file(s)"
        } else { Format-PmpSize $it.Length }
        [void]$plan.Add([pscustomobject]@{
            Name = $it.Name; Path = $it.FullName; IsDir = [bool]$it.PSIsContainer; Detail = $detail
            Destination = (Get-PmpDefaultDestination $it $hasDll)
        })
    }
    return , $plan
}

function Get-PmpDestinationBase([string]$GamePath, [string]$Destination) {
    switch ($Destination) {
        'Mods'        { return (Join-Path $GamePath 'Mods') }
        'UserData'    { return (Join-Path $GamePath 'UserData') }
        'UserLibs'    { return (Join-Path $GamePath 'UserLibs') }
        'Plugins'     { return (Join-Path $GamePath 'Plugins') }
        'Game folder' { return $GamePath }
        default       { return $null }
    }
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

    foreach ($it in $Plan) {
        $base = Get-PmpDestinationBase $GamePath $it.Destination
        if (-not $base) { continue }
        if ($it.IsDir) {
            $srcRoot = [IO.Path]::GetFullPath($it.Path).TrimEnd('\') + '\'
            foreach ($f in (Get-ChildItem -LiteralPath $it.Path -Recurse -Force -File)) {
                [void]$pairs.Add(@($f.FullName, (Join-Path (Join-Path $base $it.Name) $f.FullName.Substring($srcRoot.Length))))
            }
        } else {
            [void]$pairs.Add(@($it.Path, (Join-Path $base $it.Name)))
        }
    }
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
        if ((Test-Path -LiteralPath $dst) -and -not ($backups | Where-Object { $_.Path -eq $rel })) {
            $bk = Join-Path $backupRoot $rel
            New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($bk)) | Out-Null
            Copy-Item -LiteralPath $dst -Destination $bk -Force
            [void]$backups.Add([pscustomobject]@{ Path = $rel; Backup = $rel })
        }
        Copy-Item -LiteralPath $src -Destination $dst -Force
        if (-not ($files -contains $rel)) { [void]$files.Add($rel) }
    }

    $entry = [pscustomobject]@{
        Id = $id; Name = $Info.Name; Version = $Info.Version; ModId = $Info.ModId; FileId = $Info.FileId
        FileName = $Info.FileName; InstalledAt = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Enabled = $true
        Files = @($files); Backups = @($backups); Dirs = @($dirs)
    }
    $man = Get-PmpManifest
    [void]$man.Add($entry)
    Save-PmpManifest $man
    return $entry
}

function Test-PmpEntryHasFile($Entry, [string]$Rel) {
    foreach ($f in @($Entry.Files)) { if ($f -and $f.Equals($Rel, [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    return $false
}

function Uninstall-PmpMod([string]$GamePath, [string]$Id) {
    $man = Get-PmpManifest
    $idx = -1
    for ($i = 0; $i -lt $man.Count; $i++) { if ($man[$i].Id -eq $Id) { $idx = $i } }
    if ($idx -lt 0) { throw "Mod $Id is not in the manifest." }
    $e = $man[$idx]
    $backupRoot = Join-Path $script:PmpDataDir "backups\$Id"
    $kept = 0

    foreach ($rel in @($e.Files)) {
        if (-not $rel) { continue }
        $bk = @($e.Backups) | Where-Object { $_ -and $_.Path -eq $rel } | Select-Object -First 1
        # A mod installed later overwrote this file: leave it, and hand our backup (the original) over to that mod.
        $owner = $null
        for ($j = $man.Count - 1; $j -gt $idx; $j--) { if (Test-PmpEntryHasFile $man[$j] $rel) { $owner = $man[$j]; break } }
        if ($owner) {
            $kept++
            $ownerBkRoot = Join-Path $script:PmpDataDir "backups\$($owner.Id)"
            $ownerBk = @($owner.Backups) | Where-Object { $_ -and $_.Path -eq $rel } | Select-Object -First 1
            if ($ownerBk) { Remove-Item -LiteralPath (Join-Path $ownerBkRoot $ownerBk.Backup) -Force -ErrorAction SilentlyContinue }
            $owner.Backups = @(@($owner.Backups) | Where-Object { $_ -and $_.Path -ne $rel })
            if ($bk) {
                $to = Join-Path $ownerBkRoot $rel
                New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($to)) | Out-Null
                Move-Item -LiteralPath (Join-Path $backupRoot $bk.Backup) -Destination $to -Force
                $owner.Backups = @($owner.Backups) + [pscustomobject]@{ Path = $rel; Backup = $rel }
            }
            continue
        }
        $full = Join-Path $GamePath $rel
        foreach ($p in @($full, "$full.disabled")) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } }
        if ($bk) {
            $src = Join-Path $backupRoot $bk.Backup
            if (Test-Path -LiteralPath $src) {
                New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($full)) | Out-Null
                Copy-Item -LiteralPath $src -Destination $full -Force
            }
        }
    }

    # Remove directories we created, deepest first, if empty. Non-empty ones still used by a later mod are handed to it.
    foreach ($d in (@($e.Dirs) | Where-Object { $_ } | Sort-Object Length -Descending)) {
        $full = Join-Path $GamePath $d
        if (-not (Test-Path -LiteralPath $full)) { continue }
        if (@(Get-ChildItem -LiteralPath $full -Force).Count -eq 0) { Remove-Item -LiteralPath $full -Force; continue }
        for ($j = $man.Count - 1; $j -gt $idx; $j--) {
            $o = $man[$j]
            if (@($o.Files) | Where-Object { $_ -and $_.StartsWith($d + '\', [StringComparison]::OrdinalIgnoreCase) }) {
                if (-not (@($o.Dirs) -contains $d)) { $o.Dirs = @($o.Dirs) + $d }
                break
            }
        }
    }

    if (Test-Path -LiteralPath $backupRoot) { Remove-Item -LiteralPath $backupRoot -Recurse -Force }
    $man.RemoveAt($idx)
    Save-PmpManifest $man
    return [pscustomobject]@{ Name = $e.Name; KeptForLaterMods = $kept }
}

# Enable/Disable renames every .dll the mod installed to .dll.disabled (MelonLoader only loads *.dll).
function Set-PmpModEnabled([string]$GamePath, [string]$Id, [bool]$Enabled) {
    $man = Get-PmpManifest
    $e = $man | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $e) { throw "Mod $Id is not in the manifest." }
    $count = 0
    foreach ($rel in @($e.Files)) {
        if (-not $rel -or -not $rel.EndsWith('.dll', [StringComparison]::OrdinalIgnoreCase)) { continue }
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

function Get-PmpDllCount($Entry) {
    return @(@($Entry.Files) | Where-Object { $_ -and $_.EndsWith('.dll', [StringComparison]::OrdinalIgnoreCase) }).Count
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
