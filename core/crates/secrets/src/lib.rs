//! Serene core: `secrets` module. See README.md and core/CONTRACTS.md.
//! The trait this crate implements lives in `serene_types::traits`.
//!
//! [`SecretBox`] encrypts plugin API keys with a passphrase
//! (Argon2id + XChaCha20-Poly1305) before they sync.

use argon2::{Algorithm, Argon2, Params, Version};
use async_trait::async_trait;
use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as B64;
use chacha20poly1305::aead::{Aead, KeyInit};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};
use rand::RngCore;
use serene_types::traits::{LibraryStore, Secrets};
use serene_types::*;
use std::sync::{Arc, Mutex};
use zeroize::Zeroizing;

/// Setting that holds the [`KdfParams`] (synced).
pub const KDF_SETTING: &str = "secrets.kdf";
/// Production Argon2id cost (OWASP minimum profile; fine on a phone).
pub const DEFAULT_MEMORY_KIB: u32 = 19_456;
pub const DEFAULT_ITERATIONS: u32 = 2;
pub const DEFAULT_PARALLELISM: u32 = 1;
const ALGORITHM: &str = "argon2id";
const VERIFIER_TEXT: &str = "serene-secrets-verifier-v1";
const MIN_PASSPHRASE_CHARS: usize = 8;

type Key = Zeroizing<[u8; 32]>;

pub struct SecretBox {
    store: Arc<dyn LibraryStore>,
    memory_kib: u32,
    iterations: u32,
    parallelism: u32,
    key: Mutex<Option<Key>>,
}

fn decrypt_err(msg: &str) -> SereneError {
    SereneError::Decrypt(msg.to_string())
}

fn seal(key: &[u8; 32], plaintext: &str) -> Result<EncryptedBlob> {
    let cipher = XChaCha20Poly1305::new_from_slice(key)
        .map_err(|_| SereneError::Other("bad key length".into()))?;
    let mut nonce = [0u8; 24];
    rand::rng().fill_bytes(&mut nonce);
    let ct = cipher
        .encrypt(XNonce::from_slice(&nonce), plaintext.as_bytes())
        .map_err(|_| SereneError::Other("encryption failed".into()))?;
    Ok(EncryptedBlob {
        v: 1,
        nonce: B64.encode(nonce),
        ct: B64.encode(ct),
    })
}

fn open(key: &[u8; 32], blob: &EncryptedBlob) -> Result<String> {
    if blob.v != 1 {
        return Err(SereneError::Decrypt(format!(
            "unknown scheme version {}",
            blob.v
        )));
    }
    let nonce = B64
        .decode(&blob.nonce)
        .ok()
        .filter(|n| n.len() == 24)
        .ok_or_else(|| decrypt_err("bad nonce"))?;
    let ct = B64
        .decode(&blob.ct)
        .map_err(|_| decrypt_err("bad ciphertext"))?;
    let cipher = XChaCha20Poly1305::new_from_slice(key)
        .map_err(|_| SereneError::Other("bad key length".into()))?;
    let plain = Zeroizing::new(
        cipher
            .decrypt(XNonce::from_slice(&nonce), ct.as_ref())
            .map_err(|_| decrypt_err("wrong passphrase or tampered value"))?,
    );
    String::from_utf8(plain.to_vec()).map_err(|_| decrypt_err("not valid text"))
}

/// Derive the 32-byte key using exactly the cost and salt in `params`.
fn derive(passphrase: &str, params: &KdfParams) -> Result<Key> {
    if params.algorithm != ALGORITHM {
        return Err(SereneError::InvalidInput(format!(
            "unsupported key derivation: {}",
            params.algorithm
        )));
    }
    let salt = B64
        .decode(&params.salt)
        .map_err(|_| SereneError::InvalidInput("bad salt".into()))?;
    let p = Params::new(
        params.memory_kib,
        params.iterations,
        params.parallelism,
        Some(32),
    )
    .map_err(|e| SereneError::InvalidInput(format!("bad key derivation cost: {e}")))?;
    let argon = Argon2::new(Algorithm::Argon2id, Version::V0x13, p);
    let mut out: Key = Zeroizing::new([0u8; 32]);
    argon
        .hash_password_into(passphrase.as_bytes(), &salt, &mut out[..])
        .map_err(|e| SereneError::Other(format!("key derivation failed: {e}")))?;
    Ok(out)
}

/// Derive on a blocking thread so the async runtime is not stalled.
async fn derive_blocking(passphrase: &str, params: &KdfParams) -> Result<Key> {
    let pass = Zeroizing::new(passphrase.to_string());
    let params = params.clone();
    tokio::task::spawn_blocking(move || derive(&pass, &params))
        .await
        .map_err(|e| SereneError::Other(format!("key derivation task failed: {e}")))?
}

fn check_verifier(key: &[u8; 32], params: &KdfParams) -> Result<()> {
    match open(key, &params.verifier) {
        Ok(v) if v == VERIFIER_TEXT => Ok(()),
        _ => Err(decrypt_err("wrong passphrase")),
    }
}

fn check_new_passphrase(p: &str) -> Result<()> {
    if p.chars().count() < MIN_PASSPHRASE_CHARS {
        return Err(SereneError::InvalidInput(format!(
            "the passphrase needs at least {MIN_PASSPHRASE_CHARS} characters"
        )));
    }
    Ok(())
}

