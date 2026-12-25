//! See what the person's other signed-in device is playing and control it:
//! play, pause, skip, seek, shuffle, repeat and volume, or take over its queue
//! and place. It uses the sync engine's live notes, so both devices must be on
//! and signed in; a private session shows nothing.
//!
//! Notes: `state.<device>` (what plays there), `hello.<device>` (who is there?
//! answer with your state) `command.<to>.<from>`
//! and `queue.<to>.<from>` (the answer to the command "handover").

use crate::frb_generated::StreamSink;
use crate::models::RepeatMode;
use crate::state;
use futures::StreamExt;
use serde_json::{Value, json};
use serene_types as st;

/// What a device is playing.
#[derive(Debug, Clone, PartialEq)]
pub struct RemoteState {
    pub track_id: String,
    pub title: String,
    pub artist: String,
    pub cover_url: Option<String>,
    pub playing: bool,
    pub position_ms: i64,
    pub duration_ms: i64,
    /// 0.0..=1.0, the person's own volume in Serene.
    pub volume: f64,
    pub shuffle: bool,
    pub repeat: RepeatMode,
    /// Its song is still loading: the place stands still.
    pub loading: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RemoteAction {
    Play,
    Pause,
    Next,
    Previous,
    Volume,
    /// To `value` milliseconds into the song.
    Seek,
    /// `value` 1 = on, 0 = off.
    Shuffle,
    /// `value` 0 = off, 1 = all, 2 = one.
    Repeat,
    /// Send me your queue: I want to play it here.
    Handover,
}

/// The queue of another device, to go on with here.
#[derive(Debug, Clone, PartialEq)]
pub struct RemoteQueue {
    pub track_ids: Vec<String>,
    pub index: u32,
    pub position_ms: i64,
    /// It played when it sent this, so its place moves on.
    pub playing: bool,
    pub shuffle: bool,
    pub repeat: RepeatMode,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RemoteEventKind {
    /// What it plays now; `state` is None when it stopped sharing or has nothing.
    Changed,
    /// It asks this device to do `action`; `value` is what the action says.
    Command,
    /// It wants to know what plays here: report again.
    Hello,
    /// Its queue, asked for with [`RemoteAction::Handover`]; `queue` is None
    /// when its song isn't known here yet.
    Queue,
    /// Signed in or out here: what was known of other devices is over.
    Account,
}

/// Something from another device.
#[derive(Debug, Clone, PartialEq)]
pub struct RemoteEvent {
    pub kind: RemoteEventKind,
    pub device_id: String,
    pub device_name: String,
    pub state: Option<RemoteState>,
    pub action: Option<RemoteAction>,
    pub value: f64,
    pub queue: Option<RemoteQueue>,
    /// The song a command is about; None from an older Serene.
    pub track_id: Option<String>,
    /// How long ago it was sent, when this device was not listening then.
    pub late_ms: i64,
}

fn action_name(a: RemoteAction) -> &'static str {
    match a {
        RemoteAction::Play => "play",
        RemoteAction::Pause => "pause",
        RemoteAction::Next => "next",
        RemoteAction::Previous => "previous",
        RemoteAction::Volume => "volume",
        RemoteAction::Seek => "seek",
        RemoteAction::Shuffle => "shuffle",
        RemoteAction::Repeat => "repeat",
        RemoteAction::Handover => "handover",
    }
}

/// The value an action may carry, or None when it can't be used.
fn fit_value(a: RemoteAction, value: f64) -> Option<f64> {
    let most = match a {
        RemoteAction::Volume | RemoteAction::Shuffle => 1.0,
        RemoteAction::Repeat => 2.0,
        RemoteAction::Seek => 86_400_000.0, // a day
        _ => 0.0,
    };
    value.is_finite().then(|| value.clamp(0.0, most))
}

fn repeat_name(r: RepeatMode) -> &'static str {
    match r {
        RepeatMode::Off => "off",
        RepeatMode::All => "all",
        RepeatMode::One => "one",
    }
}

fn read_repeat(v: &Value) -> RepeatMode {
    match v.get("repeat").and_then(Value::as_str) {
        Some("all") => RepeatMode::All,
        Some("one") => RepeatMode::One,
        _ => RepeatMode::Off,
    }
}

/// Set by the sync engine on a note that was sent before this device began to
/// listen. Any other note is new, whatever the two clocks say.
fn late(v: &Value) -> i64 {
    v.get("late_ms").and_then(Value::as_i64).unwrap_or(0).max(0)
}

