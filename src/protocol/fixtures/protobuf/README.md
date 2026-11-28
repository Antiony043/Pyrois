# Protobuf Test Vectors

Reference encodings matching `rmpb` descriptors from `remielle/remielle-legacy` `2c45ce6bbfb63e4c4f5b12b85e1509805dabae0b` (`CNBetaWin3.5.0`) and compared byte-for-byte against the local Zig `0.17.0` codec ([`protobuf.zig`](../../protobuf.zig)); protocol inputs are pinned in [SOURCE.json](../../../../vendor/remielle/SOURCE.json).

| Message | Reference Hex Output |
|---|---|
| `.main` `PlayerGetTokenScRsp` (dummy `sign`/`uid`/`rand`) | `120c666978747572652d7369676e30f32738ee0360842a48c63d6a0c666978747572652d72616e64` |
| `.stable` `PacketHead{ .packet_id = 300, .ack_packet_id = 7 }` | `08ac025807` |
| `.main` `GetAvatarDataScRsp` (1 entry, `id=1011`) | `222a1890910140f52b20fd10480030f66a70c71b68ca6c28f21cd00deb5db85bfd70a00100a055ed0bc0600018da2c` |
| `.main` `GetWeaponDataScRsp` (1 entry, `id=12001, uid=20001`) | `30e8104215209a1150a03260bf51580040fba601788f1870dc56` |
| `.main` `SavePosInMainCityCsReq` | `70875328013a3609000000000000f83f0900000000000000c0090000000000000840110000000000000000110000000000805640110000000000000000` |
| `.main` `ModMainCityTimeCsReq{ .time_period = 3 }` | `388d2a` |
| `WeaponDressCsReq` (`1011`, `65536`) | `58865350e1c604` |
| `AvatarFavoriteCsReq` (`1021`) | `780110f417` |
| `QuickTeamModNameCsReq` (`slot=20`, `T20`) | `7a03543230209b6f` |
| `StartTrainingQuestCsReq` (`12254000`, `1011`) | `40e0dceb0530bd4b70f307` |

Run standalone codec tests from the repo root:

```powershell
$zigArgs = @('test', '--dep', 'wire_types', '--dep', 'wire_desc', '--dep', 'wire_stable', '-Mroot=src/protocol/protobuf_test.zig', '-Mwire_types=vendor/remielle/rmpb/src/pb.main.zig', '-Mwire_desc=vendor/remielle/rmpb/src/pb.main.desc.zig', '-Mwire_stable=vendor/remielle/rmpb/src/pb.stable.zig')
& zig @zigArgs
```
