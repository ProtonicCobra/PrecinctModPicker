# Precinct Mod Picker

A small Windows mod browser and installer for **The Precinct** (MelonLoader mods from Nexus Mods).
One portable `.exe`, nothing to install. Works with **free** Nexus accounts.

![Browse tab, dark mode](docs/screenshot-dark.png)

## Features

- **Browse** every The Precinct mod on Nexus (GraphQL API v2, with a REST v1 fallback): search,
  thumbnails, summaries, and each mod's files with Main/Optional first. Adult content is hidden by default.
- **Download with a free account**: *Install* opens the file's Nexus page, you click *Slow download*
  (Mod Manager Download), and the `nxm://` link comes back to the app. Premium accounts download directly.
- **Install preview**: archives are extracted (zip built in; 7z/rar through 7-Zip if installed) and each
  top-level item gets a destination you can change: `Mods`, `UserData`, `UserLibs`, `Plugins`, the game
  folder, or Skip. Sensible defaults: `.dll` goes to `Mods`, folders named `Mods`/`UserData`/`UserLibs`/`Plugins`
  merge into the game folder, and readmes are skipped.
- **Installed tab**: every installed file is tracked per mod and anything overwritten is backed up.
  *Uninstall* restores the backups. *Enable/Disable* renames `.dll` to `.dll.disabled` and back.
  *Install from file...* handles manual downloads.
- **Game folder** is found automatically in your Steam libraries, or use *Browse...* to pick `Precinct.exe`.
- **Dark mode** toggle (the first launch follows your Windows app theme).

## Requirements

- Windows 10 or 11 (uses the built-in .NET Framework 4 and Windows PowerShell 5.1)
- The Precinct with [MelonLoader](https://github.com/LavaGang/MelonLoader) installed
- A Nexus Mods account and your **personal API key** (Nexus > Settings > API Keys)
- Optional: [7-Zip](https://www.7-zip.org/) for `.7z` / `.rar` archives

## Getting started

1. Download **`PrecinctModPicker.exe`** from the [latest release](../../releases/latest) and put it anywhere.
   That one file is the whole app. You don't need the source code to use it.
2. Run it. It finds the game in your Steam libraries, or asks you to browse for `Precinct.exe`.
3. Click **Nexus API key...** and paste your key. It's checked with Nexus and stored encrypted
   with Windows DPAPI, so only your Windows account can read it.
4. Pick a mod and a file, then click **Install selected file**. The first time, the app asks before
   registering itself as the `nxm://` link handler for your Windows account.

### About the nxm:// handler

Free accounts can only download through a mod-manager link, so the app registers itself under
`HKCU\Software\Classes\nxm`. It **saves the previous handler** (Vortex, another manager) and forwards
links for other games to it. The *nxm:// handler* button shows the current state and restores the
previous handler. If you move the exe, the registration follows it on the next launch.

## Where things are stored

`%APPDATA%\PrecinctModPicker\`

| File / folder    | What it is                                                     |
|------------------|----------------------------------------------------------------|
| `config.json`    | Game folder, theme, saved previous nxm handler, account tier   |
| `apikey.dat`     | Your API key, DPAPI-encrypted (CurrentUser)                    |
| `installed.json` | Manifest: every file each mod installed                        |
| `backups\`       | Game files that a mod overwrote, restored on uninstall         |
| `downloads\`     | Downloaded archives                                            |

To remove the app: restore the nxm handler with its button, uninstall your mods if you like,
then delete the exe and that folder.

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
| `src\ModPicker.Core.ps1` | Nexus API, nxm handler, DPAPI, extract/install/uninstall (no UI) |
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
- This project is not affiliated with Nexus Mods or the developers or publishers of The Precinct.
