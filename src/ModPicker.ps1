# Precinct Mod Picker - WinForms UI.  Start it with PrecinctModPicker.cmd.
#   -Nxm <link>        used by the nxm:// protocol handler
#   -GamePath <dir>    override the game folder for this session (not saved)
#   -ScreenshotDir     self-test: render the windows to PNGs and exit
param([string]$Nxm, [string]$GamePath, [string]$ScreenshotDir, [string]$PreviewArchive)

$ErrorActionPreference = 'Stop'
# Inside PrecinctModPicker.exe the core script and PmpNative are already loaded; as a plain .ps1 load them here.
if (-not $global:PmpExePath) { . (Join-Path $PSScriptRoot 'ModPicker.Core.ps1') }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not ('PmpNative' -as [type])) {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PmpNative.cs')))
}
[Windows.Forms.Application]::EnableVisualStyles()
Initialize-PmpData
$script:Config = Get-PmpConfig
$script:Title = 'Precinct Mod Picker'
$script:TestMode = [bool]$ScreenshotDir

function Write-TestLog([string]$Text) {
    Write-Host $Text
    if ($script:TestMode) { Add-Content -LiteralPath (Join-Path $ScreenshotDir 'selftest.log') -Value $Text }
}

function Show-Msg([string]$Text, [string]$Icon = 'Information', [string]$Buttons = 'OK') {
    if ($script:TestMode) { Write-TestLog "[msg/$Icon] $Text"; return 'Cancel' }
    $b = [Windows.Forms.MessageBoxButtons]$Buttons; $ic = [Windows.Forms.MessageBoxIcon]$Icon
    if ($script:Form -and $script:Form.Visible) { return [string][Windows.Forms.MessageBox]::Show($script:Form, $Text, $script:Title, $b, $ic) }
    return [string][Windows.Forms.MessageBox]::Show($Text, $script:Title, $b, $ic)
}

# ---------------------------------------------------------------- nxm links for other games / single instance

if ($Nxm) {
    $link = ConvertFrom-NxmLink $Nxm
    if ($link.Domain -ne $script:PmpGameDomain) {
        try { Invoke-PreviousNxmHandler $script:Config $Nxm } catch { [void](Show-Msg $_.Exception.Message 'Warning') }
        return
    }
}

$createdNew = $false
$script:Mutex = New-Object Threading.Mutex($true, 'Local\PrecinctModPicker.Instance', [ref]$createdNew)
if (-not $createdNew -and -not $script:TestMode) {
    Add-PmpQueuedLink $(if ($Nxm) { $Nxm } else { 'show' })
    return
}
if ($GamePath) { $script:Config.GamePath = $GamePath; $script:GameOverride = $true }

# ---------------------------------------------------------------- UI helpers

function New-Ctl([string]$Type, [hashtable]$Props = @{}) {
    $c = New-Object "System.Windows.Forms.$Type"
    foreach ($k in $Props.Keys) { $c.$k = $Props[$k] }
    return $c
}

function New-Table([int]$Cols, [string[]]$Rows) {
    $t = New-Ctl TableLayoutPanel @{ Dock = 'Fill'; ColumnCount = $Cols; RowCount = $Rows.Count; Padding = (New-Object Windows.Forms.Padding(4)) }
    foreach ($r in $Rows) {
        if ($r -eq '*') { [void]$t.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100))) }
        elseif ($r -eq 'auto') { [void]$t.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize'))) }
        else { [void]$t.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', [single]$r))) }
    }
    return $t
}

function New-Flow { New-Ctl FlowLayoutPanel @{ Dock = 'Fill'; WrapContents = $false; AutoSize = $false; Margin = (New-Object Windows.Forms.Padding(0)) } }

function New-Button([string]$Text, [int]$Width = 0) {
    $b = New-Ctl Button @{ Text = $Text; AutoSize = $true; Height = 28; Margin = (New-Object Windows.Forms.Padding(2, 2, 6, 2)) }
    if ($Width) { $b.AutoSize = $false; $b.Width = $Width }
    return $b
}

# WinForms TextBoxes only break lines on CRLF.
function ConvertTo-CrLf([string]$Text) { return ($Text -replace '\r?\n', "`r`n") }

function New-Label([string]$Text) { New-Ctl Label @{ Text = $Text; AutoSize = $true; Margin = (New-Object Windows.Forms.Padding(2, 8, 4, 2)) } }

# Wrapping labels (AutoSize + a MaximumSize width) only wrap at that fixed width. Keep it equal to the space
# their container really has, so text rewraps when a window is resized instead of being cut off or wrapping early.
function Update-WrapLabels($Ctl) {
    foreach ($c in $Ctl.Controls) {
        if ($c -is [Windows.Forms.Label] -and $c.AutoSize -and $c.MaximumSize.Width -gt 0 -and $c.Parent) {
            $p = $c.Parent
            $w = $p.ClientSize.Width - $p.Padding.Horizontal - $c.Margin.Horizontal
            if ($p -is [Windows.Forms.ScrollableControl] -and $p.AutoScroll) { $w -= [Windows.Forms.SystemInformation]::VerticalScrollBarWidth }
            if ($w -gt 80 -and $c.MaximumSize.Width -ne $w) { $c.MaximumSize = New-Object Drawing.Size($w, 0) }
        }
        if ($c.Controls.Count) { Update-WrapLabels $c }
    }
}

function Enable-WrapLabels($Window) {
    $Window.Add_Load({ Update-WrapLabels $this })
    $Window.Add_Resize({ Update-WrapLabels $this })
}

function Add-Columns($ListView, [object[]]$Cols) {
    for ($i = 0; $i -lt $Cols.Count; $i += 2) { [void]$ListView.Columns.Add($Cols[$i], $Cols[$i + 1]) }
}

function Set-Status([string]$Text) {
    $script:StatusLabel.Text = $Text
    [Windows.Forms.Application]::DoEvents()
}

function Show-Error($Err) {
    $msg = if ($Err -is [Management.Automation.ErrorRecord]) { $Err.Exception.Message } else { [string]$Err }
    $limited = ($Err -is [Management.Automation.ErrorRecord]) -and $Err.Exception.Data['RateLimited']
    if ($limited) {
        # a pause, not a failure: say so once in the status bar, and only pop up when nothing could be shown
        Set-Status "Paused: $msg"
        $key = $msg -replace '\d', ''
        if ($script:LastRateNotice -ne $key) { $script:LastRateNotice = $key; [void](Show-Msg $msg 'Warning') }
        return
    }
    Set-Status "Error: $msg"
    [void](Show-Msg $msg 'Error')
}

function Invoke-Busy([string]$Message, [scriptblock]$Action) {
    $script:Form.Cursor = [Windows.Forms.Cursors]::WaitCursor
    $script:Busy = $true
    Set-Status $Message
    try { & $Action } catch { Show-Error $_ } finally {
        $script:Form.Cursor = [Windows.Forms.Cursors]::Default
        $script:Busy = $false
        $script:Progress.Visible = $false
    }
}

function Show-Window {
    if ($script:Form.WindowState -eq 'Minimized') { $script:Form.WindowState = 'Normal' }
    $script:Form.TopMost = $true; $script:Form.TopMost = $false
    $script:Form.Activate()
}

function Save-Shot($Window, [string]$Name) {
    if (-not $script:TestMode) { return }
    $Window.TopMost = $true
    for ($i = 0; $i -lt 10; $i++) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    $b = $Window.Bounds
    Write-TestLog "shot $Name : visible=$($Window.Visible) state=$($Window.WindowState) bounds=$b opacity=$($Window.Opacity)"
    $bmp = New-Object Drawing.Bitmap($b.Width, $b.Height)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
    $bmp.Save((Join-Path $ScreenshotDir "$Name.png"), [Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    $Window.TopMost = $false
}

# ---------------------------------------------------------------- account / handler

function Update-AccountLabel {
    $key = Get-PmpApiKey
    if (-not $key) { $script:AccountLabel.Text = 'Nexus: no API key'; return }
    $tier = if ($script:Config.IsPremium) { 'Premium' } else { 'Free' }
    $who = if ($script:Config.UserName) { $script:Config.UserName } else { 'key saved' }
    $script:AccountLabel.Text = "Nexus: $who ($tier)"
}

function Show-ApiKeyDialog {
    $dlg = New-Ctl Form @{ Text = 'Nexus Mods API key'; Size = (New-Object Drawing.Size(560, 300)); FormBorderStyle = 'FixedDialog'
        StartPosition = 'CenterParent'; MaximizeBox = $false; MinimizeBox = $false; Font = $script:Form.Font }
    Enable-WrapLabels $dlg
    $t = New-Table 1 @('auto', '26', '34', '*', '40')
    $info = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(520, 0)); Text = (
        "Paste your Nexus Mods personal API key (Nexus site > Settings > API Keys > Personal API Key).`n" +
        "It is checked with Nexus, then stored encrypted with Windows DPAPI in $($script:PmpDataDir) - only your Windows account can decrypt it.") }
    $link = New-Ctl LinkLabel @{ Text = 'Open the Nexus API keys page'; AutoSize = $true }
    $link.Add_LinkClicked({ Start-Process 'https://next.nexusmods.com/settings/api-keys' })
    $script:KeyBox = New-Ctl TextBox @{ Dock = 'Fill'; UseSystemPasswordChar = $true }
    $hint = New-Ctl Label @{ AutoSize = $true; Tag = 'dim' }
    $hint.Text = if (Get-PmpApiKey) { 'A key is already saved. Paste a new one to replace it.' } else { 'No key saved yet.' }
    $flow = New-Flow; $flow.FlowDirection = 'RightToLeft'
    $cancel = New-Button 'Cancel' 90; $cancel.DialogResult = 'Cancel'
    $save = New-Button 'Save' 90
    $remove = New-Button 'Remove saved key'
    $flow.Controls.AddRange(@($cancel, $save, $remove))
    $script:KeyDialog = $dlg
    $save.Add_Click({
        $k = $script:KeyBox.Text.Trim()
        if (-not $k) { return }
        $script:KeyDialog.Cursor = [Windows.Forms.Cursors]::WaitCursor
        try {
            $u = Test-NexusApiKey $k
            Set-PmpApiKey $k
            $script:Config.UserName = $u.Name; $script:Config.IsPremium = $u.IsPremium; $script:Config.KeyCheckedAt = Get-PmpUnixNow
            Save-PmpConfig $script:Config
            $script:KeyBox.Text = ''
            $script:KeyDialog.DialogResult = 'OK'
        } catch {
            [void][Windows.Forms.MessageBox]::Show($script:KeyDialog, "Nexus rejected this key:`n$($_.Exception.Message)", $script:Title, 'OK', 'Error')
        } finally { $script:KeyDialog.Cursor = [Windows.Forms.Cursors]::Default }
    })
    $remove.Add_Click({
        Remove-PmpApiKey
        $script:Config.UserName = $null; $script:Config.IsPremium = $false; Save-PmpConfig $script:Config
        $script:KeyDialog.DialogResult = 'OK'
    })
    $t.Controls.Add($info, 0, 0); $t.Controls.Add($link, 0, 1); $t.Controls.Add($script:KeyBox, 0, 2); $t.Controls.Add($hint, 0, 3); $t.Controls.Add($flow, 0, 4)
    $dlg.Controls.Add($t)
    $dlg.AcceptButton = $save; $dlg.CancelButton = $cancel
    Set-WindowTheme $dlg
    if ($script:TestMode) { $dlg.Show($script:Form); Save-Shot $dlg "apikey-$($script:ThemeName)"; $dlg.Close(); return }
    [void]$dlg.ShowDialog($script:Form)
    $dlg.Dispose()
    Update-AccountLabel
}

function Get-ApiKeyOrAsk {
    $k = Get-PmpApiKey
    if (-not $k) {
        [void](Show-Msg 'Nexus needs your personal API key for downloads. Paste it in the next window.')
        Show-ApiKeyDialog
        $k = Get-PmpApiKey
    }
    return $k
}

# Returns $true when this app is (now) the nxm:// handler.
function Request-HandlerRegistration {
    $h = Get-NxmHandlerInfo
    if ($h.IsOurs) { return $true }
    $cur = if ($h.Effective) { $h.Effective } else { '(none)' }
    $ans = Show-Msg ("Free Nexus accounts can only download through a mod manager link (nxm://).`n`n" +
        "Register Precinct Mod Picker as the nxm:// handler for your Windows account (HKCU)?`n`n" +
        "Current handler:`n$cur`n`n" +
        "It is saved, and nxm:// links for other games will be forwarded to it. " +
        "You can undo this in Settings.") 'Question' 'YesNo'
    if ($ans -ne 'Yes') { return $false }
    try { Register-PmpNxmHandler $script:Config } catch { Show-Error $_; return $false }
    Set-Status 'Registered as the nxm:// handler.'
    return $true
}

function Invoke-HandlerUnregister {
    $prev = if ($script:Config.PreviousNxmHandler) { $script:Config.PreviousNxmHandler } else { '(none)' }
    $ans = Show-Msg ("Stop handling nxm:// links and restore the previous handler?`n`n$prev") 'Question' 'YesNo'
    if ($ans -ne 'Yes') { return }
    try { Unregister-PmpNxmHandler $script:Config; Set-Status 'nxm:// handler restored.' } catch { Show-Error $_ }
}

# ---------------------------------------------------------------- game folder

function Get-GameWarning {
    $g = $script:Config.GamePath
    if (-not $g) { return 'Game folder not set - click Browse... and pick Precinct.exe.' }
    if (-not (Test-Path -LiteralPath $g)) { return 'Game folder not found - click Browse... and pick Precinct.exe.' }
    if (-not (Test-PmpGameFolder $g)) { return 'Precinct.exe is not in this folder.' }
    $l = Get-PmpLoaderInfo $g
    if (-not $l.MelonLoader.Installed -and -not $l.BepInEx.Installed) { return 'No mod loader found (MelonLoader or BepInEx) - Settings has links to both.' }
    return $null
}

function Update-GameLabel {
    $script:GameBox.Text = if ($script:Config.GamePath) { $script:Config.GamePath } else { '(not set)' }
    $warn = Get-GameWarning
    $script:GameBox.BackColor = if ($warn) { $script:Pal.Warn } else { $script:Pal.Back }
    if ($warn) { Set-Status $warn }
}

function Set-GameFolder([string]$Path) {
    $script:Config.GamePath = $Path
    if (-not $script:GameOverride) { Save-PmpConfig $script:Config }
    Update-GameLabel
    Update-InstalledList
}

# Browse for Precinct.exe (a file picker is easier than a folder tree); the game folder is its parent.
function Select-GameFolder {
    $od = New-Ctl OpenFileDialog @{ Title = 'Locate Precinct.exe in your The Precinct install folder'
        Filter = 'The Precinct (Precinct.exe)|Precinct.exe|Programs (*.exe)|*.exe'; CheckFileExists = $true }
    if ($script:Config.GamePath -and (Test-Path -LiteralPath $script:Config.GamePath)) { $od.InitialDirectory = $script:Config.GamePath }
    else { $od.InitialDirectory = [Environment]::GetFolderPath('ProgramFilesX86') }
    $res = if ($script:Form.Visible) { $od.ShowDialog($script:Form) } else { $od.ShowDialog() }
    if ($res -ne 'OK') { return $false }
    $dir = [IO.Path]::GetDirectoryName($od.FileName)
    if ([IO.Path]::GetFileName($od.FileName) -ne $script:PmpGameExe) {
        if ((Show-Msg "That is not Precinct.exe. Use this folder anyway?`n`n$dir" 'Warning' 'YesNo') -ne 'Yes') { return $false }
    }
    Set-GameFolder $dir
    Set-Status "Game folder set to $dir"
    return $true
}

# Startup: keep a valid saved folder, otherwise auto-detect (Steam libraries), otherwise ask.
function Initialize-GameFolder {
    if (Test-PmpGameFolder $script:Config.GamePath) { return }
    $found = Find-PmpGameFolder
    if ($found) { Set-GameFolder $found; Set-Status "Found The Precinct at $found"; return }
    $ans = Show-Msg ("Could not find The Precinct automatically.`n`nBrowse for Precinct.exe now? " +
        "(You can also do it later with the Browse... button.)") 'Question' 'YesNo'
    if ($ans -eq 'Yes') { [void](Select-GameFolder) }
}

