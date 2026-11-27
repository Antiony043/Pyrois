# Eous

![version](https://img.shields.io/badge/version-0.1.0-blue)
![license](https://img.shields.io/badge/license-AGPL--3.0--only-green)

Client companion patch (`Eous.exe` + `Corona.dll`) for Windows x64 targeting client version `CNBetaWin3.4.5`, built alongside Pyrois and Phaethon.

## Setup

1. Place `Eous.exe` and `Corona.dll` beside `ZenlessZoneZeroBeta.exe` (or click **Install patch to game folder** in the Pyrois desktop app).
2. Start the local server (`Pyrois.exe` or `Phaethon.exe`).
3. Run `Eous.exe` to launch the game (or `Eous.exe --check` to verify client hashes first).

## Building from Source

Requires Zig `0.17.0` (`../.zigversion`): [Windows x86_64](https://ziglang.org/download/0.17.0/zig-x86_64-windows-0.17.0.zip) · [All builds](https://ziglang.org/download/).

```powershell
zig version
zig build -Doptimize=ReleaseFast
zig build test
```

To build directly into `../dist/client-patch/`:

```powershell
zig build --prefix ../dist --prefix-exe-dir client-patch --prefix-lib-dir client-patch -Doptimize=ReleaseFast
```

## Optional Overrides (`eous/`)

Default connection settings (`http://127.0.0.1:20100`) are compiled into [src/defaults.zig](src/defaults.zig). Create `<game_dir>/eous/` only if you need custom endpoints or RSA public keys (`server_pc.json`, `sdk_public_key.xml`, `server_public_key.xml`, `crypto-string.txt`). Target client hashes and hook offsets are maintained in [src/cnbeta345.zig](src/cnbeta345.zig).

## License

> **Note:** Independently maintained; the author is **not** a member of or affiliated with ReversedRooms.

Connection offsets reference [remielle/thaumiel](https://git.xeondev.com/remielle/thaumiel) and [CovenantOfDayat/thaumiel](https://git.xeondev.com/CovenantOfDayat/thaumiel). Licensed under [AGPL-3.0-only](../LICENSE); see [THIRD_PARTY.md](THIRD_PARTY.md) and [Remielle-patch-AGPL-3.0.txt](licenses/Remielle-patch-AGPL-3.0.txt).
