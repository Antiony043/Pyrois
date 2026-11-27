# RSA Test Vectors

Offline RSA/PKCS#1 v1.5 test fixtures computed from Remielle `749186529dacfdc543cec6af3485802cf9229852` (`rmcrypt/src/rsa.zig`) using the fixed plaintext `Phaethon protocol vector`. No private keys or credentials are shipped.

- `client-public.bin`: Client RSA public modulus and exponent (128 bytes big-endian each; AGPL-3.0, see `vendor/remielle/LICENSE`).
- `signed.bin`: SHA-256 DigestInfo PKCS#1 v1.5 type-1 signature sample (verified when local `test_keys` is provided).
- `incoming.bin` / `invalid-padding.bin`: Valid and malformed type-1 RSA encrypted blocks.
- `client-random.b64`: RSA-encrypted 8-byte little-endian client seed for handshake/xorpad tests.
