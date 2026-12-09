# The Precinct Mod Picker

*This started as a personal project: a quick tool to browse and install mods for my own copy of
The Precinct. It grew enough features that it seemed worth sharing.*

A small Windows mod browser and installer for **The Precinct** (MelonLoader and BepInEx mods from Nexus Mods).
One portable `.exe`, nothing to install. Works with **free** Nexus accounts.

![Browse tab, dark mode](docs/screenshot-dark.png)

## What's new

### 1.3.0 (2026-12-09)

- **The Installed tab shows the selected mod** like the Browse tab does: its picture, name, a link to its
  Nexus page and its description. Below that, where the Browse tab lists files, are **that mod's own
  settings**, ready to change and save (with a drop-down when it has several settings files). *Files* switches
  to the list of files it installed. Settings are matched to the mod by its name, its DLLs and plugin folder,
  and the "created by plugin" line BepInEx writes. *Mod settings...* still shows every settings file.
- **Shared asset files (draft, off by default).** Some mods replace the game's own Unity asset files
  (`Precinct_Data\sharedassets*.assets`, `resources.assets`, `.resS`, level files, bundles) instead of adding
  a DLL. Turn on *Settings > Shared asset files* and, for mods installed after that:
  - the game's originals and each mod's copies are kept **once each** in a backup store (`asset-store\`),
    however many mods use the same file, instead of a full copy per mod;
  - *Disable* puts the original back and *Enable* the mod's copy (a DLL rename can't switch these files);
  - when a game update or Steam's *Verify integrity of game files* puts the game's files back, the app
    notices at the next start (or with *Check asset files now*), saves the new originals and asks whether
    to put the mods' copies back or keep the game's files and disable those mods;
  - *Restore original asset files* puts every original back at once, and uninstalling restores the newest
    original. Settings shows how much the store holds.
  - Loose `.assets` / `.resS` files in a download now go to the game's data folder (*Game data* in the
    install preview).
- **Works on smaller screens.** Every window fits the screen it opens on, button rows wrap onto a second
  line instead of being cut off, headings and notes rewrap as windows are resized, and the picture shrinks
  on short windows. The main window can be made smaller (760 x 480).
- **Portable mode moves your data instead of copying it**, so no old copy is left behind in `%APPDATA%`.
  If the data was already moved (for example the portable folder is already there), nothing is moved again.
- **Program update check is on**: *Settings > Updates* looks for a newer release on GitHub once a day and
  links to it. It never downloads or replaces itself.
- Every window of the app now shows the app icon.
- Includes 1.2.1 below.

### 1.2.1 (2026-12-09, not released on its own; included in 1.3.0)

- **Endorse mods** from the app: an *Endorse* button on the Browse tab, and *Endorse on Nexus* when you
  right-click a mod on the Installed tab (which also has *Open mod page on Nexus* and *Mod settings...*).
  Click again to withdraw an endorsement. It needs your API key. Nexus only accepts endorsements for mods you
  downloaded with your account, a few minutes after the download, and the app tells you so in plain words.
  Your endorsements are read once and saved for an hour.
- Fixed: the Installed tab title wrapped onto two lines when updates were available
  ("Installed (6) - 1 update" now fits on one line, and the tab widens to fit).

### 1.2.0 (2026-12-09)

- **Mod update checker.** Like the Nexus site, an installed mod counts as out of date when Nexus lists a
  newer version, or a newer file was uploaded after you installed it. The *Update* column on the Installed
  tab shows "vX available", the tab title shows how many updates there are, and the *Update* button installs
  the new file and removes the old version (a disabled mod stays disabled). It finds the file that replaces
  yours, so a mod with separate MelonLoader and BepInEx builds updates to the right one, and an author
  only editing the mod page isn't reported as an update. It runs when the mod list loads (turn it off in
  *Settings > Updates*) or with *Check for updates*. It uses the saved mod list and asks Nexus only about
  mods that changed, at most 10 per check.
- **Refresh install folder** (Installed tab). Finds mods you installed by hand: DLLs and plugin folders in
  `Mods`, `Plugins`, `UserLibs`, `BepInEx\plugins` and `BepInEx\patchers` that aren't in the list yet,
  including disabled ones. Tick the ones to add. Where a name clearly matches a Nexus mod, it's linked to it
  and gets update checks and requirements. Nothing in the game folder is changed, and settings in
  `UserData` are left alone. It also lists mods in the list whose files were deleted by hand, so you can
  remove them (files they had replaced are put back from the backups).
- **Mod settings editor** (*Installed > Mod settings...*), for mods without an in-game options menu:
  - MelonLoader mods (`UserData\MelonPreferences.cfg`, one page per mod) and BepInEx plugins
    (`BepInEx\config\*.cfg`) get a form. On/off settings are checkboxes, choices are drop-downs, and
    numbers are checked against the allowed range. Each setting shows its description and has a
    *Default* button when the default is known.
  - Other config files in `UserData` (`.json`, `.toml`, `.cfg`, `.ini`, ...) open in a text editor;
    JSON is checked before saving.
  - Only the lines you change are rewritten; comments and order stay. The old file is backed up first
    (the last 10 per file, in `config-backups\`).
  - It warns you if The Precinct is running, because the loaders write these files back when the game
    closes. A mod's settings appear after it has run once.
- **Program update check** in *Settings > Updates*. For now it's a placeholder: the GitHub repository is
  private, so its releases can't be read without signing in. It will look for a newer release at most once
  a day once the releases are public. It never downloads or replaces itself; it only links to the release page.
- The Installed tab's *Open game folder*, *Open Mods folder* and *Open loader log* buttons are now one
  *Open...* menu, which also opens `BepInEx\plugins`.
- Fixed: *Check requirements* on the Installed tab failed when more than one Nexus mod was installed.

### 1.1.1 (2026-12-08, not released on its own; included in 1.2.0)

- **Nexus API rate limits are respected.** Nexus allows 20,000 requests a day per account, then 500 an hour.
  The app stays far below that:
  - **Saved lists**: the mod list is reused for 15 minutes, file lists for 30 and requirements for an hour,
    so restarts and repeat clicks cost nothing. *Refresh* reloads at most once a minute.
  - **Fewer requests**: requirement checks ask about 20 mods per request, and the API key is checked once a
    day instead of on every start.
  - **Its own caps**: it counts every request and stops itself at 250 an hour and 2,500 a day. It also reads
    the remaining allowance Nexus reports.
  - **No bursts**: Nexus's Cloudflare protection also limits how fast one internet connection may ask. The
    app leaves at least 0.4 s between requests, sends at most 30 in any minute, and waits a moment after
    you stop scrolling the mod list before loading files.
  - **Slowing down**: if Nexus or Cloudflare ever says "too many requests" (HTTP 429, error 1015), the app
    waits the time it was given (30 s if none), doubles the wait if it happens again (60 s, 120 s, ...) and
    after 5 in a row waits until the next hour. It never retries in a loop, shows saved data meanwhile, and
    explains the pause in plain words instead of showing the raw error.
  - **Usage in Settings**: *Settings > Nexus API usage* shows how many requests were made.

- **Play The Precinct** button (top right). It starts the game through Steam for Steam installs, or runs
  `Precinct.exe` directly otherwise. If mods can't load (missing or doubled loader, duplicate DLLs), it
  warns you first and offers the conflict resolver.

- **Loader filter** on the Browse tab: show only **MelonLoader** mods, **BepInEx** mods, mods that offer
  **both**, or mods that list **no loader** (mostly texture and livery packs). A mod with both builds also
  shows under MelonLoader and BepInEx. The loader comes from the mod page's requirements, or from its
  description when no loader is listed. A *Loader* column was added to the Browse and Installed lists.
- **Full mod descriptions**: the Browse tab shows the whole description from the mod page (formatting
  cleaned up, list items and links kept) under the summary, instead of a short box that cut long text off.
  Drag the bar between the description and the file list to give either more room. Line breaks in file
  descriptions and requirement notes now show properly.
- **Text wrapping**: help text in the dialogs now rewraps when a window is resized instead of being cut off,
  and conflict details wrap instead of scrolling sideways.

### 1.1.0 (2026-12-08)

- **Conflict checker and resolver** (*Installed > Check conflicts*). It finds:
  - files that more than one mod installs;
  - the same Nexus mod installed twice;
  - duplicate DLL assemblies, including copies this app didn't install;
  - MelonLoader and BepInEx installed together;
  - mods whose loader is missing.

  For shared files you pick whose copy to use, and the other copies are kept so you can switch back.
  You can also uninstall the extra copies of a mod, or disable duplicate DLLs. The install preview shows
  which installed mods a new file would overwrite, and you're told about conflicts right after an install.
- **Requirements finder** (*Browse > Requirements...* and *Installed > Check requirements*). Shows
  what a mod's Nexus page lists as requirements: other **Nexus mods** and **off-site** downloads
  (such as the mod loader), each with the author's notes and a link. Nexus mods are checked against
  what you've installed, and loaders against the game folder. *Find on Nexus tab* jumps straight to a
  missing Nexus requirement so you can install it. Missing requirements are also pointed out after an install.
- **Settings** (button at the top right): Nexus API key, `nxm://` handler (register / restore the previous
  one), storage, mod loader status, and the app version.
