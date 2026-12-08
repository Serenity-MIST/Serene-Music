//! Snoozed songs: kept out of every mix until a time passes. The list is the
//! synced setting [`SNOOZE_KEY`], a JSON object `{ "<track id>": until_ms }`.
//! Playing a snoozed song on purpose still works; only mixes and radio skip it.

use crate::MixService;
use serene_types::traits::LibraryStore;
use serene_types::{Result, SereneId, UnixMs};
use std::collections::{BTreeMap, HashSet};

/// Synced setting holding the snoozed songs.
pub const SNOOZE_KEY: &str = "snooze.tracks";

/// Every stored snooze (track id to "until" time), expired ones included.
pub async fn read_snoozes(lib: &dyn LibraryStore) -> Result<BTreeMap<String, UnixMs>> {
    Ok(lib
        .setting(SNOOZE_KEY)
        .await?
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default())
}

/// Save the snoozes, dropping the ones that ended before `now`.
pub async fn write_snoozes(
    lib: &dyn LibraryStore,
    mut map: BTreeMap<String, UnixMs>,
    now: UnixMs,
) -> Result<()> {
    map.retain(|_, until| *until > now);
    let value = serde_json::to_value(&map).unwrap_or_default();
    lib.set_setting(SNOOZE_KEY, &value).await
}

impl MixService {
    /// Songs snoozed right now (a failed read counts as "none").
    pub(crate) async fn snoozed_now(&self) -> HashSet<SereneId> {
        let now = self.now();
        crate::common::soft("snoozed songs", read_snoozes(self.library.as_ref()).await)
            .into_iter()
            .filter(|(_, until)| *until > now)
            .map(|(id, _)| SereneId::from(id.as_str()))
            .collect()
    }
}
