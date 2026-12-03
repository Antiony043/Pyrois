# Remielle Inputs & Attributions

`CNBetaWin3.5.0` inputs come from [remielle/remielle-legacy](https://git.xeondev.com/remielle/remielle-legacy) (`2c45ce6bbfb63e4c4f5b12b85e1509805dabae0b`) and [cecilia/cecilia](https://git.xeondev.com/cecilia/cecilia) (formerly `CovenantOfDayat/remielle`, `e4ccd606572ca9d63a8f9f3d141a7365d29fc778`).

- [`SOURCE.json`](SOURCE.json) pins **45** files (**35** verbatim Git blobs + **10** converted/derived config tables), including `rmpb` generated Zig codecs (`vendor/remielle/rmpb/src/`), `assets/cnbeta350/` data tables, `initial_xorpad.bytes`, and [LICENSE](LICENSE).
- Server modules under `src/protocol/`, `src/game/`, and `src/server/` adapt logic from `7491865`, `2c45ce6b`, and `d89f54a9` while retaining original ReversedRooms copyright notices and AGPL-3.0 terms (PRNG and battle/disc logic rewritten locally).
- Default local test RSA keys and dispatch secrets live in `src/protocol/defaults.zig` and remain overridable at runtime.
