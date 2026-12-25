//! The person's AI keys: up to three, tried in their order.
//!
//! A key kept "only on this phone" is encrypted with a key that Android's key
//! store guards, in a device setting that never syncs. A key "saved to my
//! account" is encrypted with the passphrase before it syncs, like plugin
//! keys. This phone also keeps its own copy of it (encrypted the phone's way),
//! so the passphrase is typed once per phone and not at every start.

use crate::ai_api::{AiKeyInfo, AiProvider, NewAiKey};
use anyhow::{Result, bail};
use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use chacha20poly1305::aead::{Aead, AeadCore, KeyInit, OsRng};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};
use parking_lot::RwLock;
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serene_types as st;
use serene_types::traits::Services;
use std::collections::{BTreeMap, HashMap};

pub(crate) const MAX_KEYS: usize = 3;
const DEVICE: &str = "ai.keys.device";
pub(crate) const ONLINE: &str = "ai.keys.online";
const COPIES: &str = "ai.keys.copies";
const ORDER: &str = "ai.keys.order";
const USAGE: &str = "ai.keys.usage";

static DEVICE_KEY: RwLock<Option<[u8; 32]>> = RwLock::new(None);
/// One change at a time: every change reads a whole list and writes it back.
static CHANGES: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

#[derive(Clone, Serialize, Deserialize)]
pub(crate) struct Record {
    pub id: String,
    /// "gemini", "openai", "claude" or "other".
    pub provider: String,
    pub label: String,
    pub model: String,
    #[serde(default)]
    pub base_url: Option<String>,
    pub hint: String,
    #[serde(default)]
    pub paid: bool,
    #[serde(default)]
    pub daily_limit: u32,
}

/// A value encrypted with the phone's own key.
#[derive(Clone, Serialize, Deserialize)]
pub(crate) struct Sealed {
    nonce: String,
    ct: String,
}

#[derive(Clone, Serialize, Deserialize)]
struct DeviceEntry {
    #[serde(flatten)]
    rec: Record,
    sealed: Sealed,
}

#[derive(Clone, Serialize, Deserialize)]
struct OnlineEntry {
    #[serde(flatten)]
    rec: Record,
    blob: st::EncryptedBlob,
}

#[flutter_rust_bridge::frb(ignore)]
#[derive(Default, Serialize, Deserialize)]
struct Usage {
    day: String,
    counts: HashMap<String, u32>,
}

/// A key ready to use. Deliberately not `Debug`: the secret must never reach
/// a log line.
pub(crate) struct Usable {
    pub rec: Record,
    pub online: bool,
    pub used_today: u32,
    /// None: this phone can't read it (locked).
    pub secret: Option<String>,
}

pub(crate) fn provider_name(p: AiProvider) -> &'static str {
    match p {
        AiProvider::Gemini => "gemini",
        AiProvider::OpenAi => "openai",
        AiProvider::Claude => "claude",
        AiProvider::Other => "other",
    }
}

fn provider_of(name: &str) -> AiProvider {
    match name {
        "gemini" => AiProvider::Gemini,
        "openai" => AiProvider::OpenAi,
        "claude" => AiProvider::Claude,
        _ => AiProvider::Other,
    }
}

pub(crate) fn set_device_key(b64: &str) -> Result<()> {
    let Some(key) = B64
        .decode(b64.trim())
        .ok()
        .and_then(|b| <[u8; 32]>::try_from(b).ok())
    else {
        bail!("invalid input: the phone's key is not 32 bytes");
    };
    *DEVICE_KEY.write() = Some(key);
    Ok(())
}

pub(crate) fn seal(plain: &str) -> Result<Sealed> {
    let Some(key) = *DEVICE_KEY.read() else {
        bail!("This phone's secure storage isn't ready. Close Serene and open it again.");
    };
    let nonce = XChaCha20Poly1305::generate_nonce(&mut OsRng);
    let ct = XChaCha20Poly1305::new(&key.into())
        .encrypt(&nonce, plain.as_bytes())
        .map_err(|_| anyhow::anyhow!("The key could not be encrypted."))?;
    Ok(Sealed {
        nonce: B64.encode(nonce),
        ct: B64.encode(ct),
    })
}

