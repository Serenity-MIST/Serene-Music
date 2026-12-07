//! [`FakeStats`] (computed from play events in the store) and [`FakeMixes`].

use super::data;
use super::util::{local_date, local_datetime, today_utc};
use crate::traits::{Catalog, LibraryStore, Mixes, Stats};
use crate::*;
use async_trait::async_trait;
use chrono::{Datelike, NaiveDate, Timelike};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::sync::Arc;

/// Auto-scaled listening time: under 1 h "45 min"; under 1 d "3 h 20 min";
/// otherwise "2 d 4 h" / "18 d 6 h". A zero second part is left out
/// ("3 h", "2 d"). `exact_minutes` is the floor of `ms` in minutes.
pub fn format_duration(ms: u64) -> DurationText {
    let mins = ms / 60_000;
    let text = if mins < 60 {
        format!("{mins} min")
    } else if mins < 24 * 60 {
        let (h, m) = (mins / 60, mins % 60);
        if m == 0 {
            format!("{h} h")
        } else {
            format!("{h} h {m} min")
        }
    } else {
        let (d, h) = (mins / 1440, (mins % 1440) / 60);
        if h == 0 {
            format!("{d} d")
        } else {
            format!("{d} d {h} h")
        }
    };
    DurationText {
        ms,
        text,
        exact_minutes: mins,
    }
}

fn in_period(e: &PlayEvent, p: StatsPeriod, now: UnixMs) -> bool {
    let d = local_date(e.started_at, e.tz_offset_min);
    let today = local_date(now, e.tz_offset_min);
    match p {
        StatsPeriod::Today => d == today,
        StatsPeriod::ThisWeek => d.iso_week() == today.iso_week(),
        StatsPeriod::ThisMonth => d.year() == today.year() && d.month() == today.month(),
        StatsPeriod::ThisYear => d.year() == today.year(),
        StatsPeriod::Year { year } => d.year() == year,
        StatsPeriod::AllTime => true,
        StatsPeriod::Custom { from, to } => e.started_at >= from && e.started_at < to,
    }
}

fn event_ms(e: &PlayEvent) -> u64 {
    e.seconds_played as u64 * 1000
}

fn longest_run(days: &BTreeSet<NaiveDate>) -> (u32, Option<NaiveDate>, Option<NaiveDate>) {
    let (mut best, mut best_start, mut best_end) = (0u32, None, None);
    let (mut run, mut start, mut prev): (u32, Option<NaiveDate>, Option<NaiveDate>) =
        (0, None, None);
    for d in days {
        if prev.is_some_and(|p| p.succ_opt() == Some(*d)) {
            run += 1;
        } else {
            run = 1;
            start = Some(*d);
        }
        if run > best {
            best = run;
            best_start = start;
            best_end = Some(*d);
        }
        prev = Some(*d);
    }
    (best, best_start, best_end)
}

/// Stats computed on the fly from [`LibraryStore::play_events`]
/// (`include_private = false`). Calendar periods use each event's
/// `tz_offset_min`. Ties in top lists break by time, then id.
pub struct FakeStats {
    library: Arc<dyn LibraryStore>,
}

impl FakeStats {
    /// Stats over `library`.
    pub fn new(library: Arc<dyn LibraryStore>) -> Self {
        FakeStats { library }
    }

    async fn events(&self, period: StatsPeriod) -> Result<Vec<PlayEvent>> {
        let now = now_ms();
        Ok(self
            .library
            .play_events(TimeRange::all(), false)
            .await?
            .into_iter()
            .filter(|e| in_period(e, period, now))
            .collect())
    }

    async fn track_map(&self, events: &[PlayEvent]) -> Result<HashMap<SereneId, Track>> {
        // Keyed by the id in the event; the value follows merges.
        let ids: BTreeSet<SereneId> = events.iter().map(|e| e.track_id.clone()).collect();
        let mut out = HashMap::new();
        for id in ids {
            if let Some(t) = self.library.track(&id).await? {
                out.insert(id, t);
            }
        }
        Ok(out)
    }