# Installs need a valid game folder: offer to browse when it is missing.
function Assert-GameFolder {
    if (Test-PmpGameFolder $script:Config.GamePath) { return $true }
    $ans = Show-Msg "The game folder is not set or has no Precinct.exe.`n`nBrowse for Precinct.exe now?" 'Warning' 'YesNo'
    if ($ans -eq 'Yes') { return (Select-GameFolder) -and (Test-Path -LiteralPath $script:Config.GamePath) }
    return $false
}

# ---------------------------------------------------------------- theme (light / dark)

$script:Palettes = @{
    Light = @{
        Back = [Drawing.SystemColors]::Control; Surface = [Drawing.SystemColors]::Window; Text = [Drawing.SystemColors]::ControlText
        Dim = [Drawing.Color]::DimGray; Border = [Drawing.Color]::FromArgb(200, 200, 200); Button = [Drawing.SystemColors]::Control
        Hover = [Drawing.Color]::FromArgb(229, 241, 251); Accent = [Drawing.Color]::FromArgb(0, 102, 204); Header = [Drawing.SystemColors]::Control
        Warn = [Drawing.Color]::MistyRose; Adult = [Drawing.Color]::DarkRed; Select = [Drawing.SystemColors]::Highlight; SelectText = [Drawing.SystemColors]::HighlightText
    }
    Dark  = @{
        Back = [Drawing.Color]::FromArgb(32, 32, 32); Surface = [Drawing.Color]::FromArgb(43, 43, 43); Text = [Drawing.Color]::FromArgb(232, 232, 232)
        Dim = [Drawing.Color]::FromArgb(155, 155, 155); Border = [Drawing.Color]::FromArgb(72, 72, 72); Button = [Drawing.Color]::FromArgb(56, 56, 56)
        Hover = [Drawing.Color]::FromArgb(72, 72, 72); Accent = [Drawing.Color]::FromArgb(110, 180, 255); Header = [Drawing.Color]::FromArgb(50, 50, 50)
        Warn = [Drawing.Color]::FromArgb(96, 40, 40); Adult = [Drawing.Color]::FromArgb(255, 135, 135); Select = [Drawing.Color]::FromArgb(38, 79, 120); SelectText = [Drawing.Color]::White
    }
}
$script:ThemeName = 'Light'
$script:Pal = $script:Palettes.Light

function Test-WindowsDarkMode {
    $v = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue).AppsUseLightTheme
    return ($v -eq 0)
}

function Set-ControlTheme($Ctl) {
    $p = $script:Pal; $dark = ($script:ThemeName -eq 'Dark')
    if ($Ctl -is [Windows.Forms.DataGridView]) {
        $Ctl.BackgroundColor = $p.Surface; $Ctl.GridColor = $p.Border; $Ctl.EnableHeadersVisualStyles = -not $dark
        $Ctl.DefaultCellStyle.BackColor = $p.Surface; $Ctl.DefaultCellStyle.ForeColor = $p.Text
        $Ctl.DefaultCellStyle.SelectionBackColor = $p.Select; $Ctl.DefaultCellStyle.SelectionForeColor = $p.SelectText
        $Ctl.ColumnHeadersDefaultCellStyle.BackColor = $p.Header; $Ctl.ColumnHeadersDefaultCellStyle.ForeColor = $p.Text
        [PmpNative]::SetControlTheme($Ctl, $dark)
    } elseif ($Ctl -is [Windows.Forms.ListView]) {
        $Ctl.BackColor = $p.Surface; $Ctl.ForeColor = $p.Text
        $Ctl.GridLines = ($Ctl.Tag -eq 'grid') -and -not $dark
        # group headers are system-drawn (dark blue text): hide them in dark mode, the Category column says the same
        if ($Ctl.Tag -eq 'groups') { $Ctl.ShowGroups = -not $dark }
        [PmpNative]::ThemeListView($Ctl, $dark)
    } elseif ($Ctl -is [Windows.Forms.TextBox]) {
        $Ctl.BackColor = if ($Ctl.ReadOnly -and -not $Ctl.Multiline) { $p.Back } else { $p.Surface }
        $Ctl.ForeColor = $p.Text
        if ($Ctl.Multiline) { [PmpNative]::SetControlTheme($Ctl, $dark) }
    } elseif ($Ctl -is [Windows.Forms.Button]) {
        if ($dark -or $Ctl.Tag -eq 'tab') {
            $Ctl.FlatStyle = 'Flat'; $Ctl.UseVisualStyleBackColor = $false
            $Ctl.BackColor = $p.Button; $Ctl.ForeColor = $p.Text
            $Ctl.FlatAppearance.BorderColor = $p.Border; $Ctl.FlatAppearance.MouseOverBackColor = $p.Hover
        } else {
            $Ctl.FlatStyle = 'Standard'; $Ctl.BackColor = [Drawing.SystemColors]::Control; $Ctl.UseVisualStyleBackColor = $true; $Ctl.ForeColor = $p.Text
        }
    } elseif ($Ctl -is [Windows.Forms.ComboBox]) {
        $Ctl.FlatStyle = if ($dark) { 'Flat' } else { 'Standard' }
        $Ctl.BackColor = $p.Surface; $Ctl.ForeColor = $p.Text
    } elseif ($Ctl -is [Windows.Forms.CheckBox]) {
        $Ctl.ForeColor = $p.Text
        $Ctl.FlatStyle = if ($dark) { 'Flat' } else { 'Standard' }
    } elseif ($Ctl -is [Windows.Forms.LinkLabel]) {
        $Ctl.LinkColor = $p.Accent; $Ctl.ActiveLinkColor = $p.Accent; $Ctl.VisitedLinkColor = $p.Accent
    } elseif ($Ctl -is [Windows.Forms.Label]) {
        $Ctl.ForeColor = if ($Ctl.Tag -eq 'dim') { $p.Dim } else { $p.Text }
    } elseif ($Ctl -is [Windows.Forms.StatusStrip]) {
        $Ctl.BackColor = $p.Back; $Ctl.ForeColor = $p.Text
        $Ctl.RenderMode = if ($dark) { 'System' } else { 'ManagerRenderMode' }
        foreach ($i in $Ctl.Items) { $i.ForeColor = $p.Text }
    } elseif ($Ctl -is [Windows.Forms.PictureBox]) {
        # keep its own dark backdrop
    } else {
        $Ctl.BackColor = $p.Back; $Ctl.ForeColor = $p.Text
    }
    foreach ($child in $Ctl.Controls) { Set-ControlTheme $child }
}

function Set-WindowTheme($Window) {
    Set-ControlTheme $Window
    [PmpNative]::SetDarkTitleBar($Window, ($script:ThemeName -eq 'Dark'))
}

function Set-Theme([string]$Name) {
    $script:ThemeName = $Name
    $script:Pal = $script:Palettes[$Name]
    [PmpNative]::Dark = ($Name -eq 'Dark')
    [PmpNative]::HeaderBack = $script:Pal.Header; [PmpNative]::HeaderFore = $script:Pal.Text; [PmpNative]::HeaderLine = $script:Pal.Border
    [PmpNative]::SelectBack = $script:Pal.Select; [PmpNative]::SelectFore = $script:Pal.SelectText
    $script:Form.SuspendLayout()
    Set-WindowTheme $script:Form
    Update-TabStrip
    Update-GameLabel
    if ($script:OpenMenu) {
        $script:OpenMenu.BackColor = $script:Pal.Surface; $script:OpenMenu.ForeColor = $script:Pal.Text
        $script:OpenMenu.ShowImageMargin = $false
        foreach ($mi in $script:OpenMenu.Items) { $mi.BackColor = $script:Pal.Surface; $mi.ForeColor = $script:Pal.Text }
    }
    $script:Form.ResumeLayout()
    # repopulate: item colors depend on the theme, and toggling ShowGroups hides existing items
    $selFile = Get-SelectedFile
    Update-ModList
    Update-FileList
    if ($selFile) { foreach ($i in $script:FileList.Items) { $i.Selected = ($i.Tag.FileId -eq $selFile.FileId) } }
    $script:Form.Refresh()
}

# ---------------------------------------------------------------- tab strip (themeable, unlike TabControl)

function Select-Tab([string]$Name) {
    $script:CurrentTab = $Name
    foreach ($k in $script:Pages.Keys) { $script:Pages[$k].Visible = ($k -eq $Name) }
    Update-TabStrip
}

function Update-TabStrip {
    foreach ($k in $script:TabButtons.Keys) {
        $b = $script:TabButtons[$k]; $active = ($k -eq $script:CurrentTab)
        $b.FlatStyle = 'Flat'; $b.UseVisualStyleBackColor = $false
        $b.FlatAppearance.BorderSize = 0
        $b.BackColor = if ($active) { $script:Pal.Surface } else { $script:Pal.Back }
        $b.ForeColor = if ($active) { $script:Pal.Text } else { $script:Pal.Dim }
        $b.Font = New-Object Drawing.Font('Segoe UI', 9.5, $(if ($active) { [Drawing.FontStyle]::Bold } else { [Drawing.FontStyle]::Regular }))
        $script:TabMarks[$k].BackColor = if ($active) { $script:Pal.Accent } else { $script:Pal.Back }
    }
}

# ---------------------------------------------------------------- Browse tab

$script:AllMods = New-Object System.Collections.ArrayList
$script:FilesCache = @{}
$script:SortCol = 'Endorsements'; $script:SortDesc = $true
$script:ModColumns = @('Name', 'Author', 'Version', 'Endorsements', 'Downloads', 'Updated', 'Loaders')
# Loader filter: combo text -> Test-PmpLoaderFilter key
$script:LoaderFilters = [ordered]@{ 'All mods' = 'All'; 'MelonLoader' = 'MelonLoader'; 'BepInEx' = 'BepInEx'; 'Both loaders' = 'Both'; 'No loader listed' = 'None' }

# Force = the Refresh button: reload from Nexus now, but at most once a minute (otherwise the 15-minute cache is used).
function Import-ModList([switch]$Force) {
    if ($Force -and $script:LastForcedRefresh -and ((Get-Date) - $script:LastForcedRefresh).TotalSeconds -lt 60) {
        Set-Status 'The list was reloaded less than a minute ago; showing the saved copy to go easy on the Nexus API.'
        $Force = $false
    }
    if ($Force) { $script:LastForcedRefresh = Get-Date }
    Invoke-Busy 'Loading The Precinct mods from Nexus...' {
        $r = Get-NexusMods (Get-PmpApiKey) -Refresh:$Force
        $script:AllMods = $r.Mods
        $script:FilesCache = @{}
        Update-ModList
        $msg = "Loaded $($r.Mods.Count) mods via $($r.Source)."
        if ($r.Warning) { $msg += "  ($($r.Warning))" }
        Set-Status $msg
        Invoke-UpdateCheck
    }
}

function Update-ModList {
    $term = $script:SearchBox.Text.Trim()
    $adult = $script:AdultCheck.Checked
    $lf = $script:LoaderFilters[[string]$script:LoaderCombo.SelectedItem]
    $mods = @($script:AllMods | Where-Object {
        ($adult -or -not $_.Adult) -and (Test-PmpLoaderFilter $_.Loaders $lf) -and
        (-not $term -or $_.Name -like "*$term*" -or $_.Author -like "*$term*" -or $_.Summary -like "*$term*")
    })
    $mods = @($mods | Sort-Object -Property $script:SortCol -Descending:$script:SortDesc)
    $lv = $script:ModList
    $keep = Get-SelectedMod
    $lv.BeginUpdate()
    $lv.Items.Clear()
    foreach ($m in $mods) {
        $it = New-Object Windows.Forms.ListViewItem($m.Name)
        [void]$it.SubItems.Add($m.Author)
        [void]$it.SubItems.Add($m.Version)
        [void]$it.SubItems.Add([string]$m.Endorsements)
        [void]$it.SubItems.Add('{0:N0}' -f $m.Downloads)
        [void]$it.SubItems.Add($(if ($m.Updated) { $m.Updated.ToString('yyyy-MM-dd') } else { '' }))
        [void]$it.SubItems.Add($(if ($m.Loaders) { $m.Loaders } else { '-' }))
        if ($m.Adult) { $it.ForeColor = $script:Pal.Adult }
        $it.Tag = $m
        [void]$lv.Items.Add($it)
        if ($keep -and $keep.ModId -eq $m.ModId) { $it.Selected = $true }
    }
    $lv.EndUpdate()
    if ($lv.SelectedItems.Count) { $lv.SelectedItems[0].EnsureVisible() }
    $script:SelectTimer.Stop()   # same mod as before: no need to reload its details
    $hidden = @($script:AllMods | Where-Object { $_.Adult }).Count
    $script:CountLabel.Text = "$($mods.Count) of $($script:AllMods.Count) shown" + $(if (-not $adult -and $hidden) { ", $hidden adult hidden" } else { '' })
}

function Get-SelectedMod { if ($script:ModList.SelectedItems.Count) { return $script:ModList.SelectedItems[0].Tag } return $null }
function Get-SelectedFile { if ($script:FileList.SelectedItems.Count) { return $script:FileList.SelectedItems[0].Tag } return $null }

function Show-ModDetails {
    $m = Get-SelectedMod
    if (-not $m) { return }
    $script:CurrentMod = $m   # the details panel (and Install) follow this, even if a search hides the row
    $script:ModTitle.Text = "$($m.Name)   v$($m.Version)   by $($m.Author)"
    # summary, then the full description from the mod page (TextBox needs CRLF for line breaks)
    $text = $m.Summary
    if ($m.Description) { $text += "`n`n" + ('-' * 40) + "`n`n" + $m.Description }
    $script:ModSummary.Text = ConvertTo-CrLf $text
    $script:ModSummary.SelectionStart = 0; $script:ModSummary.ScrollToCaret()
    $script:ModLink.Text = 'Open mod page on Nexus'
    $script:ModLink.Tag = (Get-NexusModPageUrl $m.ModId)
    $script:Picture.Image = $null
    if ($m.Thumbnail) {
        [Windows.Forms.Application]::DoEvents()
        try { $script:Picture.Image = Get-PmpImage $m.Thumbnail } catch { $script:Picture.Image = $null }
    }
    if (-not $script:FilesCache.ContainsKey($m.ModId)) {
        $script:FileList.Items.Clear(); $script:FileDesc.Text = ''
        Invoke-Busy "Loading files for $($m.Name)..." {
            $script:FilesCache[$m.ModId] = Get-NexusModFiles $m.ModId (Get-PmpApiKey)
            Set-Status "$($m.Name): $($script:FilesCache[$m.ModId].Count) file(s)."
        }
    }
    Update-FileList
}

function Update-FileList {
    $m = $script:CurrentMod
    $lv = $script:FileList
    $lv.BeginUpdate(); $lv.Items.Clear(); $lv.Groups.Clear()
    $script:FileDesc.Text = ''
    if ($m -and $script:FilesCache.ContainsKey($m.ModId)) {
        $groups = @{}
        foreach ($f in $script:FilesCache[$m.ModId]) {
            if ($f.IsOld -and -not $script:OldCheck.Checked) { continue }
            if (-not $groups.ContainsKey($f.CategoryLabel)) {
                $groups[$f.CategoryLabel] = New-Object Windows.Forms.ListViewGroup($f.CategoryLabel, "$($f.CategoryLabel) files")
                [void]$lv.Groups.Add($groups[$f.CategoryLabel])
            }
            $it = New-Object Windows.Forms.ListViewItem($f.Name, $groups[$f.CategoryLabel])
            [void]$it.SubItems.Add($f.Version)
            [void]$it.SubItems.Add($f.CategoryLabel)
            [void]$it.SubItems.Add((Format-PmpSize $f.Size))
            [void]$it.SubItems.Add($(if ($f.Date) { $f.Date.ToString('yyyy-MM-dd') } else { '' }))
            $it.Tag = $f
            [void]$lv.Items.Add($it)
        }
        if ($lv.Items.Count) { $lv.Items[0].Selected = $true }
    }
    $lv.EndUpdate()
}

function Start-NexusInstall {
    $m = $script:CurrentMod; $f = Get-SelectedFile
    if (-not $m -or -not $f) { [void](Show-Msg 'Select a mod and one of its files first.'); return }
    Start-NexusFileInstall $m.ModId $f @{ Name = $m.Name; Version = $f.Version; ModId = $m.ModId; FileId = $f.FileId; FileTitle = $f.Name }
}

