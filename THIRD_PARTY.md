# Third-Party Notices & Licenses

Original Pyrois code is licensed under [AGPL-3.0-only](LICENSE) (`Copyright (C) 2026 Antiony043`). Target client: `CNBetaWin3.5.1` (`0.2.5`, Zig `0.17.1`, `x86_64-windows-gnu`).

| Component | Source & License |
|---|---|
| Remielle / Zigie ([remielle/remielle-legacy](https://git.xeondev.com/remielle/remielle-legacy) `2c45ce6b`, `7491865`; [RiduTimes/zigie](https://git.xeondev.com/RiduTimes/zigie), formerly `CovenantOfDayat/zinni` / `cecilia/cecilia` / `CovenantOfDayat/remielle`, `8d5790ec`, `cfc875dc`, `26fa9483`) | Protocol definitions, initial xorpad, 21 verbatim inputs + 26 converted/derived templates (`vendor/remielle/SOURCE.json`), default test RSA keys/secrets, and adapted logic; AGPL-3.0 ([vendor/remielle/LICENSE](vendor/remielle/LICENSE)) |
| Client public key parameter | `src/protocol/fixtures/crypto/client-public.bin` (`5ba34ba3...`), AGPL-3.0 |
| Eous / Corona ([remielle/thaumiel](https://git.xeondev.com/remielle/thaumiel) `43175d5d`, `f61aab00`; [RiduTimes/glider](https://git.xeondev.com/RiduTimes/glider), formerly `CovenantOfDayat/storyteller` / `cecilia/harp` / `CovenantOfDayat/thaumiel`, `ec3cc9af`) | Client hook offsets, SHA-256/PE checks, and built-in `CNBetaWin3.5.1` defaults; AGPL-3.0 ([Remielle-patch-AGPL-3.0.txt](Eous/licenses/Remielle-patch-AGPL-3.0.txt)) |
| [Dear ImGui](https://github.com/ocornut/imgui) (`v1.93.0`, `c1aaac65`) | Omar Cornut, MIT ([LICENSE.txt](vendor/imgui/LICENSE.txt)); ProggyClean / ProggyForever (MIT); Japanese glyph ranges from Agency for Cultural Affairs & Ministry of Justice Japan ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)); [stb.txt](packaging/stb.txt) |
| [Zift](https://github.com/DynamiByte/Zift) (`1.0.0-dev.2`, `5e572848`) & [Zstandard](https://github.com/facebook/zstd) | Compiled into `Pyrois.exe`; AGPL-3.0 ([LICENSE.txt](vendor/zift/LICENSE.txt)) & BSD ([zstd-LICENSE.txt](vendor/zift/zstd-LICENSE.txt)); includes xxHash (`vendor/zift/source/src/core/xxh128.zig`, Copyright (c) Yann Collet, BSD-2-Clause) and HDiffPatch (`vendor/zift/source/src/match/{index,rolling}.zig`, Copyright (c) 2012-2017 HouSisong, MIT) |
| Zig & runtime libraries | Zig (MIT); mingw-w64 / libc++ / libc++abi / libunwind |
| Branding icon | Original artwork by won戏疯子; hashes in [assets/branding/SOURCE.md](assets/branding/SOURCE.md) |
