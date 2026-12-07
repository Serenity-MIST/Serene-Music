# secrets

Passphrase encryption for plugin API keys before they sync: `serene_secrets::SecretBox` implements `serene_types::traits::Secrets`. Build step A11.

## Constructors

- `SecretBox::new(store: Arc<dyn LibraryStore>)`: production Argon2id cost for new set-ups: 19456 KiB memory, 2 iterations, 1 lane (OWASP minimum, phone-friendly).
- `SecretBox::with_cost(store, memory_kib, iterations, parallelism)`: custom cost (tests use `1024, 1, 1`).

## Behaviour

- Key: Argon2id to 32 bytes. Cipher: XChaCha20-Poly1305 with a random 24-byte nonce per value. `EncryptedBlob { v: 1, nonce, ct }`, base64 standard padded.
- `KdfParams` (random 16-byte salt, cost, verifier) are saved as JSON in the synced setting `secrets.kdf` through `LibraryStore::set_setting`. Unlocking always derives with the params read from that setting, so params written by another device win over this device's cost.
- The verifier is a fixed string encrypted with the key; `unlock` and `change_passphrase` use it to check a passphrase.
- `set_up`: `InvalidInput` if already set up or the passphrase is under 8 characters (characters, not bytes); then saves and unlocks.
- `unlock`: `InvalidInput` if not set up; `Decrypt` for a wrong passphrase.
- `lock` drops the key. The key lives in `Zeroizing<[u8; 32]>` behind a mutex and is wiped on lock or drop; the passphrase is never stored.
- `encrypt`/`decrypt`: `Locked` when locked; `Decrypt` for a tampered blob, wrong key, bad base64 or unknown `v`.
- `change_passphrase(old, new)`: checks old (`Decrypt` if wrong) and new length, makes a new salt and verifier at this box's cost, saves the setting, switches to the new key and returns the params. Re-encrypt stored secrets right after with `reencrypt(blob, old_params, old_passphrase)` (old params are the ones read before the change); it needs the box unlocked (`Locked` otherwise).
- Key derivation in async methods runs on `tokio::task::spawn_blocking`, so a Tokio runtime is required there. `encrypt`/`decrypt`/`reencrypt` are plain sync (`reencrypt` derives the old key on the calling thread).
