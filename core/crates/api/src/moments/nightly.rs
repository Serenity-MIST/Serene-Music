//! Work done while the person sleeps: save songs that are likely tomorrow,
//! check that the ones not on the phone can still be played, and listen to
//! the saved ones. Follows the download rules and stops as soon as they no
//! longer hold.

use super::{
    DAY_MS, Heard, Pool, Taste, pool, read_json, save_sounds, stored_sounds, switch, write_json,
};
use crate::moments_api::{NightlyReport, SongSound};
use crate::state::Core;
use crate::{player, state};
use anyhow::{Result, bail};
use chrono::{Datelike, Timelike};
use serene_types as st;
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

/// Device setting, on unless set to false.
const ENABLED_KEY: &str = "nightly_enabled";
/// Device setting, on unless set to false: save what the person's other
/// devices played.
const OTHER_DEVICES_KEY: &str = "nightly_other_devices";
/// How far back their plays count.
const OTHER_DAYS: i64 = 14;
/// Longest wait for the other devices' newest plays.
const SYNC_WAIT: Duration = Duration::from_secs(90);
/// Device setting: the last report.
const REPORT_KEY: &str = "moments.nightly";
/// Device setting: the last song checked, so every night goes on from there.
const CHECKED_KEY: &str = "moments.nightly_checked";
const SAVE_MAX: usize = 40;
const CHECK_MAX: usize = 60;
const LISTEN_MAX: u32 = 200;
/// Longest time to listen to saved songs in one go.
const LISTEN_FOR: Duration = Duration::from_secs(5 * 60);
/// Songs saved at a time, so the rules are looked at in between.
const SAVE_AT_ONCE: usize = 5;
/// One look at a song, whatever the sources do.
const LOOK_MAX: Duration = Duration::from_secs(45);
/// Longest wait for one batch of downloads.
const SAVE_WAIT: Duration = Duration::from_secs(600);

#[derive(serde::Serialize, serde::Deserialize)]
struct Stored {
    at: i64,
    saved: u32,
    checked: u32,
    repaired: u32,
    broken: Vec<String>,
}

pub(crate) async fn last(core: &Core) -> Option<NightlyReport> {
    let s: Option<Stored> = read_json(core, REPORT_KEY).await;
    s.map(|s| NightlyReport {
        at_ms: s.at,
        saved: s.saved,
        checked: s.checked,
        repaired: s.repaired,
        still_broken: s.broken,
    })
}

/// What the download rules allow right now.
#[derive(Debug, Clone, Copy, PartialEq)]
struct Allowed {
    save: bool,
    check: bool,
}

impl Allowed {
    const NOTHING: Allowed = Allowed {
        save: false,
        check: false,
    };
}

/// Ask the smart pass, which knows the network, charging and data cap. (It
/// also does its own tidying, exactly as it does at any other time.)
async fn allowed(core: &Core) -> Allowed {
    // Looking songs up is only done on Wi-Fi or a cable, whatever the rules
    // say about downloads.
    let network = *core.network.read();
    let check = matches!(network, st::NetworkKind::Wifi | st::NetworkKind::Other);
    if network == st::NetworkKind::None {
        return Allowed::NOTHING;
    }
    let rules = match core.services.downloads.rules().await {
        Ok(r) => r,
        Err(e) => {
            tracing::warn!(error = %e, "night work: can't read the download rules");
            return Allowed::NOTHING;
        }
    };
    if !rules.enabled {
        return Allowed { save: false, check };
    }
    match core.services.downloads.run_smart_pass().await {
        Ok(r) => match r.blocked_reason {
            None => Allowed { save: true, check },
            Some(why) => {
                tracing::info!("night work: stopping ({why})");
                Allowed::NOTHING
            }
        },
        Err(e) => {
            tracing::warn!(error = %e, "night work: smart pass failed");
            Allowed::NOTHING
        }
    }
}