- **Portable mode** (in Settings): keeps settings, API key, backups and the mod list in a
  `PrecinctModPicker-data` folder next to the exe instead of `%APPDATA%`.
- **Mod loader links** in Settings to the official MelonLoader and BepInEx 6 pages. These are plain
  hyperlinks: the app doesn't download or install loaders.
- **BepInEx support**: new *BepInEx plugins* destination. DLLs default to it when the file is a BepInEx
  build or BepInEx is your only loader, and a `plugins\` folder in an archive merges into
  `BepInEx\plugins`. *Open loader log* opens whichever loader's log is newest.

### 1.0.0 (2026-12-08)

- First release: browse Nexus, free-account downloads through the `nxm://` handler, install preview with
  per-item destinations, installed-mod tracking with backups, uninstall, enable/disable, install from
  file, Steam game-folder detection, dark mode, single-exe build.

## Features

- **Browse** every The Precinct mod on Nexus (GraphQL API v2, with a REST v1 fallback): search,
  a MelonLoader / BepInEx / both filter, thumbnails, summaries, and each mod's files with Main/Optional
  first. Adult content is hidden by default.
- **Download with a free account**: *Install* opens the file's Nexus page, you click *Slow download*
  (Mod Manager Download), and the `nxm://` link comes back to the app. Premium accounts download directly.
