use super::*;
use serene_types::fakes::FakeLibraryStore;

fn store() -> Arc<dyn LibraryStore> {
    Arc::new(FakeLibraryStore::new(DeviceId::new()))
}

fn fast(store: &Arc<dyn LibraryStore>) -> SecretBox {
    SecretBox::with_cost(store.clone(), 1024, 1, 1)
}

const PASS: &str = "correct horse battery";

#[tokio::test]
async fn round_trip() {
    let s = store();
    let b = fast(&s);
    assert!(!b.is_set_up().await.unwrap());
    b.set_up(PASS).await.unwrap();
    assert!(b.is_set_up().await.unwrap() && b.is_unlocked());
    let blob = b.encrypt("sk-secret-key ñ 日本").unwrap();
    assert_eq!(blob.v, 1);
    assert_eq!(B64.decode(&blob.nonce).unwrap().len(), 24);
    assert!(!blob.ct.contains("secret"));
    assert_eq!(b.decrypt(&blob).unwrap(), "sk-secret-key ñ 日本");
    // random nonce: same text, different blobs
    assert_ne!(b.encrypt("x").unwrap(), b.encrypt("x").unwrap());
}

#[tokio::test]
async fn kdf_params_saved_in_setting() {
    let s = store();
    let b = fast(&s);
    b.set_up(PASS).await.unwrap();
    let v = s.setting(KDF_SETTING).await.unwrap().unwrap();
    let p: KdfParams = serde_json::from_value(v).unwrap();
    assert_eq!(p.algorithm, "argon2id");
    assert_eq!(B64.decode(&p.salt).unwrap().len(), 16);
    assert_eq!((p.memory_kib, p.iterations, p.parallelism), (1024, 1, 1));
    assert_eq!(p.verifier.v, 1);
}

#[tokio::test]
async fn wrong_passphrase_and_locked() {
    let s = store();
    let b = fast(&s);
    assert!(matches!(
        b.unlock(PASS).await,
        Err(SereneError::InvalidInput(_))
    ));
    b.set_up(PASS).await.unwrap();
    let blob = b.encrypt("v").unwrap();
    b.lock();
    assert!(!b.is_unlocked());
    assert!(matches!(b.encrypt("v"), Err(SereneError::Locked)));
    assert!(matches!(b.decrypt(&blob), Err(SereneError::Locked)));
    assert!(matches!(
        b.unlock("wrong passphrase").await,
        Err(SereneError::Decrypt(_))
    ));
    assert!(!b.is_unlocked());
    b.unlock(PASS).await.unwrap();
    assert_eq!(b.decrypt(&blob).unwrap(), "v");
}

#[tokio::test]
async fn tampered_blob_is_refused() {
    let s = store();
    let b = fast(&s);
    b.set_up(PASS).await.unwrap();
    let blob = b.encrypt("hello").unwrap();
    let mut raw = B64.decode(&blob.ct).unwrap();
    raw[0] ^= 1;
    let bad = EncryptedBlob {
        ct: B64.encode(raw),
        ..blob.clone()
    };
    assert!(matches!(b.decrypt(&bad), Err(SereneError::Decrypt(_))));
    let bad = EncryptedBlob {
        v: 2,
        ..blob.clone()
    };
    assert!(matches!(b.decrypt(&bad), Err(SereneError::Decrypt(_))));
    let bad = EncryptedBlob {
        nonce: "!!".into(),
        ..blob
    };
    assert!(matches!(b.decrypt(&bad), Err(SereneError::Decrypt(_))));
}

