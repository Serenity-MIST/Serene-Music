//! Supabase Realtime (Phoenix channels over a websocket): `postgres_changes`.

use crate::engine::SupabaseSync;
use crate::*;
use futures::{SinkExt, StreamExt};
use serde_json::{Value, json};
use std::time::Duration;
use tokio_tungstenite::tungstenite::Message;

const TOPIC: &str = "realtime:serene";
const CONNECT_LIMIT: Duration = Duration::from_secs(15);
const HEARTBEAT: Duration = Duration::from_secs(25);
/// No frame from the server for this long (three missed heartbeats): reconnect.
const QUIET_LIMIT: Duration = Duration::from_secs(80);
/// A connection that is asked whether it still lives answers within this.
const ANSWER_LIMIT: Duration = Duration::from_secs(5);

fn ws_error(e: tokio_tungstenite::tungstenite::Error) -> SereneError {
    // The URL carries the key, so never print the error's own text blindly.
    let text = e.to_string();
    SereneError::Network(format!(
        "live connection failed: {}",
        text.split('?').next().unwrap_or("error")
    ))
}

/// `https://x` to `wss://x/realtime/v1/websocket?...` (ws for http, tests only).
pub(crate) fn ws_url(cfg: &SupabaseConfig) -> String {
    let base = if let Some(rest) = cfg.url.strip_prefix("https://") {
        format!("wss://{rest}")
    } else if let Some(rest) = cfg.url.strip_prefix("http://") {
        format!("ws://{rest}")
    } else {
        cfg.url.clone()
    };
    let key: String = url::form_urlencoded::byte_serialize(cfg.anon_key.as_bytes()).collect();
    format!("{base}/realtime/v1/websocket?apikey={key}&vsn=1.0.0")
}

fn join_message(token: &str) -> String {
    json!({
        "topic": TOPIC,
        "event": "phx_join",
        "payload": {
            "config": {
                "broadcast": {"self": false},
                "presence": {"key": ""},
                "postgres_changes": [{"event": "*", "schema": "public"}]
            },
            "access_token": token
        },
        "ref": "1",
        "join_ref": "1"
    })
    .to_string()
}

impl SupabaseSync {
    /// One live connection: join, then apply pushed rows until the socket drops
    /// (returns `Err`) or is closed (`Ok`).
    pub(crate) async fn realtime_session(&self) -> Result<()> {
        let cfg = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        let session = self
            .fresh_session()
            .await?
            .ok_or_else(|| SereneError::Auth("sign in first".into()))?;
        let connecting = tokio_tungstenite::connect_async(ws_url(&cfg));
        let (ws, _) = tokio::time::timeout(CONNECT_LIMIT, connecting)
            .await
            .map_err(|_| SereneError::Network("live connection timed out".into()))?
            .map_err(ws_error)?;
        let (mut sink, mut stream) = ws.split();
        sink.send(Message::Text(join_message(&session.access_token).into()))
            .await
            .map_err(ws_error)?;
        let mut sent_token = session.access_token.clone();
        let mut ref_n: u64 = 1;
        let mut hb = tokio::time::interval_at(tokio::time::Instant::now() + HEARTBEAT, HEARTBEAT);
        let mut last_heard = tokio::time::Instant::now();
        let mut answer_by: Option<tokio::time::Instant> = None;
        loop {
            tokio::select! {
                msg = stream.next() => {
                    last_heard = tokio::time::Instant::now();
                    answer_by = None;
                    match msg {
                        None => return Err(SereneError::Network("live connection closed".into())),
                        Some(Err(e)) => return Err(ws_error(e)),
                        Some(Ok(Message::Close(_))) => {
                            return Err(SereneError::Network("live connection closed".into()))
                        }
                        Some(Ok(Message::Text(t))) => {
                            if let Some(e) = self.handle_ws_text(t.as_str()).await? {
                                return Err(e);
                            }
                        }
                        Some(Ok(_)) => {}
                    }
                }
                _ = hb.tick() => {
                    // The server answers every heartbeat. Silence for this long
                    // means a dead connection (phone asleep, network switch),
                    // so reconnect and catch up instead of waiting for ever.
                    if last_heard.elapsed() > QUIET_LIMIT {
                        return Err(SereneError::Network("live connection went quiet".into()));
                    }
                    ref_n += 1;
                    let beat = json!({"topic": "phoenix", "event": "heartbeat", "payload": {}, "ref": ref_n.to_string()});
                    sink.send(Message::Text(beat.to_string().into())).await.map_err(ws_error)?;
                    // A refreshed token must reach the channel too.
                    if let Some(s) = self.fresh_session().await? {
                        if s.access_token != sent_token {
                            ref_n += 1;
                            let m = json!({"topic": TOPIC, "event": "access_token",
                                "payload": {"access_token": s.access_token}, "ref": ref_n.to_string()});
                            sink.send(Message::Text(m.to_string().into())).await.map_err(ws_error)?;
                            sent_token = s.access_token;
                        }
                    }
                }
                _ = self.relisten.notified() => {
                    // Back on screen: the phone may have slept through the end
                    // of this connection. It must answer now, or a new one opens.
                    ref_n += 1;
                    let beat = json!({"topic": "phoenix", "event": "heartbeat", "payload": {}, "ref": ref_n.to_string()});
                    sink.send(Message::Text(beat.to_string().into())).await.map_err(ws_error)?;
                    answer_by = Some(tokio::time::Instant::now() + ANSWER_LIMIT);
                }
                _ = async { tokio::time::sleep_until(answer_by.unwrap()).await }, if answer_by.is_some() => {
                    return Err(SereneError::Network("live connection did not answer".into()));
                }
            }
        }
    }