# Premium: download now. Free: open the file's page; the nxm:// link from 'Mod Manager Download' finishes the install.
function Start-NexusFileInstall([int]$ModId, $File, [hashtable]$Info) {
    if (-not (Assert-GameFolder)) { return }
    $key = Get-ApiKeyOrAsk
    if (-not $key) { return }
    if ($script:Config.IsPremium) {
        Invoke-Busy "Requesting download link for $($File.Name)..." {
            $uri = Get-NexusDownloadUri $ModId $File.FileId $key
            Install-FromUri $uri $Info
        }
        return
    }
    if (-not (Request-HandlerRegistration)) {
        [void](Show-Msg ("Without the nxm:// handler you can still download the file manually from Nexus " +
            "and use 'Install from file...' on the Installed tab."))
        return
    }
    $script:Pending = $Info.Clone()
    Start-Process (Get-NexusFilePageUrl $ModId $File.FileId)
    Set-Status "Waiting for Nexus: click 'Slow download' (Mod Manager Download) in your browser for $($File.Name)..."
}

function Install-FromUri([string]$Uri, [hashtable]$Info) {
    $script:Progress.Value = 0; $script:Progress.Visible = $true
    Set-Status "Downloading $($Info.Name)..."
    $file = Invoke-PmpDownload -Uri $Uri -OutDir (Join-Path $script:PmpDataDir 'downloads') -Progress {
        param($done, $total)
        if ($total -gt 0) { $script:Progress.Value = [int][Math]::Min(100, 100 * $done / $total) }
        $script:StatusLabel.Text = "Downloading $($Info.Name)... $(Format-PmpSize $done)" + $(if ($total -gt 0) { " / $(Format-PmpSize $total)" } else { '' })
        [Windows.Forms.Application]::DoEvents()
    }
    $script:Progress.Visible = $false
    $Info.FileName = [IO.Path]::GetFileName($file)
    Show-InstallPreview $file $Info
}

# Called for every nxm:// link that reaches this app (startup argument or queued by a second instance).
function Invoke-NxmLink([string]$Text) {
    if ($Text -eq 'show') { Show-Window; return }
    $l = ConvertFrom-NxmLink $Text
    if ($l.Domain -ne $script:PmpGameDomain) {
        try { Invoke-PreviousNxmHandler $script:Config $Text; Set-Status "Forwarded nxm link for '$($l.Domain)' to the previous handler." } catch { Show-Error $_ }
        return
    }
    Show-Window
    if (-not $l.Valid) { [void](Show-Msg "This nxm link type is not supported (only single mod files):`n$Text" 'Warning'); return }
    if ($l.Expires -and [int64]$l.Expires -lt [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) {
        [void](Show-Msg 'This Nexus download link has expired. Click the download button on Nexus again.' 'Warning'); return
    }
    if (-not (Assert-GameFolder)) { return }
    $key = Get-ApiKeyOrAsk
    if (-not $key) { return }
    Invoke-Busy "Requesting download link for mod $($l.ModId)..." {
        $info = $null
        if ($script:Pending -and $script:Pending.ModId -eq $l.ModId -and $script:Pending.FileId -eq $l.FileId) { $info = $script:Pending.Clone() }
        if (-not $info) {
            $m = $script:AllMods | Where-Object { $_.ModId -eq $l.ModId } | Select-Object -First 1
            if (-not $m) { $m = Get-NexusModInfo $l.ModId $key }
            $ver = $m.Version; $title = ''
            if ($script:FilesCache.ContainsKey($l.ModId)) {
                $f = $script:FilesCache[$l.ModId] | Where-Object { $_.FileId -eq $l.FileId } | Select-Object -First 1
                if ($f) { $ver = $f.Version; $title = $f.Name }
            }
            $info = @{ Name = $m.Name; Version = $ver; ModId = $l.ModId; FileId = $l.FileId; FileTitle = $title }
        }
        $script:Pending = $null
        $uri = Get-NexusDownloadUri $l.ModId $l.FileId $key $l.Key $l.Expires
        Install-FromUri $uri $info
    }
}

# ---------------------------------------------------------------- install preview

function Get-TargetText([string]$Dest, [string]$Name) {
    $base = Get-PmpDestinationBase '<game>' $Dest
    if (-not $base) { return '(not installed)' }
    if ($Dest -eq 'BepInEx plugins' -and $Name -ieq 'plugins') { return "$base\ (merged)" }
    return (Join-Path $base $Name)
}

function Get-OverlapText($Item) {
    $names = Get-PmpPlanItemOverlaps $script:Config.GamePath $Item $script:PreviewManifest
    if ($names.Count) { return ($names -join ', ') }
    return ''
}

function Show-PreviewDialog($Plan, [hashtable]$Info) {
    $dlg = New-Ctl Form @{ Text = 'Install preview'; Size = (New-Object Drawing.Size(1040, 500)); StartPosition = 'CenterParent'
        MinimizeBox = $false; Font = $script:Form.Font; MinimumSize = (New-Object Drawing.Size(600, 320)) }
    Enable-WrapLabels $dlg
    $t = New-Table 2 @('34', 'auto', '*', '42')
    [void]$t.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
    [void]$t.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
    $nameBox = New-Ctl TextBox @{ Dock = 'Fill'; Text = $Info.Name }
    $loaderNote = if ($script:PreviewLoader -eq 'BepInEx') { 'DLLs default to BepInEx\plugins (BepInEx build).' } else { 'DLLs default to Mods (MelonLoader build).' }
    $help = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(1000, 0)); Margin = (New-Object Windows.Forms.Padding(3, 3, 3, 6))
        Text = ("Choose where each item goes. <game> = $($script:Config.GamePath)   $loaderNote`n" +
            "Folders named Mods / UserData / UserLibs / Plugins / BepInEx are merged into the game folder. Files that would be overwritten are backed up and restored on uninstall; " +
            "files another installed mod also uses can be switched later under Installed > Check conflicts.") }
    $grid = New-Ctl DataGridView @{ Dock = 'Fill'; AllowUserToAddRows = $false; AllowUserToDeleteRows = $false; RowHeadersVisible = $false
        SelectionMode = 'CellSelect'; AutoSizeColumnsMode = 'Fill'; BackgroundColor = [Drawing.SystemColors]::Window; EditMode = 'EditOnEnter' }
    $c1 = New-Ctl DataGridViewTextBoxColumn @{ HeaderText = 'Item'; ReadOnly = $true; FillWeight = 26 }
    $c2 = New-Ctl DataGridViewTextBoxColumn @{ HeaderText = 'Contents'; ReadOnly = $true; FillWeight = 15 }
    $c3 = New-Ctl DataGridViewComboBoxColumn @{ HeaderText = 'Destination'; FillWeight = 17; FlatStyle = 'Flat' }
    $c3.Items.AddRange([object[]]$script:PmpDestinations)
    $c4 = New-Ctl DataGridViewTextBoxColumn @{ HeaderText = 'Will be installed to'; ReadOnly = $true; FillWeight = 26 }
    $c5 = New-Ctl DataGridViewTextBoxColumn @{ HeaderText = 'Overwrites files from'; ReadOnly = $true; FillWeight = 16 }
    foreach ($c in @($c1, $c2, $c3, $c4, $c5)) { [void]$grid.Columns.Add($c) }
    $script:PreviewManifest = Get-PmpManifest
    foreach ($it in $Plan) {
        $label = if ($it.IsDir) { "[folder] $($it.Name)" } else { $it.Name }
        [void]$grid.Rows.Add($label, $it.Detail, $it.Destination, (Get-TargetText $it.Destination $it.Name), (Get-OverlapText $it))
    }
    $script:PreviewGrid = $grid; $script:PreviewPlan = $Plan
    $grid.Add_CurrentCellDirtyStateChanged({ if ($script:PreviewGrid.IsCurrentCellDirty) { $script:PreviewGrid.CommitEdit('CurrentCellChange') } })
    $grid.Add_CellValueChanged({
        param($s, $e)
        if ($e.RowIndex -ge 0 -and $e.ColumnIndex -eq 2) {
            $row = $script:PreviewGrid.Rows[$e.RowIndex]
            $item = $script:PreviewPlan[$e.RowIndex]
            $item.Destination = [string]$row.Cells[2].Value
            $row.Cells[3].Value = Get-TargetText $item.Destination $item.Name
            $row.Cells[4].Value = Get-OverlapText $item
        }
    })
    $flow = New-Flow; $flow.FlowDirection = 'RightToLeft'
    $cancel = New-Button 'Cancel' 90; $cancel.DialogResult = 'Cancel'
    $ok = New-Button 'Install' 90; $ok.DialogResult = 'OK'
    $flow.Controls.AddRange(@($cancel, $ok))
    $t.Controls.Add((New-Label 'Mod name:'), 0, 0); $t.Controls.Add($nameBox, 1, 0)
    $t.Controls.Add($help, 0, 1); $t.SetColumnSpan($help, 2)
    $t.Controls.Add($grid, 0, 2); $t.SetColumnSpan($grid, 2)
    $t.Controls.Add($flow, 0, 3); $t.SetColumnSpan($flow, 2)
    $dlg.Controls.Add($t)
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    Set-WindowTheme $dlg

    if ($script:TestMode) { $dlg.Show($script:Form); Save-Shot $dlg "preview-$($script:ThemeName)"; $dlg.Close(); return $null }
    $res = $dlg.ShowDialog($script:Form)
    $out = $null
    if ($res -eq 'OK') {
        for ($i = 0; $i -lt $Plan.Count; $i++) { $Plan[$i].Destination = [string]$grid.Rows[$i].Cells[2].Value }
        $n = $nameBox.Text.Trim()
        $out = if ($n) { $n } else { $Info.Name }
    }
    $dlg.Dispose()
    return $out
}