- **Install preview**: archives are extracted (zip built in; 7z/rar through 7-Zip if installed) and each
  top-level item gets a destination you can change: `Mods`, `UserData`, `UserLibs`, `Plugins`,
  `BepInEx\plugins`, the game's data folder (`Precinct_Data`), the game folder, or Skip. The defaults are:
  - `.dll` files go to `Mods`, or to `BepInEx\plugins` for BepInEx builds;
  - folders named `Mods`/`UserData`/`UserLibs`/`Plugins`/`BepInEx`/`Precinct_Data` merge into the game folder;
  - loose Unity asset files (`.assets`, `.resS`, ...) go to `Precinct_Data`;
  - readmes are skipped.

  A column shows which installed mods each item would overwrite.
- **Installed tab**: every installed file is tracked per mod and anything overwritten is backed up.
  - The selected mod's picture, description and **its own settings** are shown next to the list;
    *Files* shows what it installed.
  - *Uninstall* restores the backups.
  - *Enable/Disable* renames `.dll` to `.dll.disabled` and back.
  - *Install from file...* handles manual downloads, and *Refresh install folder* adds mods you
    copied in by hand.
  - *Update* installs a newer version; *Check for updates* checks again now.
  - *Check conflicts* and *Check requirements* run the checks described above.
  - *Mod settings...* edits MelonLoader and BepInEx mod settings.
- **Shared asset files** (draft, opt-in): one deduplicated backup store for mods that replace the game's
  asset files, and a check for game updates that put the originals back.
- **Game folder** is found automatically in your Steam libraries, or use *Browse...* to pick `Precinct.exe`.
- **Dark mode** toggle (the first launch follows your Windows app theme).

## Requirements