    /// Returns `Some(error)` when the server refused the join.
    async fn handle_ws_text(&self, text: &str) -> Result<Option<SereneError>> {
        let Ok(v) = serde_json::from_str::<Value>(text) else {
            return Ok(None);
        };
        let event = v.get("event").and_then(Value::as_str).unwrap_or("");
        let topic = v.get("topic").and_then(Value::as_str).unwrap_or("");
        let payload = v.get("payload").cloned().unwrap_or(Value::Null);
        match event {
            "phx_reply" => {
                let status = payload.get("status").and_then(Value::as_str).unwrap_or("");
                if status == "error" {
                    let reason = payload
                        .get("response")
                        .map(|r| r.to_string())
                        .unwrap_or_default();
                    tracing::warn!(topic, %reason, "realtime reply error");
                    let msg = format!("live updates: {reason}");
                    self.update_status(|s| s.last_error = Some(msg.clone()));
                    if topic == TOPIC {
                        return Ok(Some(SereneError::Network(msg)));
                    }
                } else if status == "ok"
                    && topic == TOPIC
                    && v.get("ref").and_then(Value::as_str) == Some("1")
                {
                    self.listening
                        .store(true, std::sync::atomic::Ordering::SeqCst);
                    let pending = self.sync_store.outbox_len().await.unwrap_or(0);
                    self.update_status(|s| {
                        if pending == 0 && !self.is_round_running() {
                            s.phase = SyncPhase::UpToDate;
                            s.last_error = None;
                        }
                    });
                    // Rows that changed between the last catch-up and this join
                    // would be missed, so catch up once more in the background.
                    if let Some(me) = self.me.upgrade() {
                        tokio::spawn(async move {
                            if let Err(e) = me.catch_up_live().await {
                                tracing::info!(error = %e, "live notes not read");
                            }
                            if let Err(e) = me.round().await {
                                tracing::warn!(error = %e, "catch-up after join failed");
                            }
                        });
                    }
                }
            }
            "phx_error" | "phx_close" if topic == TOPIC => {
                return Ok(Some(SereneError::Network("live channel closed".into())));
            }
            "postgres_changes" => {
                let data = payload.get("data").cloned().unwrap_or(Value::Null);
                self.apply_change(&data).await;
            }
            _ => {}
        }
        Ok(None)
    }

    async fn apply_change(&self, data: &Value) {
        let table = data.get("table").and_then(Value::as_str).unwrap_or("");
        let kind = data.get("type").and_then(Value::as_str).unwrap_or("");
        if kind == "DELETE" || !self.sync_store.synced_tables().iter().any(|t| t == table) {
            return;
        }
        let Some(mut record) = data.get("record").cloned().filter(Value::is_object) else {
            return;
        };
        if let Some(o) = record.as_object_mut() {
            o.remove("user_id");
            o.remove("server_updated_at");
        }
        if crate::live::is_live(table, &record) {
            return self.take_live(&record).await;
        }
        match self.apply_rows(table, &[record]).await {
            Ok((applied, _)) if applied > 0 => {
                self.emit(SyncEvent::RemoteChanges {
                    tables: vec![table.to_string()],
                    rows: applied,
                });
                if table == "playlists" {
                    if let Ok((api, s)) = self.connect().await {
                        self.pull_covers(&api, &s.user_id).await;
                    }
                }
            }
            Ok(_) => {}
            Err(e) => {
                // Usually a row that needs another one not here yet (a like
                // before its song). Pull again shortly, once the rest arrived.
                tracing::debug!(table, error = %e, "could not apply a live row; pulling again soon");
                self.pull_again_soon();
            }
        }
    }

    /// Run one catch-up round (upload + pull) in a moment, once the rows a
    /// skipped live row needs have arrived. A burst of misses shares one round.
    fn pull_again_soon(&self) {
        if self
            .repull_pending
            .swap(true, std::sync::atomic::Ordering::SeqCst)
        {
            return;
        }
        let me = self.me.clone();
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_millis(1500)).await;
            if let Some(s) = me.upgrade() {
                s.repull_pending
                    .store(false, std::sync::atomic::Ordering::SeqCst);
                if let Err(e) = s.round().await {
                    tracing::warn!(error = %e, "catch-up round failed");
                }
            }
        });
    }
}
