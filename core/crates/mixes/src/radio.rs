//! Smart radio: a scored candidate pool, varied by artist.

use crate::MixService;
use crate::common::{main_artist, soft};
use rand::rngs::StdRng;
use rand::{Rng, SeedableRng};
use serene_types::{Artist, Page, RadioSeed, Result, SereneError, SereneId, TimeRange, Track};
use std::collections::{HashMap, HashSet};

/// Longest run of songs by one artist, and the share cap for one artist.
const MAX_RUN: usize = 3;

struct Pool {
    order: Vec<SereneId>,
    items: HashMap<SereneId, (Track, f64)>,
}

impl Pool {
    fn add(&mut self, t: Track, score: f64) {
        match self.items.get_mut(&t.id) {
            Some(x) => x.1 += score,
            None => {
                self.order.push(t.id.clone());
                self.items.insert(t.id.clone(), (t, score));
            }
        }
    }
}

fn norm_genres(t: &Track) -> impl Iterator<Item = String> + '_ {
    t.genres
        .iter()
        .map(|g| g.trim().to_lowercase())
        .filter(|g| !g.is_empty())
}

fn fnv(s: &str) -> u64 {
    s.bytes().fold(0xcbf2_9ce4_8422_2325, |h, b| {
        (h ^ u64::from(b)).wrapping_mul(0x0000_0100_0000_01b3)
    })
}