function Show-InstallPreview([string]$Archive, [hashtable]$Info) {
    $e = $null
    $stage = New-PmpStagingDir
    try {
        Set-Status "Extracting $([IO.Path]::GetFileName($Archive))..."
        Expand-PmpArchive $Archive $stage
        $script:PreviewLoader = Get-PmpPreferredLoader $script:Config.GamePath "$($Info.FileTitle) $([IO.Path]::GetFileName($Archive))"
        $plan = Get-PmpInstallPlan (Get-PmpContentRoot $stage) $script:PreviewLoader
        if ($plan.Count -eq 0) { throw 'The archive is empty.' }
        Set-Status 'Choose where each item goes.'
        $name = Show-PreviewDialog $plan $Info
        if (-not $name) { Set-Status 'Install cancelled.'; return }
        $Info.Name = $name
        if ($Info.Replaces) {
            # an update: the old version is removed after the new one is in (below), so a failed install keeps it
        } elseif ($Info.ModId) {
            $man = Get-PmpManifest
            $old = @($man | Where-Object { $_.ModId -eq $Info.ModId })
            if ($old.Count) {
                $ans = Show-Msg ("'$($old[0].Name)' v$($old[0].Version) is already installed.`n`n" +
                    "Yes = uninstall the old version first (recommended)`nNo = install alongside it`nCancel = stop") 'Question' 'YesNoCancel'
                if ($ans -eq 'Cancel') { Set-Status 'Install cancelled.'; return }
                if ($ans -eq 'Yes') { foreach ($o in $old) { [void](Uninstall-PmpMod $script:Config.GamePath $o.Id) } }
            }
        }
        $e = Install-PmpMod $script:Config.GamePath $plan $Info
        if ($Info.Replaces) {
            # files both versions share stay (now the new copy); files only the old version had are removed,
            # and what the old version had backed up is handed to the new one
            foreach ($oid in @($Info.Replaces)) {
                $curMan = Get-PmpManifest
                if ($curMan | Where-Object { $_.Id -eq $oid }) { [void](Uninstall-PmpMod $script:Config.GamePath $oid) }
                $script:ModUpdates.Remove([string]$oid)
            }
            $curMan = Get-PmpManifest
            $e = $curMan | Where-Object { $_.Id -eq $e.Id } | Select-Object -First 1
        }
        if ($Info.KeepDisabled) { [void](Set-PmpModEnabled $script:Config.GamePath $e.Id $false) }
        Update-InstalledList
        Select-Tab 'Installed'
        $verb = if ($Info.Replaces) { 'Updated' } else { 'Installed' }
        $note = if ($Info.KeepDisabled) { ' It stays disabled, as before.' } else { '' }
        Set-Status "$verb $($e.Name): $(@($e.Files).Count) file(s), $(@($e.Backups).Count) backed up.$note"
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($e) { Invoke-PostInstallChecks $e }
}

# ---------------------------------------------------------------- mod updates

$script:ModUpdates = @{}

function Get-UpdateText($Entry, $U) {
    if (-not [int]$Entry.ModId) { return '' }
    if (-not $U) { return '' }
    switch ($U.State) {
        'Update'     { if ($U.File -and $U.File.Version) { return "v$($U.File.Version) available" } elseif ($U.NexusVersion) { return "v$($U.NexusVersion) available" } else { return 'available' } }
        'Current'    { return 'up to date' }
        'NotChecked' { return '?' }
        default      { return '-' }
    }
}

# Compares installed mods with the saved Nexus mod list (and, for mods that changed, their file lists).
# Runs after the mod list loads (when turned on in Settings) and from 'Check for updates'.
function Invoke-UpdateCheck([switch]$Manual) {
    if (-not $Manual -and -not $script:Config.CheckModUpdates) { return }
    $man = Get-PmpManifest
    if (-not @($man | Where-Object { [int]$_.ModId }).Count) {
        $script:ModUpdates = @{}
        if ($Manual) { Set-Status 'No installed mods came from Nexus, so there is nothing to check.' }
        return
    }
    # loading the list runs the check itself when it is turned on
    if ($Manual -and -not $script:AllMods.Count) { Import-ModList; if ($script:Config.CheckModUpdates) { return } }
    $run = {
        $script:ModUpdates = Get-PmpModUpdates $man $script:AllMods (Get-PmpApiKey)
        $n = @($script:ModUpdates.Values | Where-Object { $_.State -eq 'Update' }).Count
        $later = @($script:ModUpdates.Values | Where-Object { $_.State -eq 'NotChecked' }).Count
        $msg = if ($n) { "$n mod update(s) available - see the Installed tab." } else { 'All installed Nexus mods are up to date.' }
        if ($later) { $msg += " $later not checked yet (to go easy on the Nexus API); check again later." }
        Update-InstalledList
        if ($Manual -or $n) { Set-Status $msg }
    }
    if ($Manual) { Invoke-Busy 'Checking installed mods for updates...' $run } else { & $run }
}

# Installs the newer file of the selected mod. The old version is removed first and a disabled mod stays disabled.
function Invoke-ModUpdate {
    $e = Get-SelectedInstalled; if (-not $e) { return }
    $u = $script:ModUpdates[[string]$e.Id]
    if (-not $u -or $u.State -ne 'Update') { return }
    if (-not $u.File) {
        # Nexus lists a newer version but no file matched: let the user pick on the Browse tab
        Select-BrowseMod ([int]$e.ModId)
        Set-Status "Pick the new file of $($e.Name) and click Install. The old version is replaced."
        return
    }
    $m = $script:AllMods | Where-Object { $_.ModId -eq [int]$e.ModId } | Select-Object -First 1
    $name = [string]$e.Name
    Start-NexusFileInstall ([int]$e.ModId) $u.File @{ Name = $name; Version = $u.File.Version; ModId = [int]$e.ModId; FileId = $u.File.FileId; FileTitle = $u.File.Name
        Replaces = @([string]$e.Id); KeepDisabled = (-not $e.Enabled); ModName = $(if ($m) { $m.Name } else { $name }) }
}

# Program update: by hand from Settings, or once a day at startup. Off (placeholder) while the releases are not public.
function Invoke-AppUpdateCheck([switch]$Manual) {
    if (-not $Manual) {
        if (-not $script:PmpAppUpdateEnabled -or -not $script:Config.CheckAppUpdates) { return }
        if (([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - [int64]$script:Config.AppUpdateCheckedAt) -lt 86400) { return }
    }
    $r = Get-PmpAppUpdate
    if ($script:PmpAppUpdateEnabled) { $script:Config.AppUpdateCheckedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); Save-PmpConfig $script:Config }
    if ($script:Set -and $script:Set.AppStatus) { $script:Set.AppStatus.Text = $r.Message; if ($r.Url) { $script:Set.AppPage.Tag = $r.Url } }
    if ($r.Available) {
        if ((Show-Msg "$($r.Message)`n`nOpen the release page to download it?" 'Information' 'YesNo') -eq 'Yes') { Start-Process $r.Url }
    } elseif ($Manual) { Set-Status $r.Message }
}

# ---------------------------------------------------------------- Refresh install folder (mods installed by hand)

function Invoke-RefreshInstallFolder {
    if (-not (Assert-GameFolder)) { return }
    $r = Find-PmpUntrackedMods $script:Config.GamePath $script:AllMods
    if (-not $r.Found.Count -and -not $r.Missing.Count) {
        Update-InstalledList
        Set-Status 'The installed list matches the game folder: no mods installed by hand, nothing missing.'
        if (-not $script:TestMode) { [void](Show-Msg 'Every mod in the game folder is already in the list, and nothing in the list is missing.') }
        return
    }
    $dlg = New-Dialog 'Refresh install folder' 900 600
    $t = New-Table 1 @('auto', '*', 'auto', '150', '42')
    $intro = New-Note ("Mods found in the loader folders ($($script:PmpScanDirs -join ', ')) that are not in the list yet. " +
        'Ticked ones are added; nothing in the game folder is changed. A mod matched to Nexus gets update checks and requirements. ' +
        'Its settings in UserData are not included.') 860
    $lv = New-Ctl ListView @{ Dock = 'Fill'; View = 'Details'; CheckBoxes = $true; FullRowSelect = $true; GridLines = $true; Tag = 'grid' }
    Add-Columns $lv @('Mod', 220, 'Version', 90, 'Loader', 95, 'Found in', 130, 'Files', 50, 'Nexus match', 240)
    foreach ($f in $r.Found) {
        $it = New-Object Windows.Forms.ListViewItem([string]$f.Name)
        foreach ($v in @($f.Version, $f.Loader, $f.Where, [string]@($f.Files).Count, $(if ($f.Match) { "#$($f.Match.ModId) $($f.Match.Name)" } else { '-' }))) { [void]$it.SubItems.Add([string]$v) }
        if (-not $f.Enabled) { $it.ForeColor = [Drawing.Color]::Gray; $it.SubItems[0].Text += ' (disabled)' }
        $it.Checked = $true; $it.Tag = $f
        [void]$lv.Items.Add($it)
    }
    $missNote = New-Note ("In the list, but none of their files are in the game folder any more (deleted by hand?). " +
        'Ticked ones are removed from the list; files they had replaced are put back from the backups.') 860
    $mv = New-Ctl ListView @{ Dock = 'Fill'; View = 'Details'; CheckBoxes = $true; FullRowSelect = $true; GridLines = $true; Tag = 'grid' }
    Add-Columns $mv @('Mod', 300, 'Version', 90, 'Files', 60, 'Installed', 140)
    foreach ($e in $r.Missing) {
        $it = New-Object Windows.Forms.ListViewItem([string]$e.Name)
        foreach ($v in @($e.Version, [string]@($e.Files).Count, $e.InstalledAt)) { [void]$it.SubItems.Add([string]$v) }
        $it.Tag = $e
        [void]$mv.Items.Add($it)
    }
    if (-not $r.Found.Count) { $intro.Text = 'No mods installed by hand were found.' }
    if (-not $r.Missing.Count) { $missNote.Text = 'Nothing in the list is missing from the game folder.' }
    $flow = New-Flow; $flow.FlowDirection = 'RightToLeft'
    $cancel = New-Button 'Cancel' 90; $cancel.DialogResult = 'Cancel'
    $ok = New-Button 'Apply' 90; $ok.DialogResult = 'OK'
    $flow.Controls.AddRange(@($cancel, $ok))
    $t.Controls.Add($intro, 0, 0); $t.Controls.Add($lv, 0, 1); $t.Controls.Add($missNote, 0, 2); $t.Controls.Add($mv, 0, 3); $t.Controls.Add($flow, 0, 4)
    $t.Padding = New-Object Windows.Forms.Padding(10, 6, 10, 0)
    $dlg.Controls.Add($t)
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    Set-WindowTheme $dlg
    if ($script:TestMode) {
        Write-TestLog "refresh install folder: found $($r.Found.Count) ($((@($r.Found | ForEach-Object { $_.Name })) -join ', ')), missing $($r.Missing.Count)"
        $dlg.Show($script:Form); Save-Shot $dlg "refresh-$($script:ThemeName)"; $dlg.Close(); $dlg.Dispose(); return
    }
    $res = $dlg.ShowDialog($script:Form)
    $add = @($lv.CheckedItems | ForEach-Object { $_.Tag })
    $drop = @($mv.CheckedItems | ForEach-Object { $_.Tag })
    $dlg.Dispose()
    if ($res -ne 'OK') { return }
    $added = @(); $dropped = 0
    try {
        if ($add.Count) { $added = @(Add-PmpFoundMods $add) }
        foreach ($e in $drop) { [void](Uninstall-PmpMod $script:Config.GamePath $e.Id); $dropped++ }
    } catch { Show-Error $_ }
    Update-InstalledList
    $msg = "Added $($added.Count) mod(s) installed by hand"
    if ($dropped) { $msg += ", removed $dropped missing mod(s) from the list" }
    Set-Status "$msg."
    if (@($added | Where-Object { [int]$_.ModId }).Count) { Invoke-UpdateCheck }
}

# ---------------------------------------------------------------- Mod settings (config editor)

# Pages: one per MelonLoader category, one per BepInEx config file, one per other UserData config file.
function Get-ConfigPages {
    $pages = New-Object System.Collections.ArrayList
    foreach ($f in (Get-PmpConfigFiles $script:Config.GamePath)) {
        if ($f.Kind -eq 'Text') { [void]$pages.Add(@{ File = $f; Section = $null; Title = "$($f.Title)   (file)" }); continue }
        $settings = $null
        try { $settings = Read-PmpConfigSettings $f.Path $f.Kind } catch { [void]$pages.Add(@{ File = @{ Kind = 'Text'; Path = $f.Path; Rel = $f.Rel; Title = $f.Title }; Section = $null; Title = "$($f.Title)   (file)" }); continue }
        if ($f.Kind -eq 'Melon') {
            foreach ($sec in @($settings | ForEach-Object { $_.Section } | Select-Object -Unique)) {
                if ($sec -in @('MelonLoader', 'Loader')) { $t = "$sec   (MelonLoader itself)" } else { $t = "$sec   (MelonLoader)" }
                [void]$pages.Add(@{ File = $f; Section = $sec; Title = $t })
            }
        } else {
            [void]$pages.Add(@{ File = $f; Section = $null; Title = "$($f.Title)   (BepInEx)" })
        }
    }
    return , $pages
}

function Get-ConfigChanges {
    $c = $script:Cfg; $out = @{}
    if (-not $c -or -not $c.Page -or $c.Page.File.Kind -eq 'Text') { return $out }
    foreach ($ln in $c.Controls.Keys) {
        $ctl = $c.Controls[$ln]
        $v = if ($ctl -is [Windows.Forms.CheckBox]) { $(if ($ctl.Checked) { 'true' } else { 'false' }) } else { [string]$ctl.Text }
        if ($v -cne [string]$c.Original[$ln]) { $out[$ln] = $v }
    }
    return $out
}

function Test-ConfigDirty {
    $c = $script:Cfg
    if (-not $c -or -not $c.Page) { return $false }
    if ($c.Page.File.Kind -eq 'Text') { return ($c.TextBox -and $c.TextBox.Text -cne $c.OriginalText) }
    return ((Get-ConfigChanges).Count -gt 0)
}

# Save, discard or stay when leaving a page with unsaved changes. Returns $false to stay.
function Confirm-ConfigLeave {
    if (-not (Test-ConfigDirty)) { return $true }
    $a = Show-Msg "Save the changes to '$($script:Cfg.Page.Title.Trim())'?" 'Question' 'YesNoCancel'
    if ($a -eq 'Cancel') { return $false }
    if ($a -eq 'Yes') { return (Save-ConfigPage) }
    return $true
}

function New-ConfigSettingRow($S) {
    $row = New-Ctl FlowLayoutPanel @{ AutoSize = $true; WrapContents = $false; Margin = (New-Object Windows.Forms.Padding(0, 6, 0, 0)) }
    $name = New-Ctl Label @{ Text = $S.Key; AutoSize = $false; Width = 240; Height = 24; TextAlign = 'MiddleLeft'; AutoEllipsis = $true
        Font = (New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)) }
    switch ($S.Type) {
        'Bool' { $ctl = New-Ctl CheckBox @{ Checked = ($S.Value -match '^(?i)true$'); Text = ''; AutoSize = $true; Margin = (New-Object Windows.Forms.Padding(3, 5, 3, 3)) } }
        'Enum' {
            $ctl = New-Ctl ComboBox @{ DropDownStyle = 'DropDownList'; Width = 260 }
            $ctl.Items.AddRange([object[]]@($S.Allowed))
            if ($ctl.Items -notcontains $S.Value) { [void]$ctl.Items.Add($S.Value) }
            $ctl.SelectedItem = $S.Value
        }
        default { $ctl = New-Ctl TextBox @{ Text = $S.Value; Width = $(if ($S.Type -in @('Int', 'Float')) { 140 } else { 380 }) } }
    }
    $row.Controls.AddRange(@($name, $ctl))
    if ($S.Type -in @('Int', 'Float') -and $S.Min) { $row.Controls.Add((New-Note "$($S.Min) to $($S.Max)" 160)) }
    if ($null -ne $S.Default -and $S.Default -ne '') {
        $def = New-Button 'Default'
        $def.Tag = @{ Ctl = $ctl; Value = [string]$S.Default }
        $def.Add_Click({ $t = $this.Tag; if ($t.Ctl -is [Windows.Forms.CheckBox]) { $t.Ctl.Checked = ($t.Value -match '^(?i)true$') } else { $t.Ctl.Text = $t.Value } })
        $row.Controls.Add($def)
    }
    $tip = "$($S.Key)" + $(if ($S.Default) { "`nDefault: $($S.Default)" } else { '' })
    $script:Cfg.Tip.SetToolTip($name, $tip)
    return @{ Row = $row; Control = $ctl }
}

function Show-ConfigPage($Page) {
    $c = $script:Cfg
    $c.Page = $Page; $c.Controls = @{}; $c.Original = @{}; $c.TextBox = $null
    $panel = $c.Panel
    $panel.SuspendLayout()
    foreach ($old in @($panel.Controls)) { $old.Dispose() }
    $panel.Controls.Clear()
    $f = $Page.File
    $c.PathLabel.Text = "$($f.Rel)" + $(if ($Page.Section) { "   [$($Page.Section)]" } else { '' })
    if ($f.Kind -eq 'Text') {
        $tb = New-Ctl TextBox @{ Multiline = $true; ScrollBars = 'Both'; WordWrap = $false; AcceptsTab = $true; Font = (New-Object Drawing.Font('Consolas', 9.5))
            Width = [Math]::Max(400, $panel.ClientSize.Width - 30); Height = [Math]::Max(300, $panel.ClientSize.Height - 20) }
        $tb.Text = ConvertTo-CrLf ([IO.File]::ReadAllText($f.Path))
        $c.TextBox = $tb; $c.OriginalText = $tb.Text
        $panel.Controls.Add($tb)
    } else {
        $settings = Read-PmpConfigSettings $f.Path $f.Kind
        $c.Settings = $settings
        $shown = @($settings | Where-Object { -not $Page.Section -or $_.Section -eq $Page.Section })
        $lastSec = $null
        foreach ($s in $shown) {
            if (-not $Page.Section -and $s.Section -ne $lastSec) { $panel.Controls.Add((New-Header $s.Section)); $lastSec = $s.Section }
            $r = New-ConfigSettingRow $s
            $panel.Controls.Add($r.Row)
            if ($s.Description) { $panel.Controls.Add((New-Note $s.Description 640)) }
            $c.Controls[[string]$s.Line] = $r.Control
            $c.Original[[string]$s.Line] = if ($s.Type -eq 'Bool') { $(if ($s.Value -match '^(?i)true$') { 'true' } else { 'false' }) } else { [string]$s.Value }
        }
        if (-not $shown.Count) { $panel.Controls.Add((New-Note 'This file has no settings yet.')) }
    }
    Set-ControlTheme $panel
    $panel.ResumeLayout()
    $panel.AutoScrollPosition = New-Object Drawing.Point(0, 0)
}

# Returns $true when saved (or nothing to save).
function Save-ConfigPage {
    $c = $script:Cfg
    if (-not $c.Page) { return $true }
    if (-not (Test-ConfigDirty)) { Set-Status 'No changes to save.'; return $true }
    if (Test-PmpGameRunning) {
        $a = Show-Msg ("The Precinct is running. MelonLoader and BepInEx write their settings files back when the game closes, " +
            "which would undo these changes.`n`nClose the game first, then save. Save anyway?") 'Warning' 'YesNo'
        if ($a -ne 'Yes') { return $false }
    }
    try {
        $f = $c.Page.File
        if ($f.Kind -eq 'Text') { $bk = Save-PmpConfigText $f.Path ($c.TextBox.Text -replace "`r`n", "`n") }
        else { $bk = Save-PmpConfigSettings $f.Path $c.Settings (Get-ConfigChanges) }
        Set-Status "Saved $($f.Rel). The old file was backed up to $bk"
        Show-ConfigPage $c.Page
        return $true
    } catch { Show-Error $_; return $false }
}

# Focus: a mod name; the first page whose name matches it is opened.
function Show-ModConfigDialog([string]$Focus) {
    if (-not $script:TestMode -and -not (Assert-GameFolder)) { return }
    $dlg = New-Dialog 'Mod settings' 1040 700
    $script:Cfg = @{ Page = $null; Tip = (New-Object Windows.Forms.ToolTip) }
    $c = $script:Cfg
    $split = New-Ctl SplitContainer @{ Dock = 'Fill'; FixedPanel = 'Panel1'; SplitterWidth = 6 }
    $left = New-Table 1 @('auto', '*')
    $left.Controls.Add((New-Note 'Settings found in the game folder. A mod only has some after it ran once.' 290), 0, 0)
    $c.List = New-Ctl ListBox @{ Dock = 'Fill'; IntegralHeight = $false; BorderStyle = 'FixedSingle' }
    $left.Controls.Add($c.List, 0, 1)
    $split.Panel1.Controls.Add($left)
    $right = New-Table 1 @('auto', 'auto', '*', '42')
    $c.PathLabel = New-Ctl Label @{ AutoSize = $true; Font = (New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)); Margin = (New-Object Windows.Forms.Padding(3, 4, 3, 2)) }
    $c.Warn = New-Note '' 700
    $c.Panel = New-Ctl FlowLayoutPanel @{ Dock = 'Fill'; FlowDirection = 'TopDown'; WrapContents = $false; AutoScroll = $true; Padding = (New-Object Windows.Forms.Padding(6, 0, 6, 6)) }
    $bar = New-Flow
    $save = New-Button 'Save' 90; $reload = New-Button 'Undo changes'; $openFile = New-Button 'Open file'; $openBk = New-Button 'Open backups'
    $close = New-Button 'Close' 90; $close.DialogResult = 'Cancel'
    $bar.Controls.AddRange(@($save, $reload, $openFile, $openBk, $close))
    $right.Controls.Add($c.PathLabel, 0, 0); $right.Controls.Add($c.Warn, 0, 1); $right.Controls.Add($c.Panel, 0, 2); $right.Controls.Add($bar, 0, 3)
    $split.Panel2.Controls.Add($right)
    $dlg.Controls.Add($split)
    $dlg.CancelButton = $close
    $c.Warn.Text = 'Settings are read when the game starts. Close The Precinct before saving: the loaders write these files back when it closes.'

    $c.Pages = Get-ConfigPages
    foreach ($p in $c.Pages) { [void]$c.List.Items.Add($p.Title) }
    if (-not $c.Pages.Count) {
        $c.PathLabel.Text = 'No mod settings found'
        $c.Panel.Controls.Add((New-Note ("Nothing in UserData\MelonPreferences.cfg, BepInEx\config or UserData yet. Mods create their settings " +
            'the first time the game runs with them installed: start The Precinct once, close it, then come back here.') 640))
        foreach ($b in @($save, $reload, $openFile)) { $b.Enabled = $false }
    }
    $c.List.Add_SelectedIndexChanged({
        $c = $script:Cfg
        $i = $c.List.SelectedIndex
        if ($i -lt 0 -or ($c.Page -and $c.Pages[$i] -eq $c.Page)) { return }
        if (-not (Confirm-ConfigLeave)) { $c.List.SelectedIndex = [array]::IndexOf(@($c.Pages), $c.Page); return }
        try { Show-ConfigPage $c.Pages[$i] } catch { Show-Error $_ }
    })
    $save.Add_Click({ [void](Save-ConfigPage) })
    $reload.Add_Click({ if ($script:Cfg.Page) { Show-ConfigPage $script:Cfg.Page; Set-Status 'Changes undone (the file was read again).' } })
    $openFile.Add_Click({ if ($script:Cfg.Page) { Start-Process notepad.exe $script:Cfg.Page.File.Path } })
    $openBk.Add_Click({ $d = Get-PmpConfigBackupDir; New-Item -ItemType Directory -Force -Path $d | Out-Null; Start-Process explorer.exe $d })
    $dlg.Add_FormClosing({ param($s, $e) if (-not (Confirm-ConfigLeave)) { $e.Cancel = $true } })
    $c.Split = $split
    $dlg.Add_Shown({ try { $script:Cfg.Split.SplitterDistance = 300 } catch { } })

    if ($c.Pages.Count) {
        $idx = 0
        if ($Focus) {
            $fk = Get-PmpNameKey $Focus
            for ($i = 0; $i -lt $c.Pages.Count; $i++) {
                $pk = Get-PmpNameKey $(if ($c.Pages[$i].Section) { $c.Pages[$i].Section } else { [IO.Path]::GetFileNameWithoutExtension($c.Pages[$i].File.Path) })
                if ($fk -and $pk -and ($pk.Contains($fk) -or $fk.Contains($pk))) { $idx = $i; break }
            }
        }
        $c.List.SelectedIndex = $idx
    }
    if ($script:TestMode) { Write-TestLog "mod settings: $($c.Pages.Count) page(s): $(@($c.Pages | ForEach-Object { $_.Title.Trim() }) -join '; ')" }
    [void](Show-DialogOrShot $dlg 'modsettings')
    $script:Cfg = $null
}

