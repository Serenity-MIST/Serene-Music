//! Top Songs, On Repeat and Release Radar.

use crate::MixService;
use crate::common::{DAY_MS, local_date, make_mix, soft};
use chrono::{Datelike, Duration};
use serene_types::{Album, Mix, MixKind, Result, SereneId, TimeRange, Track};
use std::collections::HashSet;
use std::sync::Arc;

impl MixService {
    pub(crate) async fn top_songs_impl(&self, year: i32) -> Result<Mix> {
        let now = self.now();
        let hist = Arc::new(self.load_history(TimeRange::all()).await?);
        // Each event counts in its own local calendar year.
        let tracks: Vec<Track> = hist
            .played(now, |e| {
                local_date(e.started_at, e.tz_offset_min).year() == year
            })
            .into_iter()
            .take(100)
            .map(|p| p.track)
            .collect();
        let mix = make_mix(
            format!("top-songs:{year}"),
            MixKind::TopSongs,
            format!("Your Top Songs {year}"),
            tracks,
            vec![],
            now,
        );
        self.library.save_mixes(std::slice::from_ref(&mix)).await?;
        if let Some(shared) = &self.shared {
            shared.put(hist);
        }
        Ok(mix)
    }

    pub(crate) async fn on_repeat_impl(&self) -> Result<Mix> {
        let now = self.now();
        let snoozed = self.snoozed_now().await;
        let hist = self
            .load_history(TimeRange {
                from: Some(now - 30 * DAY_MS),
                to: None,
            })
            .await?;
        let tracks: Vec<Track> = hist
            .played(now, |_| true)
            .into_iter()
            .filter(|p| p.count >= 2 && !snoozed.contains(&p.track.id))
            .take(30)
            .map(|p| p.track)
            .collect();
        let mix = make_mix(
            "on-repeat".into(),
            MixKind::OnRepeat,
            "On Repeat".into(),
            tracks,
            vec![],
            now,
        );
        self.library.save_mixes(std::slice::from_ref(&mix)).await?;
        Ok(mix)
    }

    pub(crate) async fn release_radar_impl(&self) -> Result<Mix> {
        let now = self.now();
        let snoozed = self.snoozed_now().await;
        let tz = self.tz_offset().await?;
        let hidden = self.hidden_set().await?;
        let followed: Vec<SereneId> = self
            .library
            .followed_artists()
            .await?
            .into_iter()
            .map(|a| a.id)
            .collect();
        let since = (local_date(now, tz) - Duration::days(14))
            .format("%Y-%m-%d")
            .to_string();

        let mut albums: Vec<Album> = if followed.is_empty() {
            vec![]
        } else {
            soft(
                "new releases",
                self.catalog.new_releases(&followed, &since).await,
            )
        };
        // Newest first, no repeats, nothing older than the window.
        let mut seen = HashSet::new();
        albums.retain(|a| {
            seen.insert(a.id.clone())
                && a.release_date
                    .as_deref()
                    .is_none_or(|d| d.len() != 10 || d >= since.as_str())
        });
        albums.sort_by(|a, b| {
            b.release_date
                .cmp(&a.release_date)
                .then(a.title.cmp(&b.title))
                .then(a.id.cmp(&b.id))
        });

        let followed_set: HashSet<&SereneId> = followed.iter().collect();
        let mut keep_albums = Vec::new();
        let mut tracks: Vec<Track> = Vec::new();
        let mut in_mix = HashSet::new();
        for a in albums {
            let all = self.library.album_tracks(&a.id).await?;
            let had_any = !all.is_empty();
            let mut visible = Vec::new();
            for t in all {
                if !snoozed.contains(&t.id) && !hidden.is_hidden(&t) {
                    visible.push(t);
                }
            }
            if had_any && visible.is_empty() {
                continue; // everything on it is hidden or blocked
            }
            for t in visible {
                if in_mix.insert(t.id.clone()) {
                    tracks.push(t);
                }
            }
            keep_albums.push(a);
        }
        // Songs by followed artists first (stable, so album order is kept).
        tracks.sort_by_key(|t| {
            !t.artists
                .iter()
                .any(|c| followed_set.contains(&c.artist_id))
        });
        tracks.truncate(50);

        let mix = make_mix(
            "release-radar".into(),
            MixKind::ReleaseRadar,
            "Release Radar".into(),
            tracks,
            keep_albums,
            now,
        );
        self.library.save_mixes(std::slice::from_ref(&mix)).await?;
        Ok(mix)
    }
}
