use crate::*;
use async_trait::async_trait;

/// Passphrase encryption for plugin API keys (crate `secrets`, part of A11).
///
/// Scheme in [`EncryptedBlob`] / [`KdfParams`]: Argon2id → 32-byte key,
/// XChaCha20-Poly1305. `KdfParams` are stored in the synced setting
/// `secrets.kdf` (through [`LibraryStore`]) so every device derives the same
/// key. The derived key lives only in memory (zeroized on lock); the
/// passphrase is never stored.
#[async_trait]
pub trait Secrets: Send + Sync {
    /// true if a passphrase has been set up (on any device; `secrets.kdf` exists).
    async fn is_set_up(&self) -> Result<bool>;
    /// First-time set-up: make salt + verifier, save `secrets.kdf`, unlock.
    /// Fails with `InvalidInput` if already set up or passphrase shorter than 8.
    async fn set_up(&self, passphrase: &str) -> Result<()>;
    /// Derive the key and check it against the verifier. `Decrypt` if wrong.
    async fn unlock(&self, passphrase: &str) -> Result<()>;
    /// Forget the key.
    fn lock(&self);
    fn is_unlocked(&self) -> bool;
    /// Encrypt a value. `Locked` if not unlocked.
    fn encrypt(&self, plaintext: &str) -> Result<EncryptedBlob>;
    /// Decrypt a value. `Locked` if not unlocked; `Decrypt` if tampered.
    fn decrypt(&self, blob: &EncryptedBlob) -> Result<String>;
    /// Re-key: returns the new params; callers re-encrypt stored secrets with
    /// [`Secrets::reencrypt`] in the same step.
    async fn change_passphrase(&self, old: &str, new: &str) -> Result<KdfParams>;
    /// Decrypt with the old key and encrypt with the current one (during change_passphrase).
    fn reencrypt(
        &self,
        blob: &EncryptedBlob,
        old_params: &KdfParams,
        old_passphrase: &str,
    ) -> Result<EncryptedBlob>;
}
