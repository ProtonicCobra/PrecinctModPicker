param([string]$ModPickerDir = (Join-Path $PSScriptRoot "..\src"), [string]$Exe)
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
$root = Join-Path $env:TEMP 'pmp-nxm-test'
if (Test-Path $root) { Remove-Item -Recurse -Force $root }
New-Item -ItemType Directory $root | Out-Null
$env:PMP_DATADIR = Join-Path $root 'data'
. (Join-Path $ModPickerDir 'ModPicker.Core.ps1')
$fail = 0
function Check($name, $cond) { if ($cond) { "PASS  $name" } else { "FAIL  $name"; $script:fail++ } }

# --- register/unregister against a throwaway key (real HKCU\Software\Classes\nxm is untouched)
$realBefore = (Get-NxmHandlerInfo).Effective
$script:NxmKeyHkcu = 'HKCU:\Software\PmpTestOnly\nxm'
$script:NxmKeyHklm = 'HKCU:\Software\PmpTestOnly\hklm-nxm'
New-Item -Path "$($script:NxmKeyHkcu)\shell\open\command" -Force | Out-Null
Set-Item -LiteralPath "$($script:NxmKeyHkcu)\shell\open\command" -Value '"C:\Old\Manager.exe" "%1"'
New-Item -Path "$($script:NxmKeyHkcu)\DefaultIcon" -Force | Out-Null
Set-Item -LiteralPath "$($script:NxmKeyHkcu)\DefaultIcon" -Value 'C:\Old\Manager.exe,0'
$cfg = Get-PmpConfig
Register-PmpNxmHandler $cfg
$i = Get-NxmHandlerInfo
Check "registered (ours)" ($i.IsOurs -and $i.Hkcu -like '*-Nxm "%1"')
Check "previous handler saved" ((Get-PmpConfig).PreviousNxmHandler -eq '"C:\Old\Manager.exe" "%1"' -and (Get-PmpConfig).PreviousNxmSource -eq 'HKCU')
Check "URL Protocol value" ((Get-ItemProperty -LiteralPath $script:NxmKeyHkcu).'URL Protocol' -eq '')
Register-PmpNxmHandler $cfg   # registering twice must not overwrite the saved previous handler with ourselves
Check "re-register keeps previous" ((Get-PmpConfig).PreviousNxmHandler -eq '"C:\Old\Manager.exe" "%1"')
Unregister-PmpNxmHandler (Get-PmpConfig)
Check "unregister restores old command + icon" ((Get-NxmHandlerInfo).Hkcu -eq '"C:\Old\Manager.exe" "%1"' -and (Get-ItemProperty -LiteralPath "$($script:NxmKeyHkcu)\DefaultIcon").'(default)' -eq 'C:\Old\Manager.exe,0')
Remove-Item -Recurse -Force 'HKCU:\Software\PmpTestOnly'
# no previous handler at all -> unregister deletes the key
$script:NxmKeyHkcu = 'HKCU:\Software\PmpTestOnly\nxm'
$cfg = Get-PmpConfig; $cfg.PreviousNxmHandler = $null; Save-PmpConfig $cfg
Register-PmpNxmHandler $cfg
Check "none-before source" ((Get-PmpConfig).PreviousNxmSource -eq 'none')
Unregister-PmpNxmHandler (Get-PmpConfig)
Check "unregister deletes key" (-not (Test-Path $script:NxmKeyHkcu))
Remove-Item -Recurse -Force 'HKCU:\Software\PmpTestOnly' -ErrorAction SilentlyContinue
$script:NxmKeyHkcu = 'HKCU:\Software\Classes\nxm'; $script:NxmKeyHklm = 'HKLM:\Software\Classes\nxm'
Check "real nxm handler untouched" ($realBefore -eq (Get-NxmHandlerInfo).Effective)

# --- forwarding a link for another game to the previous handler (fake handler writes its args to a file)
$out = Join-Path $root 'forwarded.txt'
$fake = Join-Path $root 'fake-handler.ps1'
Set-Content $fake "param([string]`$l) Set-Content -LiteralPath '$out' -Value `$l"
$cfg = Get-PmpConfig
$cfg.PreviousNxmHandler = "`"$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"$fake`" `"%1`""
Save-PmpConfig $cfg
$link = 'nxm://cyberpunk2077/mods/107/files/999?key=abc&expires=1999999999&user_id=1'
[void](Invoke-App @('-Nxm', $link))
$deadline = (Get-Date).AddSeconds(15); while (-not (Test-Path $out) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
Check "other-game link forwarded intact" ((Test-Path $out) -and (Get-Content $out) -eq $link)

# --- second instance: link is queued for the running window
$created = $false
$mutex = New-Object Threading.Mutex($true, 'Local\PrecinctModPicker.Instance', [ref]$created)
$plink = 'nxm://theprecinct/mods/12/files/259?key=k&expires=1999999999&user_id=1'
[void](Invoke-App @('-Nxm', $plink))
$q = @(Get-PmpQueuedLinks)
Check "second instance queued the precinct link" ($created -and $q.Count -eq 1 -and $q[0] -eq $plink)
$mutex.ReleaseMutex(); $mutex.Dispose()

Remove-Item -Recurse -Force $root
"`n$fail failure(s)"
if ($fail) { exit 1 }
