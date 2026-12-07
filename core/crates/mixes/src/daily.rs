//! Daily mixes: played songs grouped by style, topped up with likes and
//! discovery from the catalog.

use crate::MixService;
use crate::common::{is_empty, local_date, main_artist, make_mix, order_key, soft};
use crate::history::{History, Played};
use chrono::Datelike;
use rand::SeedableRng;
use rand::rngs::StdRng;
use rand::seq::SliceRandom;
use serene_types::{Mix, MixKind, Page, Result, SereneId, Track, UnixMs};
use std::collections::{HashMap, HashSet};

const MIX_SIZE: usize = 50;
const MAX_MIXES: usize = 6;
/// At most this many discovery songs per mix.
const DISCOVERY_MAX: usize = 15;

struct Group {
    key: String,
    score: f64,
    played: Vec<Track>,
    liked: Vec<Track>,
}

fn first_genre(t: &Track) -> Option<String> {
    t.genres
        .iter()
        .map(|g| g.trim().to_lowercase())
        .find(|g| !g.is_empty())
}

fn group_key(t: &Track, artist_genre: &HashMap<SereneId, String>) -> String {
    if let Some(g) = first_genre(t) {
        return format!("g:{g}");
    }
    match main_artist(t) {
        Some(a) => match artist_genre.get(&a.artist_id) {
            Some(g) => format!("g:{g}"),
            None => format!("a:{}", a.artist_id),
        },
        None => format!("t:{}", t.id),
    }
}

impl MixService {
    pub(crate) async fn daily_impl(&self, force: bool) -> Result<Vec<Mix>> {
        let now = self.now();
        let hist = self.load_history(serene_types::TimeRange::all()).await?;
        let today = local_date(now, hist.tz);

        let existing: Vec<Mix> = self
            .library
            .mixes()
            .await?
            .into_iter()
            .filter(|m| m.kind == MixKind::Daily)
            .collect();
        let mut cached: Vec<Mix> = existing.iter().filter(|m| !is_empty(m)).cloned().collect();
        cached.sort_by_key(|m| order_key(&m.id));
        let fresh = !cached.is_empty()
            && cached
                .iter()
                .all(|m| local_date(m.generated_at, hist.tz) == today);
        if !force && fresh {
            return Ok(cached);
        }

        let mixes = self
            .build_daily(now, today.num_days_from_ce(), &hist)
            .await?;
        // `save_mixes` upserts, so remove leftover slots (e.g. "daily:5" when
        // only 4 mixes exist now).
        let new_ids: HashSet<&str> = mixes.iter().map(|m| m.id.as_str()).collect();
        let stale: Vec<String> = existing
            .iter()
            .filter(|m| !new_ids.contains(m.id.as_str()))
            .map(|m| m.id.clone())
            .collect();
        if !stale.is_empty() {
            self.library.delete_mixes(&stale).await?;
        }
        if !mixes.is_empty() {
            self.library.save_mixes(&mixes).await?;
        }
        Ok(mixes)
    }

    async fn artist_genres(&self, tracks: &[&Track]) -> HashMap<SereneId, String> {
        let mut votes: HashMap<SereneId, HashMap<String, u32>> = HashMap::new();
        for t in tracks {
            if let (Some(g), Some(a)) = (first_genre(t), main_artist(t)) {
                *votes
                    .entry(a.artist_id.clone())
                    .or_default()
                    .entry(g)
                    .or_insert(0) += 1;
            }
        }
        let mut map: HashMap<SereneId, String> = votes
            .into_iter()
            .filter_map(|(a, v)| {
                let mut v: Vec<(String, u32)> = v.into_iter().collect();
                v.sort_by(|x, y| y.1.cmp(&x.1).then(x.0.cmp(&y.0)));
                v.into_iter().next().map(|(g, _)| (a, g))
            })
            .collect();
        // Genre-less artists: try the artist's own genres.
        let mut wanted: Vec<SereneId> = Vec::new();
        for t in tracks {
            if first_genre(t).is_none()
                && let Some(a) = main_artist(t)
                && !map.contains_key(&a.artist_id)
                && !wanted.contains(&a.artist_id)
            {
                wanted.push(a.artist_id.clone());
            }
        }
        for id in wanted {
            let artist = soft("artist lookup", self.library.artist(&id).await);
            if let Some(g) = artist.and_then(|a| {
                a.genres
                    .iter()
                    .map(|g| g.trim().to_lowercase())
                    .find(|g| !g.is_empty())
            }) {
                map.insert(id, g);
            }
        }
        map
    }

    async fn liked_visible(&self) -> Result<Vec<Track>> {
        let liked = self
            .library
            .liked_tracks(Page {
                limit: 10_000,
                offset: 0,
            })
            .await?;
        let mut out = Vec::new();
        for l in liked {
            if !self.library.is_track_hidden(&l.track.id).await? {
                out.push(l.track);
            }
        }
        Ok(out)
    }

