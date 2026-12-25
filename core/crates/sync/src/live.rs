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
/// After this the one who tapped was told that there is no answer.
const COMMAND_AGE_MS: i64 = 8_000;
/// Device setting: the last command taken from each device, so that opening
/// Serene again can't do it twice.
const TAKEN: &str = "remote.taken";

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
        let taken = self.library.device_setting(TAKEN).await?;
        if let Some(Value::Object(taken)) = taken {
            let mut seen = self.live_seen.lock();
            for (key, at) in taken {
                let last = seen.entry(key).or_insert(0);
                *last = at.as_i64().unwrap_or(0).max(*last);
            }
        }
        for r in rows.iter().filter(|r| is_live("settings", r)) {
            let at = r["updated_at"].as_i64().unwrap_or(0);
            let state = r["key"]
                .as_str()
                .is_some_and(|k| k.starts_with("remote.state."));
            let limit = if state { STATE_AGE_MS } else { COMMAND_AGE_MS };
            let late = now_ms() - at;
            // A clock far ahead would make an old note look new for ever.
            if late.abs() <= limit {
                let mut r = r.clone();
                if let Some(v) = r["value_json"].as_object_mut() {
                    v.insert("late_ms".into(), json!(late.max(0)));
                }
                self.take_live(&r).await;
            }
        }
        Ok(())
    }

    /// A pushed live row: hand it on, unless this device sent it or had it.
    pub(crate) async fn take_live(&self, row: &Value) {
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
        if text("key").starts_with("remote.command.") {
            let taken: serde_json::Map<String, Value> = self
                .live_seen
                .lock()
                .iter()
                .filter(|(k, _)| k.starts_with("remote.command."))
                .map(|(k, at)| (k.clone(), json!(at)))
                .collect();
            let _ = self.library.set_device_setting(TAKEN, &taken.into()).await;
        }
        let _ = self.live.send(LiveNote {
            name: text("key").trim_start_matches(PREFIX).to_string(),
            from: DeviceId(from.to_string()),
            value: row.get("value_json").cloned().unwrap_or(Value::Null),
        });
    }
}