# ---------------------------------------------------------------- Installed tab

function Get-SelectedInstalled { if ($script:InstList.SelectedItems.Count) { return $script:InstList.SelectedItems[0].Tag } return $null }

function Update-InstalledList {
    $sel = Get-SelectedInstalled
    $lv = $script:InstList
    $lv.BeginUpdate(); $lv.Items.Clear()
    foreach ($e in (Get-PmpManifest)) {
        $it = New-Object Windows.Forms.ListViewItem([string]$e.Name)
        [void]$it.SubItems.Add([string]$e.Version)
        $u = $script:ModUpdates[[string]$e.Id]
        [void]$it.SubItems.Add((Get-UpdateText $e $u))
        $dlls = Get-PmpDllCount $e
        $status = if ($dlls -eq 0) { 'Active (no DLLs)' } elseif ($e.Enabled) { 'Enabled' } else { 'Disabled' }
        [void]$it.SubItems.Add($status)
        $ld = Get-PmpEntryLoader $e
        [void]$it.SubItems.Add($(if ($ld) { $ld } else { '-' }))
        [void]$it.SubItems.Add([string]@($e.Files).Count)
        [void]$it.SubItems.Add($(if ($e.ModId) { "#$($e.ModId)" } else { 'manual' }))
        [void]$it.SubItems.Add([string]$e.InstalledAt)
        if (-not $e.Enabled) { $it.ForeColor = [Drawing.Color]::Gray }
        if ($u -and $u.State -eq 'Update') { $it.ForeColor = [Drawing.Color]::FromArgb(224, 128, 0); $it.Font = New-Object Drawing.Font($lv.Font, [Drawing.FontStyle]::Bold) }
        $it.Tag = $e
        [void]$lv.Items.Add($it)
        if ($sel -and $sel.Id -eq $e.Id) { $it.Selected = $true }
    }
    $lv.EndUpdate()
    $nUpd = @($script:ModUpdates.Values | Where-Object { $_.State -eq 'Update' }).Count
    $script:TabButtons['Installed'].Text = "Installed ($($lv.Items.Count))" + $(if ($nUpd) { " - $nUpd update(s)" } else { '' })
    Update-InstalledDetails
}

function Update-InstalledDetails {
    $e = Get-SelectedInstalled
    $script:ToggleButton.Enabled = [bool]$e
    $script:UninstallButton.Enabled = [bool]$e
    $u = if ($e) { $script:ModUpdates[[string]$e.Id] } else { $null }
    $script:UpdateButton.Enabled = [bool]($u -and $u.State -eq 'Update')
    if (-not $e) { $script:InstFiles.Text = ''; $script:ToggleButton.Text = 'Disable'; return }
    $script:ToggleButton.Text = if ($e.Enabled) { 'Disable' } else { 'Enable' }
    $g = $script:Config.GamePath
    $lines = @("Installed from: $($e.FileName)")
    if ($u -and $u.Note) { $lines += "Update check: $($u.Note)" }
    elseif ($u -and $u.State -eq 'Current') { $lines += "Update check: up to date (Nexus: v$($u.NexusVersion))" }
    $lines += ''
    foreach ($f in @($e.Files)) {
        $p = Join-Path $g $f
        $state = if (Test-Path -LiteralPath $p) { '' } elseif (Test-Path -LiteralPath "$p.disabled") { '   [disabled]' } else { '   [missing]' }
        $lines += "$f$state"
    }
    if (@($e.Backups).Count) { $lines += ''; $lines += 'Backed up (restored on uninstall):'; foreach ($b in @($e.Backups)) { $lines += "  $($b.Path)" } }
    $script:InstFiles.Text = $lines -join "`r`n"
}

function Invoke-Toggle {
    $e = Get-SelectedInstalled; if (-not $e) { return }
    if ((Get-PmpDllCount $e) -eq 0) { [void](Show-Msg "'$($e.Name)' installed no .dll files, so there is nothing to disable. Uninstall it instead."); return }
    try {
        $n = Set-PmpModEnabled $script:Config.GamePath $e.Id (-not $e.Enabled)
        Set-Status ("{0} {1} ({2} file(s) renamed)." -f $e.Name, $(if ($e.Enabled) { 'disabled' } else { 'enabled' }), $n)
    } catch { Show-Error $_ }
    Update-InstalledList
}

function Invoke-Uninstall {
    $e = Get-SelectedInstalled; if (-not $e) { return }
    $ans = Show-Msg "Uninstall '$($e.Name)'?`n`n$(@($e.Files).Count) file(s) will be removed and $(@($e.Backups).Count) backed-up file(s) restored." 'Question' 'YesNo'
    if ($ans -ne 'Yes') { return }
    try {
        $r = Uninstall-PmpMod $script:Config.GamePath $e.Id
        $msg = "Uninstalled $($r.Name)."
        if ($r.KeptForLaterMods) { $msg += " $($r.KeptForLaterMods) file(s) were kept because a mod installed later also uses them." }
        Set-Status $msg
    } catch { Show-Error $_ }
    Update-InstalledList
}

function Invoke-InstallFromFile {
    if (-not (Assert-GameFolder)) { return }
    $od = New-Ctl OpenFileDialog @{ Title = 'Install a mod from a downloaded file'
        Filter = 'Mod archives (*.zip;*.7z;*.rar;*.dll)|*.zip;*.7z;*.rar;*.dll|All files (*.*)|*.*'
        InitialDirectory = [Environment]::GetFolderPath('UserProfile') + '\Downloads' }
    if ($od.ShowDialog($script:Form) -ne 'OK') { return }
    $base = [IO.Path]::GetFileNameWithoutExtension($od.FileName)
    $info = @{ Name = $base; Version = ''; ModId = 0; FileId = 0; FileName = [IO.Path]::GetFileName($od.FileName) }
    # Nexus file names look like  Some Mod-12-4-1-1782230766.zip  (name-modId-version-timestamp)
    $m = [regex]::Match($base, '^(.+?)-(\d+)-([\d-]+)-(\d{9,11})$')
    if ($m.Success) {
        $info.Name = $m.Groups[1].Value.Replace('_', ' '); $info.ModId = [int]$m.Groups[2].Value; $info.Version = $m.Groups[3].Value.Replace('-', '.')
        $known = $script:AllMods | Where-Object { $_.ModId -eq $info.ModId } | Select-Object -First 1
        if ($known) { $info.Name = $known.Name }
    }
    Invoke-Busy "Opening $($info.FileName)..." { Show-InstallPreview $od.FileName $info }
}

# ---------------------------------------------------------------- shared dialog helpers

function New-Dialog([string]$Text, [int]$W, [int]$H, [bool]$Sizable = $true) {
    $d = New-Ctl Form @{ Text = $Text; Size = (New-Object Drawing.Size($W, $H)); StartPosition = 'CenterParent'; MinimizeBox = $false
        Font = $script:Form.Font; ShowInTaskbar = $false }
    if ($Sizable) { $d.MinimumSize = New-Object Drawing.Size([int]($W * 0.7), [int]($H * 0.7)) } else { $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false }
    if ($script:Form.Icon) { $d.Icon = $script:Form.Icon }
    Enable-WrapLabels $d
    return $d
}

# Shows a dialog modally; in self-test mode it is shown, captured and closed instead.
function Show-DialogOrShot($Dialog, [string]$ShotName) {
    Set-WindowTheme $Dialog
    if ($script:TestMode) { $Dialog.Show($script:Form); Save-Shot $Dialog "$ShotName-$($script:ThemeName)"; $Dialog.Close(); $Dialog.Dispose(); return 'Cancel' }
    $r = $Dialog.ShowDialog($script:Form)
    $Dialog.Dispose()
    return [string]$r
}

function New-Header([string]$Text) {
    $l = New-Ctl Label @{ Text = $Text; AutoSize = $true; Font = (New-Object Drawing.Font('Segoe UI', 10.5, [Drawing.FontStyle]::Bold)); Margin = (New-Object Windows.Forms.Padding(0, 14, 0, 4)) }
    return $l
}

function New-Note([string]$Text, [int]$Width = 580) {
    return (New-Ctl Label @{ Text = $Text; AutoSize = $true; MaximumSize = (New-Object Drawing.Size($Width, 0)); Tag = 'dim'; Margin = (New-Object Windows.Forms.Padding(0, 2, 0, 2)) })
}

function New-Link([string]$Text, [string]$Url) {
    $l = New-Ctl LinkLabel @{ Text = $Text; AutoSize = $true; Tag = $Url; Margin = (New-Object Windows.Forms.Padding(14, 2, 0, 2)) }
    $l.Add_LinkClicked({ Start-Process ([string]$this.Tag) })
    return $l
}

# ---------------------------------------------------------------- Settings

function Update-SettingsView {
    $s = $script:Set
    if (-not $s) { return }
    $key = Get-PmpApiKey
    $s.Account.Text = if (-not $key) { 'No API key saved. Browsing works without one; downloads need it.' }
        else { 'Saved key for ' + $(if ($script:Config.UserName) { $script:Config.UserName } else { '(not checked yet)' }) + $(if ($script:Config.IsPremium) { ' - Premium account' } else { ' - Free account' }) }
    $s.RemoveKey.Enabled = [bool]$key
    $h = Get-NxmHandlerInfo
    $s.Nxm.Text = if ($h.IsOurs) { 'This app handles nxm:// links.' } elseif ($h.Effective) { "nxm:// links currently open in:`n$($h.Effective)" } else { 'No program handles nxm:// links.' }
    $prev = if ($script:Config.PreviousNxmHandler) { $script:Config.PreviousNxmHandler } else { '(none)' }
    $s.Prev.Text = if ($h.IsOurs) { "Links for other games are forwarded to: $prev" } else { '' }
    $s.Prev.Visible = $h.IsOurs
    $s.Register.Enabled = -not $h.IsOurs
    $s.Unregister.Enabled = $h.IsOurs
    $script:SetLoading = $true
    $s.Portable.Checked = $script:PmpIsPortable
    $script:SetLoading = $false
    $s.Portable.Enabled = -not $script:PmpDataOverride
    $s.Rate.Text = Get-PmpRateSummary
    $s.DataDir.Text = "Data folder: $($script:PmpDataDir)" + $(if ($script:PmpDataOverride) { '   (set by PMP_DATADIR)' } else { '' })
    $l = Get-PmpLoaderInfo $script:Config.GamePath
    foreach ($n in @('MelonLoader', 'BepInEx')) {
        $x = $l.$n
        $s[$n].Text = "${n}: " + $(if ($x.Installed) { 'installed' + $(if ($x.Version) { " ($($x.Version))" } else { '' }) } else { 'not installed' })
    }
}

function Invoke-PortableToggle {
    if ($script:SetLoading) { return }
    $want = $script:Set.Portable.Checked
    $msg = if ($want) {
        "Turn on portable mode?`n`nYour settings, API key, backups and installed-mod list are copied to:`n$($script:PmpPortableDir)`n`n" +
        "The app then restarts and keeps everything in that folder. The API key only works for this Windows account - on another PC you will be asked for it again."
    } else {
        "Turn off portable mode?`n`nThe data is copied back to:`n$($script:PmpRoamingDir)`n`nThe portable folder is renamed (not deleted) and the app restarts."
    }
    if ((Show-Msg $msg 'Question' 'OKCancel') -ne 'OK') { $script:SetLoading = $true; $script:Set.Portable.Checked = -not $want; $script:SetLoading = $false; return }
    try {
        if ($want) { $r = Enable-PmpPortableMode } else { $r = Disable-PmpPortableMode }
    } catch {
        Show-Error $_
        $script:SetLoading = $true; $script:Set.Portable.Checked = -not $want; $script:SetLoading = $false
        return
    }
    $script:RestartApp = $true
    $script:SetDialog.Close()
    $script:Form.Close()
}

