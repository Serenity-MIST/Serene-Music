//! [`FakeSecrets`]: passphrase "encryption" for tests. **Not real crypto.**

use super::util::{base64_decode, base64_encode, fnv1a};
use crate::traits::{LibraryStore, Secrets};
use crate::*;
use async_trait::async_trait;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

/// Setting key holding the [`KdfParams`] (same as the real crate).
pub const KDF_SETTING: &str = "secrets.kdf";
/// `KdfParams.algorithm` written by the fake, so nobody mistakes it for Argon2id.
pub const FAKE_ALGORITHM: &str = "fake-reversible";
const VERIFIER: &str = "serene-verifier";

/// Fake [`Secrets`]. **NOT REAL CRYPTO**: a blob is `v = 0` and
/// `ct = base64(reversed plaintext + NUL + key tag)`, where the key tag is an
/// FNV hash of passphrase + salt. Anyone can read the plaintext. It does
/// enforce the contract: `Locked` when locked, `Decrypt` for a wrong
/// passphrase, another key, a tampered blob or a non-zero version;
/// `InvalidInput` for set-up twice or a passphrase under 8 characters.
/// `secrets.kdf` is stored through [`LibraryStore::set_setting`].
pub struct FakeSecrets {
    library: Arc<dyn LibraryStore>,
    key: Mutex<Option<String>>,
    nonce: AtomicU64,
}

impl FakeSecrets {
    /// A locked fake with nothing set up (unless `secrets.kdf` already exists).
    pub fn new(library: Arc<dyn LibraryStore>) -> Self {
        FakeSecrets {
            library,
            key: Mutex::new(None),
            nonce: AtomicU64::new(1),
        }
    }

    fn key_tag(passphrase: &str, salt: &str) -> String {
        format!("{:016x}", fnv1a(format!("{passphrase}:{salt}").as_bytes()))
    }

    fn current_key(&self) -> Option<String> {
        self.key.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    fn set_key(&self, k: Option<String>) {
        *self.key.lock().unwrap_or_else(|e| e.into_inner()) = k;
    }

    fn seal(&self, key: &str, plaintext: &str) -> EncryptedBlob {
        let n = self.nonce.fetch_add(1, Ordering::Relaxed);
        let reversed: String = plaintext.chars().rev().collect();
        EncryptedBlob {
            v: 0,
            nonce: base64_encode(format!("fake-nonce-{n:012}").as_bytes()),
            ct: base64_encode(format!("{reversed}\0{key}").as_bytes()),
        }
    }

    fn open(key: &str, blob: &EncryptedBlob) -> Result<String> {
        if blob.v != 0 {
            return Err(SereneError::Decrypt(format!(
                "unknown scheme version {}",
                blob.v
            )));
        }
        let bytes =
            base64_decode(&blob.ct).ok_or_else(|| SereneError::Decrypt("bad ciphertext".into()))?;
        let text =
            String::from_utf8(bytes).map_err(|_| SereneError::Decrypt("bad ciphertext".into()))?;
        let (rev, tag) = text
            .rsplit_once('\0')
            .ok_or_else(|| SereneError::Decrypt("bad ciphertext".into()))?;
        if tag != key {
            return Err(SereneError::Decrypt(
                "wrong passphrase or tampered value".into(),
            ));
        }
        Ok(rev.chars().rev().collect())
    }

    async fn params(&self) -> Result<Option<KdfParams>> {
        match self.library.setting(KDF_SETTING).await? {
            Some(v) => Ok(Some(serde_json::from_value(v)?)),
            None => Ok(None),
        }
    }

    fn new_params(&self, passphrase: &str) -> (KdfParams, String) {
        let salt = base64_encode(uuid::Uuid::new_v4().as_bytes());
        let key = Self::key_tag(passphrase, &salt);
        let verifier = self.seal(&key, VERIFIER);
        (
            KdfParams {
                algorithm: FAKE_ALGORITHM.into(),
                salt,
                memory_kib: 0,
                iterations: 0,
                parallelism: 0,
                verifier,
            },
            key,
        )
    }
}

#[async_trait]
impl Secrets for FakeSecrets {
    async fn is_set_up(&self) -> Result<bool> {
        Ok(self.params().await?.is_some())
    }

    async fn set_up(&self, passphrase: &str) -> Result<()> {
        if self.is_set_up().await? {
            return Err(SereneError::InvalidInput(
                "a passphrase is already set up".into(),
            ));
        }
        if passphrase.chars().count() < 8 {
            return Err(SereneError::InvalidInput(
                "the passphrase needs at least 8 characters".into(),
            ));
        }
        let (params, key) = self.new_params(passphrase);
        self.library
            .set_setting(KDF_SETTING, &serde_json::to_value(&params)?)
            .await?;
        self.set_key(Some(key));
        Ok(())
    }

    async fn unlock(&self, passphrase: &str) -> Result<()> {
        let params = self
            .params()
            .await?
            .ok_or_else(|| SereneError::InvalidInput("no passphrase is set up".into()))?;
        let key = Self::key_tag(passphrase, &params.salt);
        match Self::open(&key, &params.verifier) {
            Ok(v) if v == VERIFIER => {
                self.set_key(Some(key));
                Ok(())
            }
            _ => Err(SereneError::Decrypt("wrong passphrase".into())),
        }
    }

    fn lock(&self) {
        self.set_key(None);
    }

    fn is_unlocked(&self) -> bool {
        self.current_key().is_some()
    }

    fn kept_key(&self) -> Option<String> {
        self.current_key()
    }

    async fn unlock_with_kept_key(&self, key: &str) -> Result<bool> {
        self.set_key(Some(key.to_string()));
        self.check_unlocked().await
    }

    async fn check_unlocked(&self) -> Result<bool> {
        let (Some(key), Some(params)) = (self.current_key(), self.params().await?) else {
            return Ok(false);
        };
        let fits = Self::open(&key, &params.verifier).ok().as_deref() == Some(VERIFIER);
        if !fits {
            self.lock();
        }
        Ok(fits)
    }

    fn encrypt(&self, plaintext: &str) -> Result<EncryptedBlob> {
        let key = self.current_key().ok_or(SereneError::Locked)?;
        Ok(self.seal(&key, plaintext))
    }

    fn decrypt(&self, blob: &EncryptedBlob) -> Result<String> {
        let key = self.current_key().ok_or(SereneError::Locked)?;
        Self::open(&key, blob)
    }

    async fn change_passphrase(&self, old: &str, new: &str) -> Result<KdfParams> {
        let params = self
            .params()
            .await?
            .ok_or_else(|| SereneError::InvalidInput("no passphrase is set up".into()))?;
        let old_key = Self::key_tag(old, &params.salt);
        if Self::open(&old_key, &params.verifier).ok().as_deref() != Some(VERIFIER) {
            return Err(SereneError::Decrypt("wrong passphrase".into()));
        }
        if new.chars().count() < 8 {
            return Err(SereneError::InvalidInput(
                "the passphrase needs at least 8 characters".into(),
            ));
        }
        let (new_params, key) = self.new_params(new);
        self.library
            .set_setting(KDF_SETTING, &serde_json::to_value(&new_params)?)
            .await?;
        self.set_key(Some(key));
        Ok(new_params)
    }

    fn reencrypt(
        &self,
        blob: &EncryptedBlob,
        old_params: &KdfParams,
        old_passphrase: &str,
    ) -> Result<EncryptedBlob> {
        let key = self.current_key().ok_or(SereneError::Locked)?;
        let plain = Self::open(&Self::key_tag(old_passphrase, &old_params.salt), blob)?;
        Ok(self.seal(&key, &plain))
    }
}
