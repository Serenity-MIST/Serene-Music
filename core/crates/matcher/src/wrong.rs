//! Uploads the person marked as the wrong one for a song ("Wrong song"). Kept
//! per song in the synced settings, so every device leaves them alone.

use serene_types::traits::LibraryStore;
use serene_types::{Result, SereneId, WRONG_UPLOADS_PREFIX};

fn key(track: &SereneId) -> String {
    format!("{WRONG_UPLOADS_PREFIX}{track}")
}

/// The `(plugin id, source id)` pairs never to use for `track`.
pub async fn wrong_uploads(
    library: &dyn LibraryStore,
    track: &SereneId,
) -> Result<Vec<(String, String)>> {
    let v = library.setting(&key(track)).await?;
    Ok(v.and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default())
}

/// Replace that list (empty: every upload may be used again).
pub async fn set_wrong_uploads(
    library: &dyn LibraryStore,
    track: &SereneId,
    list: &[(String, String)],
) -> Result<()> {
    library
        .set_setting(&key(track), &serde_json::json!(list))
        .await
}