pub(crate) async fn run(core: &Arc<Core>) -> Result<NightlyReport> {
    let Ok(_one) = core.night_work.try_lock() else {
        bail!("The night work is already running.");
    };
    let mut report = NightlyReport {
        at_ms: st::now_ms(),
        saved: 0,
        checked: 0,
        repaired: 0,
        still_broken: Vec::new(),
    };
    if !switch(core, ENABLED_KEY, true).await {
        tracing::info!("night work is switched off");
        return Ok(report);
    }
    state::wait_plugins_ready(core).await;
    let mut ok = allowed(core).await;
    if ok.save {
        let (saved, still) = save_likely(core).await?;
        report.saved = saved;
        ok = still;
    }
    if ok.check {
        ok = check_songs(core, &mut report).await?;
    }
    // Listening needs no network, but does need the go-ahead (charging).
    if ok != Allowed::NOTHING {
        if let Err(e) = listen_to_saved(core, LISTEN_MAX).await {
            tracing::info!("night work: songs not listened to ({e})");
        }
    }
    let stored = Stored {
        at: report.at_ms,
        saved: report.saved,
        checked: report.checked,
        repaired: report.repaired,
        broken: report.still_broken.clone(),
    };
    write_json(core, REPORT_KEY, &stored).await?;
    tracing::info!(
        saved = report.saved,
        checked = report.checked,
        repaired = report.repaired,
        broken = report.still_broken.len(),
        "night work done"
    );
    Ok(report)
}

// ===========================================================================
// Songs for tomorrow
// ===========================================================================

/// Songs played on the weekday `day`, recent ones counting most, and a little
/// for any recent play. Best first.
fn likely(pool: &Pool, taste: &Taste, day: chrono::Weekday, hour: u32) -> Vec<st::Track> {
    let mut out: Vec<(f64, &st::Track)> = pool
        .songs
        .iter()
        .filter(|s| taste.allows(&s.track) && !s.track.is_local && !taste.less.has(&s.track))
        .filter_map(|s| {
            let mut score = 0.0;
            for p in &s.plays {
                // Half as much after six weeks.
                let age = (taste.now - p.at).max(0) as f64 / DAY_MS as f64;
                let w = 0.5f64.powf(age / 42.0);
                score += w * if p.local.weekday() == day { 1.0 } else { 0.15 };
                // Within three hours of now: when the phone is usually used.
                let apart = p.local.hour().abs_diff(hour);
                if apart.min(24 - apart) <= 3 {
                    score += w * 0.05;
                }
            }
            (score > 0.05).then_some((score + if s.liked { 0.2 } else { 0.0 }, &s.track))
        })
        .collect();
    out.sort_by(|a, b| b.0.total_cmp(&a.0).then_with(|| a.1.id.cmp(&b.1.id)));
    out.into_iter().map(|(_, t)| t.clone()).collect()
}

/// Songs the person's other devices played lately, private sessions and skips
/// left out: played often and recently first.
async fn played_elsewhere(core: &Core, pool: &Pool, taste: &Taste) -> Result<Vec<st::Track>> {
    let lib = &core.services.library;
    let me = lib.device_id();
    let since = st::TimeRange {
        from: Some(taste.now - OTHER_DAYS * DAY_MS),
        to: None,
    };
    let mut score: HashMap<st::SereneId, f64> = HashMap::new();
    for e in lib.play_events(since, false).await? {
        if e.device_id == me || e.private || e.skipped {
            continue;
        }
        // Half as much after three days.
        let age = (taste.now - e.started_at).max(0) as f64 / DAY_MS as f64;
        *score.entry(e.track_id).or_default() += 0.5f64.powf(age / 3.0);
    }
    let mut out: Vec<(f64, &st::Track)> = score
        .iter()
        .filter_map(|(id, n)| Some((*n, &pool.get(id)?.track)))
        .filter(|(_, t)| !t.is_local && taste.allows(t) && !taste.less.has(t))
        .collect();
    out.sort_by(|a, b| b.0.total_cmp(&a.0).then_with(|| a.1.id.cmp(&b.1.id)));
    Ok(out.into_iter().map(|(_, t)| t.clone()).collect())
}