#[tokio::test]
async fn set_up_rules() {
    let s = store();
    let b = fast(&s);
    assert!(matches!(
        b.set_up("short").await,
        Err(SereneError::InvalidInput(_))
    ));
    // 7 characters, even though more bytes
    assert!(matches!(
        b.set_up("ééééééé").await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(!b.is_set_up().await.unwrap());
    b.set_up("ééééééée").await.unwrap();
    assert!(matches!(
        b.set_up(PASS).await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        fast(&s).set_up(PASS).await,
        Err(SereneError::InvalidInput(_))
    ));
}

#[tokio::test]
async fn second_device_unlocks_with_stored_params() {
    let s = store();
    let a = fast(&s);
    a.set_up(PASS).await.unwrap();
    let blob = a.encrypt("shared").unwrap();
    // other device uses a different default cost; the stored params win
    let b = SecretBox::with_cost(s.clone(), 2048, 3, 1);
    assert!(b.is_set_up().await.unwrap() && !b.is_unlocked());
    b.unlock(PASS).await.unwrap();
    assert_eq!(b.decrypt(&blob).unwrap(), "shared");
}

#[tokio::test]
async fn change_passphrase_and_reencrypt() {
    let s = store();
    let b = fast(&s);
    b.set_up(PASS).await.unwrap();
    let old_params: KdfParams =
        serde_json::from_value(s.setting(KDF_SETTING).await.unwrap().unwrap()).unwrap();
    let blob = b.encrypt("api-key").unwrap();

    assert!(matches!(
        b.change_passphrase("nope nope nope", "new passphrase")
            .await,
        Err(SereneError::Decrypt(_))
    ));
    assert!(matches!(
        b.change_passphrase(PASS, "short").await,
        Err(SereneError::InvalidInput(_))
    ));
    let new_params = b.change_passphrase(PASS, "new passphrase").await.unwrap();
    assert_ne!(new_params.salt, old_params.salt);
    let saved: KdfParams =
        serde_json::from_value(s.setting(KDF_SETTING).await.unwrap().unwrap()).unwrap();
    assert_eq!(saved, new_params);
    assert!(b.is_unlocked());
    // old blob can no longer be read directly, but reencrypt converts it
    assert!(matches!(b.decrypt(&blob), Err(SereneError::Decrypt(_))));
    assert!(matches!(
        b.reencrypt(&blob, &old_params, "wrong wrong wrong"),
        Err(SereneError::Decrypt(_))
    ));
    let fresh = b.reencrypt(&blob, &old_params, PASS).unwrap();
    assert_eq!(b.decrypt(&fresh).unwrap(), "api-key");

    // old passphrase is dead, new one works on another device
    let other = fast(&s);
    assert!(matches!(
        other.unlock(PASS).await,
        Err(SereneError::Decrypt(_))
    ));
    other.unlock("new passphrase").await.unwrap();
    assert_eq!(other.decrypt(&fresh).unwrap(), "api-key");
}

#[tokio::test]
async fn reencrypt_needs_unlock() {
    let s = store();
    let b = fast(&s);
    b.set_up(PASS).await.unwrap();
    let params: KdfParams =
        serde_json::from_value(s.setting(KDF_SETTING).await.unwrap().unwrap()).unwrap();
    let blob = b.encrypt("x").unwrap();
    b.lock();
    assert!(matches!(
        b.reencrypt(&blob, &params, PASS),
        Err(SereneError::Locked)
    ));
}

#[tokio::test]
async fn production_cost_works() {
    let s = store();
    let b = SecretBox::new(s.clone());
    b.set_up(PASS).await.unwrap();
    let p: KdfParams =
        serde_json::from_value(s.setting(KDF_SETTING).await.unwrap().unwrap()).unwrap();
    assert_eq!((p.memory_kib, p.iterations, p.parallelism), (19_456, 2, 1));
    let blob = b.encrypt("prod").unwrap();
    b.lock();
    b.unlock(PASS).await.unwrap();
    assert_eq!(b.decrypt(&blob).unwrap(), "prod");
}

#[tokio::test]
async fn a_kept_key_unlocks_again_until_the_passphrase_changes() {
    let store = store();
    let b = fast(&store);
    assert!(b.kept_key().is_none());
    b.set_up(PASS).await.unwrap();
    let blob = b.encrypt("api-key").unwrap();
    let kept = b.kept_key().unwrap();
    b.lock();
    assert!(b.kept_key().is_none());

    // The next start of the app.
    let next = fast(&store);
    assert!(!next.unlock_with_kept_key("AAAA").await.unwrap());
    assert!(!next.is_unlocked());
    assert!(next.unlock_with_kept_key(&kept).await.unwrap());
    assert!(next.check_unlocked().await.unwrap());
    assert_eq!(next.decrypt(&blob).unwrap(), "api-key");

    // Changed on another device: this one locks itself, and the kept key is no use.
    fast(&store)
        .change_passphrase(PASS, "another passphrase")
        .await
        .unwrap();
    assert!(!next.check_unlocked().await.unwrap());
    assert!(!next.is_unlocked());
    assert!(!next.unlock_with_kept_key(&kept).await.unwrap());
}
