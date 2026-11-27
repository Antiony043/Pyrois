# Protobuf Test Vectors

Reference encodings generated with upstream `rmpb` from `remielle/remielle-legacy` `6394493c9d85ac79136919e32d991967e47a269b` (`CNBetaWin3.4.5`) and compared byte-for-byte against the local Zig `0.17.0` codec ([`protobuf.zig`](../../protobuf.zig)); protocol inputs are pinned in [SOURCE.json](../../../../vendor/remielle/SOURCE.json).

| Message | Reference Hex Output |
|---|---|
| `.main` `PlayerGetTokenScRsp` (dummy `sign`/`uid`/`rand`) | `7a0c666978747572652d7369676e40987310920720f23050e4510a0c666978747572652d72616e64` |
| `.stable` `PacketHead{ .packet_id = 300, .ack_packet_id = 7 }` | `08ac025807` |
| `.main` `GetAvatarDataScRsp` (1 entry, `id=1011`) | `422d28a3f80108da6448e34a580060813050f91440cc3568867478ff028073b40fa0069359d03f00b06aaa79f8190050b976` |
| `.main` `GetWeaponDataScRsp` (1 entry, `id=12001, uid=20001`) | `20b518721518d71f28f47c089928200060f4f40138a246688d5b` |
| `.main` `SavePosInMainCityCsReq` | `70ef1f78011a3609000000000000f83f0900000000000000c0090000000000000840110000000000000000110000000000805640110000000000000000` |
| `.main` `ModMainCityTimeCsReq{ .time_period = 3 }` | `38b742` |
| `WeaponDressCsReq` (`1011`, `65536`) | `50ac4960dee304` |
| `AvatarFavoriteCsReq` (`1021`) | `480108b73a` |
| `QuickTeamModNameCsReq` (`slot=20`, `T20`) | `3a03543230708055` |
| `StartTrainingQuestCsReq` (`12254000`, `1011`) | `58b8adeb0538de3950f307` |

Run standalone codec tests from the repo root:

```powershell
$zigArgs = @('test', '--dep', 'wire_types', '--dep', 'wire_desc', '--dep', 'wire_stable', '-Mroot=src/protocol/protobuf_test.zig', '-Mwire_types=vendor/remielle/rmpb/src/pb.main.zig', '-Mwire_desc=vendor/remielle/rmpb/src/pb.main.desc.zig', '-Mwire_stable=vendor/remielle/rmpb/src/pb.stable.zig')
& zig @zigArgs
```