function Show-SettingsDialog {
    $dlg = New-Dialog 'Settings' 660 720
    $script:SetDialog = $dlg
    $outer = New-Ctl FlowLayoutPanel @{ Dock = 'Fill'; FlowDirection = 'TopDown'; WrapContents = $false; AutoScroll = $true; Padding = (New-Object Windows.Forms.Padding(16, 0, 16, 10)) }
    $s = @{}
    # account
    $s.Account = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(580, 0)); Margin = (New-Object Windows.Forms.Padding(0, 2, 0, 4)) }
    $f1 = New-Ctl FlowLayoutPanel @{ AutoSize = $true; WrapContents = $false; Margin = (New-Object Windows.Forms.Padding(0)) }
    $setKey = New-Button 'Set API key...'; $s.RemoveKey = New-Button 'Remove saved key'
    $f1.Controls.AddRange(@($setKey, $s.RemoveKey))
    # nxm
    $s.Nxm = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(580, 0)); Margin = (New-Object Windows.Forms.Padding(0, 2, 0, 2)) }
    $s.Prev = New-Note ''
    $f2 = New-Ctl FlowLayoutPanel @{ AutoSize = $true; WrapContents = $false; Margin = (New-Object Windows.Forms.Padding(0)) }
    $s.Register = New-Button 'Register this app'; $s.Unregister = New-Button 'Restore previous handler'
    $f2.Controls.AddRange(@($s.Register, $s.Unregister))
    # storage
    $s.Portable = New-Ctl CheckBox @{ Text = 'Portable mode - keep settings, API key, backups and the mod list next to the app'; AutoSize = $true; Margin = (New-Object Windows.Forms.Padding(0, 2, 0, 2)) }
    $s.DataDir = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(580, 0)); Margin = (New-Object Windows.Forms.Padding(0, 4, 0, 2)) }
    $openData = New-Button 'Open data folder'
    # loaders
    $s.MelonLoader = New-Ctl Label @{ AutoSize = $true; Margin = (New-Object Windows.Forms.Padding(0, 4, 0, 0)) }
    $s.BepInEx = New-Ctl Label @{ AutoSize = $true; Margin = (New-Object Windows.Forms.Padding(0, 8, 0, 0)) }
    $close = New-Button 'Close' 90; $close.DialogResult = 'Cancel'
    $closeRow = New-Ctl FlowLayoutPanel @{ Dock = 'Bottom'; Height = 42; FlowDirection = 'RightToLeft'; Padding = (New-Object Windows.Forms.Padding(0, 4, 12, 0)) }
    $closeRow.Controls.Add($close)

    $items = @(
        (New-Header 'Nexus Mods account'), $s.Account, $f1,
        (New-Note "The key is checked with Nexus, then stored encrypted with Windows DPAPI; only your Windows account can read it.`nFile: $($script:PmpDataDir)\apikey.dat"),
        (New-Header 'nxm:// download links'), $s.Nxm, $s.Prev, $f2,
        (New-Note "Free Nexus accounts can only download through 'Mod Manager Download' (nxm://) links. When this app handles them, links for other games still go to the previous handler (e.g. Vortex)."),
        (New-Header 'Storage'), $s.Portable, $s.DataDir, $openData,
        (New-Note 'Switching copies your data over and restarts the app. Put the exe in a folder you can write to (not Program Files).'),
        (New-Header 'Mod loaders'),
        (New-Note 'These links open the official pages in your browser; nothing is downloaded by this app. Use one loader only, and pick the Unity IL2CPP x64 build for The Precinct.'),
        $s.MelonLoader)
    foreach ($lk in $script:PmpLoaderLinks | Where-Object { $_.Loader -eq 'MelonLoader' }) { $items += New-Link $lk.Text $lk.Url }
    $items += $s.BepInEx
    foreach ($lk in $script:PmpLoaderLinks | Where-Object { $_.Loader -eq 'BepInEx' }) { $items += New-Link $lk.Text $lk.Url }
    $items += New-Header 'Nexus API usage'
    $s.Rate = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(580, 0)); Margin = (New-Object Windows.Forms.Padding(0, 2, 0, 2)) }
    $items += $s.Rate
    $items += New-Note ('Nexus allows 20,000 requests a day per account, then 500 an hour. To stay far below that, lists are saved and reused ' +
        '(mods 15 minutes, files 30 minutes, requirements 1 hour), Refresh works at most once a minute, the API key is checked once a day, ' +
        'and requirement checks ask about 20 mods per request. If Nexus ever says to slow down, the app waits until it may ask again and shows saved data meanwhile.')
    $items += New-Header 'Updates'
    $s.ModUpd = New-Ctl CheckBox @{ Text = 'Check installed mods for updates when the mod list loads'; AutoSize = $true; Checked = [bool]$script:Config.CheckModUpdates; Margin = (New-Object Windows.Forms.Padding(0, 2, 0, 2)) }
    $items += $s.ModUpd
    $items += New-Note ("Like Nexus, a mod counts as out of date when Nexus lists a newer version or a newer file was uploaded after you installed it. " +
        'This uses the saved mod list, and asks Nexus only about mods that changed (at most 10 per check).')
    $s.AppUpd = New-Ctl CheckBox @{ Text = 'Check for new versions of Precinct Mod Picker once a day'; AutoSize = $true; Checked = [bool]$script:Config.CheckAppUpdates; Margin = (New-Object Windows.Forms.Padding(0, 6, 0, 2)) }
    $f3 = New-Ctl FlowLayoutPanel @{ AutoSize = $true; WrapContents = $false; Margin = (New-Object Windows.Forms.Padding(0)) }
    $appCheck = New-Button 'Check for program update'
    $s.AppPage = New-Link 'Releases page' "https://github.com/$($script:PmpAppRepo)/releases"
    $s.AppPage.Margin = New-Object Windows.Forms.Padding(8, 8, 0, 0)
    $f3.Controls.AddRange(@($appCheck, $s.AppPage))
    $s.AppStatus = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(580, 0)); Margin = (New-Object Windows.Forms.Padding(0, 2, 0, 2)) }
    $s.AppStatus.Text = if ($script:PmpAppUpdateEnabled) { "You have version $($script:PmpAppVersion)." } else { "You have version $($script:PmpAppVersion). Program update checks are not available yet." }
    $items += @($s.AppUpd, $f3, $s.AppStatus)
    $items += New-Note 'The app never downloads or replaces itself: when a new version is out it shows a link to the release page.'
    $items += New-Header 'About'
    $items += New-Ctl Label @{ AutoSize = $true; Text = "Precinct Mod Picker $($script:PmpAppVersion)"; Margin = (New-Object Windows.Forms.Padding(0, 2, 0, 2)) }
    $items += New-Note 'Not affiliated with Nexus Mods, MelonLoader, BepInEx or the developers of The Precinct.'
    foreach ($c in $items) { $outer.Controls.Add($c) }
    $dlg.Controls.Add($outer); $dlg.Controls.Add($closeRow)
    $dlg.CancelButton = $close
    $script:Set = $s
    Update-SettingsView

    $setKey.Add_Click({ Show-ApiKeyDialog; Update-SettingsView })
    $s.RemoveKey.Add_Click({
        if ((Show-Msg 'Remove the saved Nexus API key from this PC?' 'Question' 'YesNo') -ne 'Yes') { return }
        Remove-PmpApiKey; $script:Config.UserName = $null; $script:Config.IsPremium = $false; Save-PmpConfig $script:Config
        Update-AccountLabel; Update-SettingsView
    })
    $s.Register.Add_Click({ [void](Request-HandlerRegistration); Update-SettingsView })
    $s.Unregister.Add_Click({ Invoke-HandlerUnregister; Update-SettingsView })
    $s.Portable.Add_CheckedChanged({ Invoke-PortableToggle })
    $openData.Add_Click({ Initialize-PmpData; Start-Process explorer.exe $script:PmpDataDir })
    $s.ModUpd.Add_CheckedChanged({ $script:Config.CheckModUpdates = $script:Set.ModUpd.Checked; Save-PmpConfig $script:Config })
    $s.AppUpd.Add_CheckedChanged({ $script:Config.CheckAppUpdates = $script:Set.AppUpd.Checked; Save-PmpConfig $script:Config })
    $appCheck.Add_Click({ Invoke-AppUpdateCheck -Manual })
    $s.AppUpd.Enabled = $script:PmpAppUpdateEnabled

    [void](Show-DialogOrShot $dlg 'settings')
    $script:Set = $null
}

# ---------------------------------------------------------------- Conflicts

function Update-ConflictList {
    $lv = $script:Cf.List
    $script:Cf.Items = Get-PmpConflicts $script:Config.GamePath
    $lv.BeginUpdate(); $lv.Items.Clear()
    foreach ($c in $script:Cf.Items) {
        $it = New-Object Windows.Forms.ListViewItem($(if ($c.Severity -eq 'Error') { 'Problem' } else { 'Warning' }))
        [void]$it.SubItems.Add($c.Title)
        [void]$it.SubItems.Add((@($c.Mods | ForEach-Object { $_.Name }) -join ', '))
        if ($c.Severity -eq 'Error') { $it.ForeColor = $script:Pal.Adult }
        $it.Tag = $c
        [void]$lv.Items.Add($it)
    }
    if ($lv.Items.Count -eq 0) {
        $it = New-Object Windows.Forms.ListViewItem('OK'); [void]$it.SubItems.Add('No conflicts found.'); [void]$it.SubItems.Add(''); [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
    $sel = $lv.Items[0]
    if ($script:Cf.Focus) { foreach ($i in $lv.Items) { if ($i.Tag -and ($i.Tag.Mods | Where-Object { $_.Id -eq $script:Cf.Focus })) { $sel = $i; break } } }
    $sel.Selected = $true
    Update-ConflictDetails
    $n = $script:Cf.Items.Count
    Set-Status $(if ($n) { "$n conflict(s) found." } else { 'No conflicts found.' })
}

function Update-ConflictDetails {
    $cf = $script:Cf
    $c = if ($cf.List.SelectedItems.Count) { $cf.List.SelectedItems[0].Tag } else { $null }
    $cf.Current = $c
    $cf.Choices = New-Object System.Collections.ArrayList
    $cf.Combo.Items.Clear()
    $cf.Combo.Visible = $false; $cf.Apply.Visible = $false; $cf.Label.Text = ''
    if (-not $c) { $cf.Detail.Text = if ($cf.Items.Count -eq 0) { 'No files are shared between installed mods, no mod is installed twice, no assembly is duplicated and the mod loader setup looks fine.' } else { '' }; return }
    $cf.Detail.Text = $c.Detail
    switch ($c.Kind) {
        'Files' {
            $cf.Label.Text = 'Use the files from:'
            $man = Get-PmpManifest
            $own = (Get-PmpFileOwners $man)[$c.Files[0].ToLowerInvariant()]
            $eff = if ($own) { Get-PmpEffectiveOwner $own.Owners $c.Files[0] } else { $null }
            foreach ($m in $c.Mods) { [void]$cf.Choices.Add($m.Id); [void]$cf.Combo.Items.Add("$($m.Name) $(if ($m.Version) { "v$($m.Version)" })") }
            $ix = 0; for ($i = 0; $i -lt $c.Mods.Count; $i++) { if ($eff -and $c.Mods[$i].Id -eq $eff.Id) { $ix = $i } }
            $cf.Combo.SelectedIndex = $ix; $cf.Apply.Text = 'Use these files'
        }
        'Duplicate' {
            $cf.Label.Text = 'Keep:'
            foreach ($m in $c.Mods) { [void]$cf.Choices.Add($m.Id); [void]$cf.Combo.Items.Add("$($m.Name) v$($m.Version) ($($m.InstalledAt))") }
            $cf.Combo.SelectedIndex = $c.Mods.Count - 1; $cf.Apply.Text = 'Uninstall the others'
        }
        'Assembly' {
            $cf.Label.Text = 'Keep:'
            foreach ($f in $c.Files) { [void]$cf.Choices.Add($f); [void]$cf.Combo.Items.Add($f) }
            $cf.Combo.SelectedIndex = 0; $cf.Apply.Text = 'Disable the others'
        }
        default { $cf.Apply.Text = 'Loader links (Settings)...'; $cf.Apply.Visible = $true; return }
    }
    $cf.Combo.Visible = $true; $cf.Apply.Visible = $true
}

function Invoke-ConflictFix {
    $cf = $script:Cf; $c = $cf.Current
    if (-not $c) { return }
    $choice = if ($cf.Combo.SelectedIndex -ge 0) { $cf.Choices[$cf.Combo.SelectedIndex] } else { $null }
    $g = $script:Config.GamePath
    try {
        switch ($c.Kind) {
            'Files' {
                $r = Set-PmpFileWinner $g $choice $c.Files
                $msg = "Using the files from '$([string]$cf.Combo.SelectedItem)' ($($r.Changed) file(s) switched)."
                if ($r.Missing.Count) { $msg += " $($r.Missing.Count) file(s) could not be switched because no copy of that mod's version was kept - reinstall it to restore them." }
                Set-Status $msg
            }
            'Duplicate' {
                $others = @($c.Mods | Where-Object { $_.Id -ne $choice })
                if ((Show-Msg "Uninstall $($others.Count) other cop$(if ($others.Count -eq 1) { 'y' } else { 'ies' }) of '$($c.Mods[0].Name)'?" 'Question' 'YesNo') -ne 'Yes') { return }
                foreach ($o in $others) { [void](Uninstall-PmpMod $g $o.Id) }
                Set-Status "Uninstalled $($others.Count) duplicate cop$(if ($others.Count -eq 1) { 'y' } else { 'ies' })."
            }
            'Assembly' {
                $done = Disable-PmpDuplicateDlls $g $choice $c.Files
                Set-Status ("Kept $choice; " + ($(if ($done.Count) { $done -join ', ' } else { 'nothing else to disable' })) + '.')
            }
            default { Show-SettingsDialog; Update-GameLabel }
        }
    } catch { Show-Error $_ }
    Update-InstalledList
    Update-ConflictList
}

function Show-ConflictsDialog([string]$FocusId) {
    if (-not (Assert-GameFolder)) { return }
    $dlg = New-Dialog 'Conflicts' 940 620
    $t = New-Table 1 @('auto', '*', '24', '170', '44')
    $help = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(880, 0)); Margin = (New-Object Windows.Forms.Padding(3, 3, 3, 6))
        Text = 'Checks installed mods for files that more than one mod writes, the same mod installed twice, duplicate DLL assemblies (also ones this app did not install) and mod loader problems.' }
    $lv = New-Ctl ListView @{ Dock = 'Fill'; View = 'Details'; FullRowSelect = $true; MultiSelect = $false; HideSelection = $false; GridLines = $true; Tag = 'grid' }
    Add-Columns $lv @('Type', 80, 'Conflict', 470, 'Mods involved', 340)
    $detail = New-Ctl TextBox @{ Dock = 'Fill'; Multiline = $true; ReadOnly = $true; ScrollBars = 'Vertical'; WordWrap = $true; Font = (New-Object Drawing.Font('Consolas', 9)) }
    $act = New-Flow
    $lbl = New-Label ''
    $combo = New-Ctl ComboBox @{ DropDownStyle = 'DropDownList'; Width = 330; Margin = (New-Object Windows.Forms.Padding(2, 6, 6, 2)) }
    $apply = New-Button 'Apply'
    $apply.Font = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
    $recheck = New-Button 'Check again'
    $close = New-Button 'Close' 90; $close.DialogResult = 'Cancel'
    $act.Controls.AddRange(@($lbl, $combo, $apply, $recheck, $close))
    $t.Controls.Add($help, 0, 0); $t.Controls.Add($lv, 0, 1); $t.Controls.Add((New-Label 'Details:'), 0, 2); $t.Controls.Add($detail, 0, 3); $t.Controls.Add($act, 0, 4)
    $dlg.Controls.Add($t)
    $dlg.CancelButton = $close
    $script:Cf = @{ List = $lv; Detail = $detail; Combo = $combo; Apply = $apply; Label = $lbl; Focus = $FocusId; Items = @(); Choices = @() }
    $lv.Add_SelectedIndexChanged({ if ($script:Cf.List.SelectedItems.Count) { Update-ConflictDetails } })
    $apply.Add_Click({ Invoke-ConflictFix })
    $recheck.Add_Click({ Update-ConflictList })
    Set-WindowTheme $dlg   # before filling: item colors depend on the theme
    Update-ConflictList
    [void](Show-DialogOrShot $dlg 'conflicts')
    $script:Cf = $null
}

# ---------------------------------------------------------------- Requirements

$script:ReqCache = @{}

function Get-CachedRequirements([int]$ModId) {
    if (-not $script:ReqCache.ContainsKey($ModId)) { $script:ReqCache[$ModId] = Get-NexusModRequirements $ModId -Refresh:$script:ReqRefresh }
    return , $script:ReqCache[$ModId]
}

# Mods: objects with ModId and Name.  Returns the rows (requirement + status) it found.
function Get-RequirementRows($Mods) {
    $rows = New-Object System.Collections.ArrayList
    # one request per 20 mods (and none while the 1-hour cache is fresh) instead of one per mod
    $ids = @($Mods | ForEach-Object { [int]$_.ModId } | Where-Object { $_ -gt 0 -and -not $script:ReqCache.ContainsKey($_) })
    if ($ids.Count) { [void](Get-NexusRequirementNodes $ids -Refresh:$script:ReqRefresh) }
    $script:ReqRefresh = $false
    $man = Get-PmpManifest
    $loaders = Get-PmpLoaderInfo $script:Config.GamePath
    foreach ($m in $Mods) {
        foreach ($r in (Get-CachedRequirements ([int]$m.ModId))) {
            $st = Get-PmpRequirementStatus $r $man $loaders
            [void]$rows.Add([pscustomobject]@{ Req = $r; For = $m.Name; State = $st.State; StateText = $st.Text })
        }
    }
    return , $rows
}

function Update-RequirementList {
    $rq = $script:Rq
    $lv = $rq.List
    Invoke-Busy 'Reading requirements from Nexus...' { $script:Rq.Rows = Get-RequirementRows $script:Rq.Mods }
    $lv.BeginUpdate(); $lv.Items.Clear()
    $order = @{ Missing = 0; Disabled = 1; Unknown = 2; Installed = 3 }
    foreach ($row in ($rq.Rows | Sort-Object { $order[$_.State] }, { $_.Req.Name })) {
        $it = New-Object Windows.Forms.ListViewItem($row.Req.Name)
        [void]$it.SubItems.Add($row.For)
        [void]$it.SubItems.Add($row.Req.Source)
        [void]$it.SubItems.Add($row.StateText)
        [void]$it.SubItems.Add(($row.Req.Notes -replace '\s+', ' '))
        if ($row.State -eq 'Missing' -or $row.State -eq 'Disabled') { $it.ForeColor = $script:Pal.Adult }
        elseif ($row.State -eq 'Unknown') { $it.ForeColor = $script:Pal.Dim }
        $it.Tag = $row
        [void]$lv.Items.Add($it)
    }
    if ($lv.Items.Count -eq 0) {
        $it = New-Object Windows.Forms.ListViewItem('No requirements listed on Nexus'); foreach ($x in 1..4) { [void]$it.SubItems.Add('') }; [void]$lv.Items.Add($it)
    } else { $lv.Items[0].Selected = $true }
    $lv.EndUpdate()
    $miss = @($rq.Rows | Where-Object { $_.State -eq 'Missing' -or $_.State -eq 'Disabled' }).Count
    $unk = @($rq.Rows | Where-Object { $_.State -eq 'Unknown' }).Count
    Set-Status "$($rq.Rows.Count) requirement(s): $miss missing, $unk to check yourself."
    Update-RequirementDetails
}

