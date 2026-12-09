# Remielle Inputs & Attributions

`CNBetaWin3.5.1` inputs come from [remielle/remielle-legacy](https://git.xeondev.com/remielle/remielle-legacy) (`2c45ce6bbfb63e4c4f5b12b85e1509805dabae0b`) and [RiduTimes/zigie](https://git.xeondev.com/RiduTimes/zigie) (formerly `CovenantOfDayat/zinni` / `cecilia/cecilia` / `CovenantOfDayat/remielle`, `8d5790ec` for assets/descriptors and `cfc875dc050c1d53ab90edd3878f00e46c9853a2` for hotfix metadata).

- [`SOURCE.json`](SOURCE.json) pins **48** files (**22** verbatim Git blobs + **26** converted/derived config tables), including `rmpb` generated Zig codecs (`vendor/remielle/rmpb/src/`), `assets/cnbeta350/` data tables, `initial_xorpad.bytes`, and [LICENSE](LICENSE).
- Server modules under `src/protocol/`, `src/game/`, and `src/server/` adapt logic from `7491865`, `2c45ce6b`, and `d89f54a9` while retaining original ReversedRooms copyright notices and AGPL-3.0 terms (PRNG and battle/disc logic rewritten locally).
- Default local test RSA keys and dispatch secrets live in `src/protocol/defaults.zig` and remain overridable at runtime.