fn state_json(s: &RemoteState) -> Value {
    json!({
        "track_id": s.track_id, "title": s.title, "artist": s.artist, "cover": s.cover_url,
        "playing": s.playing, "position_ms": s.position_ms, "duration_ms": s.duration_ms,
        "volume": s.volume.clamp(0.0, 1.0), "shuffle": s.shuffle,
        "repeat": repeat_name(s.repeat), "loading": s.loading,
        "at": st::now_ms(),
    })
}

fn read_state(v: &Value) -> Option<RemoteState> {
    let text = |k: &str| v.get(k).and_then(Value::as_str).map(str::to_string);
    let ms = |k: &str| v.get(k).and_then(Value::as_i64).unwrap_or(0).max(0);
    let playing = v.get("playing").and_then(Value::as_bool)?;
    let loading = v.get("loading").and_then(Value::as_bool).unwrap_or(false);
    let moved_on = if playing && !loading { late(v) } else { 0 };
    let duration_ms = ms("duration_ms");
    let mut position_ms = ms("position_ms") + moved_on;
    if duration_ms > 0 {
        position_ms = position_ms.min(duration_ms);
    }
    Some(RemoteState {
        track_id: text("track_id")?,
        title: text("title")?,
        artist: text("artist").unwrap_or_default(),
        cover_url: text("cover").filter(|u| u.starts_with("https://")),
        playing,
        position_ms,
        duration_ms,
        volume: v
            .get("volume")
            .and_then(Value::as_f64)
            .unwrap_or(1.0)
            .clamp(0.0, 1.0),
        shuffle: v.get("shuffle").and_then(Value::as_bool).unwrap_or(false),
        repeat: read_repeat(v),
        loading,
    })
}

fn read_queue(v: &Value) -> Option<RemoteQueue> {
    let track_ids: Vec<String> = v
        .get("ids")?
        .as_array()?
        .iter()
        .filter_map(|i| i.as_str().map(str::to_string))
        .collect();
    let index = v.get("index")?.as_u64()? as u32;
    ((index as usize) < track_ids.len()).then(|| RemoteQueue {
        track_ids,
        index,
        position_ms: v
            .get("position_ms")
            .and_then(Value::as_i64)
            .unwrap_or(0)
            .max(0),
        // An older Serene doesn't say: its place was taken as moving on.
        playing: v.get("playing").and_then(Value::as_bool).unwrap_or(true),
        shuffle: v.get("shuffle").and_then(Value::as_bool).unwrap_or(false),
        repeat: read_repeat(v),
    })
}

/// Only the songs this device knows; None when the current one isn't.
async fn known_here(lib: &dyn st::traits::LibraryStore, q: RemoteQueue) -> Option<RemoteQueue> {
    let mut out = RemoteQueue {
        track_ids: Vec::new(),
        index: 0,
        ..q.clone()
    };
    let mut found = false;
    for (i, id) in q.track_ids.into_iter().enumerate() {
        let known = matches!(lib.track(&st::SereneId(id.clone())).await, Ok(Some(_)));
        if known {
            if i == q.index as usize {
                out.index = out.track_ids.len() as u32;
                found = true;
            }
            out.track_ids.push(id);
        }
    }
    found.then_some(out)
}

/// What a note means on the device `me`; None when it isn't for this device
/// or can't be read.
pub(crate) fn read_note(n: &st::LiveNote, me: &str, name: String) -> Option<RemoteEvent> {
    let (kind, rest) = n.name.split_once('.')?;
    let mut event = RemoteEvent {
        kind: RemoteEventKind::Hello,
        device_id: n.from.0.clone(),
        device_name: name,
        state: None,
        action: None,
        value: 0.0,
        queue: None,
        track_id: None,
        late_ms: late(&n.value),
    };
    match kind {
        "hello" => {}
        "state" => {
            event.kind = RemoteEventKind::Changed;
            event.state = read_state(&n.value);
        }
        "queue" if rest == format!("{me}.{}", n.from.0) => {
            event.kind = RemoteEventKind::Queue;
            event.queue = Some(read_queue(&n.value)?);
        }
        "command" if rest == format!("{me}.{}", n.from.0) => {
            let action = match n.value.get("kind").and_then(Value::as_str)? {
                "play" => RemoteAction::Play,
                "pause" => RemoteAction::Pause,
                "next" => RemoteAction::Next,
                "previous" => RemoteAction::Previous,
                "volume" => RemoteAction::Volume,
                "seek" => RemoteAction::Seek,
                "shuffle" => RemoteAction::Shuffle,
                "repeat" => RemoteAction::Repeat,
                "handover" => RemoteAction::Handover,
                _ => return None,
            };
            let value = n.value.get("value").and_then(Value::as_f64);
            let needs_one = matches!(
                action,
                RemoteAction::Volume
                    | RemoteAction::Seek
                    | RemoteAction::Shuffle
                    | RemoteAction::Repeat
            );
            if needs_one && value.is_none() {
                return None;
            }
            event.kind = RemoteEventKind::Command;
            event.action = Some(action);
            event.value = fit_value(action, value.unwrap_or(0.0))?;
            let song = n.value.get("track_id").and_then(Value::as_str);
            event.track_id = song.map(str::to_string);
        }
        _ => return None,
    }
    Some(event)
}