impl SecretBox {
    /// Production cost (Argon2id 19456 KiB, 2 passes, 1 lane).
    pub fn new(store: Arc<dyn LibraryStore>) -> Self {
        Self::with_cost(
            store,
            DEFAULT_MEMORY_KIB,
            DEFAULT_ITERATIONS,
            DEFAULT_PARALLELISM,
        )
    }

    /// Custom cost for new set-ups and passphrase changes (fast tests).
    /// Existing params in `secrets.kdf` always win when unlocking.
    pub fn with_cost(
        store: Arc<dyn LibraryStore>,
        memory_kib: u32,
        iterations: u32,
        parallelism: u32,
    ) -> Self {
        SecretBox {
            store,
            memory_kib,
            iterations,
            parallelism,
            key: Mutex::new(None),
        }
    }

    fn set_key(&self, k: Option<Key>) {
        *self.key.lock().unwrap_or_else(|e| e.into_inner()) = k;
    }

    fn with_key<T>(&self, f: impl FnOnce(&[u8; 32]) -> Result<T>) -> Result<T> {
        let guard = self.key.lock().unwrap_or_else(|e| e.into_inner());
        match guard.as_ref() {
            Some(k) => f(k),
            None => Err(SereneError::Locked),
        }
    }

    async fn params(&self) -> Result<Option<KdfParams>> {
        match self.store.setting(KDF_SETTING).await? {
            Some(v) => Ok(Some(serde_json::from_value(v)?)),
            None => Ok(None),
        }
    }

    /// Fresh salt + verifier for `passphrase` at this box's cost.
    async fn make_params(&self, passphrase: &str) -> Result<(KdfParams, Key)> {
        let mut salt = [0u8; 16];
        rand::rng().fill_bytes(&mut salt);
        let mut params = KdfParams {
            algorithm: ALGORITHM.to_string(),
            salt: B64.encode(salt),
            memory_kib: self.memory_kib,
            iterations: self.iterations,
            parallelism: self.parallelism,
            verifier: EncryptedBlob {
                v: 1,
                nonce: String::new(),
                ct: String::new(),
            },
        };
        let key = derive_blocking(passphrase, &params).await?;
        params.verifier = seal(&key, VERIFIER_TEXT)?;
        Ok((params, key))
    }
}

#[async_trait]
impl Secrets for SecretBox {
    async fn is_set_up(&self) -> Result<bool> {
        Ok(self.store.setting(KDF_SETTING).await?.is_some())
    }

    async fn set_up(&self, passphrase: &str) -> Result<()> {
        if self.is_set_up().await? {
            return Err(SereneError::InvalidInput(
                "a passphrase is already set up".into(),
            ));
        }
        check_new_passphrase(passphrase)?;
        let (params, key) = self.make_params(passphrase).await?;
        self.store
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
        let key = derive_blocking(passphrase, &params).await?;
        check_verifier(&key, &params)?;
        self.set_key(Some(key));
        Ok(())
    }

    fn lock(&self) {
        self.set_key(None);
    }

    fn is_unlocked(&self) -> bool {
        self.key.lock().unwrap_or_else(|e| e.into_inner()).is_some()
    }

    fn kept_key(&self) -> Option<String> {
        self.with_key(|k| Ok(B64.encode(k))).ok()
    }

    async fn unlock_with_kept_key(&self, key: &str) -> Result<bool> {
        let Some(params) = self.params().await? else {
            return Ok(false);
        };
        let Some(key) = B64
            .decode(key)
            .ok()
            .map(Zeroizing::new)
            .and_then(|b| <[u8; 32]>::try_from(b.as_slice()).ok())
            .map(Zeroizing::new)
        else {
            return Ok(false);
        };
        if check_verifier(&key, &params).is_err() {
            return Ok(false);
        }
        self.set_key(Some(key));
        Ok(true)
    }

    async fn check_unlocked(&self) -> Result<bool> {
        let params = self.params().await?;
        let fits = self.with_key(|k| Ok(params.is_some_and(|p| check_verifier(k, &p).is_ok())));
        if matches!(fits, Ok(false)) {
            self.lock();
        }
        Ok(fits.unwrap_or(false))
    }

    fn encrypt(&self, plaintext: &str) -> Result<EncryptedBlob> {
        self.with_key(|k| seal(k, plaintext))
    }

    fn decrypt(&self, blob: &EncryptedBlob) -> Result<String> {
        self.with_key(|k| open(k, blob))
    }

    async fn change_passphrase(&self, old: &str, new: &str) -> Result<KdfParams> {
        let current = self
            .params()
            .await?
            .ok_or_else(|| SereneError::InvalidInput("no passphrase is set up".into()))?;
        let old_key = derive_blocking(old, &current).await?;
        check_verifier(&old_key, &current)?;
        check_new_passphrase(new)?;
        let (params, key) = self.make_params(new).await?;
        self.store
            .set_setting(KDF_SETTING, &serde_json::to_value(&params)?)
            .await?;
        self.set_key(Some(key));
        Ok(params)
    }

    fn reencrypt(
        &self,
        blob: &EncryptedBlob,
        old_params: &KdfParams,
        old_passphrase: &str,
    ) -> Result<EncryptedBlob> {
        // Check we are unlocked before spending time on the old key.
        self.with_key(|_| Ok(()))?;
        let old_key = derive(old_passphrase, old_params)?;
        let plain = Zeroizing::new(open(&old_key, blob)?);
        self.with_key(|k| seal(k, &plain))
    }
}

#[cfg(test)]
mod tests;
