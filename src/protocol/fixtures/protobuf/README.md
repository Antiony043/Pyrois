# Protobuf Test Vectors

Reference encodings matching the `CNBetaWin3.5.1` descriptors from `CovenantOfDayat/zinni` `8d5790ec7f6b4da6d1774ec730e882529ac59de9` (`beta-3.5.1`) and compared byte-for-byte against the local Zig `0.17.0` codec ([`protobuf.zig`](../../protobuf.zig)); protocol inputs are pinned in [SOURCE.json](../../../../vendor/remielle/SOURCE.json).

Vectors are derived independently of this implementation: field order follows `vendor/remielle/rmpb/src/pb.main.zig`, field numbers and XOR keys come from the upstream `beta-3.5.1` descriptors, and the encoder follows the wire rules documented in `protobuf.zig`.

| Message | Reference Hex Output |
|---|---|
| `.main` `PlayerGetTokenScRsp` (dummy `sign`/`uid`/`rand`) | `7a0c666978747572652d7369676e188a18388f5470e2343094175a0c666978747572652d72616e64` |
| `.stable` `PacketHead{ .packet_id = 300, .ack_packet_id = 7 }` | `08ac025807` |
| `.main` `GetAvatarDataScRsp` (1 entry, `id=1011`) | `5a2d3095ea0120a83f58a27d080018f35b38f84368fc4128a00b789875a015a41f902bc601a87e00c01c9802980a0010fe3c` |
| `.main` `GetWeaponDataScRsp` (1 entry, `id=12001, uid=20001`) | `20ab28521538b70960873740e063580020f1e70128a35e109a33` |
| `.main` `SavePosInMainCityCsReq` | `68a92710012a3609000000000000f83f0900000000000000c0090000000000000840110000000000000000110000000000805640110000000000000000` |
| `.main` `ModMainCityTimeCsReq{ .time_period = 3 }` | `10f569` |
| `WeaponDressCsReq` (`1011`, `65536`) | `10f8316892b604` |
| `AvatarFavoriteCsReq` (`1021`) | `400170c87d` |
| `QuickTeamModNameCsReq` (`slot=20`, `T20`) | `4a0354323078e875` |
| `StartTrainingQuestCsReq` (`12254000`, `1011`) | `409de7eb0530a35e70f307` |

Run standalone codec tests from the repo root:

```powershell
$zigArgs = @('test', '--dep', 'wire_types', '--dep', 'wire_desc', '--dep', 'wire_stable', '-Mroot=src/protocol/protobuf_test.zig', '-Mwire_types=vendor/remielle/rmpb/src/pb.main.zig', '-Mwire_desc=vendor/remielle/rmpb/src/pb.main.desc.zig', '-Mwire_stable=vendor/remielle/rmpb/src/pb.stable.zig')
& zig @zigArgs
```