fn account_changed() -> RemoteEvent {
    RemoteEvent {
        kind: RemoteEventKind::Account,
        device_id: String::new(),
        device_name: String::new(),
        state: None,
        action: None,
        value: 0.0,
        queue: None,
        track_id: None,
        late_ms: 0,
    }
}

/// Before signing out: the other devices stop showing this one. Never holds
/// the sign-out up for long.
pub(crate) async fn say_goodbye() {
    let told = tokio::time::timeout(std::time::Duration::from_secs(3), remote_report(None)).await;
    if !matches!(told, Ok(Ok(()))) {
        tracing::info!("the other devices were not told about the sign-out");
    }
}

/// Signed in, with another device on the account.
async fn has_company() -> anyhow::Result<bool> {
    let s = state::services()?;
    if s.sync.status().phase == st::SyncPhase::NotConfigured {
        return Ok(false);
    }
    let me = s.library.device_id();
    Ok(s.library.devices().await?.iter().any(|d| d.id != me))
}

/// What the other devices do and ask, from now on. Subscribe once, at start.
pub fn remote_events(sink: StreamSink<RemoteEvent>) -> anyhow::Result<()> {
    let s = state::services()?;
    let account = s.sync.events().filter_map(|e| async move {
        let changed = matches!(e, st::SyncEvent::SignedIn { .. } | st::SyncEvent::SignedOut);
        changed.then_some(None)
    });
    let mut notes = futures::stream::select(s.sync.live_notes().map(Some), account.boxed());
    state::runtime().spawn(async move {
        let me = s.library.device_id().0;
        while let Some(n) = notes.next().await {
            let Some(n) = n else {
                if sink.add(account_changed()).is_err() {
                    break;
                }
                continue;
            };
            let name = s
                .library
                .devices()
                .await
                .unwrap_or_default()
                .into_iter()
                .find(|d| d.id == n.from)
                .map(|d| d.name)
                .unwrap_or_else(|| "Your other device".into());
            if let Some(mut e) = read_note(&n, &me, name) {
                if let Some(q) = e.queue.take() {
                    e.queue = known_here(s.library.as_ref(), q).await;
                }
                if let Some(a) = e.action {
                    tracing::info!(action = action_name(a), "another device asked");
                }
                if sink.add(e).is_err() {
                    break;
                }
            }
        }
    });
    Ok(())
}

/// Tell the other devices what plays here (None: nothing to show). Quiet when
/// signed out or alone on the account.
pub async fn remote_report(state: Option<RemoteState>) -> anyhow::Result<()> {
    if !has_company().await? {
        return Ok(());
    }
    let s = state::services()?;
    let v = state.as_ref().map_or_else(|| json!({}), state_json);
    let name = format!("state.{}", s.library.device_id().0);
    Ok(s.sync.send_live(&name, v).await?)
}

/// Ask the other devices to say what they play.
pub async fn remote_hello() -> anyhow::Result<()> {
    if !has_company().await? {
        return Ok(());
    }
    let s = state::services()?;
    let name = format!("hello.{}", s.library.device_id().0);
    Ok(s.sync.send_live(&name, json!({})).await?)
}

/// Ask `device_id` to do something. What `value` means is said at the action.
/// `track_id`: only while that song is on there.
pub async fn remote_command(
    device_id: String,
    action: RemoteAction,
    value: f64,
    track_id: Option<String>,
) -> anyhow::Result<()> {
    let s = state::services()?;
    let name = format!("command.{device_id}.{}", s.library.device_id().0);
    let value = fit_value(action, value).unwrap_or(0.0);
    let v = json!({"kind": action_name(action), "value": value, "track_id": track_id});
    Ok(s.sync.send_live(&name, v).await?)
}

