// SPDX-License-Identifier: AGPL-3.0-only
// Built-in CNBetaWin3.4.5 default client connection parameters for out-of-the-box local testing.
// Adapted from remielle/thaumiel (c737d647) assets/{server_pc.json,sdk_public_key.xml,server_public_key.xml}
// and src/dynlib.zig (AGPL-3.0). Copyright (c) 2026 ReversedRooms. Packaged 2026-11 by Antiony043 (Pyrois).
// External files in <game_dir>/eous/ override these defaults when present.

pub const server_pc_json: [:0]const u8 = @embedFile("defaults/server_pc.json");
pub const sdk_public_key_xml: [:0]const u8 = "<RSAKeyValue><Modulus>fAFnY/Uvl71DfY6oVnKoLON1s14UiRlCEA5YA2OGqMP0IFvS1wlj+d52N9tZLFXPjYVllh5wXB6AU9eux27lpec6Et8pV2lEYMFFqVbANgusDZNoySoea6hjWXy6NXEoLzPrlD+90H4yDqpUZ5ii25a8tLIn2RTEwbN3jn2NggE=</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>";
pub const server_public_key_xml: [:0]const u8 = sdk_public_key_xml;
pub const crypto_string: [:0]const u8 = "Server made by ReversedRooms. Join us on Discord at discord.gg/reversedrooms";