function Update-RequirementDetails {
    $rq = $script:Rq
    $row = if ($rq.List.SelectedItems.Count) { $rq.List.SelectedItems[0].Tag } else { $null }
    $rq.Current = $row
    $rq.Find.Enabled = [bool]($row -and $row.Req.Source -eq 'Nexus' -and $row.Req.ModId -gt 0 -and ($row.Req.GameId -eq 0 -or $row.Req.GameId -eq $script:PmpGameId))
    $rq.Open.Enabled = [bool]($row -and $row.Req.Url)
    if (-not $row) { $rq.Detail.Text = ''; return }
    $lines = @("$($row.Req.Name)   ($($row.Req.Source), needed by $($row.For))", "Status: $($row.StateText)")
    if ($row.Req.Url) { $lines += "Link: $($row.Req.Url)" }
    if ($row.Req.Notes) { $lines += ''; $lines += "Author's note:"; $lines += $row.Req.Notes }
    if ($row.State -eq 'Unknown') { $lines += ''; $lines += 'This is an off-site download this app cannot detect. Open the page and check it is installed.' }
    if ($row.Req.Loader -and $row.State -eq 'Missing') { $lines += ''; $lines += "Links to $($row.Req.Loader) are also in Settings." }
    $rq.Detail.Text = ConvertTo-CrLf ($lines -join "`n")
}

# Jumps to a mod in the Browse tab so a file can be picked and installed.
function Select-BrowseMod([int]$ModId) {
    $m = $script:AllMods | Where-Object { $_.ModId -eq $ModId } | Select-Object -First 1
    if (-not $m) { Start-Process (Get-NexusModPageUrl $ModId); Set-Status "Mod #$ModId is not in the loaded list; opened its Nexus page."; return }
    if ($m.Adult -and -not $script:AdultCheck.Checked) { $script:AdultCheck.Checked = $true }
    if (-not (Test-PmpLoaderFilter $m.Loaders $script:LoaderFilters[[string]$script:LoaderCombo.SelectedItem])) { $script:LoaderCombo.SelectedIndex = 0 }
    $script:SearchTimer.Stop(); $script:SearchBox.Text = ''; Update-ModList
    Select-Tab 'Browse'
    foreach ($i in $script:ModList.Items) { $i.Selected = ($i.Tag.ModId -eq $ModId); if ($i.Selected) { $i.EnsureVisible() } }
    $script:ModList.Focus()
    Set-Status "Pick a file of '$($m.Name)' and click 'Install selected file'."
}

function Show-RequirementsDialog($Mods, [string]$Title = 'Requirements') {
    $dlg = New-Dialog $Title 980 580
    $t = New-Table 1 @('auto', '*', '150', '44')
    $help = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(920, 0)); Margin = (New-Object Windows.Forms.Padding(3, 3, 3, 6))
        Text = "What the mod page on Nexus lists under Requirements: other Nexus mods and off-site downloads (such as the mod loader). Nexus mods are checked against what this app installed; loaders against the game folder." }
    $lv = New-Ctl ListView @{ Dock = 'Fill'; View = 'Details'; FullRowSelect = $true; MultiSelect = $false; HideSelection = $false; GridLines = $true; Tag = 'grid' }
    Add-Columns $lv @('Requirement', 270, 'Needed by', 190, 'Where', 70, 'Status', 140, "Author's note", 280)
    $detail = New-Ctl TextBox @{ Dock = 'Fill'; Multiline = $true; ReadOnly = $true; ScrollBars = 'Vertical' }
    $act = New-Flow
    $find = New-Button 'Find on Nexus tab'; $find.Font = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
    $open = New-Button 'Open page'
    $recheck = New-Button 'Check again'
    $close = New-Button 'Close' 90; $close.DialogResult = 'Cancel'
    $act.Controls.AddRange(@($find, $open, $recheck, $close))
    $t.Controls.Add($help, 0, 0); $t.Controls.Add($lv, 0, 1); $t.Controls.Add($detail, 0, 2); $t.Controls.Add($act, 0, 3)
    $dlg.Controls.Add($t)
    $dlg.CancelButton = $close
    $script:Rq = @{ Dialog = $dlg; List = $lv; Detail = $detail; Find = $find; Open = $open; Mods = @($Mods); Rows = @() }
    $lv.Add_SelectedIndexChanged({ Update-RequirementDetails })
    $lv.Add_DoubleClick({ $r = $script:Rq.Current; if ($r -and $r.Req.Url) { Start-Process $r.Req.Url } })
    $open.Add_Click({ $r = $script:Rq.Current; if ($r -and $r.Req.Url) { Start-Process $r.Req.Url } })
    $find.Add_Click({ $r = $script:Rq.Current; if ($r) { $id = $r.Req.ModId; $script:Rq.Dialog.Close(); Select-BrowseMod $id } })
    $recheck.Add_Click({ $script:ReqCache = @{}; $script:ReqRefresh = $true; Update-RequirementList })
    Set-WindowTheme $dlg
    Update-RequirementList
    [void](Show-DialogOrShot $dlg 'requirements')
    $script:Rq = $null
}

function Invoke-RequirementsForInstalled {
    $man = Get-PmpManifest
    $mods = @($man | Where-Object { [int]$_.ModId -gt 0 } | Group-Object { [int]$_.ModId } | ForEach-Object { $e = $_.Group[-1]; [pscustomobject]@{ ModId = [int]$e.ModId; Name = $e.Name } })
    if (-not $mods.Count) { [void](Show-Msg 'None of the installed mods came from Nexus (or their Nexus ID is unknown), so there is nothing to look up.'); return }
    Show-RequirementsDialog $mods "Requirements of $($mods.Count) installed mod(s)"
}

# After an install: mention conflicts with the new mod and requirements that are not installed.
function Invoke-PostInstallChecks($Entry) {
    if ($script:TestMode) { return }
    $conf = @()
    try { $conf = @((Get-PmpConflicts $script:Config.GamePath) | Where-Object { $_.Mods | Where-Object { $_.Id -eq $Entry.Id } }) } catch { }
    if ($conf.Count) {
        $list = @($conf | ForEach-Object { "  - $($_.Title)" }) -join "`n"
        if ((Show-Msg "$($Entry.Name) conflicts with other installed mods:`n`n$list`n`nOpen the conflict resolver?" 'Warning' 'YesNo') -eq 'Yes') { Show-ConflictsDialog $Entry.Id }
    }
    if ([int]$Entry.ModId -le 0) { return }
    $rows = @()
    try { $rows = @(Get-RequirementRows @([pscustomobject]@{ ModId = [int]$Entry.ModId; Name = $Entry.Name }) | Where-Object { $_.State -ne 'Installed' }) } catch { return }
    if (-not $rows.Count) { return }
    $list = @($rows | ForEach-Object { "  - $($_.Req.Name) ($($_.Req.Source)): $($_.StateText)" }) -join "`n"
    if ((Show-Msg "The Nexus page of $($Entry.Name) lists requirements that are not installed (or cannot be checked):`n`n$list`n`nOpen the requirements list?" 'Information' 'YesNo') -eq 'Yes') {
        Show-RequirementsDialog @([pscustomobject]@{ ModId = [int]$Entry.ModId; Name = $Entry.Name }) "Requirements of $($Entry.Name)"
    }
}

# Play: warn about problems that stop mods from loading (missing / doubled loader, duplicate assemblies) first.
function Invoke-PlayGame {
    if (-not (Assert-GameFolder)) { return }
    $bad = @()
    try { $bad = @((Get-PmpConflicts $script:Config.GamePath) | Where-Object { $_.Severity -eq 'Error' }) } catch { }
    if ($bad.Count -and -not $script:TestMode) {
        $list = @($bad | ForEach-Object { "  - $($_.Title)" }) -join "`n"
        $ans = Show-Msg "Some mods may not load:`n`n$list`n`nYes = play anyway`nNo = open the conflict resolver`nCancel = do nothing" 'Warning' 'YesNoCancel'
        if ($ans -eq 'No') { Show-ConflictsDialog; return }
        if ($ans -ne 'Yes') { return }
    }
    try { Set-Status (Start-PmpGame $script:Config.GamePath) } catch { Show-Error $_ }
}
# ---------------------------------------------------------------- build the window

# Any error thrown inside an event handler ends up here: show it instead of the default crash dialog.
[Windows.Forms.Application]::SetUnhandledExceptionMode([Windows.Forms.UnhandledExceptionMode]::CatchException)
[Windows.Forms.Application]::add_ThreadException({
    param($s, $e)
    $ex = $e.Exception
    while ($ex.InnerException -and $ex -is [Management.Automation.MethodInvocationException]) { $ex = $ex.InnerException }
    $script:Busy = $false
    if ($script:Form) { $script:Form.Cursor = [Windows.Forms.Cursors]::Default }
    Show-Error $ex.Message
})

$script:Form = New-Ctl Form @{ Text = $script:Title; Size = (New-Object Drawing.Size(1200, 780)); StartPosition = 'CenterScreen'
    MinimumSize = (New-Object Drawing.Size(900, 560)); Font = (New-Object Drawing.Font('Segoe UI', 9)) }
if ($script:TestMode) {
    $wa = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $script:Form.StartPosition = 'Manual'; $script:Form.Location = New-Object Drawing.Point(($wa.X + 20), ($wa.Y + 20))
}
try {
    $iconSource =if ($global:PmpExePath) { $global:PmpExePath } else { Join-Path $PSScriptRoot 'app.ico' }
    if ($iconSource -like '*.ico') { $script:Form.Icon = New-Object Drawing.Icon($iconSource) } else { $script:Form.Icon = [Drawing.Icon]::ExtractAssociatedIcon($iconSource) }
} catch { }

# top bar
$top = New-Ctl TableLayoutPanel @{ Dock = 'Top'; Height = 40; ColumnCount = 7; RowCount = 1; Padding = (New-Object Windows.Forms.Padding(6, 4, 6, 0)) }
foreach ($w in @('AutoSize', 'Percent', 'AutoSize', 'AutoSize', 'AutoSize', 'AutoSize', 'AutoSize')) {
    if ($w -eq 'Percent') { [void]$top.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100))) } else { [void]$top.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize'))) }
}
$script:GameBox = New-Ctl TextBox @{ Dock = 'Fill'; ReadOnly = $true; Margin = (New-Object Windows.Forms.Padding(2, 6, 4, 2)) }
$changeBtn = New-Button 'Browse...'
$script:AccountLabel = New-Label ''
$script:AccountLabel.Margin = New-Object Windows.Forms.Padding(18, 9, 6, 2)
$script:DarkCheck = New-Ctl CheckBox @{ Text = 'Dark mode'; AutoSize = $true; Margin = (New-Object Windows.Forms.Padding(10, 8, 8, 2)) }
$playBtn = New-Button 'Play The Precinct'
$playBtn.Font = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
$settingsBtn = New-Button 'Settings' 90
$top.Controls.Add((New-Label 'Game folder:'), 0, 0); $top.Controls.Add($script:GameBox, 1, 0); $top.Controls.Add($changeBtn, 2, 0)
$top.Controls.Add($script:AccountLabel, 3, 0); $top.Controls.Add($script:DarkCheck, 4, 0); $top.Controls.Add($playBtn, 5, 0); $top.Controls.Add($settingsBtn, 6, 0)

# status bar
$status = New-Ctl StatusStrip
$script:StatusLabel = New-Object Windows.Forms.ToolStripStatusLabel
$script:StatusLabel.Spring = $true; $script:StatusLabel.TextAlign = 'MiddleLeft'
$script:Progress = New-Object Windows.Forms.ToolStripProgressBar
$script:Progress.Visible = $false; $script:Progress.Size = New-Object Drawing.Size(200, 16)
[void]$status.Items.Add($script:StatusLabel); [void]$status.Items.Add($script:Progress)

# tab strip: a button per page with an accent bar under the active one
$tabBar = New-Ctl FlowLayoutPanel @{ Dock = 'Top'; Height = 36; WrapContents = $false; Padding = (New-Object Windows.Forms.Padding(8, 2, 0, 0)) }
$pageHost = New-Ctl Panel @{ Dock = 'Fill' }
$browseTab = New-Ctl Panel @{ Dock = 'Fill' }
$installedPage = New-Ctl Panel @{ Dock = 'Fill'; Visible = $false }
$pageHost.Controls.AddRange(@($browseTab, $installedPage))
$script:Pages = @{ 'Browse' = $browseTab; 'Installed' = $installedPage }
$script:TabButtons = @{}; $script:TabMarks = @{}
foreach ($k in @('Browse', 'Installed')) {
    $holder = New-Ctl Panel @{ Width = 150; Height = 34; Margin = (New-Object Windows.Forms.Padding(0, 0, 2, 0)) }
    $b = New-Ctl Button @{ Dock = 'Fill'; Name = $k; Tag = 'tab'; Text = $(if ($k -eq 'Browse') { 'Browse Nexus' } else { 'Installed' }) }
    $mark = New-Ctl Panel @{ Dock = 'Bottom'; Height = 3 }
    $holder.Controls.Add($b); $holder.Controls.Add($mark)
    $b.Add_Click({ Select-Tab $this.Name })
    $script:TabButtons[$k] = $b; $script:TabMarks[$k] = $mark
    $tabBar.Controls.Add($holder)
}
$script:CurrentTab = 'Browse'

# --- Browse tab
$bt = New-Table 1 @('38', '*')
$sf = New-Flow
$script:SearchBox = New-Ctl TextBox @{ Width = 280; Margin = (New-Object Windows.Forms.Padding(2, 6, 10, 2)) }
$script:AdultCheck = New-Ctl CheckBox @{ Text = 'Show adult content'; AutoSize = $true; Checked = [bool]$script:Config.ShowAdult; Margin = (New-Object Windows.Forms.Padding(2, 7, 10, 2)) }
$refreshBtn = New-Button 'Refresh'
$script:CountLabel = New-Label ''
$script:CountLabel.Tag = 'dim'
$script:LoaderCombo = New-Ctl ComboBox @{ DropDownStyle = 'DropDownList'; Width = 130; Margin = (New-Object Windows.Forms.Padding(2, 6, 12, 2)) }
foreach ($k in $script:LoaderFilters.Keys) { [void]$script:LoaderCombo.Items.Add($k) }
$script:LoaderCombo.SelectedIndex = 0
foreach ($k in $script:LoaderFilters.Keys) { if ($script:LoaderFilters[$k] -eq $script:Config.LoaderFilter) { $script:LoaderCombo.SelectedItem = $k } }
$sf.Controls.AddRange(@((New-Label 'Search:'), $script:SearchBox, (New-Label 'Loader:'), $script:LoaderCombo, $script:AdultCheck, $refreshBtn, $script:CountLabel))

$split = New-Ctl SplitContainer @{ Dock = 'Fill'; SplitterWidth = 6 }
$script:ModList = New-Ctl ListView @{ Dock = 'Fill'; View = 'Details'; FullRowSelect = $true; MultiSelect = $false; HideSelection = $false; GridLines = $true; Tag = 'grid' }
Add-Columns $script:ModList @('Name', 240, 'Author', 110, 'Version', 60, 'Endorse', 58, 'Downloads', 72, 'Updated', 80, 'Loader', 85)
$split.Panel1.Controls.Add($script:ModList)

