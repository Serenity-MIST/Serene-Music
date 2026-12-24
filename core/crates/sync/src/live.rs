//! Live notes between the account's devices, over what is already there: a row
//! in the `settings` table, which Realtime hands to the other devices and row
//! level security keeps to the account. Such rows are never stored here, and
//! only a pushed one counts, so an old note can't act later.

use crate::engine::SupabaseSync;
use crate::*;
use serde_json::{Value, json};
use std::sync::atomic::Ordering::SeqCst;

const PREFIX: &str = "remote.";

/// Is this wire row a live note (not a setting to keep)?
pub(crate) fn is_live(table: &str, row: &Value) -> bool {
    table == "settings"
        && row
            .get("key")
            .and_then(Value::as_str)
            .is_some_and(|k| k.starts_with(PREFIX))
}

impl SupabaseSync {
    pub(crate) async fn do_send_live(&self, name: &str, value: Value) -> Result<()> {
        let (api, session) = self.connect().await?;
        // The server drops a write that isn't newer than the last one.
        let now = now_ms();
        let at = match self.live_clock.fetch_max(now, SeqCst) {
            last if last < now => now,
            _ => self.live_clock.fetch_add(1, SeqCst) + 1,
        };
        let row = json!({
            "user_id": session.user_id, "key": format!("{PREFIX}{name}"), "value_json": value,
            "updated_at": at, "updated_by": self.library.device_id().0, "deleted": false,
        });
        match api.post_rows("settings", &[row], false).await? {
            None => Ok(()),
            Some(why) => Err(SereneError::Other(format!("the note was refused: {why}"))),
        }
    }

    /// A pushed live row: hand it on, unless this device sent it.
    pub(crate) fn take_live(&self, row: &Value) {
        let text = |k: &str| row.get(k).and_then(Value::as_str).unwrap_or("");
        let from = text("updated_by");
        if from.is_empty() || from == self.library.device_id().0 {
            return;
        }
        let _ = self.live.send(LiveNote {
            name: text("key").trim_start_matches(PREFIX).to_string(),
            from: DeviceId(from.to_string()),
            value: row.get("value_json").cloned().unwrap_or(Value::Null),
        });
    }
}
