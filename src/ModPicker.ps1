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

function New-Label([string]$Text) { New-Ctl Label @{ Text = $Text; AutoSize = $true; Margin = (New-Object Windows.Forms.Padding(2, 8, 4, 2)) } }

function Add-Columns($ListView, [object[]]$Cols) {
    for ($i = 0; $i -lt $Cols.Count; $i += 2) { [void]$ListView.Columns.Add($Cols[$i], $Cols[$i + 1]) }
}

function Set-Status([string]$Text) {
    $script:StatusLabel.Text = $Text
    [Windows.Forms.Application]::DoEvents()
}

function Show-Error($Err) {
    $msg = if ($Err -is [Management.Automation.ErrorRecord]) { $Err.Exception.Message } else { [string]$Err }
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
    $dlg = New-Ctl Form @{ Text = 'Nexus Mods API key'; Size = (New-Object Drawing.Size(560, 270)); FormBorderStyle = 'FixedDialog'
        StartPosition = 'CenterParent'; MaximizeBox = $false; MinimizeBox = $false; Font = $script:Form.Font }
    $t = New-Table 1 @('auto', '26', '34', '*', '40')
    $info = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(520, 0)); Text = (
        "Paste your Nexus Mods personal API key (Nexus site > Settings > API Keys > Personal API Key).`n" +
        "It is checked with Nexus, then stored encrypted with Windows DPAPI in %APPDATA%\PrecinctModPicker - only your Windows account can decrypt it.") }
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
            $script:Config.UserName = $u.Name; $script:Config.IsPremium = $u.IsPremium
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

function Update-HandlerButton {
    $h = Get-NxmHandlerInfo
    $script:HandlerButton.Text = if ($h.IsOurs) { 'nxm:// handler: this app' } else { 'nxm:// handler: not set' }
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
        "You can undo this with the 'nxm:// handler' button.") 'Question' 'YesNo'
    if ($ans -ne 'Yes') { return $false }
    try { Register-PmpNxmHandler $script:Config } catch { Show-Error $_; return $false }
    Update-HandlerButton
    Set-Status 'Registered as the nxm:// handler.'
    return $true
}

function Invoke-HandlerButton {
    $h = Get-NxmHandlerInfo
    if (-not $h.IsOurs) { [void](Request-HandlerRegistration); return }
    $prev = if ($script:Config.PreviousNxmHandler) { $script:Config.PreviousNxmHandler } else { '(none)' }
    $ans = Show-Msg ("Precinct Mod Picker handles nxm:// links. Links for other games are forwarded to:`n$prev`n`n" +
        "Unregister and restore the previous handler?") 'Question' 'YesNo'
    if ($ans -ne 'Yes') { return }
    try { Unregister-PmpNxmHandler $script:Config; Set-Status 'nxm:// handler restored.' } catch { Show-Error $_ }
    Update-HandlerButton
}

# ---------------------------------------------------------------- game folder

