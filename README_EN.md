<div align="center">
  <img src="assets/branding/Pyrois.png" alt="Pyrois" width="128" />
  <h1>Pyrois</h1>
  <p><a href="README.md">简体中文</a> | English</p>
  <p>
    <img src="https://img.shields.io/badge/version-0.2.3-blue" alt="version" />
    <img src="https://img.shields.io/badge/license-AGPL--3.0--only-green" alt="license" />
  </p>
</div>

A local single-player server emulator and native Windows x64 desktop workbench targeting client version `CNBetaWin3.5.1`. Protocol definitions, game data, and client hook offsets build on open-source research by **ReversedRooms** ([Zigie](https://git.xeondev.com/RiduTimes/zigie) and [Glider](https://git.xeondev.com/RiduTimes/glider)); Pyrois focuses on a native desktop workbench, isolated save/backup management, and out-of-the-box usability, bundling [Phaethon](https://github.com/Antiony043/Phaethon), [Eous](https://github.com/Antiony043/Eous), and [Zift](https://github.com/DynamiByte/Zift).

## Download & Quick Start

Download `Pyrois-0.2.3-win-x64.zip` from the **[Releases page](https://github.com/Antiony043/Pyrois/releases)**.

1. Prepare a compatible `CNBetaWin3.5.1` game client separately (not included in this repository or release archives).
2. Extract the archive to any writable folder (do not launch inside the ZIP viewer) and run `Pyrois.exe`.
3. On the **Run** tab, click **Select game...** and pick `ZenlessZoneZeroBeta.exe` in your game folder.
4. Make sure the game is closed, then click **Install patch to game folder** to copy `Eous.exe` and `Corona.dll` there (game files are never modified silently).
5. Click **Start server**, wait until status shows running, then click **Launch game**. Enter any local username and password at login to create an account and enter the city.

> Once in-game, use the sidebar to edit agents/equipment, back up saves, or apply `.ziff` updates.

## Features

- Local login & multi-account saves (including cross-user import as new UID & pre-built full-gear starter accounts)
- Overworld with main-city NPCs and exploration zones
- Training room (with live VR Photo Event toggle), Routine Cleanup, Notorious Hunt, Shiyu Defense & Deadly Assault (including retry & Trial/Extreme rotation switching)
- Agents, W-Engines, Drive Discs (in-game lock/discard/batch dismantle & fixed-slot random roll), Skins, Awakenings, Dynamic Wallpapers & Quick Teams
- Full Photo Mode unlocks & master mode persistence, keyboard/mouse keybind storage, 3-option voice pack overlay (keep current / latest / off, with pre-launch local cache mismatch warning & one-click align) & close-up camera dither removal
- External resource hotfix (`hotfix.zon`): manually check and apply one-click hotfixes or restore defaults from Settings without waiting for a full release rebuild
- Native Win32/D3D11 workbench with live/offline editing, account backups & export, bidirectional `.zon` save export/import & built-in `.ziff` updates
- Built-in local connection defaults (no manual key setup required)

## Repositories

- [Pyrois](https://github.com/Antiony043/Pyrois): Complete desktop workbench (`Pyrois.exe`) and full source tree
- [Phaethon](https://github.com/Antiony043/Phaethon): Standalone headless console server (`Phaethon.exe`)
- [Eous](https://github.com/Antiony043/Eous): Client patch (`Eous.exe` + `Corona.dll`)

## Building from Source

Requires Zig `0.17.1` (`.zigversion`): [Windows x86_64](https://ziglang.org/download/0.17.1/zig-x86_64-windows-0.17.1.zip) · [All builds](https://ziglang.org/download/).

```powershell
zig version
zig build --prefix dist -Doptimize=ReleaseFast
```

To build only the standalone console server (`Phaethon.exe`):

```powershell
zig build build-server --prefix dist -Doptimize=ReleaseFast
```

To build the client patch (`Eous.exe` / `Corona.dll`):

```powershell
Set-Location Eous
zig build --prefix ../dist --prefix-exe-dir client-patch --prefix-lib-dir client-patch -Doptimize=ReleaseFast
```

## Configuration

The server loads [phaethon.zon](packaging/phaethon.zon) (and an optional external [hotfix.zon](packaging/hotfix.zon)) beside the executable and listens on `127.0.0.1` (`20100/TCP`, `12401/TCP`, `20501/UDP`). Optional custom keys can be generated with `tools/New-PyroisServerKeys.ps1` and overridden in `phaethon.zon` or `<game_dir>/eous/`.

## Acknowledgements & Community

> **Note:** Pyrois is independently maintained. The author is **not** a member of or affiliated with ReversedRooms.

Built on open-source protocol research, game data schemas, and patch designs from **ReversedRooms** and **Xeon**:

- **Zigie**: [RiduTimes/zigie](https://git.xeondev.com/RiduTimes/zigie) · [remielle/remielle-legacy](https://git.xeondev.com/remielle/remielle-legacy)
- **Glider**: [RiduTimes/glider](https://git.xeondev.com/RiduTimes/glider) · [remielle/thaumiel](https://git.xeondev.com/remielle/thaumiel)
- **Dear ImGui**: [ocornut/imgui](https://github.com/ocornut/imgui)
- **Zift / Zstandard**: [DynamiByte/Zift](https://github.com/DynamiByte/Zift) · [facebook/zstd](https://github.com/facebook/zstd)
- **Application Icon**: Artwork by **won戏疯子** ([assets/branding/SOURCE.md](assets/branding/SOURCE.md))

ReversedRooms channels (please report Pyrois issues in this repository):

- [Zigie Discord](https://cecilia.xeondev.com) · [ReversedRooms Discord](https://discord.xeondev.com) · [ReversedRooms Telegram](https://t.me/reversedrooms)

## License

Licensed under [AGPL-3.0-only](LICENSE) and provided as-is without warranty. Third-party attributions are in [THIRD_PARTY.md](THIRD_PARTY.md).

> Provided strictly for personal local learning and offline single-player testing. Game client assets belong to their respective copyright holders.