    fn rank<K: Ord + Clone>(acc: HashMap<K, (u32, u64)>, limit: u32) -> Vec<(K, u32, u64)> {
        let mut v: Vec<(K, u32, u64)> = acc.into_iter().map(|(k, (p, ms))| (k, p, ms)).collect();
        v.sort_by(|a, b| b.1.cmp(&a.1).then(b.2.cmp(&a.2)).then(a.0.cmp(&b.0)));
        v.truncate(limit as usize);
        v
    }

    fn totals_of(events: &[PlayEvent], devices: &[Device]) -> ListeningTotals {
        let total: u64 = events.iter().map(event_ms).sum();
        let mut per: BTreeMap<String, u64> = BTreeMap::new();
        for e in events {
            *per.entry(e.device_id.0.clone()).or_insert(0) += event_ms(e);
        }
        let mut per_device: Vec<DeviceTotal> = per
            .into_iter()
            .map(|(id, ms)| DeviceTotal {
                device_name: devices
                    .iter()
                    .find(|d| d.id.0 == id)
                    .map(|d| d.name.clone())
                    .unwrap_or_else(|| "Unknown device".into()),
                device_id: DeviceId(id),
                time: format_duration(ms),
            })
            .collect();
        per_device.sort_by_key(|d| std::cmp::Reverse(d.time.ms));
        ListeningTotals {
            total: format_duration(total),
            plays: events.len() as u32,
            per_device,
        }
    }

    async fn tops(
        &self,
        events: &[PlayEvent],
        limit: u32,
    ) -> Result<(
        Vec<TopEntry<Track>>,
        Vec<TopEntry<Artist>>,
        Vec<TopEntry<Album>>,
        Vec<TopEntry<Genre>>,
    )> {
        let tracks = self.track_map(events).await?;
        let (mut by_track, mut by_artist, mut by_album, mut by_genre) = (
            HashMap::new(),
            HashMap::new(),
            HashMap::new(),
            HashMap::new(),
        );
        for e in events {
            let ms = event_ms(e);
            let Some(t) = tracks.get(&e.track_id) else {
                continue;
            };
            let bump = |m: &mut HashMap<SereneId, (u32, u64)>, k: SereneId| {
                let x = m.entry(k).or_insert((0, 0));
                x.0 += 1;
                x.1 += ms;
            };
            bump(&mut by_track, t.id.clone());
            for c in t.artists.iter().filter(|c| !c.featured) {
                bump(&mut by_artist, c.artist_id.clone());
            }
            if let Some(a) = &t.album_id {
                bump(&mut by_album, a.clone());
            }
            for g in &t.genres {
                let x = by_genre.entry(g.clone()).or_insert((0u32, 0u64));
                x.0 += 1;
                x.1 += ms;
            }
        }
        let mut tt = Vec::new();
        for (k, p, ms) in Self::rank(by_track, limit) {
            if let Some(t) = tracks.get(&k) {
                tt.push(TopEntry {
                    rank: tt.len() as u32 + 1,
                    item: t.clone(),
                    plays: p,
                    time: format_duration(ms),
                });
            }
        }
        let mut ta = Vec::new();
        for (k, p, ms) in Self::rank(by_artist, limit) {
            if let Some(a) = self.library.artist(&k).await? {
                ta.push(TopEntry {
                    rank: ta.len() as u32 + 1,
                    item: a,
                    plays: p,
                    time: format_duration(ms),
                });
            }
        }
        let mut tal = Vec::new();
        for (k, p, ms) in Self::rank(by_album, limit) {
            if let Some(a) = self.library.album(&k).await? {
                tal.push(TopEntry {
                    rank: tal.len() as u32 + 1,
                    item: a,
                    plays: p,
                    time: format_duration(ms),
                });
            }
        }
        let tg = Self::rank(by_genre, limit)
            .into_iter()
            .enumerate()
            .map(|(i, (name, p, ms))| TopEntry {
                rank: i as u32 + 1,
                item: Genre { name },
                plays: p,
                time: format_duration(ms),
            })
            .collect();
        Ok((tt, ta, tal, tg))
    }