function Get-GameWarning {
    $g = $script:Config.GamePath
    if (-not $g) { return 'Game folder not set - click Browse... and pick Precinct.exe.' }
    if (-not (Test-Path -LiteralPath $g)) { return 'Game folder not found - click Browse... and pick Precinct.exe.' }
    if (-not (Test-PmpGameFolder $g)) { return 'Precinct.exe is not in this folder.' }
    if (-not ((Test-Path -LiteralPath (Join-Path $g 'MelonLoader')) -and (Test-Path -LiteralPath (Join-Path $g 'version.dll')))) { return 'MelonLoader does not look installed in this folder.' }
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
$script:ModColumns = @('Name', 'Author', 'Version', 'Endorsements', 'Downloads', 'Updated')

function Import-ModList {
    Invoke-Busy 'Loading The Precinct mods from Nexus...' {
        $r = Get-NexusMods (Get-PmpApiKey)
        $script:AllMods = $r.Mods
        $script:FilesCache = @{}
        Update-ModList
        $msg = "Loaded $($r.Mods.Count) mods via $($r.Source)."
        if ($r.Warning) { $msg += "  ($($r.Warning))" }
        Set-Status $msg
    }
}

function Update-ModList {
    $term = $script:SearchBox.Text.Trim()
    $adult = $script:AdultCheck.Checked
    $mods = @($script:AllMods | Where-Object {
        ($adult -or -not $_.Adult) -and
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
    $script:ModSummary.Text = $m.Summary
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
    if (-not (Assert-GameFolder)) { return }
    $key = Get-ApiKeyOrAsk
    if (-not $key) { return }
    if ($script:Config.IsPremium) {
        Invoke-Busy "Requesting download link for $($f.Name)..." {
            $uri = Get-NexusDownloadUri $m.ModId $f.FileId $key
            Install-FromUri $uri @{ Name = $m.Name; Version = $f.Version; ModId = $m.ModId; FileId = $f.FileId }
        }
        return
    }
    if (-not (Request-HandlerRegistration)) {
        [void](Show-Msg ("Without the nxm:// handler you can still download the file manually from Nexus " +
            "and use 'Install from file...' on the Installed tab."))
        return
    }
    $script:Pending = @{ ModId = $m.ModId; FileId = $f.FileId; Name = $m.Name; Version = $f.Version }
    Start-Process (Get-NexusFilePageUrl $m.ModId $f.FileId)
    Set-Status "Waiting for Nexus: click 'Slow download' (Mod Manager Download) in your browser for $($f.Name)..."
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
            $ver = $m.Version
            if ($script:FilesCache.ContainsKey($l.ModId)) {
                $f = $script:FilesCache[$l.ModId] | Where-Object { $_.FileId -eq $l.FileId } | Select-Object -First 1
                if ($f) { $ver = $f.Version }
            }
            $info = @{ Name = $m.Name; Version = $ver; ModId = $l.ModId; FileId = $l.FileId }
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
    return (Join-Path $base $Name)
}

function Show-PreviewDialog($Plan, [hashtable]$Info) {
    $dlg = New-Ctl Form @{ Text = 'Install preview'; Size = (New-Object Drawing.Size(860, 480)); StartPosition = 'CenterParent'
        MinimizeBox = $false; Font = $script:Form.Font; MinimumSize = (New-Object Drawing.Size(600, 320)) }
    $t = New-Table 2 @('34', 'auto', '*', '42')
    [void]$t.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
    [void]$t.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
    $nameBox = New-Ctl TextBox @{ Dock = 'Fill'; Text = $Info.Name }
    $help = New-Ctl Label @{ AutoSize = $true; MaximumSize = (New-Object Drawing.Size(800, 0)); Margin = (New-Object Windows.Forms.Padding(3, 3, 3, 6))
        Text = ("Choose where each item goes. <game> = $($script:Config.GamePath)`n" +
            "Folders named Mods / UserData / UserLibs / Plugins are merged into the game folder. Files that would be overwritten are backed up and restored on uninstall.") }
    $grid = New-Ctl DataGridView @{ Dock = 'Fill'; AllowUserToAddRows = $false; AllowUserToDeleteRows = $false; RowHeadersVisible = $false
        SelectionMode = 'CellSelect'; AutoSizeColumnsMode = 'Fill'; BackgroundColor = [Drawing.SystemColors]::Window; EditMode = 'EditOnEnter' }
    $c1 = New-Ctl DataGridViewTextBoxColumn @{ HeaderText = 'Item'; ReadOnly = $true; FillWeight = 30 }
    $c2 = New-Ctl DataGridViewTextBoxColumn @{ HeaderText = 'Contents'; ReadOnly = $true; FillWeight = 18 }
    $c3 = New-Ctl DataGridViewComboBoxColumn @{ HeaderText = 'Destination'; FillWeight = 18; FlatStyle = 'Flat' }
    $c3.Items.AddRange([object[]]$script:PmpDestinations)
    $c4 = New-Ctl DataGridViewTextBoxColumn @{ HeaderText = 'Will be installed to'; ReadOnly = $true; FillWeight = 34 }
    foreach ($c in @($c1, $c2, $c3, $c4)) { [void]$grid.Columns.Add($c) }
    foreach ($it in $Plan) {
        $label = if ($it.IsDir) { "[folder] $($it.Name)" } else { $it.Name }
        [void]$grid.Rows.Add($label, $it.Detail, $it.Destination, (Get-TargetText $it.Destination $it.Name))
    }
    $script:PreviewGrid = $grid; $script:PreviewPlan = $Plan
    $grid.Add_CurrentCellDirtyStateChanged({ if ($script:PreviewGrid.IsCurrentCellDirty) { $script:PreviewGrid.CommitEdit('CurrentCellChange') } })
    $grid.Add_CellValueChanged({
        param($s, $e)
        if ($e.RowIndex -ge 0 -and $e.ColumnIndex -eq 2) {
            $row = $script:PreviewGrid.Rows[$e.RowIndex]
            $row.Cells[3].Value = Get-TargetText ([string]$row.Cells[2].Value) $script:PreviewPlan[$e.RowIndex].Name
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
    $stage = New-PmpStagingDir
    try {
        Set-Status "Extracting $([IO.Path]::GetFileName($Archive))..."
        Expand-PmpArchive $Archive $stage
        $plan = Get-PmpInstallPlan (Get-PmpContentRoot $stage)
        if ($plan.Count -eq 0) { throw 'The archive is empty.' }
        Set-Status 'Choose where each item goes.'
        $name = Show-PreviewDialog $plan $Info
        if (-not $name) { Set-Status 'Install cancelled.'; return }
        $Info.Name = $name
        if ($Info.ModId) {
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
        Update-InstalledList
        Select-Tab 'Installed'
        Set-Status "Installed $($e.Name): $(@($e.Files).Count) file(s), $(@($e.Backups).Count) backed up."
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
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
        $dlls = Get-PmpDllCount $e
        $status = if ($dlls -eq 0) { 'Active (no DLLs)' } elseif ($e.Enabled) { 'Enabled' } else { 'Disabled' }
        [void]$it.SubItems.Add($status)
        [void]$it.SubItems.Add([string]@($e.Files).Count)
        [void]$it.SubItems.Add($(if ($e.ModId) { "#$($e.ModId)" } else { 'manual' }))
        [void]$it.SubItems.Add([string]$e.InstalledAt)
        if (-not $e.Enabled) { $it.ForeColor = [Drawing.Color]::Gray }
        $it.Tag = $e
        [void]$lv.Items.Add($it)
        if ($sel -and $sel.Id -eq $e.Id) { $it.Selected = $true }
    }
    $lv.EndUpdate()
    $script:TabButtons['Installed'].Text = "Installed ($($lv.Items.Count))"
    Update-InstalledDetails
}

function Update-InstalledDetails {
    $e = Get-SelectedInstalled
    $script:ToggleButton.Enabled = [bool]$e
    $script:UninstallButton.Enabled = [bool]$e
    if (-not $e) { $script:InstFiles.Text = ''; $script:ToggleButton.Text = 'Disable'; return }
    $script:ToggleButton.Text = if ($e.Enabled) { 'Disable' } else { 'Enable' }
    $g = $script:Config.GamePath
    $lines = @("Installed from: $($e.FileName)", '')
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
$keyBtn = New-Button 'Nexus API key...'
$script:HandlerButton = New-Button 'nxm:// handler'
$script:DarkCheck = New-Ctl CheckBox @{ Text = 'Dark mode'; AutoSize = $true; Margin = (New-Object Windows.Forms.Padding(10, 8, 2, 2)) }
$top.Controls.Add((New-Label 'Game folder:'), 0, 0); $top.Controls.Add($script:GameBox, 1, 0); $top.Controls.Add($changeBtn, 2, 0)
$top.Controls.Add($script:AccountLabel, 3, 0); $top.Controls.Add($keyBtn, 4, 0); $top.Controls.Add($script:HandlerButton, 5, 0)
$top.Controls.Add($script:DarkCheck, 6, 0)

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
$sf.Controls.AddRange(@((New-Label 'Search:'), $script:SearchBox, $script:AdultCheck, $refreshBtn, $script:CountLabel))

$split = New-Ctl SplitContainer @{ Dock = 'Fill'; SplitterWidth = 6 }
$script:ModList = New-Ctl ListView @{ Dock = 'Fill'; View = 'Details'; FullRowSelect = $true; MultiSelect = $false; HideSelection = $false; GridLines = $true; Tag = 'grid' }
Add-Columns $script:ModList @('Name', 260, 'Author', 120, 'Version', 65, 'Endorse', 62, 'Downloads', 75, 'Updated', 85)
$split.Panel1.Controls.Add($script:ModList)

$rt = New-Table 1 @('210', '30', '22', '78', '28', '*', '86', '40')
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
$bf.Controls.AddRange(@($installBtn, $filePageBtn))
$i = 0; foreach ($c in @($script:Picture, $script:ModTitle, $script:ModLink, $script:ModSummary, $fh, $script:FileList, $script:FileDesc, $bf)) { $rt.Controls.Add($c, 0, $i); $i++ }
$split.Panel2.Controls.Add($rt)
$bt.Controls.Add($sf, 0, 0); $bt.Controls.Add($split, 0, 1)
$browseTab.Controls.Add($bt)

# --- Installed tab
$it = New-Table 1 @('40', '*', '24', '180')
$ib = New-Flow
$fromFileBtn = New-Button 'Install from file...'
$fromFileBtn.Font = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
$script:ToggleButton = New-Button 'Disable' 90
$script:UninstallButton = New-Button 'Uninstall' 90
$openGameBtn = New-Button 'Open game folder'
$openModsBtn = New-Button 'Open Mods folder'
$openLogBtn = New-Button 'Open MelonLoader log'
$ib.Controls.AddRange(@($fromFileBtn, $script:ToggleButton, $script:UninstallButton, $openGameBtn, $openModsBtn, $openLogBtn))
$script:InstList = New-Ctl ListView @{ Dock = 'Fill'; View = 'Details'; FullRowSelect = $true; MultiSelect = $false; HideSelection = $false; GridLines = $true; Tag = 'grid' }
Add-Columns $script:InstList @('Mod', 330, 'Version', 80, 'Status', 110, 'Files', 50, 'Nexus', 70, 'Installed', 130)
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
$keyBtn.Add_Click({ Show-ApiKeyDialog })
$script:HandlerButton.Add_Click({ Invoke-HandlerButton })
$refreshBtn.Add_Click({ Import-ModList })

$script:SearchTimer = New-Object Windows.Forms.Timer
$script:SearchTimer.Interval = 250
$script:SearchTimer.Add_Tick({ $script:SearchTimer.Stop(); Update-ModList })
$script:SearchBox.Add_TextChanged({ $script:SearchTimer.Stop(); $script:SearchTimer.Start() })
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
$script:SelectTimer.Interval = 200
$script:SelectTimer.Add_Tick({ $script:SelectTimer.Stop(); Show-ModDetails })
$script:ModList.Add_SelectedIndexChanged({ if ($script:ModList.SelectedItems.Count) { $script:SelectTimer.Stop(); $script:SelectTimer.Start() } })
$script:ModList.Add_DoubleClick({ $m = Get-SelectedMod; if ($m) { Start-Process (Get-NexusModPageUrl $m.ModId) } })
$script:ModLink.Add_LinkClicked({ if ($script:ModLink.Tag) { Start-Process $script:ModLink.Tag } })
$script:OldCheck.Add_CheckedChanged({ Update-FileList })
$script:FileList.Add_SelectedIndexChanged({
    $f = Get-SelectedFile
    $script:FileDesc.Text = if ($f) { $f.Description } else { '' }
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
$openGameBtn.Add_Click({ if (Test-Path -LiteralPath $script:Config.GamePath) { Start-Process explorer.exe $script:Config.GamePath } })
$openModsBtn.Add_Click({
    $p = Join-Path $script:Config.GamePath 'Mods'
    if (-not (Test-Path -LiteralPath $p)) { $p = $script:Config.GamePath }
    if (Test-Path -LiteralPath $p) { Start-Process explorer.exe $p }
})
$openLogBtn.Add_Click({
    $p = Join-Path $script:Config.GamePath 'MelonLoader\Latest.log'
    if (Test-Path -LiteralPath $p) { Start-Process notepad.exe $p } else { [void](Show-Msg 'No MelonLoader\Latest.log yet - start the game once.') }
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
    Update-HandlerButton
    Update-InstalledList
    [void](Get-PmpQueuedLinks)   # drop stale links from a previous session
    # refresh the Premium/Free flag for a saved key
    $k = Get-PmpApiKey
    if ($k) {
        try { $u = Test-NexusApiKey $k; $script:Config.UserName = $u.Name; $script:Config.IsPremium = $u.IsPremium; Save-PmpConfig $script:Config; Update-AccountLabel }
        catch { Set-Status "Could not validate the saved API key: $($_.Exception.Message)" }
    }
    Import-ModList
    if ($script:InitialNxm) { Invoke-NxmLink $script:InitialNxm }
    $script:QueueTimer.Start()
    if ($script:TestMode) { Invoke-SelfTest }
})
$script:Form.Add_FormClosed({
    $script:QueueTimer.Stop()
    try { $script:Mutex.ReleaseMutex() } catch { }
    Clear-PmpStaging
})

function Invoke-SelfTest {
    try { Invoke-SelfTestSteps } catch { Write-TestLog "SELFTEST ERROR: $($_.Exception.Message)`n$($_.ScriptStackTrace)" } finally { $script:Form.Close() }
}

function Invoke-SelfTestSteps {
    Write-TestLog "game folder: $($script:Config.GamePath); theme: $($script:ThemeName)"
    $script:SearchBox.Text = 'overhaul'
    $deadline = (Get-Date).AddSeconds(1); while ((Get-Date) -lt $deadline) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    Write-TestLog "search 'overhaul' -> $($script:ModList.Items.Count) rows"
    $script:SearchBox.Text = ''
    $deadline = (Get-Date).AddSeconds(1); while ((Get-Date) -lt $deadline) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    $target = $null
    foreach ($item in $script:ModList.Items) { if ($item.Tag.ModId -eq 12) { $target = $item } }
    if (-not $target -and $script:ModList.Items.Count) { $target = $script:ModList.Items[0] }
    if ($target) { $target.Selected = $true; $target.EnsureVisible() }
    $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline -and (-not $script:Picture.Image -or $script:FileList.Items.Count -eq 0)) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
    Write-TestLog "files listed for selected mod: $($script:FileList.Items.Count)"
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
    }
}

$script:InitialNxm = $Nxm
[void]$script:Form.ShowDialog()
$script:Form.Dispose()