pub(crate) fn open(sealed: &Sealed) -> Option<String> {
    let key = (*DEVICE_KEY.read())?;
    let nonce = <[u8; 24]>::try_from(B64.decode(&sealed.nonce).ok()?).ok()?;
    let ct = B64.decode(&sealed.ct).ok()?;
    let plain = XChaCha20Poly1305::new(&key.into())
        .decrypt(XNonce::from_slice(&nonce), ct.as_slice())
        .ok()?;
    String::from_utf8(plain).ok()
}

/// Missing or unreadable settings read as empty.
async fn device<T: DeserializeOwned + Default>(s: &Services, key: &str) -> Result<T> {
    let v = s.library.device_setting(key).await?;
    Ok(v.and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default())
}

async fn save_device<T: Serialize>(s: &Services, key: &str, value: &T) -> Result<()> {
    Ok(s.library
        .set_device_setting(key, &serde_json::to_value(value)?)
        .await?)
}

async fn online(s: &Services) -> Result<Vec<OnlineEntry>> {
    let v = s.library.setting(ONLINE).await?;
    // One bad entry (a newer app wrote it) must not hide the others.
    Ok(
        v.and_then(|v| serde_json::from_value::<Vec<serde_json::Value>>(v).ok())
            .unwrap_or_default()
            .into_iter()
            .filter_map(|e| serde_json::from_value(e).ok())
            .collect(),
    )
}

async fn save_online(s: &Services, list: &[OnlineEntry]) -> Result<()> {
    s.library
        .set_setting(ONLINE, &serde_json::to_value(list)?)
        .await?;
    s.sync.notify_local_change();
    Ok(())
}

fn today() -> String {
    chrono::Local::now().format("%Y-%m-%d").to_string()
}

/// Every key in the order they are tried.
pub(crate) async fn all(s: &Services) -> Result<Vec<Usable>> {
    let phone: Vec<DeviceEntry> = device(s, DEVICE).await?;
    let account = online(s).await?;
    let copies: BTreeMap<String, Sealed> = device(s, COPIES).await?;
    let usage: Usage = device(s, USAGE).await?;
    let order: Vec<String> = device(s, ORDER).await?;
    let day = today();
    let used = |id: &str| {
        if usage.day == day {
            usage.counts.get(id).copied().unwrap_or(0)
        } else {
            0
        }
    };
    let mut out: Vec<Usable> = Vec::new();
    for e in phone {
        out.push(Usable {
            used_today: used(&e.rec.id),
            secret: open(&e.sealed),
            online: false,
            rec: e.rec,
        });
    }
    for e in account {
        let secret = copies
            .get(&e.rec.id)
            .and_then(open)
            .or_else(|| s.secrets.decrypt(&e.blob).ok());
        out.push(Usable {
            used_today: used(&e.rec.id),
            secret,
            online: true,
            rec: e.rec,
        });
    }
    // Should one ever end up in a log line, it is blanked there.
    for secret in out.iter().filter_map(|k| k.secret.as_deref()) {
        crate::logging::add_secret(secret);
    }
    out.sort_by_key(|k| {
        order
            .iter()
            .position(|o| o == &k.rec.id)
            .unwrap_or(usize::MAX)
    });
    Ok(out)
}

pub(crate) fn info(k: &Usable) -> AiKeyInfo {
    AiKeyInfo {
        id: k.rec.id.clone(),
        provider: provider_of(&k.rec.provider),
        label: k.rec.label.clone(),
        model: k.rec.model.clone(),
        base_url: k.rec.base_url.clone(),
        hint: k.rec.hint.clone(),
        online: k.online,
        paid: k.rec.paid,
        used_today: k.used_today,
        daily_limit: k.rec.daily_limit,
        locked: k.secret.is_none(),
    }
}

/// The address for `Other`, tidied. Only https: the key travels in the request.
fn tidy_base(raw: Option<String>) -> Result<String> {
    let raw = raw.unwrap_or_default();
    let raw = raw.trim().trim_end_matches('/');
    let raw = raw.strip_suffix("/chat/completions").unwrap_or(raw);
    let ok = reqwest::Url::parse(raw).is_ok_and(|u| {
        u.scheme() == "https"
            && u.host_str().is_some()
            && u.username().is_empty()
            && u.password().is_none()
            && u.query().is_none()
    });
    if !ok {
        bail!("Type the service's web address. It must start with https://");
    }
    Ok(raw.to_string())
}

async fn encrypt_online(s: &Services, secret: &str) -> Result<st::EncryptedBlob> {
    if !s.secrets.is_set_up().await? {
        bail!("Set a passphrase first (Settings > Security), then save the key to your account.");
    }
    if !crate::secrets_api::unlocked(s).await? {
        bail!("Type your passphrase first (Settings > Security), then try again.");
    }
    Ok(s.secrets.encrypt(secret)?)
}

