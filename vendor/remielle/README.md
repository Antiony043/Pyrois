# Remielle Inputs & Attributions

`CNBetaWin3.4.5` inputs come from [remielle/remielle-legacy](https://git.xeondev.com/remielle/remielle-legacy) (`6394493c9d85ac79136919e32d991967e47a269b`) and [CovenantOfDayat/remielle](https://git.xeondev.com/CovenantOfDayat/remielle) (`d89f54a99f78707713b8e843f8a3778de543d1c8`).

- [`SOURCE.json`](SOURCE.json) pins **40** files (**34** verbatim Git blobs + **6** derived `CNBetaWin3.4.5` config tables), including `rmpb` generated Zig codecs (`vendor/remielle/rmpb/src/`), `assets/cnbeta345/` data tables, `initial_xorpad.bytes`, and [LICENSE](LICENSE).
- Server modules under `src/protocol/`, `src/game/`, and `src/server/` adapt logic from `7491865`, `6394493c`, and `d89f54a9` while retaining original ReversedRooms copyright notices and AGPL-3.0 terms (PRNG and battle/disc logic rewritten locally).
- Default local test RSA keys and dispatch secrets live in `src/protocol/defaults.zig` and remain overridable at runtime.