    async fn build_daily(&self, now: UnixMs, day_seed: i32, hist: &History) -> Result<Vec<Mix>> {
        let liked = self.liked_visible().await?;
        let mut played: Vec<Played> = hist.played(now, |_| true);
        if played.is_empty() {
            // No history yet: treat each liked song as one play, so the mixes
            // are built from likes alone.
            played = liked
                .iter()
                .map(|t| Played {
                    track: t.clone(),
                    count: 1,
                    last: 0,
                    weight: 1.0,
                })
                .collect();
        }
        if played.is_empty() {
            return Ok(vec![]);
        }

        let all: Vec<&Track> = played
            .iter()
            .map(|p| &p.track)
            .chain(liked.iter())
            .collect();
        let artist_genre = self.artist_genres(&all).await;

        let mut groups: Vec<Group> = Vec::new();
        let mut index: HashMap<String, usize> = HashMap::new();
        for p in &played {
            let key = group_key(&p.track, &artist_genre);
            let i = *index.entry(key.clone()).or_insert_with(|| {
                groups.push(Group {
                    key,
                    score: 0.0,
                    played: vec![],
                    liked: vec![],
                });
                groups.len() - 1
            });
            groups[i].score += p.weight;
            groups[i].played.push(p.track.clone());
        }
        let played_ids: HashSet<&SereneId> = played.iter().map(|p| &p.track.id).collect();
        for t in &liked {
            if played_ids.contains(&t.id) {
                continue;
            }
            if let Some(&i) = index.get(&group_key(t, &artist_genre)) {
                groups[i].liked.push(t.clone());
            }
        }
        groups.sort_by(|a, b| {
            b.score
                .partial_cmp(&a.score)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then(a.key.cmp(&b.key))
        });
        groups.truncate(MAX_MIXES);

        // Familiar songs belong to their own group only.
        let mut owner: HashMap<SereneId, usize> = HashMap::new();
        for (i, g) in groups.iter().enumerate() {
            for t in g.played.iter().chain(g.liked.iter()) {
                owner.entry(t.id.clone()).or_insert(i);
            }
        }

        let mut used: HashSet<SereneId> = HashSet::new();
        let mut mixes = Vec::new();
        for (i, g) in groups.iter().enumerate() {
            let familiar: Vec<Track> = g
                .played
                .iter()
                .chain(g.liked.iter())
                .filter(|t| owner.get(&t.id) == Some(&i) && !used.contains(&t.id))
                .cloned()
                .collect();
            let discovery = self.discovery_for(g, &owner, i, &used, &familiar).await?;

            let disc_target = discovery.len().min(DISCOVERY_MAX);
            let fam_take = familiar.len().min(MIX_SIZE - disc_target);
            let disc_take = discovery.len().min(MIX_SIZE - fam_take);
            let mut rng = StdRng::seed_from_u64(((day_seed as u64) << 8) | i as u64);
            let mut fam: Vec<Track> = familiar.into_iter().take(fam_take).collect();
            let mut disc: Vec<Track> = discovery.into_iter().take(disc_take).collect();
            fam.shuffle(&mut rng);
            disc.shuffle(&mut rng);
            let tracks = interleave(fam, disc);
            for t in &tracks {
                used.insert(t.id.clone());
            }
            if tracks.is_empty() {
                continue;
            }
            let n = mixes.len() + 1;
            mixes.push(make_mix(
                format!("daily:{n}"),
                MixKind::Daily,
                format!("Daily Mix {n}"),
                tracks,
                vec![],
                now,
            ));
        }
        Ok(mixes)
    }

    /// Songs the user hasn't claimed for another mix: related to the group's
    /// top 3 songs and by artists similar to its top artist. Errors from the
    /// catalog just mean "no extra data".
    async fn discovery_for(
        &self,
        g: &Group,
        owner: &HashMap<SereneId, usize>,
        me: usize,
        used: &HashSet<SereneId>,
        familiar: &[Track],
    ) -> Result<Vec<Track>> {
        let mut out: Vec<Track> = Vec::new();
        let mut seen: HashSet<SereneId> = familiar.iter().map(|t| t.id.clone()).collect();
        let tops: Vec<&Track> = g.played.iter().take(3).collect();
        let mut cands: Vec<Track> = Vec::new();
        for t in &tops {
            cands.extend(soft(
                "related tracks",
                self.catalog.related_tracks(&t.id, 20).await,
            ));
        }
        if let Some(a) = tops.first().and_then(|t| main_artist(t)) {
            let sims = soft(
                "similar artists",
                self.catalog.similar_artists(&a.artist_id, 5).await,
            );
            for s in sims {
                cands.extend(soft(
                    "similar artist tracks",
                    self.library.artist_tracks(&s.id, 10).await,
                ));
            }
        }
        for t in cands {
            if used.contains(&t.id)
                || owner.get(&t.id).is_some_and(|o| *o != me)
                || !seen.insert(t.id.clone())
                || self.library.is_track_hidden(&t.id).await?
            {
                continue;
            }
            out.push(t);
        }
        Ok(out)
    }
}

/// Spread `disc` evenly through `fam`.
fn interleave(fam: Vec<Track>, disc: Vec<Track>) -> Vec<Track> {
    let total = fam.len() + disc.len();
    let mut out = Vec::with_capacity(total);
    let (mut f, mut d) = (fam.into_iter(), disc.into_iter());
    let (nd, mut placed) = (d.len(), 0usize);
    for pos in 0..total {
        // Discovery slot k sits at roughly (k + 1) * total / (nd + 1).
        let due = nd > placed && pos >= (placed + 1) * total / (nd + 1);
        let next = if due {
            d.next()
        } else {
            f.next().or_else(|| d.next())
        };
        if due {
            placed += 1;
        }
        out.extend(next);
    }
    out
}
