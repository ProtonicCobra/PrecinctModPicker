# Development & Testing

Back to the [README](../README.md).

## Building from source

```
build.cmd
```

This produces `dist\PrecinctModPicker.exe` and `dist\PrecinctModPicker-<version>.zip` (the exe with `LICENSE.txt` and a short `README.txt`). `build.ps1 -Version 1.2.0` stamps a version. It needs no SDK: the build uses the C# compiler that ships with .NET Framework 4 and embeds the PowerShell scripts in the exe.

You can also run straight from source:

```
powershell -NoProfile -ExecutionPolicy Bypass -STA -File src\ModPicker.ps1
```

## Architecture

| Path                     | Contents                                                       |
|--------------------------|----------------------------------------------------------------|
| `src\ModPicker.Core.ps1` | Nexus API, nxm handler, DPAPI, install/uninstall, conflicts, requirements, updates, settings files, BepInEx plugin IDs, readmes, shared asset files, portable mode (no UI) |
| `src\ModPicker.ps1`      | WinForms UI                                                    |
| `src\PmpNative.cs`       | Dark title bar, dark scrollbars, themed list drawing           |
| `src\Launcher.cs`        | The exe: hosts the embedded scripts in-process                 |
| `tools\New-AppIcon.ps1`  | Regenerates `src\app.ico`                                      |

## Releasing

Releases are built by GitHub Actions ([release.yml](../.github/workflows/release.yml)). Push a version tag and the workflow builds the exe, runs the tests, and publishes a Release with `PrecinctModPicker-<version>.zip` and `PrecinctModPicker.exe` attached:

```
git tag v1.2.0
git push origin v1.2.0
```

The tag becomes the exe's version. To build without releasing, run the workflow by hand from the Actions tab. The build then appears as a downloadable artifact on that run.

## Tests

The tests use a temporary data folder and a fake game folder. They never touch your real game, `%APPDATA%` or nxm handler.

```
powershell -ExecutionPolicy Bypass -File tests\Test-Core.ps1
powershell -ExecutionPolicy Bypass -File tests\Test-Nxm.ps1 [-Exe dist\PrecinctModPicker.exe]
powershell -ExecutionPolicy Bypass -File tests\Test-Gui.ps1 [-Exe dist\PrecinctModPicker.exe]
```

`Test-Gui` opens the window briefly and saves screenshots to `%TEMP%\pmp-shots`.

## License

Contributions are accepted under the same licence as the project: the [GNU General Public License v3.0 or later](../LICENSE).
