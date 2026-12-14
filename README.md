# The Precinct Mod Picker

[![Latest release](https://img.shields.io/github/v/release/ProtonicCobra/PrecinctModPicker?logo=github&label=release)](https://github.com/ProtonicCobra/PrecinctModPicker/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/ProtonicCobra/PrecinctModPicker/total?logo=github&label=downloads)](https://github.com/ProtonicCobra/PrecinctModPicker/releases)
[![Release build](https://img.shields.io/github/actions/workflow/status/ProtonicCobra/PrecinctModPicker/release.yml?logo=github&label=build)](https://github.com/ProtonicCobra/PrecinctModPicker/actions/workflows/release.yml)
[![License: GPL-3.0](https://img.shields.io/github/license/ProtonicCobra/PrecinctModPicker?logo=github)](LICENSE)
[![Last commit](https://img.shields.io/github/last-commit/ProtonicCobra/PrecinctModPicker?logo=github)](https://github.com/ProtonicCobra/PrecinctModPicker/commits/main)

*This started as a personal project: a quick tool to browse and install mods for my own copy of The Precinct. It grew enough features that it seemed worth sharing.*

A small Windows mod browser and installer for **The Precinct** (MelonLoader and BepInEx mods from Nexus Mods). One portable `.exe`, nothing to install. Works with **free** Nexus accounts.

![Browse tab, dark mode](docs/screenshot-dark.png)

## Requirements

- A legitimate copy of **The Precinct**. **There is no support for pirated copies of the game**: issues reported from them will be closed. Buy it on [Steam](https://store.steampowered.com/app/490110/The_Precinct/) to support [Fallen Tree Games](https://www.fallentreegames.com/), who made it.
- Windows 10 or 11 (uses the built-in .NET Framework 4 and Windows PowerShell 5.1).
- The Precinct with a mod loader: [MelonLoader](https://github.com/LavaGang/MelonLoader/releases) or [BepInEx 6 (bleeding edge, Unity IL2CPP x64)](https://builds.bepinex.dev/projects/bepinex_be). Use one, not both.
- A Nexus Mods account and your **personal API key** (Nexus > Settings > API Keys).
- Optional: [7-Zip](https://www.7-zip.org/) for `.7z` / `.rar` archives.

## Getting started

1. Download **`PrecinctModPicker-<version>.zip`** from the [latest release](../../releases/latest), extract it anywhere you can write to, and keep the folder wherever you like. The zip holds the exe, its licence and a short readme. `PrecinctModPicker.exe` is the whole app. You don't need the source code to use it.
2. Run it. It finds the game in your Steam libraries, or asks you to browse for `Precinct.exe`.
3. Open **Settings** (top right), click **Set API key...** and paste your key. It's checked with Nexus and stored encrypted with Windows DPAPI, so only your Windows account can read it.
4. Pick a mod and a file, then click **Install selected file**. The first time, the app asks before registering itself as the `nxm://` link handler for your Windows account.

### About the `nxm://` handler

Free accounts can only download through a mod-manager link, so the app registers itself under `HKCU\Software\Classes\nxm`. It **saves the previous handler** (Vortex, another manager) and forwards links for other games to it. *Settings* shows the current state and can restore the previous handler. If you move the exe, the registration follows it on the next launch.

## Features

- **Browse** every The Precinct mod on Nexus (GraphQL API v2, with a REST v1 fallback): search, a MelonLoader / BepInEx / both filter, thumbnails, full descriptions, and each mod's files with Main/Optional first. Adult content is hidden by default.
- **Download with a free account**: *Install* opens the file's Nexus page, you click *Slow download* (Mod Manager Download), and the `nxm://` link comes back to the app. Premium accounts download directly.
- **Install preview**: archives are extracted (zip built in; 7z/rar through 7-Zip if installed) and each top-level item gets a destination you can change (`Mods`, `UserData`, `UserLibs`, `Plugins`, `BepInEx\plugins`, `BepInEx\config`, `Precinct_Data`, game folder, or Skip):
  - `.dll` files default to `Mods`, or `BepInEx\plugins` for BepInEx builds;
  - folders named `Mods` / `UserData` / `UserLibs` / `Plugins` / `BepInEx` / `Precinct_Data` merge into the game folder;
  - loose Unity asset files (`.assets`, `.resS`, ...) go to `Precinct_Data`;
  - BepInEx settings files (`.cfg`, `config` folders) go to `BepInEx\config`, and an update never overwrites the ones you have;
  - loose readmes aren't copied into the game (the app keeps them for the *Readme* view), and a column warns which installed mods an item would overwrite.
- **Installed tab**: every installed file is tracked per mod and anything overwritten is backed up.
  - View the selected mod's picture, description, and **its own settings** side-by-side, or switch to *Files* (installed paths, and each BepInEx plugin's settings file) or *Readme* (the author's notes on settings and keys).
  - BepInEx settings are found by the plugin ID inside the mod's DLL, and the app tells you when the game simply hasn't run yet to create them.
  - *Uninstall* restores backups; *Enable/Disable* renames `.dll` to `.dll.disabled` and back.
  - *Install from file...* handles manual downloads, and *Refresh install folder* detects mods copied in by hand.
  - *Update* installs newer releases, always the build for the loader the mod is installed for (MelonLoader or BepInEx). The *Date updated* column shows when each mod last changed, and the *Update* column shows the new file's date.
  - Requirements are checked by themselves before and after an install: if something the mod needs is missing, the requirements page opens with links to get it. *Check conflicts* and *Check requirements* verify loader compatibility, missing dependencies, and file overlaps for everything installed.
  - *Mod settings...* edits MelonLoader (`MelonPreferences.cfg`) and BepInEx (`BepInEx\config\*.cfg`) configs with type validation and automatic backups.
  - *Endorse* mods directly from the Browse or Installed tabs.
- **Shared asset files** (draft, opt-in): one deduplicated backup store (`asset-store\`) for mods that replace the game's Unity asset files, with detection when game updates or Steam verification restore original files.
- **Nexus API rate-limit protection**: local caching, request batching, hourly/daily caps, and automatic backoff.
- **Game launcher & theme**: *Play The Precinct* button (checks for broken mod setups first), automatic Steam library detection, portable mode toggle, and dark/light theme support.

## Where everything is stored

Data lives in `%APPDATA%\PrecinctModPicker\`, or `PrecinctModPicker-data\` next to the exe when **portable mode** is enabled in *Settings*.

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
| `readmes\`      | Each installed mod's readmes, for the *Readme* view            |
| `ratelimit.json` | Nexus API request counts                                       |

Turning portable mode on or off **moves** the data folder (nothing is copied or left behind) and restarts the app. If the portable folder is already there, it is used as it is and nothing is moved again. A file that is in use stays where it is and moves the next time. The DPAPI-encrypted key only opens for the same Windows account, so on another PC you'll be asked for it again.

**To remove the app:** restore the `nxm://` handler in *Settings*, uninstall your mods if you like, then delete the `.exe` and the data folder.

## More documentation

- [Changelog](CHANGELOG.md) — Full version history and release notes (`1.0.0` through `1.3.0`).
- [Development & Testing](docs/development.md) — Building from source, architecture overview, running tests, and releasing.

## Notes

- The exe is unsigned, so Windows SmartScreen may warn on first run. Some antivirus tools flag apps that host PowerShell. The full source is here, and you can build it yourself.
- This project is not affiliated with Nexus Mods, MelonLoader, BepInEx, or the developers or publishers of The Precinct.

## License

Copyright (C) 2026 ProtonicCobra

The Precinct Mod Picker is free software: you can redistribute it and/or modify it under the terms of the [GNU General Public License v3.0](LICENSE), or (at your option) any later version. It comes with no warranty. If you share a modified version, it must be under the same licence, with its source code.

## Credits

- [Nexus Mods](https://www.nexusmods.com) hosts the mods and the API this app uses. Browse [The Precinct on Nexus Mods](https://www.nexusmods.com/theprecinct), and thanks to the mod authors who share their work there.
- [Fallen Tree Games](https://www.fallentreegames.com/) made The Precinct.