/// Bytes a song may take: 256 kbit/s for its length.
fn guess_bytes(t: &st::Track) -> u64 {
    t.duration_ms.unwrap_or(240_000).saturating_mul(32)
}

async fn save_likely(core: &Core) -> Result<(u32, Allowed)> {
    let s = &core.services;
    let others = switch(core, OTHER_DEVICES_KEY, true).await
        && matches!(
            *core.network.read(),
            st::NetworkKind::Wifi | st::NetworkKind::Other
        );
    if others {
        // The other devices' plays from today may not be here yet.
        match tokio::time::timeout(SYNC_WAIT, s.sync.sync_now()).await {
            Ok(Ok(_)) => super::forget_pool(core),
            Ok(Err(e)) => tracing::info!(error = %e, "night work: no sync first"),
            Err(_) => tracing::info!("night work: the sync took too long, going on"),
        }
    }
    let pool = pool(core).await?;
    let taste = Taste::read(core).await?;
    let now = chrono::Local::now();
    // After midnight, the day ahead has already begun.
    let day = if now.hour() < 12 {
        now.weekday()
    } else {
        now.weekday().succ()
    };
    let rows = s.downloads.list(None).await?;
    let have: HashSet<&st::SereneId> = rows.iter().map(|d| &d.track_id).collect();
    let limit = u64::from(s.downloads.rules().await?.storage_limit_mb) * 1024 * 1024;
    let mut used: u64 = 0;
    for d in &rows {
        // Songs still waiting take their place too.
        used += match d.status {
            st::DownloadStatus::Done => d.bytes_total.unwrap_or(d.bytes_done),
            _ => d.bytes_total.unwrap_or(10 * 1024 * 1024),
        };
    }
    let mut songs = Vec::new();
    if others {
        songs = played_elsewhere(core, &pool, &taste).await?;
        // At most half, so tomorrow's likely songs keep their place.
        songs.truncate(SAVE_MAX / 2);
        tracing::info!(songs = songs.len(), "night work: played on other devices");
    }
    songs.extend(likely(&pool, &taste, day, now.hour()));
    let mut chosen = HashSet::new();
    let mut wanted = Vec::new();
    for t in songs {
        if wanted.len() >= SAVE_MAX {
            break;
        }
        if !chosen.insert(t.id.clone()) {
            continue;
        }
        if have.contains(&t.id) || s.device_store.local_file_for_track(&t.id).await?.is_some() {
            continue;
        }
        // Never over the limit, and never at the cost of songs already kept.
        let size = guess_bytes(&t);
        if used + size > limit {
            continue;
        }
        used += size;
        wanted.push(t.id);
    }
    let mut saved = 0;
    let mut ok = Allowed {
        save: true,
        check: true,
    };
    for (n, batch) in wanted.chunks(SAVE_AT_ONCE).enumerate() {
        if n > 0 {
            ok = allowed(core).await;
            if !ok.save {
                return Ok((saved, ok));
            }
        }
        for id in batch {
            s.device_store
                .upsert_download(&serene_downloads::kept_for_a_while(id))
                .await?;
        }
        saved += wait_saved(core, batch).await?;
        // The rules changed half-way: what did not start is taken back, so it
        // does not turn up as "waiting" in the morning.
        for id in batch {
            if let Some(d) = s.device_store.download(id).await? {
                if matches!(
                    d.status,
                    st::DownloadStatus::Queued | st::DownloadStatus::WaitingWifi
                ) && d.bytes_done == 0
                {
                    s.downloads.cancel(id).await?;
                }
            }
        }
    }
    if !wanted.is_empty() {
        ok = allowed(core).await;
    } else {
        let network = *core.network.read();
        ok.check = matches!(network, st::NetworkKind::Wifi | st::NetworkKind::Other);
    }
    Ok((saved, ok))
}