    fn heatmap_of(events: &[PlayEvent]) -> Heatmap {
        let mut secs = vec![vec![0u64; 24]; 7];
        for e in events {
            let dt = local_datetime(e.started_at, e.tz_offset_min);
            secs[dt.weekday().num_days_from_monday() as usize][dt.hour() as usize] +=
                e.seconds_played as u64;
        }
        let minutes: Vec<Vec<u32>> = secs
            .into_iter()
            .map(|row| row.into_iter().map(|s| (s / 60) as u32).collect())
            .collect();
        let max_minutes = minutes.iter().flatten().copied().max().unwrap_or(0);
        Heatmap {
            minutes,
            max_minutes,
        }
    }
}

#[async_trait]
impl Stats for FakeStats {
    async fn totals(&self, period: StatsPeriod) -> Result<ListeningTotals> {
        let ev = self.events(period).await?;
        Ok(Self::totals_of(&ev, &self.library.devices().await?))
    }

    async fn top_tracks(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Track>>> {
        Ok(self.tops(&self.events(period).await?, limit).await?.0)
    }

    async fn top_artists(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Artist>>> {
        Ok(self.tops(&self.events(period).await?, limit).await?.1)
    }

    async fn top_albums(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Album>>> {
        Ok(self.tops(&self.events(period).await?, limit).await?.2)
    }

    async fn top_genres(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Genre>>> {
        Ok(self.tops(&self.events(period).await?, limit).await?.3)
    }

    async fn streaks(&self) -> Result<Streaks> {
        let ev = self.events(StatsPeriod::AllTime).await?;
        let days: BTreeSet<NaiveDate> = ev
            .iter()
            .map(|e| local_date(e.started_at, e.tz_offset_min))
            .collect();
        let offset = ev.last().map(|e| e.tz_offset_min).unwrap_or(0);
        let today = local_date(now_ms(), offset);
        let (longest, s, e) = longest_run(&days);
        let mut current = 0;
        let mut d = if days.contains(&today) {
            Some(today)
        } else {
            today.pred_opt().filter(|y| days.contains(y))
        };
        while let Some(x) = d.filter(|x| days.contains(x)) {
            current += 1;
            d = x.pred_opt();
        }
        Ok(Streaks {
            current_days: current,
            longest_days: longest,
            longest_start: s.map(|d| d.format("%Y-%m-%d").to_string()),
            longest_end: e.map(|d| d.format("%Y-%m-%d").to_string()),
        })
    }

    async fn heatmap(&self, period: StatsPeriod) -> Result<Heatmap> {
        Ok(Self::heatmap_of(&self.events(period).await?))
    }

    async fn summary(&self, period: StatsPeriod) -> Result<StatsSummary> {
        let ev = self.events(period).await?;
        let (top_tracks, top_artists, top_albums, top_genres) = self.tops(&ev, 10).await?;
        Ok(StatsSummary {
            period,
            totals: Self::totals_of(&ev, &self.library.devices().await?),
            top_tracks,
            top_artists,
            top_albums,
            top_genres,
            streaks: self.streaks().await?,
            heatmap: Self::heatmap_of(&ev),
        })
    }

    async fn recap(&self, year: i32) -> Result<YearRecap> {
        let ev = self.events(StatsPeriod::Year { year }).await?;
        let (top_tracks, top_artists, top_albums, top_genres) = self.tops(&ev, 10).await?;
        // Artists first played this year.
        let all = self.events(StatsPeriod::AllTime).await?;
        let tracks = self.track_map(&all).await?;
        let mut first_year: HashMap<SereneId, i32> = HashMap::new();
        for e in &all {
            let y = local_date(e.started_at, e.tz_offset_min).year();
            if let Some(t) = tracks.get(&e.track_id) {
                for c in &t.artists {
                    first_year
                        .entry(c.artist_id.clone())
                        .and_modify(|v| *v = (*v).min(y))
                        .or_insert(y);
                }
            }
        }
        let days: BTreeSet<NaiveDate> = ev
            .iter()
            .map(|e| local_date(e.started_at, e.tz_offset_min))
            .collect();
        let mut secs = [0u64; 12];
        for e in &ev {
            secs[local_date(e.started_at, e.tz_offset_min).month0() as usize] +=
                e.seconds_played as u64;
        }
        let minutes_per_month: Vec<u32> = secs.iter().map(|s| (s / 60) as u32).collect();
        let top_month = minutes_per_month
            .iter()
            .enumerate()
            .filter(|(_, m)| **m > 0)
            .max_by(|a, b| a.1.cmp(b.1).then(b.0.cmp(&a.0)))
            .map(|(i, _)| i as u32 + 1);
        Ok(YearRecap {
            year,
            totals: Self::totals_of(&ev, &self.library.devices().await?),
            top_tracks,
            top_artists,
            top_albums,
            top_genres,
            new_artists_discovered: first_year.values().filter(|y| **y == year).count() as u32,
            longest_streak_days: longest_run(&days).0,
            top_month,
            minutes_per_month,
        })
    }

    fn format_duration(&self, ms: u64) -> DurationText {
        format_duration(ms)
    }
}

// ---------------------------------------------------------------------------
// FakeMixes
// ---------------------------------------------------------------------------

/// Mixes built from the store's play history, likes and follows plus
/// [`Catalog`] related songs and new releases. Daily mixes group played songs
/// by their first genre (one mix per genre, up to 6, ~50 songs). Everything is
/// cached with [`LibraryStore::save_mixes`]. Hidden songs never appear.
pub struct FakeMixes {
    library: Arc<dyn LibraryStore>,
    catalog: Arc<dyn Catalog>,
}

impl FakeMixes {
    /// Mixes over `library` and `catalog`.
    pub fn new(library: Arc<dyn LibraryStore>, catalog: Arc<dyn Catalog>) -> Self {
        FakeMixes { library, catalog }
    }

    async fn visible(&self, tracks: Vec<Track>, limit: usize) -> Result<Vec<Track>> {
        let mut seen = HashSet::new();
        let mut out = Vec::new();
        for t in tracks {
            if out.len() >= limit {
                break;
            }
            if seen.insert(t.id.clone()) && !self.library.is_track_hidden(&t.id).await? {
                out.push(t);
            }
        }
        Ok(out)
    }

    fn make_mix(
        id: String,
        kind: MixKind,
        title: String,
        tracks: Vec<Track>,
        albums: Vec<Album>,
    ) -> Mix {
        let mut counts: Vec<(String, usize)> = Vec::new();
        for t in &tracks {
            if let Some(a) = t.artists.first() {
                match counts.iter_mut().find(|(n, _)| *n == a.name) {
                    Some(x) => x.1 += 1,
                    None => counts.push((a.name.clone(), 1)),
                }
            }
        }
        counts.sort_by_key(|c| std::cmp::Reverse(c.1));
        let subtitle = match counts.len() {
            0 => None,
            1 => Some(counts[0].0.clone()),
            2 => Some(format!("{} and {}", counts[0].0, counts[1].0)),
            _ => Some(format!("{}, {} and more", counts[0].0, counts[1].0)),
        };
        let mut art: Vec<String> = Vec::new();
        for u in tracks
            .iter()
            .filter_map(|t| t.artwork_url.clone())
            .chain(albums.iter().filter_map(|a| a.artwork_url.clone()))
        {
            if !art.contains(&u) && art.len() < 4 {
                art.push(u);
            }
        }
        Mix {
            id,
            kind,
            title,
            subtitle,
            artwork_urls: art,
            tracks,
            albums,
            generated_at: now_ms(),
        }
    }

    async fn plays_in(&self, range: TimeRange) -> Result<Vec<(Track, u32)>> {
        let mut counts: HashMap<SereneId, u32> = HashMap::new();
        for e in self.library.play_events(range, false).await? {
            *counts.entry(e.track_id).or_insert(0) += 1;
        }
        let ids: Vec<SereneId> = counts.keys().cloned().collect();
        let mut v: Vec<(Track, u32)> = self
            .library
            .tracks(&ids)
            .await?
            .into_iter()
            .map(|t| {
                let c = counts.get(&t.id).copied().unwrap_or(0);
                (t, c)
            })
            .collect();
        v.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.title.cmp(&b.0.title)));
        Ok(v)
    }
}

#[async_trait]
impl Mixes for FakeMixes {
    async fn daily_mixes(&self, force: bool) -> Result<Vec<Mix>> {
        let cached: Vec<Mix> = self
            .library
            .mixes()
            .await?
            .into_iter()
            .filter(|m| m.kind == MixKind::Daily)
            .collect();
        let today = today_utc();
        let fresh = !cached.is_empty()
            && cached.iter().all(|m| {
                chrono::DateTime::from_timestamp_millis(m.generated_at).map(|d| d.date_naive())
                    == Some(today)
            });
        if !force && fresh {
            let mut c = cached;
            c.sort_by(|a, b| a.id.cmp(&b.id));
            return Ok(c);
        }
        let played = self.plays_in(TimeRange::all()).await?;
        let liked: Vec<Track> = self
            .library
            .liked_tracks(Page {
                limit: 10_000,
                offset: 0,
            })
            .await?
            .into_iter()
            .map(|l| l.track)
            .collect();
        let mut groups: Vec<(String, u32, Vec<Track>)> = Vec::new();
        for (t, c) in played {
            let Some(g) = t.genres.first().cloned() else {
                continue;
            };
            match groups.iter_mut().find(|x| x.0 == g) {
                Some(x) => {
                    x.1 += c;
                    x.2.push(t);
                }
                None => groups.push((g, c, vec![t])),
            }
        }
        groups.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
        groups.truncate(6);
        let mut mixes = Vec::new();
        for (i, (genre, _, mut tracks)) in groups.into_iter().enumerate() {
            tracks.extend(
                liked
                    .iter()
                    .filter(|t| t.genres.first() == Some(&genre))
                    .cloned(),
            );
            if let Some(top) = tracks.first().map(|t| t.id.clone()) {
                tracks.extend(
                    self.catalog
                        .related_tracks(&top, 20)
                        .await
                        .unwrap_or_default(),
                );
            }
            let tracks = self.visible(tracks, 50).await?;
            mixes.push(Self::make_mix(
                format!("daily:{}", i + 1),
                MixKind::Daily,
                format!("Daily Mix {}", i + 1),
                tracks,
                vec![],
            ));
        }
        self.library.save_mixes(&mixes).await?;
        Ok(mixes)
    }

    async fn top_songs(&self, year: i32) -> Result<Mix> {
        let from = NaiveDate::from_ymd_opt(year, 1, 1)
            .and_then(|d| d.and_hms_opt(0, 0, 0))
            .map(|d| d.and_utc().timestamp_millis());
        let to = NaiveDate::from_ymd_opt(year + 1, 1, 1)
            .and_then(|d| d.and_hms_opt(0, 0, 0))
            .map(|d| d.and_utc().timestamp_millis());
        let played = self.plays_in(TimeRange { from, to }).await?;
        let tracks = self
            .visible(played.into_iter().map(|x| x.0).collect(), 100)
            .await?;
        let mix = Self::make_mix(
            format!("top-songs:{year}"),
            MixKind::TopSongs,
            format!("Your Top Songs {year}"),
            tracks,
            vec![],
        );
        self.library.save_mixes(std::slice::from_ref(&mix)).await?;
        Ok(mix)
    }

    async fn on_repeat(&self) -> Result<Mix> {
        let from = now_ms() - 30 * data::DAY_MS;
        let played = self
            .plays_in(TimeRange {
                from: Some(from),
                to: None,
            })
            .await?;
        let tracks = self
            .visible(
                played
                    .into_iter()
                    .filter(|x| x.1 >= 2)
                    .map(|x| x.0)
                    .collect(),
                30,
            )
            .await?;
        let mix = Self::make_mix(
            "on-repeat".into(),
            MixKind::OnRepeat,
            "On Repeat".into(),
            tracks,
            vec![],
        );
        self.library.save_mixes(std::slice::from_ref(&mix)).await?;
        Ok(mix)
    }

    async fn release_radar(&self) -> Result<Mix> {
        let ids: Vec<SereneId> = self
            .library
            .followed_artists()
            .await?
            .into_iter()
            .map(|a| a.id)
            .collect();
        let since = (today_utc() - chrono::Duration::days(14))
            .format("%Y-%m-%d")
            .to_string();
        let albums = self.catalog.new_releases(&ids, &since).await?;
        let mut tracks = Vec::new();
        for a in &albums {
            tracks.extend(self.library.album_tracks(&a.id).await?);
        }
        let tracks = self.visible(tracks, 50).await?;
        let mix = Self::make_mix(
            "release-radar".into(),
            MixKind::ReleaseRadar,
            "Release Radar".into(),
            tracks,
            albums,
        );
        self.library.save_mixes(std::slice::from_ref(&mix)).await?;
        Ok(mix)
    }

    async fn all(&self) -> Result<Vec<Mix>> {
        let mut v = self.library.mixes().await?;
        v.sort_by(|a, b| a.id.cmp(&b.id));
        Ok(v)
    }

    async fn refresh_all(&self) -> Result<Vec<Mix>> {
        self.daily_mixes(true).await?;
        self.on_repeat().await?;
        self.release_radar().await?;
        self.top_songs(today_utc().year()).await?;
        self.all().await
    }

    async fn radio(
        &self,
        seed: &RadioSeed,
        exclude: &[SereneId],
        limit: u32,
    ) -> Result<Vec<Track>> {
        let nf = |what: &str, id: &SereneId| SereneError::NotFound(format!("{what} {id}"));
        let (seed_tracks, include_seeds): (Vec<Track>, bool) = match seed {
            RadioSeed::Track(id) => (
                vec![
                    self.library
                        .track(id)
                        .await?
                        .ok_or_else(|| nf("track", id))?,
                ],
                false,
            ),
            RadioSeed::Artist(id) => {
                self.library
                    .artist(id)
                    .await?
                    .ok_or_else(|| nf("artist", id))?;
                (self.library.artist_tracks(id, 5).await?, true)
            }
            RadioSeed::Album(id) => {
                self.library
                    .album(id)
                    .await?
                    .ok_or_else(|| nf("album", id))?;
                (self.library.album_tracks(id).await?, true)
            }
            RadioSeed::Playlist(id) => (
                self.library
                    .playlist_items(id)
                    .await?
                    .into_iter()
                    .map(|i| i.track)
                    .collect(),
                true,
            ),
        };
        let mut excluded: HashSet<SereneId> = exclude.iter().cloned().collect();
        if !include_seeds {
            excluded.extend(seed_tracks.iter().map(|t| t.id.clone()));
        }
        let mut pool: Vec<Track> = if include_seeds {
            seed_tracks.clone()
        } else {
            vec![]
        };
        for t in seed_tracks.iter().take(3) {
            pool.extend(
                self.catalog
                    .related_tracks(&t.id, limit)
                    .await
                    .unwrap_or_default(),
            );
            if let Some(a) = t.artists.first() {
                pool.extend(self.library.artist_tracks(&a.artist_id, 10).await?);
            }
        }
        let genres: HashSet<String> = seed_tracks.iter().flat_map(|t| t.genres.clone()).collect();
        pool.extend(
            self.plays_in(TimeRange::all())
                .await?
                .into_iter()
                .map(|x| x.0)
                .filter(|t| t.genres.iter().any(|g| genres.contains(g))),
        );
        pool.retain(|t| !excluded.contains(&t.id));
        self.visible(pool, limit as usize).await
    }
}