pub(crate) async fn add(s: &Services, new: NewAiKey) -> Result<AiKeyInfo> {
    let _guard = CHANGES.lock().await;
    let secret = new.key.trim().to_string();
    if secret.len() < 8 || !secret.chars().all(|c| c.is_ascii_graphic()) {
        bail!("That doesn't look like a key. Copy the whole key and paste it again.");
    }
    crate::logging::add_secret(&secret);
    let keys = all(s).await?;
    if keys.len() >= MAX_KEYS {
        bail!("You already have {MAX_KEYS} keys. Delete one to add another.");
    }
    if keys.iter().any(|k| k.secret.as_deref() == Some(&*secret)) {
        bail!("You already added this key.");
    }
    let base_url = match new.provider {
        AiProvider::Other => Some(tidy_base(new.base_url)?),
        _ => None,
    };
    let model = new.model.map(|m| m.trim().to_string()).unwrap_or_default();
    let model = match (model.is_empty(), super::client::usual_model(new.provider)) {
        (false, _) => model,
        (true, Some(m)) => m.to_string(),
        (true, None) => bail!("Type the model's name, as the service writes it."),
    };
    let label = match new.provider {
        AiProvider::Gemini => "Gemini".to_string(),
        AiProvider::OpenAi => "ChatGPT".to_string(),
        AiProvider::Claude => "Claude".to_string(),
        AiProvider::Other => base_url
            .as_deref()
            .and_then(|u| reqwest::Url::parse(u).ok())
            .and_then(|u| u.host_str().map(str::to_string))
            .unwrap_or_else(|| "Other".into()),
    };
    let tail: String = secret.chars().skip(secret.chars().count() - 4).collect();
    let rec = Record {
        id: st::SereneId::new().to_string(),
        provider: provider_name(new.provider).into(),
        label,
        model,
        base_url,
        hint: format!("…{tail}"),
        paid: new.paid,
        daily_limit: new.daily_limit,
    };
    put(s, rec.clone(), &secret, new.online).await?;
    let mut order: Vec<String> = keys.iter().map(|k| k.rec.id.clone()).collect();
    order.push(rec.id.clone());
    save_device(s, ORDER, &order).await?;
    tracing::info!(provider = %rec.provider, online = new.online, "AI key added");
    Ok(info(&Usable {
        rec,
        online: new.online,
        used_today: 0,
        secret: Some(secret),
    }))
}

/// Store one key in one place (it must not be in the other).
async fn put(s: &Services, rec: Record, secret: &str, to_account: bool) -> Result<()> {
    let sealed = seal(secret)?;
    if to_account {
        let blob = encrypt_online(s, secret).await?;
        let mut copies: BTreeMap<String, Sealed> = device(s, COPIES).await?;
        copies.insert(rec.id.clone(), sealed);
        save_device(s, COPIES, &copies).await?;
        let mut list = online(s).await?;
        list.push(OnlineEntry { rec, blob });
        save_online(s, &list).await
    } else {
        let mut list: Vec<DeviceEntry> = device(s, DEVICE).await?;
        list.push(DeviceEntry { rec, sealed });
        save_device(s, DEVICE, &list).await
    }
}

async fn take_from_account(s: &Services, id: &str) -> Result<()> {
    let mut list = online(s).await?;
    let before = list.len();
    list.retain(|e| e.rec.id != id);
    if list.len() != before {
        save_online(s, &list).await?;
    }
    let mut copies: BTreeMap<String, Sealed> = device(s, COPIES).await?;
    if copies.remove(id).is_some() {
        save_device(s, COPIES, &copies).await?;
    }
    Ok(())
}

async fn take_from_phone(s: &Services, id: &str) -> Result<()> {
    let mut list: Vec<DeviceEntry> = device(s, DEVICE).await?;
    list.retain(|e| e.rec.id != id);
    save_device(s, DEVICE, &list).await
}

pub(crate) async fn remove(s: &Services, id: &str) -> Result<()> {
    let _guard = CHANGES.lock().await;
    take_from_account(s, id).await?;
    take_from_phone(s, id).await?;
    let mut order: Vec<String> = device(s, ORDER).await?;
    order.retain(|o| o != id);
    save_device(s, ORDER, &order).await
}

