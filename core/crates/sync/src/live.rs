//! Live notes between the account's devices, over what is already there: a row
//! in the `settings` table, which Realtime hands to the other devices and row
//! level security keeps to the account. Such rows are never stored here, and
//! an old one is ignored, so it can't act later.

use crate::engine::SupabaseSync;
use crate::*;
use serde_json::{Value, json};
use std::sync::atomic::Ordering::SeqCst;

const PREFIX: &str = "remote.";
/// Notes sent while this device was not listening still count this long. A
/// device that plays says so every two minutes.
const STATE_AGE_MS: i64 = 150_000;
const COMMAND_AGE_MS: i64 = 30_000;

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
        // One at a time per name, so the last one sent is the last to arrive.
        let turn = self
            .live_send
            .lock()
            .entry(name.to_string())
            .or_default()
            .clone();
        let _turn = turn.lock().await;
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

    /// What was sent just before this device began to listen.
    pub(crate) async fn catch_up_live(&self) -> Result<()> {
        let (api, _) = self.connect().await?;
        let rows = api
            .get_rows(
                "settings",
                &[
                    ("select", "key,value_json,updated_at,updated_by".into()),
                    ("key", format!("like.{PREFIX}*")),
                    ("updated_at", format!("gt.{}", now_ms() - STATE_AGE_MS)),
                    ("order", "updated_at.asc".into()),
                ],
            )
            .await?;
        for r in rows.iter().filter(|r| is_live("settings", r)) {
            let at = r["updated_at"].as_i64().unwrap_or(0);
            let state = r["key"]
                .as_str()
                .is_some_and(|k| k.starts_with("remote.state."));
            let limit = if state { STATE_AGE_MS } else { COMMAND_AGE_MS };
            if now_ms() - at <= limit {
                self.take_live(r);
            }
        }
        Ok(())
    }

    /// A pushed live row: hand it on, unless this device sent it or had it.
    pub(crate) fn take_live(&self, row: &Value) {
        let text = |k: &str| row.get(k).and_then(Value::as_str).unwrap_or("");
        let from = text("updated_by");
        if from.is_empty() || from == self.library.device_id().0 {
            return;
        }
        if let Some(at) = row.get("updated_at").and_then(Value::as_i64) {
            let mut seen = self.live_seen.lock();
            if seen.get(text("key")).is_some_and(|last| at <= *last) {
                return;
            }
            seen.insert(text("key").to_string(), at);
        }
        let _ = self.live.send(LiveNote {
            name: text("key").trim_start_matches(PREFIX).to_string(),
            from: DeviceId(from.to_string()),
            value: row.get("value_json").cloned().unwrap_or(Value::Null),
        });
    }
}
