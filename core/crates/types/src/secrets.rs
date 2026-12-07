//! Encrypted values (plugin API keys) as stored and synced.

use serde::{Deserialize, Serialize};

/// A value encrypted with the user's passphrase. Stored as JSON in
/// `plugin_settings.value_json` when `is_secret = 1`; Supabase only ever sees this.
///
/// Scheme (v1): key = Argon2id(passphrase, salt from [`KdfParams`]);
/// ciphertext = XChaCha20-Poly1305(key, nonce, plaintext UTF-8). All base64 (standard, padded).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct EncryptedBlob {
    /// Scheme version, 1.
    pub v: u32,
    /// 24-byte nonce, base64.
    pub nonce: String,
    /// Ciphertext + tag, base64.
    pub ct: String,
}

/// Key-derivation settings, synced (setting `secrets.kdf`) so every device
/// derives the same key from the same passphrase. Contains no secret.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KdfParams {
    /// "argon2id"
    pub algorithm: String,
    /// 16+ random bytes, base64.
    pub salt: String,
    pub memory_kib: u32,
    pub iterations: u32,
    pub parallelism: u32,
    /// A known value encrypted with the key, to check a passphrase is right.
    pub verifier: EncryptedBlob,
}
