//! Your display name and profile picture. Saved on this device first (works
//! signed out); when signed in they also live on the account (name in the
//! user's metadata, picture in the private `covers` bucket as
//! `<user id>/avatar.<ext>`), and a sign-in on a new phone pulls them down.
//! A change that could not reach the account stays pending and is retried on
//! the next sync round and at app start.

use crate::changes_api::{LibraryChange, LibraryChangeKind};
use crate::state::{self, Core};
use serde_json::json;
use serene_sync::{
    PROFILE_AVATAR_DIRTY_KEY, PROFILE_AVATAR_KEY, PROFILE_NAME_DIRTY_KEY, PROFILE_NAME_KEY,
};
use std::path::PathBuf;
use std::sync::Arc;

/// Longest display name, in characters.
const MAX_NAME_CHARS: usize = 40;

/// Who you are in the app.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UserProfile {
    /// The name you chose, if any.
    pub display_name: Option<String>,
    /// Picture file on this device (`avatar.png`, `.jpg` or `.webp`), if there is one.
    pub avatar_path: Option<String>,
    /// Where the picture lives on your account (signed in with a picture), else None.
    pub avatar_url: Option<String>,
    /// The signed-in email, if any.
    pub email: Option<String>,
}

/// The folder that holds `avatar.<ext>` (png, jpg or webp).
fn data_dir(core: &Core) -> PathBuf {
    PathBuf::from(&core.config.data_dir)
}

fn announce(core: &Core) {
    let _ = core.changes.send(LibraryChange::new(
        LibraryChangeKind::Profile,
        None,
        Vec::new(),
    ));
}

/// Your name, picture and email. Used by: Profile and Settings.
pub async fn get_profile() -> anyhow::Result<UserProfile> {
    let core = state::core()?;
    let lib = &core.services.library;
    let display_name = lib
        .device_setting(PROFILE_NAME_KEY)
        .await?
        .and_then(|v| v.as_str().map(str::to_string))
        .filter(|n| !n.is_empty());
    let found = serene_sync::find_local_avatar(&data_dir(&core));
    let avatar_path = found
        .as_ref()
        .map(|(file, _)| file.to_string_lossy().into_owned());
    let session = core.services.sync.session().await.ok().flatten();
    let avatar_url = match (&session, &found) {
        (Some(s), Some((_, ext))) => Some(format!("covers/{}/avatar.{ext}", s.user_id)),
        _ => None,
    };
    Ok(UserProfile {
        display_name,
        avatar_path,
        avatar_url,
        email: session.and_then(|s| s.email),
    })
}

/// Set your display name (trimmed, 40 characters at most; None or empty
/// clears it). Saved here at once and sent to your account when signed in.
/// Used by: Profile "Edit".
pub async fn set_display_name(name: Option<String>) -> anyhow::Result<()> {
    let core = state::core()?;
    let name: String = name
        .unwrap_or_default()
        .trim()
        .chars()
        .take(MAX_NAME_CHARS)
        .collect();
    let lib = &core.services.library;
    let value = if name.is_empty() {
        serde_json::Value::Null
    } else {
        json!(name)
    };
    lib.set_device_setting(PROFILE_NAME_KEY, &value).await?;
    lib.set_device_setting(PROFILE_NAME_DIRTY_KEY, &json!(true))
        .await?;
    announce(&core);
    spawn_push(&core);
    Ok(())
}

/// Set your picture from an image file. It is copied into the app's data as
/// `avatar.png`, `avatar.jpg` or `avatar.webp`, by what the file really is
/// (PNG, JPEG or WebP; anything else is refused); None removes it. Saved
/// here at once and sent to your account when signed in.
/// Used by: Profile "Change picture".
pub async fn set_avatar(image_path: Option<String>) -> anyhow::Result<()> {
    let core = state::core()?;
    let lib = &core.services.library;
    let dir = data_dir(&core);
    match image_path.filter(|p| !p.trim().is_empty()) {
        Some(src) => {
            let bytes = std::fs::read(src.trim())
                .map_err(|e| anyhow::anyhow!("invalid input: could not read that picture ({e})"))?;
            let ext = serene_sync::detect_image_ext(&bytes).ok_or_else(|| {
                anyhow::anyhow!("invalid input: that picture isn't a PNG, JPEG or WebP")
            })?;
            serene_sync::remove_local_avatars(&dir);
            let file = dir.join(format!("avatar.{ext}"));
            std::fs::write(&file, &bytes)
                .map_err(|e| anyhow::anyhow!("storage error: could not save the picture ({e})"))?;
            lib.set_device_setting(PROFILE_AVATAR_KEY, &json!(file.to_string_lossy()))
                .await?;
        }
        None => {
            serene_sync::remove_local_avatars(&dir);
            lib.set_device_setting(PROFILE_AVATAR_KEY, &serde_json::Value::Null)
                .await?;
        }
    }
    lib.set_device_setting(PROFILE_AVATAR_DIRTY_KEY, &json!(true))
        .await?;
    announce(&core);
    spawn_push(&core);
    Ok(())
}

/// Remove your picture (same as `set_avatar(None)`). Used by: Profile "Remove picture".
pub async fn clear_avatar() -> anyhow::Result<()> {
    set_avatar(None).await
}

fn spawn_push(core: &Arc<Core>) {
    let core = core.clone();
    state::runtime().spawn(async move {
        sync_profile(&core, false).await;
    });
}

/// Bring the profile in line with the account (does nothing when signed
/// out). `prefer_remote` is for a fresh sign-in: the account wins. Failures
/// only log; the pending change stays and the next call retries it.
pub(crate) async fn sync_profile(core: &Core, prefer_remote: bool) {
    let Some(engine) = serene_sync::engine_for_library(&core.services.library) else {
        return;
    };
    if !matches!(core.services.sync.session().await, Ok(Some(_))) {
        return;
    }
    match engine.sync_profile(&data_dir(core), prefer_remote).await {
        Ok(true) => announce(core),
        Ok(false) => {}
        Err(e) => tracing::warn!(error = %e, "profile sync will retry later"),
    }
}