/// Run the download queue until these are done, failed or stopped.
async fn wait_saved(core: &Core, ids: &[st::SereneId]) -> Result<u32> {
    let s = &core.services;
    let began = Instant::now();
    let mut quiet = 0;
    loop {
        s.downloads.process_queue().await?;
        let (mut done, mut waiting, mut running) = (0, 0, 0);
        for id in ids {
            match s.device_store.download(id).await?.map(|d| d.status) {
                Some(st::DownloadStatus::Done) => done += 1,
                Some(st::DownloadStatus::Queued) => waiting += 1,
                Some(st::DownloadStatus::Downloading) => running += 1,
                _ => {}
            }
        }
        // The queue may be worked on by someone else (then `process_queue`
        // comes back at once): wait for it, but not when nothing moves.
        quiet = if running > 0 { 0 } else { quiet + 1 };
        if waiting + running == 0 || quiet > 3 || began.elapsed() > SAVE_WAIT {
            return Ok(done);
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

// ===========================================================================
// Songs that can no longer be played
// ===========================================================================

/// What a look at one song found.
#[derive(Debug, PartialEq)]
enum Look {
    Fine,
    Repaired,
    Broken,
    /// The connection's fault, so it says nothing about the song.
    NoAnswer,
}

/// Playlist and liked songs not on the phone, in an order that stays the same
/// from night to night.
async fn to_check(core: &Core) -> Result<Vec<st::Track>> {
    let s = &core.services;
    let pool = pool(core).await?;
    let taste = Taste::read(core).await?;
    let done: HashSet<st::SereneId> = s
        .downloads
        .list(Some(st::DownloadStatus::Done))
        .await?
        .into_iter()
        .map(|d| d.track_id)
        .chain(
            s.device_store
                .local_files(None)
                .await?
                .into_iter()
                .filter_map(|f| f.track_id),
        )
        .collect();
    let mut out: Vec<st::Track> = pool
        .songs
        .iter()
        .filter(|x| {
            (x.liked || x.in_playlist)
                && !x.track.is_local
                && !done.contains(&x.track.id)
                && !taste.is_hidden(&x.track)
        })
        .map(|x| x.track.clone())
        .collect();
    out.sort_by(|a, b| a.id.cmp(&b.id));
    let last: Option<String> = read_json(core, CHECKED_KEY).await;
    if let Some(last) = last {
        let from = out.partition_point(|t| t.id.as_str() <= last.as_str());
        out.rotate_left(from);
    }
    out.truncate(CHECK_MAX);
    Ok(out)
}

async fn check_songs(core: &Core, report: &mut NightlyReport) -> Result<Allowed> {
    let mut ok = allowed(core).await;
    let mut no_answer = 0;
    for (n, t) in to_check(core).await?.iter().enumerate() {
        if n > 0 && n % 10 == 0 {
            ok = allowed(core).await;
        }
        let network = *core.network.read();
        if !ok.check || !matches!(network, st::NetworkKind::Wifi | st::NetworkKind::Other) {
            return Ok(ok);
        }
        match look_at(core, t).await? {
            Look::NoAnswer => {
                no_answer += 1;
                // The connection is gone or very poor: the rest waits for
                // another night.
                if no_answer >= 3 || player::internet_is_out(&[]).await {
                    tracing::info!("night work: no connection, songs not checked further");
                    return Ok(ok);
                }
                continue;
            }
            Look::Fine => {}
            Look::Repaired => report.repaired += 1,
            Look::Broken => report
                .still_broken
                .push(format!("{} - {}", t.title, t.artist_display)),
        }
        no_answer = 0;
        report.checked += 1;
        write_json(core, CHECKED_KEY, &t.id.as_str()).await?;
    }
    Ok(ok)
}

/// Can `t` be played? If not: another version, or the same one with a new
/// link.
async fn look_at(core: &Core, t: &st::Track) -> Result<Look> {
    let s = &core.services;
    let quality = core.stream_quality();
    let network = *core.network.read();
    let pick = s.library.stream_pick(&t.id).await?;
    let first = tokio::time::timeout(LOOK_MAX, s.matcher.resolve(t, quality)).await;
    let error = match first {
        Err(_) => return Ok(Look::NoAnswer),
        Ok(Ok(stream)) => {
            // It plays, but not the version the person chose?
            let other = pick
                .as_ref()
                .is_some_and(|(p, r, _)| *p != stream.plugin_id || *r != stream.source_ref);
            if other && drop_dead_pick(core, t, pick.as_ref()).await? {
                return Ok(Look::Repaired);
            }
            return Ok(Look::Fine);
        }
        Ok(Err(e)) => e,
    };
    if player::failure_is_network(&error, network).await {
        return Ok(Look::NoAnswer);
    }
    // Links a source plugin kept from before may be what is broken.
    if let Some((plugin, source_ref, _)) = &pick {
        for q in ["low", "normal", "high", "lossless"] {
            let key = format!("stream:{source_ref}:{q}");
            if let Err(e) = s.plugin_store.cache_delete(plugin, &key).await {
                tracing::debug!(error = %e, "could not drop a kept link");
            }
        }
    }
    core.prepared.lock().remove(&t.id);
    let without: Vec<(String, String)> = pick
        .iter()
        .map(|(p, r, _)| (p.clone(), r.clone()))
        .collect();
    let again = async {
        if without.is_empty() {
            s.matcher.resolve(t, quality).await
        } else {
            s.matcher.resolve_excluding(t, quality, &without).await
        }
    };
    match tokio::time::timeout(LOOK_MAX, again).await {
        Err(_) => Ok(Look::NoAnswer),
        Ok(Ok(_)) => {
            drop_dead_pick(core, t, pick.as_ref()).await?;
            tracing::info!(track = %t.id, "night work: another link found");
            Ok(Look::Repaired)
        }
        Ok(Err(e)) if player::failure_is_network(&e, network).await => Ok(Look::NoAnswer),
        Ok(Err(e)) => {
            tracing::info!(track = %t.id, error = %e, "night work: can't be played by any source");
            Ok(Look::Broken)
        }
    }
}

/// Forget the version the person chose, but only when its own source says it
/// is gone. An error, a slow answer or a source that is switched off proves
/// nothing, and then the choice stays.
async fn drop_dead_pick(
    core: &Core,
    t: &st::Track,
    pick: Option<&(st::PluginId, String, Option<String>)>,
) -> Result<bool> {
    let Some((plugin, source_ref, _)) = pick else {
        return Ok(false);
    };
    let s = &core.services;
    let request = st::StreamRequest {
        id: source_ref.clone(),
        quality: core.stream_quality(),
    };
    let answer = tokio::time::timeout(LOOK_MAX, s.sources.resolve_stream(plugin, &request)).await;
    let gone = match answer {
        Ok(Ok(None)) => true,
        Ok(Err(st::SereneError::Plugin { code, .. })) => code == st::PluginErrorCode::NotFound,
        _ => false,
    };
    if !gone {
        return Ok(false);
    }
    s.matcher.clear_pick(&t.id).await?;
    core.prepared.lock().remove(&t.id);
    core.sync_soon();
    tracing::info!(track = %t.id, "night work: the chosen version is gone, choice cleared");
    Ok(true)
}

// ===========================================================================
// How saved songs sound
// ===========================================================================

pub(crate) async fn sound_of(core: &Core, track_id: &str) -> Option<SongSound> {
    stored_sounds(core)
        .await
        .get(track_id)
        .filter(|h| h.failed.is_none())
        .map(|h| SongSound {
            bpm: h.bpm,
            energy: h.energy,
            first_beat_ms: h.first_beat_ms,
            intro_end_ms: h.intro_end_ms,
        })
}

/// Listen to up to `limit` saved songs nobody listened to yet (how they sound,
/// and how loud they are for "Normalise volume"), one at a time,
/// away from the threads that serve the app. Returns how many worked.
pub(crate) async fn listen_to_saved(core: &Core, limit: u32) -> Result<u32> {
    let Ok(_one) = core.listening.try_lock() else {
        bail!("Songs are being listened to already.");
    };
    let s = &core.services;
    let mut files: Vec<(st::SereneId, String)> = Vec::new();
    for d in s.downloads.list(Some(st::DownloadStatus::Done)).await? {
        if let Some(path) = d.file_path {
            files.push((d.track_id, path));
        }
    }
    for f in s.device_store.local_files(None).await? {
        if let Some(id) = f.track_id {
            files.push((id, f.path));
        }
    }
    let mut all = (*stored_sounds(core).await).clone();
    let mut worked = 0;
    let began = std::time::Instant::now();
    let mut unsaved = 0;
    for (id, path) in files {
        if worked >= limit || began.elapsed() > LISTEN_FOR {
            break;
        }
        // Done before, or this very file failed before. An entry from before
        // loudness was listened for goes once more, unless it is known.
        if let Some(h) = all.get(id.as_str()) {
            let same = h.failed.as_ref().is_none_or(|p| *p == path);
            let done = h.loud
                || (h.failed.is_none()
                    && s.library
                        .track(&id)
                        .await?
                        .is_none_or(|t| t.loudness_lufs.is_some()));
            if same && done {
                continue;
            }
        }
        let file = PathBuf::from(&path);
        if !file.is_file() {
            continue;
        }
        let heard = state::runtime()
            .spawn_blocking(move || serene_downloads::analyse_sound(&file))
            .await;
        let entry = match heard {
            Ok(Ok(x)) => {
                worked += 1;
                if let Some(lufs) = x.lufs {
                    keep_loudness(core, &id, lufs).await?;
                }
                Heard {
                    bpm: x.bpm,
                    energy: x.energy,
                    first_beat_ms: x.first_beat_ms,
                    intro_end_ms: x.intro_end_ms,
                    failed: None,
                    loud: true,
                }
            }
            Ok(Err(why)) => {
                tracing::info!(track = %id, "how this song sounds can't be worked out: {why}");
                Heard {
                    failed: Some(path),
                    loud: true,
                    ..Default::default()
                }
            }
            Err(e) => {
                tracing::warn!(track = %id, error = %e, "listening to a song stopped");
                Heard {
                    failed: Some(path),
                    loud: true,
                    ..Default::default()
                }
            }
        };
        all.insert(id.to_string(), entry);
        unsaved += 1;
        // Now and then, so little is lost when the app is closed.
        if unsaved >= 5 {
            save_sounds(core, all.clone()).await?;
            unsaved = 0;
        }
    }
    if unsaved > 0 {
        save_sounds(core, all).await?;
    }
    tracing::info!(
        worked,
        took_s = began.elapsed().as_secs(),
        "listened to saved songs"
    );
    Ok(worked)
}

#[cfg(test)]
pub(crate) async fn tests_elsewhere(core: &Core) -> Vec<st::SereneId> {
    let taste = Taste::read(core).await.unwrap();
    super::forget_pool(core);
    let pool = pool(core).await.unwrap();
    let songs = played_elsewhere(core, &pool, &taste).await.unwrap();
    songs.into_iter().map(|t| t.id).collect()
}

/// Only when the song has none: a tag or an earlier measurement stays.
async fn keep_loudness(core: &Core, id: &st::SereneId, lufs: f32) -> Result<()> {
    let lib = &core.services.library;
    if let Some(mut t) = lib.track(id).await?.filter(|t| t.loudness_lufs.is_none()) {
        t.loudness_lufs = Some(lufs);
        lib.upsert_track(&t).await?;
    }
    Ok(())
}