$rt = New-Table 1 @('190', '30', '22', '*', '40')
$script:Picture = New-Ctl PictureBox @{ Dock = 'Fill'; SizeMode = 'Zoom'; BackColor = [Drawing.Color]::FromArgb(32, 32, 36) }
$script:ModTitle = New-Ctl Label @{ Dock = 'Fill'; Font = (New-Object Drawing.Font('Segoe UI', 11, [Drawing.FontStyle]::Bold)); AutoEllipsis = $true; Text = 'Select a mod' }
$script:ModLink = New-Ctl LinkLabel @{ Dock = 'Fill'; Text = '' }
$script:ModSummary = New-Ctl TextBox @{ Dock = 'Fill'; Multiline = $true; ReadOnly = $true; ScrollBars = 'Vertical'; BackColor = [Drawing.SystemColors]::Window }
$fh = New-Flow
$filesLbl = New-Label 'Files'; $filesLbl.Font = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold); $filesLbl.Margin = New-Object Windows.Forms.Padding(0, 6, 14, 0)
$script:OldCheck = New-Ctl CheckBox @{ Text = 'Show old / archived versions'; AutoSize = $true; Margin = (New-Object Windows.Forms.Padding(2, 4, 2, 0)) }
$fh.Controls.AddRange(@($filesLbl, $script:OldCheck))
$script:FileList = New-Ctl ListView @{ Dock = 'Fill'; View = 'Details'; FullRowSelect = $true; MultiSelect = $false; HideSelection = $false; ShowGroups = $true; Tag = 'groups' }
Add-Columns $script:FileList @('File', 230, 'Version', 65, 'Category', 80, 'Size', 70, 'Uploaded', 85)
$script:FileDesc = New-Ctl TextBox @{ Dock = 'Fill'; Multiline = $true; ReadOnly = $true; ScrollBars = 'Vertical'; BackColor = [Drawing.SystemColors]::Window }
$bf = New-Flow
$installBtn = New-Button 'Install selected file'
$installBtn.Font = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
$filePageBtn = New-Button 'Open file page on Nexus'
$reqBtn = New-Button 'Requirements...'
$bf.Controls.AddRange(@($installBtn, $filePageBtn, $reqBtn))
# description and files share a split the user can drag, so a long description is never squeezed into a few lines
$script:DescSplit = New-Ctl SplitContainer @{ Dock = 'Fill'; Orientation = 'Horizontal'; SplitterWidth = 6 }
$script:DescSplit.Panel1.Controls.Add($script:ModSummary)
$ft = New-Table 1 @('28', '*', '96')
$ft.Padding = New-Object Windows.Forms.Padding(0)
$ft.Controls.Add($fh, 0, 0); $ft.Controls.Add($script:FileList, 0, 1); $ft.Controls.Add($script:FileDesc, 0, 2)
$script:DescSplit.Panel2.Controls.Add($ft)
$i = 0; foreach ($c in @($script:Picture, $script:ModTitle, $script:ModLink, $script:DescSplit, $bf)) { $rt.Controls.Add($c, 0, $i); $i++ }
$split.Panel2.Controls.Add($rt)
$bt.Controls.Add($sf, 0, 0); $bt.Controls.Add($split, 0, 1)
$browseTab.Controls.Add($bt)

# --- Installed tab
$it = New-Table 1 @('auto', '*', '24', '180')
$ib = New-Flow
$ib.WrapContents = $true; $ib.AutoSize = $true; $ib.AutoSizeMode = 'GrowAndShrink'; $ib.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 4)
$fromFileBtn = New-Button 'Install from file...'
$fromFileBtn.Font = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
$script:ToggleButton = New-Button 'Disable' 90
$script:UninstallButton = New-Button 'Uninstall' 90
$refreshDirBtn = New-Button 'Refresh install folder'
$script:UpdateButton = New-Button 'Update' 80
$checkUpdBtn = New-Button 'Check for updates'
$conflictBtn = New-Button 'Check conflicts'
$instReqBtn = New-Button 'Check requirements'
$cfgBtn = New-Button 'Mod settings...'
$openBtn = New-Button 'Open...' 80
$script:OpenMenu = New-Object Windows.Forms.ContextMenuStrip
foreach ($t in @('Game folder', 'Mods folder', 'BepInEx plugins folder', 'Loader log')) { [void]$script:OpenMenu.Items.Add($t) }
$ib.Controls.AddRange(@($fromFileBtn, $refreshDirBtn, $script:UpdateButton, $script:ToggleButton, $script:UninstallButton, $checkUpdBtn, $conflictBtn, $instReqBtn, $cfgBtn, $openBtn))
$script:InstList = New-Ctl ListView @{ Dock = 'Fill'; View = 'Details'; FullRowSelect = $true; MultiSelect = $false; HideSelection = $false; GridLines = $true; Tag = 'grid' }
Add-Columns $script:InstList @('Mod', 290, 'Version', 75, 'Update', 120, 'Status', 105, 'Loader', 90, 'Files', 45, 'Nexus', 65, 'Installed', 125)
$script:InstFiles = New-Ctl TextBox @{ Dock = 'Fill'; Multiline = $true; ReadOnly = $true; ScrollBars = 'Both'; WordWrap = $false
    Font = (New-Object Drawing.Font('Consolas', 9)); BackColor = [Drawing.SystemColors]::Window }
$it.Controls.Add($ib, 0, 0); $it.Controls.Add($script:InstList, 0, 1); $it.Controls.Add((New-Label 'Files installed by the selected mod (paths relative to the game folder):'), 0, 2); $it.Controls.Add($script:InstFiles, 0, 3)
$installedPage.Controls.Add($it)

# dock order: the last control added is laid out first (status bottom, top bar, tab strip, then pages fill the rest)
$script:Form.Controls.Add($pageHost)
$script:Form.Controls.Add($tabBar)
$script:Form.Controls.Add($top)
$script:Form.Controls.Add($status)

# ---------------------------------------------------------------- events

$changeBtn.Add_Click({ Select-GameFolder })
$settingsBtn.Add_Click({ Show-SettingsDialog; Update-AccountLabel; Update-GameLabel })
$playBtn.Add_Click({ Invoke-PlayGame })
$reqBtn.Add_Click({
    $m = $script:CurrentMod
    if (-not $m) { [void](Show-Msg 'Select a mod first.'); return }
    Show-RequirementsDialog @($m) "Requirements of $($m.Name)"
})
$conflictBtn.Add_Click({ $e = Get-SelectedInstalled; Show-ConflictsDialog $(if ($e) { $e.Id } else { $null }) })
$instReqBtn.Add_Click({ Invoke-RequirementsForInstalled })
$refreshBtn.Add_Click({ Import-ModList -Force })

$script:SearchTimer = New-Object Windows.Forms.Timer
$script:SearchTimer.Interval = 250
$script:SearchTimer.Add_Tick({ $script:SearchTimer.Stop(); Update-ModList })
$script:SearchBox.Add_TextChanged({ $script:SearchTimer.Stop(); $script:SearchTimer.Start() })
$script:LoaderCombo.Add_SelectedIndexChanged({
    $script:Config.LoaderFilter = $script:LoaderFilters[[string]$script:LoaderCombo.SelectedItem]; Save-PmpConfig $script:Config
    if ($script:ModList) { Update-ModList }
})
$script:AdultCheck.Add_CheckedChanged({
    $script:Config.ShowAdult = $script:AdultCheck.Checked; Save-PmpConfig $script:Config; Update-ModList
})
$script:ModList.Add_ColumnClick({
    param($s, $e)
    $col = $script:ModColumns[$e.Column]
    if ($script:SortCol -eq $col) { $script:SortDesc = -not $script:SortDesc } else { $script:SortCol = $col; $script:SortDesc = ($col -ne 'Name' -and $col -ne 'Author') }
    Update-ModList
})
# debounce selection so arrowing through the list does not fire a request per row
$script:SelectTimer = New-Object Windows.Forms.Timer
$script:SelectTimer.Interval = 350
$script:SelectTimer.Add_Tick({ $script:SelectTimer.Stop(); Show-ModDetails })
$script:ModList.Add_SelectedIndexChanged({ if ($script:ModList.SelectedItems.Count) { $script:SelectTimer.Stop(); $script:SelectTimer.Start() } })
$script:ModList.Add_DoubleClick({ $m = Get-SelectedMod; if ($m) { Start-Process (Get-NexusModPageUrl $m.ModId) } })
$script:ModLink.Add_LinkClicked({ if ($script:ModLink.Tag) { Start-Process $script:ModLink.Tag } })
$script:OldCheck.Add_CheckedChanged({ Update-FileList })
$script:FileList.Add_SelectedIndexChanged({
    $f = Get-SelectedFile
    $script:FileDesc.Text = if ($f) { ConvertTo-CrLf $f.Description } else { '' }
})
$script:FileList.Add_DoubleClick({ Start-NexusInstall })
$installBtn.Add_Click({ Start-NexusInstall })
$filePageBtn.Add_Click({
    $m = $script:CurrentMod; $f = Get-SelectedFile
    if ($m -and $f) { Start-Process (Get-NexusFilePageUrl $m.ModId $f.FileId) } elseif ($m) { Start-Process (Get-NexusModPageUrl $m.ModId) }
})

$script:InstList.Add_SelectedIndexChanged({ Update-InstalledDetails })
$fromFileBtn.Add_Click({ Invoke-InstallFromFile })
$script:ToggleButton.Add_Click({ Invoke-Toggle })
$script:UninstallButton.Add_Click({ Invoke-Uninstall })
$refreshDirBtn.Add_Click({ Invoke-RefreshInstallFolder })
$cfgBtn.Add_Click({ $e = Get-SelectedInstalled; Show-ModConfigDialog $(if ($e) { [string]$e.Name } else { '' }) })
$script:UpdateButton.Add_Click({ Invoke-ModUpdate })
$checkUpdBtn.Add_Click({ Invoke-UpdateCheck -Manual })
$openBtn.Add_Click({ $script:OpenMenu.Show($this, (New-Object Drawing.Point(0, $this.Height))) })
$script:OpenMenu.Add_ItemClicked({
    param($s, $e)
    $g = $script:Config.GamePath
    switch ([string]$e.ClickedItem.Text) {
        'Game folder' { if (Test-Path -LiteralPath $g) { Start-Process explorer.exe $g } }
        'Mods folder' { $p = Join-Path $g 'Mods'; if (-not (Test-Path -LiteralPath $p)) { $p = $g }; if (Test-Path -LiteralPath $p) { Start-Process explorer.exe $p } }
        'BepInEx plugins folder' {
            $p = Join-Path $g 'BepInEx\plugins'
            if (Test-Path -LiteralPath $p) { Start-Process explorer.exe $p } else { [void](Show-Msg 'There is no BepInEx\plugins folder in the game folder (BepInEx is not installed).') }
        }
        'Loader log' {
            # the newest log of whichever loader is installed
            $logs = @(foreach ($rel in @('MelonLoader\Latest.log', 'BepInEx\LogOutput.log', 'BepInEx\LogOutput.txt')) {
                $p = Join-Path $g $rel
                if (Test-Path -LiteralPath $p) { Get-Item -LiteralPath $p }
            })
            if ($logs.Count) { Start-Process notepad.exe ($logs | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName }
            else { [void](Show-Msg 'No MelonLoader\Latest.log or BepInEx\LogOutput.log yet - start the game once.') }
        }
    }
})

# nxm links queued by a second instance (or 'show' when the .cmd is started again)
$script:QueueTimer = New-Object Windows.Forms.Timer
$script:QueueTimer.Interval = 700
$script:QueueTimer.Add_Tick({
    if ($script:Busy) { return }
    foreach ($l in (Get-PmpQueuedLinks)) { Invoke-NxmLink $l }
})

$script:DarkCheck.Add_CheckedChanged({
    $name = if ($script:DarkCheck.Checked) { 'Dark' } else { 'Light' }
    if ($name -eq $script:ThemeName) { return }
    $script:Config.Theme = $name; Save-PmpConfig $script:Config
    Set-Theme $name
})

$script:Form.Add_Load({
    $split.SplitterDistance = [int]($split.Width * 0.5)
    $script:DescSplit.SplitterDistance = [int]($script:DescSplit.Height * 0.42)
    # first run follows the Windows app theme; after that the saved choice wins
    $theme = if ($script:Config.Theme) { $script:Config.Theme } elseif (Test-WindowsDarkMode) { 'Dark' } else { 'Light' }
    $script:DarkCheck.Checked = ($theme -eq 'Dark')
    Set-Theme $theme
})
$script:Form.Add_Shown({
    Initialize-GameFolder
    Update-GameLabel
    Update-AccountLabel
    if (Update-PmpHandlerPath) { Set-Status 'Updated the nxm:// handler to this copy of the app.' }
    Update-InstalledList
    [void](Get-PmpQueuedLinks)   # drop stale links from a previous session
    # refresh the Premium/Free flag for a saved key - at most once a day, not on every start
    $k = Get-PmpApiKey
    $checked = 0; [void][int64]::TryParse([string]$script:Config.KeyCheckedAt, [ref]$checked)
    if ($k -and (-not $script:Config.UserName -or ((Get-PmpUnixNow) - $checked) -gt 86400)) {
        try { $u = Test-NexusApiKey $k; $script:Config.UserName = $u.Name; $script:Config.IsPremium = $u.IsPremium; $script:Config.KeyCheckedAt = Get-PmpUnixNow; Save-PmpConfig $script:Config; Update-AccountLabel }
        catch { Set-Status "Could not validate the saved API key: $($_.Exception.Message)" }
    }
    Import-ModList
    if (-not $script:TestMode) { try { Invoke-AppUpdateCheck } catch { } }
    if ($script:InitialNxm) { Invoke-NxmLink $script:InitialNxm }
    $script:QueueTimer.Start()
    if ($script:TestMode) { Invoke-SelfTest }
})
$script:Form.Add_FormClosed({
    $script:QueueTimer.Stop()
    try { $script:Mutex.ReleaseMutex() } catch { }
    Clear-PmpStaging
    if ($script:RestartApp) {
        # close the mutex handle first, or the new instance would think this one is still running
        try { $script:Mutex.Dispose() } catch { }
        $c = Get-PmpRestartCommand
        if ($c.Arguments) { Start-Process -FilePath $c.Exe -ArgumentList $c.Arguments } else { Start-Process -FilePath $c.Exe }
    }
})

function Invoke-SelfTest {
    try { Invoke-SelfTestSteps } catch { Write-TestLog "SELFTEST ERROR: $($_.Exception.Message)`n$($_.ScriptStackTrace)" } finally { $script:Form.Close() }
}

function Invoke-SelfTestSteps {
    Write-TestLog "game folder: $($script:Config.GamePath); theme: $($script:ThemeName)"
    $script:SearchBox.Text = 'overhaul'
    $deadline = (Get-Date).AddSeconds(1); while ((Get-Date) -lt $deadline) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    Write-TestLog "search 'overhaul' -> $($script:ModList.Items.Count) rows"
    $counts = foreach ($k in $script:LoaderFilters.Keys) { $script:LoaderCombo.SelectedItem = $k; "$k=$($script:ModList.Items.Count)" }
    $script:LoaderCombo.SelectedIndex = 0
    Write-TestLog "loader filter (search 'overhaul'): $($counts -join ', ')"
    $script:SearchBox.Text = ''
    $deadline = (Get-Date).AddSeconds(1); while ((Get-Date) -lt $deadline) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    $target = $null
    foreach ($item in $script:ModList.Items) { if ($item.Tag.ModId -eq 12) { $target = $item } }
    if (-not $target -and $script:ModList.Items.Count) { $target = $script:ModList.Items[0] }
    if ($target) { $target.Selected = $true; $target.EnsureVisible() }
    $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline -and (-not $script:Picture.Image -or $script:FileList.Items.Count -eq 0)) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
    Write-TestLog "files listed for selected mod: $($script:FileList.Items.Count)"
    Write-TestLog "description shown: $($script:ModSummary.Text.Length) chars, $($script:ModSummary.Lines.Count) lines"
    foreach ($theme in @('Light', 'Dark')) {
        $script:DarkCheck.Checked = ($theme -eq 'Dark')
        Select-Tab 'Browse'
        Save-Shot $script:Form "browse-$theme"
        if ($PreviewArchive) {
            $stage = New-PmpStagingDir
            Expand-PmpArchive $PreviewArchive $stage
            [void](Show-PreviewDialog (Get-PmpInstallPlan (Get-PmpContentRoot $stage)) @{ Name = 'Test Mod' })
        }
        Show-ApiKeyDialog
        Select-Tab 'Installed'
        if ($script:InstList.Items.Count) { $script:InstList.Items[0].Selected = $true }
        Save-Shot $script:Form "installed-$theme"
        Show-SettingsDialog
        Show-ConflictsDialog
        Write-TestLog "conflicts: $(@(Get-PmpConflicts $script:Config.GamePath | ForEach-Object { $_.Kind }) -join ', ')"
        Show-RequirementsDialog @([pscustomobject]@{ ModId = 100; Name = 'Bomb Squad' }) 'Requirements of Bomb Squad'
        Invoke-RefreshInstallFolder
        Show-ModConfigDialog
    }
    Write-TestLog "update check: $(@($script:ModUpdates.Keys | ForEach-Object { $u = $script:ModUpdates[$_]; "$($u.State) $($u.Note)" }) -join '; ')"
    Write-TestLog "installed list: $(@($script:InstList.Items | ForEach-Object { "$($_.Text) [$($_.SubItems[2].Text)]" }) -join '; ')"
    $rows = Get-RequirementRows @([pscustomobject]@{ ModId = 100; Name = 'Bomb Squad' })
    Write-TestLog "requirements for 100: $(($rows | ForEach-Object { "$($_.Req.Name) = $($_.State)" }) -join '; ')"
}

$script:InitialNxm = $Nxm
[void]$script:Form.ShowDialog()
$script:Form.Dispose()