impl MixService {
    pub(crate) async fn radio_impl(
        &self,
        seed: &RadioSeed,
        exclude: &[SereneId],
        limit: u32,
    ) -> Result<Vec<Track>> {
        let nf = |what: &str, id: &SereneId| SereneError::NotFound(format!("{what} {id}"));
        let mut seed_artists: Vec<Artist> = Vec::new();
        let (seed_tracks, seed_key): (Vec<Track>, String) = match seed {
            RadioSeed::Track(id) => (
                vec![
                    self.library
                        .track(id)
                        .await?
                        .ok_or_else(|| nf("track", id))?,
                ],
                format!("t:{id}"),
            ),
            RadioSeed::Artist(id) => {
                seed_artists.push(
                    self.library
                        .artist(id)
                        .await?
                        .ok_or_else(|| nf("artist", id))?,
                );
                (self.library.artist_tracks(id, 10).await?, format!("a:{id}"))
            }
            RadioSeed::Album(id) => {
                self.library
                    .album(id)
                    .await?
                    .ok_or_else(|| nf("album", id))?;
                (self.library.album_tracks(id).await?, format!("b:{id}"))
            }
            RadioSeed::Playlist(id) => {
                self.library
                    .playlist(id)
                    .await?
                    .ok_or_else(|| nf("playlist", id))?;
                (
                    self.library
                        .playlist_items(id)
                        .await?
                        .into_iter()
                        .map(|i| i.track)
                        .collect(),
                    format!("p:{id}"),
                )
            }
        };
        if limit == 0 {
            return Ok(vec![]);
        }
        let limit = limit as usize;

        let mut excluded: HashSet<SereneId> = exclude.iter().cloned().collect();
        if let RadioSeed::Track(id) = seed {
            excluded.insert(id.clone());
        }
        let seed_ids: HashSet<SereneId> = seed_tracks.iter().map(|t| t.id.clone()).collect();

        // Seed artists (main artist of up to 5 seed songs, in order).
        for t in seed_tracks.iter().take(5) {
            if let Some(c) = main_artist(t)
                && !seed_artists.iter().any(|a| a.id == c.artist_id)
                && seed_artists.len() < 3
                && let Some(a) = soft("seed artist", self.library.artist(&c.artist_id).await)
            {
                seed_artists.push(a);
            }
        }
        let mut genres: HashSet<String> = seed_tracks.iter().flat_map(norm_genres).collect();
        if genres.is_empty() {
            genres.extend(
                seed_artists
                    .iter()
                    .flat_map(|a| a.genres.iter().map(|g| g.trim().to_lowercase())),
            );
        }

        let mut pool = Pool {
            order: vec![],
            items: HashMap::new(),
        };
        // 1. Sources' related songs (the best signal).
        for t in seed_tracks.iter().take(5) {
            let rel = soft(
                "related tracks",
                self.catalog
                    .related_tracks(&t.id, limit.clamp(10, 50) as u32)
                    .await,
            );
            let n = rel.len().max(1) as f64;
            for (i, r) in rel.into_iter().enumerate() {
                pool.add(r, 10.0 + (1.0 - i as f64 / n));
            }
        }
        // 2. Songs by similar artists; 3. the seed artists' other songs.
        for a in &seed_artists {
            let sims = soft(
                "similar artists",
                self.catalog.similar_artists(&a.id, 5).await,
            );
            for s in sims {
                for t in soft(
                    "similar artist tracks",
                    self.library.artist_tracks(&s.id, 10).await,
                ) {
                    pool.add(t, 5.0);
                }
            }
            for t in soft("artist tracks", self.library.artist_tracks(&a.id, 20).await) {
                if !seed_ids.contains(&t.id) || !matches!(seed, RadioSeed::Track(_)) {
                    pool.add(t, 4.0);
                }
            }
        }
        // 4. History (non-private) and likes sharing a genre.
        let hist = self.load_history(TimeRange::all()).await?;
        let snoozed = self.snoozed_now().await;
        let less = soft(
            "songs to suggest less",
            crate::less::read_less(self.library.as_ref()).await,
        );
        let mut played = hist.played(self.now(), |_| true);
        played.retain(|p| !snoozed.contains(&p.track.id));
        if !genres.is_empty() {
            for p in &played {
                if norm_genres(&p.track).any(|g| genres.contains(&g)) {
                    pool.add(p.track.clone(), 2.0 + f64::from(p.count).ln_1p());
                }
            }
            let liked = self
                .library
                .liked_tracks(Page {
                    limit: 10_000,
                    offset: 0,
                })
                .await?;
            for l in liked {
                if norm_genres(&l.track).any(|g| genres.contains(&g)) {
                    pool.add(l.track, 1.5);
                }
            }
        }

        // Rank: score plus a seeded jitter, so ties shuffle the same way every time.
        let mut rng = StdRng::seed_from_u64(fnv(&seed_key));
        let mut ranked: Vec<(f64, Track)> = Vec::new();
        for id in &pool.order {
            let Some((t, s)) = pool.items.remove(id) else {
                continue;
            };
            // "Less like this" pushes the song below everything else, and its
            // artist's other songs down a little.
            let down = less.weight(&t) * 8.0 + if less.has(&t) { 12.0 } else { 0.0 };
            ranked.push((s - down + rng.random::<f64>() * 0.9, t));
        }
        ranked.sort_by(|a, b| {
            b.0.partial_cmp(&a.0)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then(a.1.id.cmp(&b.1.id))
        });
        let mut cands: Vec<Track> = ranked.into_iter().map(|x| x.1).collect();
        let mut have: HashSet<SereneId> = cands.iter().map(|t| t.id.clone()).collect();
        // Top up from the most played history, "less like this" songs last.
        played.sort_by_key(|p| less.has(&p.track));
        for p in &played {
            if have.insert(p.track.id.clone()) {
                cands.push(p.track.clone());
            }
        }

        // Filter, then pick with a cap on one artist's share.
        let mut eligible = Vec::new();
        for t in cands {
            if !excluded.contains(&t.id)
                && !snoozed.contains(&t.id)
                && !self.library.is_track_hidden(&t.id).await?
            {
                eligible.push(t);
            }
        }
        Ok(pick_varied(eligible, limit))
    }
}

fn artist_of(t: &Track) -> String {
    main_artist(t)
        .map(|c| c.artist_id.to_string())
        .unwrap_or_else(|| format!("track:{}", t.id))
}

/// First pass keeps to the share cap (a third of the result, at least 3) and
/// the run limit; songs it skipped fill any gap afterwards.
fn pick_varied(ranked: Vec<Track>, limit: usize) -> Vec<Track> {
    let cap = limit.div_ceil(3).max(MAX_RUN);
    let mut out: Vec<Track> = Vec::new();
    let mut deferred: Vec<Track> = Vec::new();
    let mut per: HashMap<String, usize> = HashMap::new();
    let mut run: (String, usize) = (String::new(), 0);
    for t in ranked {
        if out.len() >= limit {
            break;
        }
        let a = artist_of(&t);
        let n = per.get(&a).copied().unwrap_or(0);
        if n >= cap || (run.0 == a && run.1 >= MAX_RUN) {
            deferred.push(t);
            continue;
        }
        *per.entry(a.clone()).or_insert(0) += 1;
        run = if run.0 == a { (a, run.1 + 1) } else { (a, 1) };
        out.push(t);
    }
    for t in deferred {
        if out.len() >= limit {
            break;
        }
        out.push(t);
    }
    out
}