pub(crate) async fn update(s: &Services, id: &str, paid: bool, limit: u32) -> Result<()> {
    let _guard = CHANGES.lock().await;
    let mut phone: Vec<DeviceEntry> = device(s, DEVICE).await?;
    if let Some(e) = phone.iter_mut().find(|e| e.rec.id == id) {
        e.rec.paid = paid;
        e.rec.daily_limit = limit;
        return save_device(s, DEVICE, &phone).await;
    }
    let mut account = online(s).await?;
    if let Some(e) = account.iter_mut().find(|e| e.rec.id == id) {
        e.rec.paid = paid;
        e.rec.daily_limit = limit;
        return save_online(s, &account).await;
    }
    bail!("That key isn't here any more.")
}

pub(crate) async fn set_online(s: &Services, id: &str, to_account: bool) -> Result<()> {
    let _guard = CHANGES.lock().await;
    let Some(k) = all(s).await?.into_iter().find(|k| k.rec.id == id) else {
        bail!("That key isn't here any more.");
    };
    if k.online == to_account {
        return Ok(());
    }
    let Some(secret) = k.secret else {
        bail!("Type your passphrase first (Settings > Security), then try again.");
    };
    // The new place first: a failure in between must not lose the key.
    put(s, k.rec, &secret, to_account).await?;
    if to_account {
        take_from_phone(s, id).await
    } else {
        take_from_account(s, id).await
    }
}

pub(crate) async fn reorder(s: &Services, ids: Vec<String>) -> Result<()> {
    let _guard = CHANGES.lock().await;
    save_device(s, ORDER, &ids).await
}

/// Count one request on a key.
pub(crate) async fn count(s: &Services, id: &str) -> Result<()> {
    let _guard = CHANGES.lock().await;
    let mut usage: Usage = device(s, USAGE).await?;
    let day = today();
    if usage.day != day {
        usage = Usage {
            day,
            counts: HashMap::new(),
        };
    }
    *usage.counts.entry(id.to_string()).or_default() += 1;
    save_device(s, USAGE, &usage).await
}

/// After the passphrase was typed on this phone: keep a copy of the account's
/// keys here, so it isn't needed at the next start. Also drops copies of keys
/// deleted on another phone.
///
/// Two phones that each set a passphrase before their first sync leave keys the
/// account's one passphrase can't open. The phone that still has its copy
/// encrypts such a key again, so one passphrase opens them all.
pub(crate) async fn keep_copies(s: &Services) -> Result<()> {
    let _guard = CHANGES.lock().await;
    let mut account = online(s).await?;
    let mut mended = false;
    let mut copies: BTreeMap<String, Sealed> = device(s, COPIES).await?;
    copies.retain(|id, _| account.iter().any(|e| &e.rec.id == id));
    for e in &mut account {
        let copy = copies.get(&e.rec.id).and_then(open);
        match (copy, s.secrets.decrypt(&e.blob)) {
            (None, Ok(secret)) => {
                copies.insert(e.rec.id.clone(), seal(&secret)?);
            }
            (Some(secret), Err(st::SereneError::Decrypt(_))) => {
                e.blob = s.secrets.encrypt(&secret)?;
                mended = true;
            }
            _ => {}
        }
    }
    save_device(s, COPIES, &copies).await?;
    if mended {
        save_online(s, &account).await?;
    }
    Ok(())
}

/// The passphrase changed: encrypt the account's keys with the new one.
pub(crate) async fn reencrypt(
    s: &Services,
    old_params: &st::KdfParams,
    old_passphrase: &str,
) -> Result<()> {
    let _guard = CHANGES.lock().await;
    let mut account = online(s).await?;
    if account.is_empty() {
        return Ok(());
    }
    let copies: BTreeMap<String, Sealed> = device(s, COPIES).await?;
    for e in &mut account {
        if s.secrets.decrypt(&e.blob).is_ok() {
            continue; // done before the change was cut off
        }
        // One the old passphrase never opened must not stop the others.
        let fresh = s
            .secrets
            .reencrypt(&e.blob, old_params, old_passphrase)
            .or_else(|err| match copies.get(&e.rec.id).and_then(open) {
                Some(secret) => s.secrets.encrypt(&secret),
                None => Err(err),
            });
        match fresh {
            Ok(blob) => e.blob = blob,
            Err(err) => tracing::warn!(error = %err, "an AI key stays under its old passphrase"),
        }
    }
    save_online(s, &account).await
}