/// Send this device's queue to `device_id`, which asked for it.
pub async fn remote_send_queue(device_id: String, queue: RemoteQueue) -> anyhow::Result<()> {
    let s = state::services()?;
    let name = format!("queue.{device_id}.{}", s.library.device_id().0);
    let v = json!({
        "ids": queue.track_ids, "index": queue.index, "position_ms": queue.position_ms,
        "playing": queue.playing, "shuffle": queue.shuffle, "repeat": repeat_name(queue.repeat),
    });
    Ok(s.sync.send_live(&name, v).await?)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn note(name: &str, value: Value) -> st::LiveNote {
        st::LiveNote {
            name: name.into(),
            from: st::DeviceId("pc".into()),
            value,
        }
    }

    #[test]
    fn a_state_goes_there_and_back() {
        let s = RemoteState {
            track_id: "t".into(),
            title: "Ukufa".into(),
            artist: "uMgqashiyo Ndlovu".into(),
            cover_url: Some("https://x/y.jpg".into()),
            playing: true,
            position_ms: 1200,
            duration_ms: 200_000,
            volume: 0.5,
            shuffle: true,
            repeat: RepeatMode::One,
            loading: false,
        };
        let got = read_note(&note("state.pc", state_json(&s)), "me", "PC".into()).unwrap();
        assert_eq!(got.kind, RemoteEventKind::Changed);
        assert_eq!(
            (got.device_id.as_str(), got.device_name.as_str()),
            ("pc", "PC")
        );
        assert_eq!(got.state, Some(s.clone()));
        // Sent a minute before this device began to listen.
        let mut old = state_json(&s);
        old["late_ms"] = json!(60_000);
        assert_eq!(read_state(&old).unwrap().position_ms, 61_200);
        old["loading"] = json!(true);
        assert_eq!(read_state(&old).unwrap().position_ms, 1200);
        old["loading"] = json!(false);
        old["playing"] = json!(false);
        assert_eq!(read_state(&old).unwrap().position_ms, 1200);
        // The other device's clock is an hour behind: nothing changes.
        let mut slow = state_json(&s);
        slow["at"] = json!(st::now_ms() - 3_600_000);
        assert_eq!(read_state(&slow).unwrap().position_ms, 1200);
        let gone = read_note(&note("state.pc", json!({})), "me", "PC".into()).unwrap();
        assert_eq!((gone.kind, gone.state), (RemoteEventKind::Changed, None));
    }

    #[test]
    fn only_commands_for_this_device_count() {
        let cmd = |name: &str, v: Value| read_note(&note(name, v), "me", String::new());
        let louder = cmd("command.me.pc", json!({"kind": "volume", "value": 7})).unwrap();
        assert_eq!(louder.action, Some(RemoteAction::Volume));
        assert_eq!(louder.value, 1.0);
        let to = cmd("command.me.pc", json!({"kind": "seek", "value": 61_000.0}));
        assert_eq!(to.unwrap().value, 61_000.0);
        assert!(cmd("command.me.pc", json!({"kind": "seek"})).is_none());
        assert!(cmd("command.me.pc", json!({"kind": "pause"})).is_some());
        assert!(cmd("command.other.pc", json!({"kind": "pause"})).is_none());
        assert!(cmd("command.me.pc", json!({"kind": "volume"})).is_none());
        assert!(cmd("command.me.pc", json!({"kind": "delete everything"})).is_none());
        assert!(cmd("nonsense", json!({})).is_none());
    }

    #[tokio::test]
    async fn a_queue_comes_with_the_songs_this_device_knows() {
        use serene_types::fakes::data;
        let ids = json!(["nobody", data::TRACK_02, data::TRACK_05]);
        let v = json!({"ids": ids, "index": 2, "position_ms": 61_000, "playing": false,
            "shuffle": true, "repeat": "all"});
        let read = |name: &str, v: &Value| read_note(&note(name, v.clone()), "me", String::new());
        assert!(read("queue.other.pc", &v).is_none(), "not for this one");
        assert!(read("queue.me.pc", &json!({"ids": ["a"], "index": 1})).is_none());
        let q = read("queue.me.pc", &v).unwrap().queue.unwrap();
        let s = serene_types::fakes::services();
        let here = known_here(s.library.as_ref(), q.clone()).await.unwrap();
        assert_eq!(here.track_ids, [data::TRACK_02, data::TRACK_05]);
        assert_eq!((here.index, here.position_ms), (1, 61_000));
        assert_eq!((here.playing, here.shuffle), (false, true));
        assert_eq!(here.repeat, RepeatMode::All);
        let unknown = RemoteQueue { index: 0, ..q };
        assert_eq!(known_here(s.library.as_ref(), unknown).await, None);
    }
}
