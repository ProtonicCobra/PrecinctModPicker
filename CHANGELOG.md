# Changelog

All notable changes to **The Precinct Mod Picker** are documented in this file.

## [1.3.2] - Unreleased

- **Updates keep your loader**: A mod installed for BepInEx only ever updates to the BepInEx file, and a MelonLoader mod to the MelonLoader file, even when the author renames files, moves the old one to Old versions, or the mod was added with *Refresh install folder*. If Nexus only has a newer file for the other loader, the app says so instead of guessing. The update installs with the same loader (the preview title says which), and a download that holds both builds only installs yours.
- **Date updated column** on the Installed tab: when each mod was last installed or updated. Updating keeps the first-install date (the *Installed* column) and records the update date. The *Update* column shows the new file's upload date (`v1.2 available (2026-12-14)`).
- **Requirements checked automatically**: Clicking *Install* on the Browse tab first checks whether you have everything the mod needs. If something is missing, the requirements page opens with *Find on Nexus tab* and *Open page* to get it; you can still install anyway. After any install (including links from the Nexus site), missing requirements open the same page straight away instead of asking first.
- README: GitHub badges for the latest release, downloads, build, licence and last commit.

## [1.3.1] - 2026-12-14

- **Readme view**: The Installed tab now has *Settings | Files | Readme*. Mod authors explain their settings, keys and folders in the readme, so you can read what a setting does right next to it. Works for MelonLoader and BepInEx mods alike. The app keeps its own copy of each mod's readmes when you install it, including loose `README.txt` files that aren't copied into the game (every mod has one, and they would overwrite each other). For mods installed earlier, the readmes they put in the game folder are shown. A mod with several readmes gets a picker.
- **BepInEx mod settings are easier to find**: BepInEx names a plugin's settings file after the plugin's ID (`BepInEx\config\<id>.cfg`), which often has nothing in common with the mod's name. The app now reads the ID from the mod's DLL, so the Installed tab always shows the right settings for a BepInEx mod, and *Files* lists each plugin with its settings file.
- **"Why are there no settings?"**: When BepInEx (or MelonLoader) is installed but the game hasn't been started since, the app says so and names the file each mod will get, instead of showing an empty panel. Loaders and mods only write their settings the first time the game runs, and BepInEx's first start takes a few minutes.
- **BepInEx downloads**: `.cfg` files and `config` folders now go to `BepInEx\config` (they used to land in `BepInEx\plugins`), and an update never overwrites a settings file you already have.
- **Licensed under the GNU GPL v3.0 or later**. Each release now has `PrecinctModPicker-<version>.zip`: the exe with the licence and a short readme.

## [1.3.0] - 2026-12-09