- A legitimate copy of **The Precinct**. **There is no support for pirated copies of the game**: issues
  reported from them will be closed. Buy it on [Steam](https://store.steampowered.com/app/490110/The_Precinct/)
  to support [Fallen Tree Games](https://www.fallentreegames.com/), who made it.
- Windows 10 or 11 (uses the built-in .NET Framework 4 and Windows PowerShell 5.1)
- The Precinct with a mod loader: [MelonLoader](https://github.com/LavaGang/MelonLoader/releases) or
  [BepInEx 6 (bleeding edge, Unity IL2CPP x64)](https://builds.bepinex.dev/projects/bepinex_be). Use one, not both.
- A Nexus Mods account and your **personal API key** (Nexus > Settings > API Keys)
- Optional: [7-Zip](https://www.7-zip.org/) for `.7z` / `.rar` archives

## Getting started

1. Download **`PrecinctModPicker.exe`** from the [latest release](../../releases/latest) and put it anywhere.
   That one file is the whole app. You don't need the source code to use it.
2. Run it. It finds the game in your Steam libraries, or asks you to browse for `Precinct.exe`.
3. Open **Settings** (top right), click **Set API key...** and paste your key. It's checked with Nexus and
   stored encrypted with Windows DPAPI, so only your Windows account can read it.
4. Pick a mod and a file, then click **Install selected file**. The first time, the app asks before
   registering itself as the `nxm://` link handler for your Windows account.

### About the nxm:// handler

Free accounts can only download through a mod-manager link, so the app registers itself under
`HKCU\Software\Classes\nxm`. It **saves the previous handler** (Vortex, another manager) and forwards
links for other games to it. *Settings* shows the current state and can restore the previous handler.
If you move the exe, the registration follows it on the next launch.

## Where things are stored

`%APPDATA%\PrecinctModPicker\`, or `PrecinctModPicker-data\` next to the exe in portable mode.

| File / folder    | What it is                                                     |
|------------------|----------------------------------------------------------------|
| `config.json`    | Game folder, theme, saved previous nxm handler, account tier   |
| `apikey.dat`     | Your API key, DPAPI-encrypted (CurrentUser)                    |
| `installed.json` | Manifest: every file each mod installed                        |
| `backups\`       | Game files that a mod overwrote, restored on uninstall         |
| `versions\`      | Each mod's copy of files that several mods share (conflict resolver) |
| `downloads\`     | Downloaded archives                                            |
| `cache\`         | Saved Nexus answers (mod list, files, requirements)            |
| `config-backups\`| Mod settings files as they were before each save in the editor |
| `asset-store\`   | Shared asset files: game originals and mod copies, each kept once (`index.json` lists the originals) |
| `ratelimit.json` | Nexus API request counts                                       |

Turning portable mode on or off **moves** the data folder (nothing is copied or left behind) and restarts
the app. If the portable folder is already there, it is used as it is and nothing is moved again. A file
that is in use stays where it is and moves the next time. The DPAPI-encrypted key only opens for the same
Windows account, so on another PC you'll be asked for it again.

To remove the app: restore the nxm handler in Settings, uninstall your mods if you like,
then delete the exe and the data folder.

## Building from source

```
build.cmd
```

This produces `dist\PrecinctModPicker.exe` (`build.ps1 -Version 1.2.0` stamps a version). It needs no SDK: the build uses the C# compiler that
ships with .NET Framework 4 and embeds the PowerShell scripts in the exe.

You can also run straight from source:

```
powershell -NoProfile -ExecutionPolicy Bypass -STA -File src\ModPicker.ps1
```

| Path                     | Contents                                                       |
|--------------------------|----------------------------------------------------------------|
| `src\ModPicker.Core.ps1` | Nexus API, nxm handler, DPAPI, install/uninstall, conflicts, requirements, updates, settings files, shared asset files, portable mode (no UI) |
| `src\ModPicker.ps1`      | WinForms UI                                                    |
| `src\PmpNative.cs`       | Dark title bar, dark scrollbars, themed list drawing           |
| `src\Launcher.cs`        | The exe: hosts the embedded scripts in-process                 |
| `tools\New-AppIcon.ps1`  | Regenerates `src\app.ico`                                      |

## Releasing

Releases are built by GitHub Actions ([.github/workflows/release.yml](.github/workflows/release.yml)).
Push a version tag and the workflow builds the exe, runs the tests, and publishes a Release with
`PrecinctModPicker.exe` attached:

```
git tag v1.2.0
git push origin v1.2.0
```

The tag becomes the exe's version. To build without releasing, run the workflow by hand from the
Actions tab. The exe then appears as a downloadable artifact on that run.

## Tests

The tests use a temporary data folder and a fake game folder. They never touch your real game,
`%APPDATA%` or nxm handler.

```
powershell -ExecutionPolicy Bypass -File tests\Test-Core.ps1
powershell -ExecutionPolicy Bypass -File tests\Test-Nxm.ps1 [-Exe dist\PrecinctModPicker.exe]
powershell -ExecutionPolicy Bypass -File tests\Test-Gui.ps1 [-Exe dist\PrecinctModPicker.exe]
```

`Test-Gui` opens the window briefly and saves screenshots to `%TEMP%\pmp-shots`.

## Notes

- The exe is unsigned, so Windows SmartScreen may warn on first run. Some antivirus tools flag
  apps that host PowerShell. The full source is here, and you can build it yourself.
- This project is not affiliated with Nexus Mods, MelonLoader, BepInEx, or the developers or
  publishers of The Precinct.

## Credits

- [Nexus Mods](https://www.nexusmods.com) hosts the mods and the API this app uses. Browse
  [The Precinct on Nexus Mods](https://www.nexusmods.com/theprecinct), and thanks to the mod authors who share
  their work there.
- [Fallen Tree Games](https://www.fallentreegames.com/) made The Precinct.