- **Installed tab mod details & inline settings**: Selecting a mod on the Installed tab now shows its picture, name, Nexus page link, and description just like the Browse tab. Below that are **that mod's own settings**, ready to edit and save (with a drop-down when it has multiple settings files). *Files* switches to the list of files it installed. Settings are matched to the mod by its name, its DLLs and plugin folder, and the "created by plugin" line BepInEx writes. *Mod settings...* still shows every settings file.
- **Shared asset files (draft, off by default)**: Some mods replace the game's own Unity asset files (`Precinct_Data\sharedassets*.assets`, `resources.assets`, `.resS`, level files, bundles) instead of adding a DLL. Turn on *Settings > Shared asset files* and, for mods installed after that:
  - the game's originals and each mod's copies are kept **once each** in a backup store (`asset-store\`), however many mods use the same file, instead of a full copy per mod;
  - *Disable* puts the original back and *Enable* puts the mod's copy back (a DLL rename can't switch these files);
  - when a game update or Steam's *Verify integrity of game files* restores the game's files, the app notices at the next start (or with *Check asset files now*), saves the new originals, and asks whether to put the mods' copies back or keep the game's files and disable those mods;
  - *Restore original asset files* puts every original back at once, and uninstalling restores the newest original. *Settings* shows how much the store holds.
- Loose `.assets` / `.resS` files in a download now default to the game's data folder (*Game data* in the install preview).
- **Works on smaller screens**: Every window fits the screen it opens on, button rows wrap onto a second line instead of being cut off, headings and notes rewrap as windows are resized, and the picture shrinks on short windows. The main window can be made smaller (`760 x 480`).
- **Portable mode moves data instead of copying it**, so no old copy is left behind in `%APPDATA%`. If the data was already moved (for example, the portable folder is already there), nothing is moved again.
- **Program update check enabled**: *Settings > Updates* looks for a newer release on GitHub once a day and links to it. It never downloads or replaces itself.
- Every window of the app now shows the app icon.
- Includes all changes from `1.2.1` below.

## [1.2.1] - 2026-12-09 *(included in 1.3.0)*

- **Endorse mods** from the app: added an *Endorse* button on the Browse tab, and *Endorse on Nexus* when right-clicking a mod on the Installed tab (which also has *Open mod page on Nexus* and *Mod settings...*). Click again to withdraw an endorsement. Requires an API key. Nexus only accepts endorsements for mods downloaded with your account a few minutes after download, and the app explains this in plain words. Endorsements are read once and cached for an hour.
- **Fixed**: The Installed tab title wrapped onto two lines when updates were available (`Installed (6) - 1 update` now fits on one line, and the tab widens to fit).

## [1.2.0] - 2026-12-09

- **Mod update checker**: Like the Nexus site, an installed mod counts as out of date when Nexus lists a newer version, or a newer file was uploaded after you installed it. The *Update* column on the Installed tab shows `vX available`, the tab title shows how many updates there are, and the *Update* button installs the new file and removes the old version (a disabled mod stays disabled). It matches the file that replaces yours so mods with separate MelonLoader and BepInEx builds update to the right variant, and page-only edits are ignored. Runs when the mod list loads (toggleable in *Settings > Updates*) or via *Check for updates*, querying at most 10 changed mods per check.
- **Refresh install folder** (Installed tab): Finds manually installed mods—DLLs and plugin folders in `Mods`, `Plugins`, `UserLibs`, `BepInEx\plugins`, and `BepInEx\patchers` not yet tracked, including disabled ones. Tick the ones to add. Where a name clearly matches a Nexus mod, it links automatically for update and requirement checks. Nothing in the game folder is changed, and `UserData` settings are left alone. Also lists tracked mods whose files were deleted manually so you can remove them and restore backed-up files.
- **Mod settings editor** (*Installed > Mod settings...*), for mods without an in-game options menu:
  - MelonLoader mods (`UserData\MelonPreferences.cfg`, one page per mod) and BepInEx plugins (`BepInEx\config\*.cfg`) get a generated form with checkboxes for booleans, drop-downs for choices, range-checked numbers, descriptions, and a *Default* button where known.
  - Other config files in `UserData` (`.json`, `.toml`, `.cfg`, `.ini`, ...) open in a text editor with JSON validation before saving.
  - Only modified lines are rewritten, preserving comments and order. The previous file is backed up first (keeping the last 10 per file in `config-backups\`).
  - Warns if The Precinct is running, as loaders rewrite config files on game exit. A mod's settings appear after it has run once.
- **Program update check** placeholder added in *Settings > Updates* (activated in `1.3.0`).
- Combined the Installed tab's *Open game folder*, *Open Mods folder*, and *Open loader log* buttons into a single *Open...* menu, which also opens `BepInEx\plugins`.
- **Fixed**: *Check requirements* on the Installed tab failed when more than one Nexus mod was installed.

## [1.1.1] - 2026-12-08 *(included in 1.2.0)*

- **Nexus API rate-limit compliance**: Stays well below Nexus's 20,000 daily / 500 hourly limits:
  - **Saved lists**: Reuses the mod list for 15 minutes, file lists for 30 minutes, and requirements for 1 hour. *Refresh* reloads at most once a minute.
  - **Fewer requests**: Batches ~20 mods per requirement check and validates the API key once a day instead of every launch.
  - **Local caps**: Stops at 250 requests/hour and 2,500 requests/day while monitoring remaining headers from Nexus.
  - **Burst & Cloudflare protection**: Enforces at least 0.4 s between requests, caps at 30 requests/minute, and debounces file loading while scrolling.
  - **Exponential backoff**: On HTTP 429 / Cloudflare error 1015, waits the requested retry window (30 s default), doubles on repeat hits (`60 s`, `120 s`, ...), and pauses until the next hour after 5 consecutive hits while displaying cached data and plain-English status messages.
  - **Usage metrics**: *Settings > Nexus API usage* displays request counts.
- **Play The Precinct** button (top right): Launches via Steam for Steam installs, or runs `Precinct.exe` directly. Warns before launch if mods cannot load (missing or duplicate loaders, duplicate DLLs) and offers the conflict resolver.
- **Loader filter** on the Browse tab: Filter by **MelonLoader**, **BepInEx**, **both**, or **no loader** (such as texture and livery packs), inferred from mod requirements or descriptions. Added a *Loader* column to Browse and Installed lists.
- **Full mod descriptions**: Displays the entire cleaned mod description on the Browse tab with a draggable splitter bar between description and file list, plus proper line breaks in file descriptions and requirement notes.
- **Text wrapping**: Dialog help text and conflict details now rewrap dynamically on resize instead of clipping or scrolling sideways.

## [1.1.0] - 2026-12-08

- **Conflict checker and resolver** (*Installed > Check conflicts*): Detects files installed by multiple mods, duplicate installs of the same Nexus mod, duplicate DLL assemblies (including manually installed ones), MelonLoader and BepInEx installed simultaneously, and mods missing their loader. Lets you choose which mod's shared file is active while preserving other copies to switch back, uninstall duplicate copies, or disable duplicate DLLs. Install preview also warns about overwrites ahead of time.
- **Requirements finder** (*Browse > Requirements...* and *Installed > Check requirements*): Lists required **Nexus mods** and **off-site** downloads (such as loaders) with author notes and links, checking installed mods and loaders automatically. *Find on Nexus tab* jumps straight to missing Nexus dependencies.
- **Settings dialog** (top right): Configure Nexus API key, `nxm://` handler registration/restoration, storage, mod loader status, and app version.
- **Portable mode** (in *Settings*): Stores settings, API key, backups, and mod tracking in `PrecinctModPicker-data\` beside the executable instead of `%APPDATA%`.
- **Mod loader links** in *Settings* pointing to official MelonLoader and BepInEx 6 pages.
- **BepInEx support**: Added *BepInEx plugins* destination (`BepInEx\plugins`), automatic merging for `plugins\` archive folders, and *Open loader log* opening whichever loader's log is newest.

## [1.0.0] - 2026-12-08

- Initial release: browse Nexus Mods, free-account downloads via `nxm://` handler, install preview with per-item destinations, installed-mod tracking with file backups, uninstall, enable/disable, install from local file, Steam game-folder detection, dark mode, and single-exe build.
