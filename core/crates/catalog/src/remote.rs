//! Everything that calls plugins other than the cobined search: album and
//! artist pages, remote playlists, enrich, related, new releases. Plugin
//! errors are logged, recorded for source health and skipped.

use crate::dedupe::{album_near_double, dedupe_album_tracks};
use crate::linking::{AlbumFacts, classify_track, fuzzy_album_score};
use crate::merge::Ranker;
use crate::normalise::{TitleKey, best_artwork, is_video_thumbnail, title_key};
use crate::service::CatalogService;
use futures::StreamExt;
use serene_types::*;
use std::collections::HashSet;
use std::time::{Duration, Instant};

/// Catalog providers an album is checked against (once) when only a plain
/// source knows it.
pub(crate) const CATALOG_ALBUM_PROVIDERS: [&str; 3] =
    ["serene.deezer", "serene.itunes", "serene.musicbrainz"];
/// One catalog's edition of an album: its songs in album order.
struct Edition {
    plugin: PluginId,
    pref: String,
    album: ProviderAlbum,
    songs: Vec<EditionSong>,
}

struct EditionSong {
    /// Normalised title and version tags.
    key: (String, Vec<String>),
    ms: Option<u64>,
}

/// The songs an edition lists in album order (disc, then number; a song with
/// no number keeps its place in the list).
fn edition_songs(a: &ProviderAlbum) -> Vec<EditionSong> {
    let mut rows: Vec<(u32, u32, EditionSong)> = a
        .tracks
        .iter()
        .flatten()
        .enumerate()
        .map(|(i, t)| {
            let k = title_key(&t.title, false);
            (
                t.disc_number.filter(|d| *d > 0).unwrap_or(1),
                t.track_number.filter(|n| *n > 0).unwrap_or(i as u32 + 1),
                EditionSong {
                    key: (k.base, k.version),
                    ms: t.duration_ms,
                },
            )
        })
        .collect();
    rows.sort_by_key(|(d, n, _)| (*d, *n));
    rows.into_iter().map(|(_, _, s)| s).collect()
}

/// The album with every song numbered: its own disc and track number when it
/// gives one, else its place in the list (1-based) on disc 1. The list order
/// is the album order.
fn with_list_positions(a: &ProviderAlbum) -> ProviderAlbum {
    let mut out = a.clone();
    for (i, t) in out.tracks.iter_mut().flatten().enumerate() {
        t.track_number = Some(t.track_number.filter(|n| *n > 0).unwrap_or(i as u32 + 1));
        t.disc_number = Some(t.disc_number.filter(|d| *d > 0).unwrap_or(1));
    }
    out
}

/// An album with no usable cover (none, or a blank address).
fn cover_missing(url: &Option<String>) -> bool {
    url.as_deref().is_none_or(|u| u.trim().is_empty())
}

/// Device setting (plus the album id) listing the songs of the chosen
/// edition, in its order. A song can belong to several releases (a single and
/// its album) but sits on only one album row; this list is what puts it on
/// every album page that lists it, without moving it off the other.
const MEMBERS_SETTING: &str = "album.members.";

/// Lengths within 2 s of each other; one that is missing matches anything.
fn lengths_match(a: Option<u64>, b: Option<u64>) -> bool {
    match (a, b) {
        (Some(x), Some(y)) => x.abs_diff(y) <= 2_000,
        _ => true,
    }
}

/// Two editions agree: same number of songs, and every position holds the same
/// song (title and version tags) with matching lengths.
fn editions_agree(a: &[EditionSong], b: &[EditionSong]) -> bool {
    a.len() == b.len()
        && a.iter()
            .zip(b)
            .all(|(x, y)| x.key == y.key && lengths_match(x.ms, y.ms))
}

/// How an album is read: the page the user opened, a cover for the song
/// playing, or just what is stored.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum AlbumMode {
    Open,
    Artwork,
    Local,
}

/// Album fetches that may run at once, across every album (the plugin queue is
/// shared with search and playback).
pub(crate) const MAX_ALBUM_FETCHES: usize = 2;
/// Wait before checking again an album whose last fetch left nothing to do and
/// whose state (songs held, editions linked) has not changed since.
const ALBUM_RECHECK_AFTER_DONE: Duration = Duration::from_secs(30 * 60);
/// Wait before asking again after a fetch that got nothing (offline, blocked).
const ALBUM_RETRY_AFTER_SILENCE: Duration = Duration::from_secs(20);
/// Wait before asking again after a fetch that answered but left the list short.
const ALBUM_RETRY_AFTER_ANSWER: Duration = Duration::from_secs(120);
/// Longest one catalog edition fetch may take (a catalog slower than this
/// counts as absent).
const CATALOG_EDITION_LIMIT: Duration = Duration::from_secs(10);
/// Device setting (plus the album id) that keeps which edition was chosen.
const EDITION_SETTING: &str = "album.edition.";
/// Longest one catalog album search may take.
const CATALOG_LOOKUP_LIMIT: Duration = Duration::from_secs(6);

fn outcome<T>(
    plugin_id: &str,
    function: PluginFunction,
    started: Instant,
    res: &Result<T>,
) -> CallOutcome {
    let (timed_out, error) = match res {
        Ok(_) => (false, None),
        Err(e) => (
            matches!(
                e,
                SereneError::Plugin {
                    code: PluginErrorCode::Timeout,
                    ..
                }
            ),
            Some(e.to_string()),
        ),
    };
    CallOutcome {
        plugin_id: plugin_id.into(),
        function,
        ok: res.is_ok(),
        timed_out,
        duration_ms: started.elapsed().as_millis().min(u32::MAX as u128) as u32,
        error,
        at: now_ms(),
    }
}

/// Artists asked about in one call for new releases.
const NEW_RELEASES_GROUP: usize = 15;

/// The most an artist page waits for one source's songs and albums.
const PAGE_SOURCE_WAIT: Duration = Duration::from_secs(8);

/// The most it waits for what it can do without: the photo, similar artists.
const PAGE_EXTRA_WAIT: Duration = Duration::from_secs(4);

/// How long an artist's most played songs stay as they were read.
const POPULAR_FOR: Duration = Duration::from_secs(12 * 60 * 60);

impl CatalogService {
    /// Report one plugin call to source health.
    pub(crate) async fn record<T: Sync>(
        &self,
        plugin_id: &str,
        function: PluginFunction,
        started: Instant,
        res: &Result<T>,
    ) {
        let o = outcome(plugin_id, function, started, res);
        if let Err(e) = self.sources.record_call(o).await {
            tracing::debug!("could not record call of {plugin_id}: {e}");
        }
    }

    /// Provider links of an entity, best provider first.
    async fn ranked_links(&self, et: EntityType, id: &SereneId) -> Result<Vec<ProviderLink>> {
        let prio = self.current_priority().await?;
        let r = Ranker { prio: &prio };
        let mut links = self.library.provider_links(et, id).await?;
        links.retain(|l| l.plugin_id != LOCAL_PLUGIN_ID);
        links.sort_by_key(|l| r.key("title", &l.plugin_id));
        Ok(links)
    }

    async fn link_ref(
        &self,
        et: EntityType,
        id: &SereneId,
        plugin_id: &str,
    ) -> Result<Option<String>> {
        Ok(self
            .library
            .provider_links(et, id)
            .await?
            .into_iter()
            .find(|l| l.plugin_id == plugin_id)
            .map(|l| l.provider_ref))
    }

    /// true the first time an album/artist page is asked to fetch (and only if
    /// the stored data looks incomplete), so a page never hits the network twice.
    fn first_fetch(&self, id: &SereneId, incomplete: bool) -> bool {
        let mut st = self.st();
        if !incomplete || st.fetched.contains(id) {
            return false;
        }
        st.fetched.insert(id.clone());
        true
    }

    /// The per-album gate: one fetch at a time, shared by concurrent callers.
    fn album_gate(&self, id: &SereneId) -> std::sync::Arc<tokio::sync::Mutex<()>> {
        self.st().album_gates.entry(id.clone()).or_default().clone()
    }

    /// `true` while the album is in its cool-down after a fetch and nothing
    /// about it has changed since (`sig`: songs held, editions linked).
    fn album_cooling(&self, id: &SereneId, sig: u64) -> bool {
        self.st()
            .album_cooldown
            .get(id)
            .is_some_and(|(until, s)| Instant::now() < *until && *s == sig)
    }

    fn album_cool_for(&self, id: &SereneId, d: Duration, sig: u64) {
        self.st()
            .album_cooldown
            .insert(id.clone(), (Instant::now() + d, sig));
    }

    /// What an album looks like to the fetch rules: songs held and the catalog
    /// editions linked (with their counts). A cool-down only holds while it is
    /// the same.
    async fn album_sig(&self, id: &SereneId, held: usize) -> u64 {
        use std::hash::{Hash, Hasher};
        let editions = self.catalog_editions(id).await;
        let mut h = std::collections::hash_map::DefaultHasher::new();
        held.hash(&mut h);
        for e in &editions {
            e.hash(&mut h);
        }
        h.finish()
    }

    // --- album page -------------------------------------------------------

    /// The one line every open logs.
    fn log_open(&self, line: String) {
        self.open_lines
            .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        tracing::info!("{line}");
    }

    /// How many "album edition: open" lines have been logged (one per open).
    pub fn open_log_lines(&self) -> usize {
        self.open_lines.load(std::sync::atomic::Ordering::SeqCst)
    }

    /// The album page the user opened (or the album they play): the full
    /// check against the catalogs and the catalog order. The only entry that
    /// asks the catalogs for editions.
    pub async fn album_open(&self, id: &SereneId) -> Result<Option<AlbumDetail>> {
        let r = self.album_impl(id, AlbumMode::Open).await;
        // Every open logs exactly one line: album_impl logs when it returns
        // the page; the other exits are logged here.
        match &r {
            Ok(None) => self.log_open(format!("album edition: open album={id} not found")),
            Err(e) => self.log_open(format!("album edition: open album={id} failed: {e}")),
            Ok(Some(_)) => {}
        }
        r
    }

    /// An album seen in passing (the cover for the song playing): only a
    /// missing cover is fetched, from the providers already linked; never the
    /// catalogs.
    pub async fn album_for_artwork(&self, id: &SereneId) -> Result<Option<AlbumDetail>> {
        self.album_impl(id, AlbumMode::Artwork).await
    }

    /// An album as stored: no network at all. For lists, counts and totals.
    pub async fn album_local(&self, id: &SereneId) -> Result<Option<AlbumDetail>> {
        self.album_impl(id, AlbumMode::Local).await
    }

    pub(crate) async fn album_impl(
        &self,
        id: &SereneId,
        mode: AlbumMode,
    ) -> Result<Option<AlbumDetail>> {
        let Some(row) = self.library.album(id).await? else {
            return Ok(None);
        };
        let mut album = self.load_album(row).await?;
        let mut tracks = self.album_rows(&album.id).await?;
        let held_at_open = tracks.len();
        let mut fetched = false;
        let mut why = "not needed";
        let mut added = 0usize;
        let mut moved_away = 0usize;
        if mode != AlbumMode::Local && self.album_needs_fetch(&album, tracks.len(), mode).await {
            // One fetch per album at a time: concurrent callers wait here, then
            // look again at what the first one stored instead of fetching too.
            let gate = self.album_gate(&album.id);
            let _turn = gate.lock().await;
            if let Some(row) = self.library.album(&album.id).await? {
                album = self.load_album(row).await?;
            }
            tracks = self.album_rows(&album.id).await?;
            let unchecked = mode == AlbumMode::Open && self.album_unchecked(&album.id).await;
            if !self.album_needs_fetch(&album, tracks.len(), mode).await {
                why = "settled by another caller";
            } else if self.album_cooling(&album.id, self.album_sig(&album.id, tracks.len()).await) {
                why = "cooling";
            } else {
                fetched = true;
                why = "fetched";
                let catalog = mode == AlbumMode::Open;
                let count_was_unknown = album.track_count.is_none();
                let before = (album.track_count, tracks.len());
                let before_ids: HashSet<SereneId> = tracks.iter().map(|t| t.id.clone()).collect();
                let (answered, settled) = self
                    .fetch_album_tracks(&album.id, count_was_unknown, catalog)
                    .await;
                tracks = self.album_rows(&album.id).await?;
                // No song that was on the album before may vanish from it.
                let now_ids: HashSet<SereneId> = tracks.iter().map(|t| t.id.clone()).collect();
                let gone: Vec<SereneId> = before_ids.difference(&now_ids).cloned().collect();
                moved_away = gone.len();
                for g in &gone {
                    if let Ok(Some(mut t)) = self.library.track(g).await {
                        tracing::warn!(album = %album.id, track = %t.id, "album edition: a song left the album, put back");
                        t.album_id = Some(album.id.clone());
                        let _ = self.library.upsert_track(&t).await;
                    }
                }
                if moved_away > 0 {
                    tracks = self.album_rows(&album.id).await?;
                }
                added = now_ids.difference(&before_ids).count();
                if catalog && !settled && self.catalog_editions(&album.id).await.is_empty() {
                    why = "no edition found";
                }
                if let Some(row) = self.library.album(&album.id).await? {
                    album = self.load_album(row).await?;
                }
                // Mark the list complete only after a full fetch got something.
                let n = tracks.len() as u32;
                if n > 0 && album.track_count.is_none_or(|c| c < n) {
                    album.track_count = Some(n);
                    self.library.upsert_album(&album).await?;
                }
                let still_short = album.track_count.is_some_and(|c| (tracks.len() as u32) < c)
                    || self.catalog_gap(&album.id, tracks.len()).await;
                // Not asked again until something about the album changes, or
                // a good while has passed.
                let wait = if !answered {
                    ALBUM_RETRY_AFTER_SILENCE
                } else if still_short {
                    ALBUM_RETRY_AFTER_ANSWER
                } else {
                    ALBUM_RECHECK_AFTER_DONE
                };
                let sig = self.album_sig(&album.id, tracks.len()).await;
                self.album_cool_for(&album.id, wait, sig);
                tracing::info!(
                    album = %album.id,
                    name = %album.title,
                    stored_count = ?before.0,
                    songs_before = before.1,
                    songs_after = tracks.len(),
                    count_after = ?album.track_count,
                    checked_catalog = unchecked,
                    answered,
                    added,
                    moved_away,
                    "album edition: chosen"
                );
            }
        }
        // Album order: disc, then track number. A stable sort, so songs with no
        // number stay after the numbered ones in the order the store gave.
        tracks.sort_by_key(|t| {
            (
                t.track_number.is_none(),
                t.disc_number.unwrap_or(1),
                t.track_number.unwrap_or(0),
            )
        });
        // Editions can name one song twice (another credit, a typo): fold them.
        let merged = self.fold_album_doubles(&mut tracks).await;
        if merged > 0 {
            // The count came from the editions with the doubles in them.
            let held = tracks.len() as u32;
            if album.track_count.is_some_and(|c| c > held) {
                album.track_count = Some(held);
                self.library.upsert_album(&album).await?;
            }
        }
        // The count never says fewer songs than the list holds, nor fewer than
        // the catalog edition declared (a count raised to the songs held says
        // nothing about the edition).
        let held = tracks.len() as u32;
        let declared = self.catalog_declared(&album.id).await;
        if held > 0 && album.track_count.is_none_or(|c| c < held) {
            album.track_count = Some(held);
            self.library.upsert_album(&album).await?;
        }
        // The cover of an edition stands in when the album has none.
        if cover_missing(&album.artwork_url)
            || album.artwork_url.as_deref().is_some_and(is_video_thumbnail)
        {
            if let Some(url) = self.edition_artwork(&album.id).await {
                album.artwork_url = Some(url);
                self.library.upsert_album(&album).await?;
            }
        }
        let mut tracks = self.load_tracks(tracks).await?;
        let order_from = self.apply_catalog_order(&album.id, &mut tracks).await;
        // The header never says more songs than the rows returned: a count the
        // editions declared but the list does not reach stays stored (so a later
        // open fetches again) and is not shown.
        if !tracks.is_empty() {
            album.track_count = Some(tracks.len() as u32);
        }
        if mode == AlbumMode::Open {
            let edition = self
                .catalog_editions(&album.id)
                .await
                .into_iter()
                .max_by_key(|e| e.2.unwrap_or(0))
                .map_or("none".to_string(), |e| format!("{}:{}", e.0, e.1));
            let confirmed = match self.edition_choice(&album.id).await {
                Some((_, _, c)) => c,
                None if edition == "none" => "none".to_string(),
                None => "unknown".to_string(),
            };
            self.log_open(format!(
                "album edition: open album={} name={} held={} declared={} catalog_edition={} confirmed={} fetched={} added={} moved_away={} order_from={} why={}",
                album.id,
                album.title,
                held_at_open,
                if declared > 0 {
                    declared.to_string()
                } else {
                    "none".into()
                },
                edition,
                confirmed,
                fetched,
                added,
                moved_away,
                order_from.as_deref().unwrap_or("none"),
                why
            ));
        }
        Ok(Some(AlbumDetail { album, tracks }))
    }

    /// Merge the near-doubles in an album's songs (in album order): the same
    /// song listed by two editions with another artist credit or a small typo.
    /// Two songs that one source edition lists with their own track numbers
    /// are real separate songs and stay. The survivor keeps the provider links
    /// of both, so playing still resolves. Returns how many were merged.
    async fn fold_album_doubles(&self, tracks: &mut Vec<Track>) -> usize {
        let mut blocked: HashSet<(SereneId, SereneId)> = HashSet::new();
        for (i, a) in tracks.iter().enumerate() {
            for b in &tracks[i + 1..] {
                if !album_near_double(a, b) {
                    continue;
                }
                if self.listed_apart(&a.id, &b.id).await {
                    blocked.insert((a.id.clone(), b.id.clone()));
                }
            }
        }
        let (kept, renamed) = dedupe_album_tracks(std::mem::take(tracks), &blocked);
        *tracks = kept;
        let mut merged = 0;
        for (dropped, into) in &renamed {
            match self
                .library
                .merge_entities(EntityType::Track, dropped, into)
                .await
            {
                Ok(()) => merged += 1,
                Err(e) => tracing::warn!(%dropped, %into, "album doubles not merged: {e}"),
            }
        }
        if merged > 0 {
            // The survivor may have taken the earlier track number.
            for t in tracks.iter() {
                if let Err(e) = self.library.upsert_track(t).await {
                    tracing::warn!(track = %t.id, "merged song not stored: {e}");
                }
            }
        }
        merged
    }

    /// `true` when one source lists both songs with different track numbers.
    async fn listed_apart(&self, a: &SereneId, b: &SereneId) -> bool {
        let (Ok(ia), Ok(ib)) = (
            self.provider_items::<ProviderTrack>(EntityType::Track, a)
                .await,
            self.provider_items::<ProviderTrack>(EntityType::Track, b)
                .await,
        ) else {
            return true;
        };
        ia.iter().any(|(pa, ta)| {
            ib.iter().any(|(pb, tb)| {
                pa == pb
                    && ta.id != tb.id
                    && matches!((ta.track_number, tb.track_number), (Some(x), Some(y)) if x != y)
            })
        })
    }

    /// Whether the stored album looks incomplete. An album with no stored
    /// count was built from song references seen in search (a partial list). A
    /// count that only a plain source gave proves nothing until Deezer, iTunes
    /// or MusicBrainz has been asked once. And whenever the songs held are
    /// fewer than the stored count, the rest is fetched.
    async fn album_needs_fetch(&self, album: &Album, held: usize, mode: AlbumMode) -> bool {
        if mode == AlbumMode::Artwork {
            return cover_missing(&album.artwork_url);
        }
        // A single that holds its one song has nothing to find in the catalogs.
        let single_done = album.track_count == Some(1) && held >= 1;
        held == 0
            || album.track_count.is_none()
            || album.track_count.is_some_and(|n| (held as u32) < n)
            || cover_missing(&album.artwork_url)
            || (!single_done && self.album_unchecked(&album.id).await)
            || self.catalog_gap(&album.id, held).await
            || self.catalog_unnumbered(&album.id).await > 0
    }

    /// The best cover any linked edition holds.
    async fn edition_artwork(&self, id: &SereneId) -> Option<String> {
        let mut items = self
            .provider_items::<ProviderAlbum>(EntityType::Album, id)
            .await
            .ok()?;
        // The chosen edition's cover first.
        if let Some((p, _)) = self.chosen_edition(id).await {
            items.sort_by_key(|(plugin, _)| *plugin != p);
        }
        items
            .iter()
            .find_map(|(_, a)| best_artwork(&a.artwork).filter(|u| !is_video_thumbnail(u)))
    }

    /// The catalog editions (Deezer, iTunes, MusicBrainz) linked to the album:
    /// plugin, provider id and the song count the edition declared (from its
    /// stored data; `None` when nothing is stored or it gave no count).
    /// The stored album count is not used: it may only echo the songs held.
    async fn catalog_editions(&self, id: &SereneId) -> Vec<(PluginId, String, Option<u32>)> {
        let Ok(links) = self.library.provider_links(EntityType::Album, id).await else {
            return Vec::new();
        };
        let mut out = Vec::new();
        for l in links {
            if !CATALOG_ALBUM_PROVIDERS.contains(&l.plugin_id.as_str()) {
                continue;
            }
            let count = match self
                .library
                .provider_data(EntityType::Album, &l.plugin_id, &l.provider_ref)
                .await
            {
                Ok(Some((v, _))) => serde_json::from_value::<ProviderAlbum>(v)
                    .ok()
                    .and_then(|a| a.track_count)
                    .filter(|n| *n > 0),
                _ => None,
            };
            out.push((l.plugin_id, l.provider_ref, count));
        }
        // The edition chosen when the catalogs were weighed stands alone.
        if let Some((p, r, _)) = self.edition_choice(id).await {
            if let Some(e) = out.iter().find(|e| e.0 == p && e.1 == r) {
                return vec![e.clone()];
            }
        }
        out
    }

    /// The song count a catalog edition declared (the fullest one), 0 if none.
    async fn catalog_declared(&self, id: &SereneId) -> u32 {
        self.catalog_editions(id)
            .await
            .iter()
            .filter_map(|e| e.2)
            .max()
            .unwrap_or(0)
    }

    /// `true` when a catalog edition is linked and declares more songs than held.
    async fn catalog_gap(&self, id: &SereneId, held: usize) -> bool {
        self.catalog_editions(id)
            .await
            .iter()
            .any(|e| e.2.is_some_and(|n| held < n as usize))
    }

    /// With a catalog edition known, every song that edition lists takes its
    /// disc and track number and stands in its order; songs it does not list
    /// follow in the order they had, numbered after the last. With no catalog
    /// edition (or none of the songs in it) the order is left alone. A
    /// changed number is stored.
    /// The catalog edition that decides the order: the fullest one declared,
    /// ties to the better-ranked provider.
    async fn chosen_edition(&self, id: &SereneId) -> Option<(PluginId, String)> {
        let editions = self.catalog_editions(id).await;
        let prio = self.current_priority().await.ok()?;
        let r = Ranker { prio: &prio };
        editions
            .into_iter()
            .min_by(|a, b| {
                b.2.unwrap_or(0)
                    .cmp(&a.2.unwrap_or(0))
                    .then_with(|| r.key("trackNumber", &a.0).cmp(&r.key("trackNumber", &b.0)))
            })
            .map(|(p, r, _)| (p, r))
    }

    /// Where the edition (`plugin`, album `pref`) puts a song: disc and track.
    async fn edition_position(
        &self,
        track: &SereneId,
        plugin: &str,
        pref: &str,
        album_title: &TitleKey,
    ) -> Option<(u32, u32)> {
        let items = self
            .provider_items::<ProviderTrack>(EntityType::Track, track)
            .await
            .unwrap_or_default();
        let at = |x: &ProviderTrack| {
            x.track_number
                .filter(|n| *n > 0)
                .map(|n| (x.disc_number.filter(|d| *d > 0).unwrap_or(1), n))
        };
        let ours = || items.iter().filter(|(p, _)| p == plugin);
        // The item of this edition's own album first; a song stored under
        // another id of the same release (the explicit and the clean edition
        // have different ids) counts when its album has the same title.
        ours()
            .filter(|(_, x)| {
                x.album
                    .as_ref()
                    .and_then(|a| a.id.as_deref())
                    .is_none_or(|a| a == pref)
            })
            .find_map(|(_, x)| at(x))
            .or_else(|| {
                ours()
                    .filter(|(_, x)| {
                        x.album.as_ref().is_some_and(|a| {
                            let k = title_key(&a.title, true);
                            k.base == album_title.base && k.version == album_title.version
                        })
                    })
                    .find_map(|(_, x)| at(x))
            })
    }

    /// The songs shown on an album page: those stored on the album plus the
    /// songs of its chosen edition that sit on another release's row.
    async fn album_rows(&self, id: &SereneId) -> Result<Vec<Track>> {
        let mut rows = self.library.album_tracks(id).await?;
        let members = self
            .library
            .device_setting(&format!("{MEMBERS_SETTING}{id}"))
            .await
            .ok()
            .flatten();
        if let Some(ids) = members.as_ref().and_then(|v| v.as_array()) {
            let mut have: HashSet<SereneId> = rows.iter().map(|t| t.id.clone()).collect();
            for x in ids.iter().filter_map(|x| x.as_str()) {
                let sid = SereneId::from(x);
                if have.contains(&sid) {
                    continue;
                }
                if let Ok(Some(t)) = self.library.track(&sid).await {
                    have.insert(sid);
                    rows.push(t);
                }
            }
        }
        Ok(rows)
    }

    async fn album_title_key(&self, id: &SereneId) -> TitleKey {
        match self.library.album(id).await {
            Ok(Some(a)) => title_key(&a.title, true),
            _ => title_key("", true),
        }
    }

    /// How many of the album's songs the chosen catalog edition has no place
    /// for in what is stored (their provider data lacks its track number, e.g.
    /// seen only in a search listing). Their order cannot be known until the
    /// edition is fetched.
    async fn catalog_unnumbered(&self, id: &SereneId) -> usize {
        let Some((plugin, pref)) = self.chosen_edition(id).await else {
            return 0;
        };
        let Ok(tracks) = self.album_rows(id).await else {
            return 0;
        };
        let key = self.album_title_key(id).await;
        let mut n = 0;
        for t in &tracks {
            if self
                .edition_position(&t.id, &plugin, &pref, &key)
                .await
                .is_none()
            {
                n += 1;
            }
        }
        n
    }

    async fn apply_catalog_order(
        &self,
        id: &SereneId,
        tracks: &mut Vec<Track>,
    ) -> Option<PluginId> {
        let (plugin, pref) = self.chosen_edition(id).await?;
        let key = self.album_title_key(id).await;
        let mut listed: Vec<(Track, (u32, u32))> = Vec::new();
        let mut rest: Vec<Track> = Vec::new();
        for t in std::mem::take(tracks) {
            match self.edition_position(&t.id, &plugin, &pref, &key).await {
                Some(pos) => listed.push((t, pos)),
                None => rest.push(t),
            }
        }
        if listed.is_empty() {
            *tracks = rest;
            return None;
        }
        listed.sort_by_key(|(_, pos)| *pos);
        let (last_disc, last_no) = listed.last().map_or((1, 0), |(_, pos)| *pos);
        for (t, (disc, no)) in &mut listed {
            if t.disc_number.unwrap_or(1) != *disc || t.track_number != Some(*no) {
                let own = t.album_id.as_ref() == Some(id);
                t.disc_number = Some(*disc);
                t.track_number = Some(*no);
                // A song that sits on another release's row (its single) keeps
                // its own numbers there; only this page shows the new ones.
                if own {
                    if let Err(e) = self.library.upsert_track(t).await {
                        tracing::warn!(track = %t.id, "catalog track number not stored: {e}");
                    }
                }
            }
        }
        let mut out: Vec<Track> = listed.into_iter().map(|(t, _)| t).collect();
        for (k, mut t) in rest.into_iter().enumerate() {
            // Shown after the edition's songs, in the order they had.
            t.disc_number = Some(last_disc);
            t.track_number = Some(last_no + k as u32 + 1);
            out.push(t);
        }
        *tracks = out;
        Some(plugin)
    }

    /// `true` when no catalog provider (Deezer, iTunes, MusicBrainz) is linked
    /// to the album: it has not been checked against them. Albums made only of
    /// the device's own files are left alone. Held songs with track numbers
    /// never make an album complete; only a linked edition's count does.
    async fn album_unchecked(&self, id: &SereneId) -> bool {
        let Ok(links) = self.library.provider_links(EntityType::Album, id).await else {
            return false;
        };
        if links
            .iter()
            .any(|l| CATALOG_ALBUM_PROVIDERS.contains(&l.plugin_id.as_str()))
        {
            return false;
        }
        let tracks = self.library.album_tracks(id).await.unwrap_or_default();
        !(!tracks.is_empty() && tracks.iter().all(|t| t.is_local))
    }

    /// Run one plugin call inside the global cap: every album's calls (links,
    /// catalog searches, catalog editions) share a few slots, so the plugin
    /// queue stays free for search and playback.
    async fn slot<F: std::future::Future>(&self, f: F) -> F::Output {
        let _permit = self.edition_slots.acquire().await.ok();
        f.await
    }

    /// Ask the album's linked source providers for the full list. Keeps going
    /// while the stored list is shorter than the fullest count known; with no
    /// count known yet, every linked provider is asked. With `catalog`, the
    /// catalog providers (Deezer, iTunes, MusicBrainz) are then asked too and
    /// their editions weighed together ([`Self::settle_edition`]); without it
    /// (a cover fill) linked providers answer and no catalog is searched.
    /// Returns `(answered, settled)`: a provider answered, a catalog edition
    /// was chosen.
    async fn fetch_album_tracks(
        &self,
        id: &SereneId,
        count_was_unknown: bool,
        catalog: bool,
    ) -> (bool, bool) {
        let links = match self.ranked_links(EntityType::Album, id).await {
            Ok(l) => l,
            Err(e) => {
                tracing::warn!("album links not read: {e}");
                return (false, false);
            }
        };
        let mut answered = false;
        let rt = self.sources.runtime();
        for l in &links {
            // Catalog editions are weighed together afterwards.
            if catalog && CATALOG_ALBUM_PROVIDERS.contains(&l.plugin_id.as_str()) {
                continue;
            }
            let started = Instant::now();
            let res = self.slot(rt.get_album(&l.plugin_id, &l.provider_ref)).await;
            // It has no albums to give: neither asked nor failed.
            if matches!(
                &res,
                Err(SereneError::Plugin {
                    code: PluginErrorCode::Unsupported,
                    ..
                })
            ) {
                continue;
            }
            self.record(&l.plugin_id, PluginFunction::GetAlbum, started, &res)
                .await;
            let ms = started.elapsed().as_millis() as u64;
            match res {
                Ok(Some(pa)) => {
                    answered = true;
                    tracing::info!(
                        album = %id,
                        plugin = %l.plugin_id,
                        name = %pa.title,
                        songs = pa.tracks.as_ref().map_or(0, |t| t.len()),
                        count = ?pa.track_count,
                        ms,
                        "album timing: provider edition"
                    );
                    let _guard = self.ingest_lock.lock().await;
                    if let Err(e) = self.ingest_album_inner(&l.plugin_id, &pa, false).await {
                        tracing::warn!(plugin = %l.plugin_id, "album not stored: {e}");
                        continue;
                    }
                    drop(_guard);
                    if count_was_unknown {
                        continue;
                    }
                    let have = self.library.album_tracks(id).await.map_or(0, |t| t.len());
                    let want = match self.library.album(id).await {
                        Ok(Some(a)) => a.track_count.unwrap_or(0) as usize,
                        _ => 0,
                    };
                    if have > 0 && have >= want {
                        break;
                    }
                }
                Ok(None) => {
                    tracing::info!(
                        album = %id,
                        plugin = %l.plugin_id,
                        ms,
                        "album timing: provider has no such album"
                    );
                }
                Err(e) => {
                    tracing::warn!(plugin = %l.plugin_id, ms, "get_album skipped: {e}")
                }
            }
        }
        let mut settled = false;
        if catalog {
            let (a, s) = self.settle_edition(id).await;
            answered |= a;
            settled = s;
        }
        (answered, settled)
    }

    /// One catalog edition fetch inside the cap and a time limit. The flag is
    /// `true` when it timed out.
    async fn catalog_get(&self, plugin: &str, pref: &str) -> (Option<ProviderAlbum>, bool) {
        let rt = self.sources.runtime();
        let started = Instant::now();
        let res = self
            .slot(tokio::time::timeout(
                CATALOG_EDITION_LIMIT,
                rt.get_album(plugin, pref),
            ))
            .await;
        let res = match res {
            Ok(r) => r,
            Err(_) => {
                tracing::warn!(plugin, "album timing: catalog edition too slow");
                return (None, true);
            }
        };
        self.record(plugin, PluginFunction::GetAlbum, started, &res)
            .await;
        match res {
            Ok(Some(f)) => {
                tracing::info!(
                    plugin,
                    name = %f.title,
                    songs = f.tracks.as_ref().map_or(0, |t| t.len()),
                    count = ?f.track_count,
                    ms = started.elapsed().as_millis() as u64,
                    "album timing: catalog edition"
                );
                (Some(f), false)
            }
            Err(e) => {
                self.rest_if_asked_too_often(plugin, started.elapsed().as_millis() as u64, &e);
                (None, false)
            }
            _ => (None, false),
        }
    }

    /// Search one catalog for the album by title and artist (inside the cap);
    /// the fullest match wins. `answered` is set when the catalog replied.
    async fn catalog_find(
        &self,
        plugin: &str,
        id: &SereneId,
        query: &ProviderSearchQuery,
        want: &AlbumFacts,
        answered: &mut bool,
    ) -> Option<String> {
        let rt = self.sources.runtime();
        let started = Instant::now();
        let res = self
            .slot(tokio::time::timeout(
                CATALOG_LOOKUP_LIMIT,
                rt.search(plugin, query),
            ))
            .await;
        let res = match res {
            Ok(r) => r,
            Err(_) => {
                tracing::warn!(plugin, "album timing: catalog search too slow");
                return None;
            }
        };
        self.record(plugin, PluginFunction::Search, started, &res)
            .await;
        let hits = match res {
            Ok(r) => {
                *answered = true;
                r.albums
            }
            Err(e) => {
                tracing::info!(plugin, "album catalog search skipped: {e}");
                self.rest_if_asked_too_often(plugin, started.elapsed().as_millis() as u64, &e);
                return None;
            }
        };
        let best = hits
            .into_iter()
            .filter(|pa| fuzzy_album_score(&AlbumFacts::of_provider(pa), want).is_some())
            .max_by_key(|pa| pa.track_count.unwrap_or(0));
        if best.is_none() {
            tracing::info!(album = %id, plugin, "album timing: no catalog match");
        }
        best.map(|pa| pa.id)
    }

    /// One catalog's edition of the album: the linked one, else the best found
    /// by `query`. With it: whether the catalog answered at all.
    async fn catalog_edition(
        &self,
        plugin: &str,
        link: Option<String>,
        id: &SereneId,
        query: &ProviderSearchQuery,
        want: &AlbumFacts,
    ) -> (bool, Option<Edition>) {
        if self.is_resting(plugin) {
            return (false, None);
        }
        let mut answered = false;
        let mut got: Option<(String, ProviderAlbum)> = None;
        let mut timed_out = false;
        if let Some(l) = &link {
            match self.catalog_get(plugin, l).await {
                (Some(f), _) => got = Some((l.clone(), f)),
                (None, t) => timed_out = t,
            }
        }
        // No linked edition, or it did not answer: look the album up.
        if got.is_none() && !timed_out {
            let hit = self
                .catalog_find(plugin, id, query, want, &mut answered)
                .await;
            if let Some(r) = hit.filter(|r| Some(r) != link.as_ref()) {
                if let (Some(f), _) = self.catalog_get(plugin, &r).await {
                    got = Some((r, f));
                }
            }
        }
        let Some((pref, album)) = got else {
            return (answered, None);
        };
        let songs = edition_songs(&album);
        let edition = (!songs.is_empty()).then(|| Edition {
            plugin: plugin.to_string(),
            pref,
            album,
            songs,
        });
        (true, edition)
    }

    /// Ask every catalog (Deezer, iTunes, MusicBrainz: the one already linked,
    /// else a search by title and artist) for its edition of the album, then
    /// choose which list is trusted:
    /// - two editions AGREE when they have the same number of songs and every
    ///   position holds the same song (title, version tags kept apart) with
    ///   lengths within 2 s (a missing length matches). If at least two
    ///   agree, the better-ranked of the agreeing ones is used: `yes`.
    /// - a lone edition is used, `single` (logged as unconfirmed).
    /// - editions that all differ: the one matching most of the songs held is
    ///   used (then the longer, then the better-ranked), `split`, with the
    ///   disagreement logged.
    ///
    /// A catalog that times out or gives no list counts as absent. Only the
    /// chosen edition is linked and stored with its songs; the choice is kept
    /// so the next open reads the same list. Returns `(answered, settled)`.
    async fn settle_edition(&self, id: &SereneId) -> (bool, bool) {
        let Ok(Some(album)) = self.library.album(id).await else {
            return (false, false);
        };
        let want = AlbumFacts::of_album(&album);
        let linked = self
            .library
            .provider_links(EntityType::Album, id)
            .await
            .unwrap_or_default();
        let query = ProviderSearchQuery {
            text: Some(format!("{} {}", album.title, album.artist_display)),
            types: vec![ProviderSearchType::Album],
            limit: Some(10),
            ..Default::default()
        };
        let mut answered = false;
        let mut found: Vec<Edition> = Vec::new();
        // All at the same time: the page waits for this. Two that agree are
        // enough, so the third (often a slow one) is then not waited for.
        let mut asked: futures::stream::FuturesUnordered<_> = CATALOG_ALBUM_PROVIDERS
            .iter()
            .map(|plugin| {
                let link = linked
                    .iter()
                    .find(|l| l.plugin_id == *plugin)
                    .map(|l| l.provider_ref.clone());
                self.catalog_edition(plugin, link, id, &query, &want)
            })
            .collect();
        while let Some((said, edition)) = asked.next().await {
            answered |= said;
            let Some(e) = edition else {
                continue;
            };
            let sure = found.iter().any(|f| editions_agree(&f.songs, &e.songs));
            found.push(e);
            if sure {
                break;
            }
        }
        drop(asked);
        // In the order of the catalogs, whoever answered first.
        found.sort_by_key(|e| CATALOG_ALBUM_PROVIDERS.iter().position(|p| *p == e.plugin));
        if found.is_empty() {
            return (answered, false);
        }
        let held = self.library.album_tracks(id).await.unwrap_or_default();
        let prio = match self.current_priority().await {
            Ok(p) => p,
            Err(_) => return (answered, false),
        };
        let r = Ranker { prio: &prio };
        let rank = |e: &Edition| r.key("trackNumber", &e.plugin);
        let (winner, confirmed) = if found.len() == 1 {
            tracing::warn!(
                album = %id,
                plugin = %found[0].plugin,
                songs = found[0].songs.len(),
                "album edition: unconfirmed, only one catalog has it"
            );
            (0, "single")
        } else {
            let mut agreeing: Vec<usize> = Vec::new();
            for i in 0..found.len() {
                for j in (i + 1)..found.len() {
                    if editions_agree(&found[i].songs, &found[j].songs) {
                        for k in [i, j] {
                            if !agreeing.contains(&k) {
                                agreeing.push(k);
                            }
                        }
                    }
                }
            }
            if let Some(best) = agreeing.iter().copied().min_by_key(|k| rank(&found[*k])) {
                if agreeing.len() < found.len() {
                    tracing::info!(
                        album = %id,
                        agreeing = ?agreeing.iter().map(|k| found[*k].plugin.clone()).collect::<Vec<_>>(),
                        counts = ?found.iter().map(|e| (e.plugin.clone(), e.songs.len())).collect::<Vec<_>>(),
                        "album edition: majority used, one catalog differs"
                    );
                }
                (best, "yes")
            } else {
                let score = |e: &Edition| {
                    held.iter()
                        .filter(|t| {
                            let k = title_key(&t.title, false);
                            e.songs.iter().any(|s| {
                                s.key == (k.base.clone(), k.version.clone())
                                    && lengths_match(s.ms, t.duration_ms)
                            })
                        })
                        .count()
                };
                let best = (0..found.len())
                    .max_by(|a, b| {
                        score(&found[*a])
                            .cmp(&score(&found[*b]))
                            .then(found[*a].songs.len().cmp(&found[*b].songs.len()))
                            .then(rank(&found[*b]).cmp(&rank(&found[*a])))
                    })
                    .unwrap_or(0);
                tracing::warn!(
                    album = %id,
                    editions = ?found.iter().map(|e| (e.plugin.clone(), e.songs.len(), score(e))).collect::<Vec<_>>(),
                    used = %found[best].plugin,
                    "album edition: catalogs disagree, no majority"
                );
                (best, "split")
            }
        };
        let e = &found[winner];
        {
            let _guard = self.ingest_lock.lock().await;
            if let Err(err) = self
                .store_link(
                    EntityType::Album,
                    &e.plugin,
                    &e.pref,
                    id,
                    MatchMethod::Fuzzy,
                    0.9,
                )
                .await
            {
                tracing::warn!(plugin = %e.plugin, "album link not stored: {err}");
                return (answered, false);
            }
            // A provider may leave the numbers out (Deezer's embedded list
            // has none): the position in its list is then the number.
            let numbered = with_list_positions(&e.album);
            if let Err(err) = self.ingest_album_inner(&e.plugin, &numbered, false).await {
                tracing::warn!(plugin = %e.plugin, "album not stored: {err}");
                return (answered, false);
            }
        }
        // Every song the edition lists belongs on this album's page, whichever
        // release row it was first stored on.
        let mut members: Vec<String> = Vec::new();
        for t in e.album.tracks.iter().flatten() {
            if let Ok(Some(tid)) = self
                .library
                .find_by_provider(EntityType::Track, &e.plugin, &t.id)
                .await
            {
                members.push(tid.to_string());
            }
        }
        if let Err(err) = self
            .library
            .set_device_setting(
                &format!("{MEMBERS_SETTING}{id}"),
                &serde_json::json!(members),
            )
            .await
        {
            tracing::warn!("album songs of the edition not kept: {err}");
        }
        // The chosen edition's cover is the album's (a user's own edit wins).
        if let Some(url) = best_artwork(&e.album.artwork).filter(|u| !is_video_thumbnail(u)) {
            if let Ok(Some(row)) = self.library.album(id).await {
                let mut m = row.clone();
                m.artwork_url = Some(url);
                let ovs = self
                    .library
                    .overrides(EntityType::Album, id)
                    .await
                    .unwrap_or_default();
                let m = crate::overrides::apply_album(&m, &ovs);
                if m != row {
                    let _ = self.library.upsert_album(&m).await;
                }
            }
        }
        let choice = serde_json::json!({
            "plugin": e.plugin, "ref": e.pref, "confirmed": confirmed,
        });
        if let Err(err) = self
            .library
            .set_device_setting(&format!("{EDITION_SETTING}{id}"), &choice)
            .await
        {
            tracing::warn!("album edition choice not kept: {err}");
        }
        (answered, true)
    }

    /// The edition chosen for the album earlier: plugin, provider id and how
    /// it was confirmed (`yes`, `single`, `split`).
    async fn edition_choice(&self, id: &SereneId) -> Option<(PluginId, String, String)> {
        let v = self
            .library
            .device_setting(&format!("{EDITION_SETTING}{id}"))
            .await
            .ok()??;
        let s = |k: &str| v.get(k).and_then(|x| x.as_str()).map(str::to_string);
        Some((s("plugin")?, s("ref")?, s("confirmed")?))
    }

    // --- artist page ------------------------------------------------------

    pub(crate) async fn artist_impl(&self, id: &SereneId) -> Result<Option<ArtistDetail>> {
        let Some(row) = self.library.artist(id).await? else {
            return Ok(None);
        };
        let mut artist = self.load_artist(row).await?;
        let mut albums = self.library.artist_albums(&artist.id).await?;
        let mut top = self.library.artist_tracks(&artist.id, 10).await?;
        let mut fetched_top: Vec<Track> = Vec::new();
        let mut fetched_similar: Vec<Artist> = Vec::new();
        let no_photo = artist.artwork_url.is_none();
        let fetch = async {
            if !self.first_fetch(&artist.id, albums.is_empty() || top.is_empty() || no_photo) {
                return None;
            }
            let found = self.fetch_artist_page(&artist.id).await;
            let still_none = matches!(self.library.artist(&artist.id).await,
                Ok(Some(a)) if a.artwork_url.is_none());
            if no_photo && still_none {
                self.fill_artist_photo(&artist).await;
            }
            Some(found)
        };
        // At the same time: the songs must not wait for "similar artists".
        let (fetched, popular, similar) = tokio::join!(
            fetch,
            self.popular_tracks(&artist),
            self.similar_artists_impl(&artist.id, 10, Some(PAGE_EXTRA_WAIT))
        );
        if let Some(found) = fetched {
            (fetched_top, fetched_similar) = found;
            albums = self.library.artist_albums(&artist.id).await?;
            top = self.library.artist_tracks(&artist.id, 10).await?;
            if let Some(row) = self.library.artist(&artist.id).await? {
                artist = self.load_artist(row).await?;
            }
        }
        let blocked = self.blocked_artists().await?;
        // What the world plays most, then what you play most, then the source's own
        // top tracks to fill up. The same song twice is one, and yours is kept.
        let mut top_tracks: Vec<Track> = Vec::new();
        let mut seen = HashSet::new();
        let own = self.load_tracks(top).await?;
        let own_ids: HashSet<SereneId> = own.iter().map(|t| t.id.clone()).collect();
        let all: Vec<Track> = popular.into_iter().chain(own).chain(fetched_top).collect();
        for t in crate::dedupe::dedupe_tracks(all, &own_ids).0 {
            if top_tracks.len() >= 10 {
                break;
            }
            if seen.insert(t.id.clone()) && !self.track_is_hidden(&t, &blocked).await? {
                top_tracks.push(t);
            }
        }
        let mut albums = self.load_albums(albums).await?;
        albums.sort_by(|a, b| b.release_date.cmp(&a.release_date));
        let mut similar = similar.unwrap_or_default();
        let mut seen: HashSet<SereneId> = similar.iter().map(|a| a.id.clone()).collect();
        seen.insert(artist.id.clone());
        for a in fetched_similar {
            if seen.insert(a.id.clone()) && !blocked.contains(&a.id) {
                similar.push(a);
            }
        }
        similar.truncate(10);
        Ok(Some(ArtistDetail {
            artist,
            top_tracks,
            albums,
            similar,
        }))
    }

    /// The artist's songs in the order the world plays them, from a catalogue that
    /// counts. Empty when none is installed or it is too slow: the page then shows
    /// what you play most, as before.
    async fn popular_tracks(&self, artist: &Artist) -> Vec<Track> {
        let known = self.st().popular.get(&artist.id).cloned();
        let ids = match known {
            Some((read, ids)) if read.elapsed() < POPULAR_FOR => ids,
            _ => {
                let asked = self.fetch_popular(artist);
                match tokio::time::timeout(PAGE_EXTRA_WAIT, asked).await {
                    Ok(Ok(Some(ids))) => {
                        let now = Instant::now();
                        self.st()
                            .popular
                            .insert(artist.id.clone(), (now, ids.clone()));
                        ids
                    }
                    Ok(Ok(None)) => return Vec::new(),
                    Ok(Err(e)) => {
                        tracing::warn!("popular songs left out: {e}");
                        return Vec::new();
                    }
                    Err(_) => {
                        tracing::info!("popular songs left out: too slow");
                        return Vec::new();
                    }
                }
            }
        };
        let mut out = Vec::new();
        for id in &ids {
            if let Ok(Some(row)) = self.library.track(id).await
                && let Ok(t) = self.load_track(row).await
            {
                out.push(t);
            }
        }
        out
    }

    /// The songs' ids. `None` when no catalogue knows this artist.
    async fn fetch_popular(&self, artist: &Artist) -> Result<Option<Vec<SereneId>>> {
        let able = self
            .sources
            .plugins_providing(PluginFunction::GetArtist)
            .await?;
        let Some(plugin) = able
            .into_iter()
            .find(|p| crate::search::POPULARITY_PLUGINS.contains(&p.as_str()))
        else {
            return Ok(None);
        };
        let rt = self.sources.runtime();
        let linked = self
            .link_ref(EntityType::Artist, &artist.id, &plugin)
            .await?;
        let there = match linked {
            Some(r) => r,
            None => {
                let q = ProviderSearchQuery {
                    text: Some(artist.name.clone()),
                    types: vec![ProviderSearchType::Artist],
                    limit: Some(5),
                    ..Default::default()
                };
                let want = artist.name.trim().to_lowercase();
                let found = rt.search(&plugin, &q).await?;
                let same = |a: &ProviderArtist| a.name.trim().to_lowercase() == want;
                match found.artists.into_iter().find(same) {
                    Some(a) => a.id,
                    None => return Ok(None),
                }
            }
        };
        let started = Instant::now();
        let res = rt.get_artist(&plugin, &there).await;
        self.record(&plugin, PluginFunction::GetArtist, started, &res)
            .await;
        let Some(pa) = res? else { return Ok(None) };
        let _guard = self.ingest_lock.lock().await;
        let mut ids = Vec::new();
        for t in pa.top_tracks.iter().flatten() {
            match self.ingest_track_inner(&plugin, t, None).await {
                // Someone else of the same name is a different artist here.
                Ok(x) if x.artists.iter().any(|c| c.artist_id == artist.id) => ids.push(x.id),
                Ok(_) => {}
                Err(e) => tracing::warn!("popular song skipped: {e}"),
            }
        }
        Ok(Some(ids))
    }

    /// Ask the artist's providers for top tracks, albums and similar artists
    /// and ingest them. Returns the top tracks (provider order) and similar
    /// artists that were found.
    async fn fetch_artist_page(&self, id: &SereneId) -> (Vec<Track>, Vec<Artist>) {
        let mut top: Vec<Track> = Vec::new();
        let mut similar: Vec<Artist> = Vec::new();
        let mut got_albums = false;
        let links = match self.ranked_links(EntityType::Artist, id).await {
            Ok(l) => l,
            Err(e) => {
                tracing::warn!("artist links not read: {e}");
                return (top, similar);
            }
        };
        let rt = self.sources.runtime();
        for l in links {
            if got_albums && !top.is_empty() {
                break;
            }
            let started = Instant::now();
            let asked = rt.get_artist(&l.plugin_id, &l.provider_ref);
            let Ok(res) = tokio::time::timeout(PAGE_SOURCE_WAIT, asked).await else {
                tracing::warn!(plugin = %l.plugin_id, "artist page: source too slow, asking the next");
                // Not the whole page: the next visit asks again.
                self.st().fetched.remove(id);
                continue;
            };
            self.record(&l.plugin_id, PluginFunction::GetArtist, started, &res)
                .await;
            let pa = match res {
                Ok(Some(pa)) => pa,
                Ok(None) => continue,
                Err(e) => {
                    tracing::warn!(plugin = %l.plugin_id, "get_artist skipped: {e}");
                    continue;
                }
            };
            let _guard = self.ingest_lock.lock().await;
            // The artist's own photo and facts (the page used to drop them).
            if let Err(e) = self.ingest_artist_inner(&l.plugin_id, &pa, false).await {
                tracing::warn!(plugin = %l.plugin_id, "artist details not stored: {e}");
            }
            if top.is_empty() {
                for t in pa.top_tracks.iter().flatten() {
                    match self.ingest_track_inner(&l.plugin_id, t, None).await {
                        Ok(x) => top.push(x),
                        Err(e) => tracing::warn!("top track skipped: {e}"),
                    }
                }
            }
            for al in pa.albums.iter().flatten() {
                match self.ingest_album_inner(&l.plugin_id, al, false).await {
                    Ok(_) => got_albums = true,
                    Err(e) => tracing::warn!("artist album skipped: {e}"),
                }
            }
            for r in pa.similar.iter().flatten() {
                if let Ok(a) = self.ingest_artist_ref_inner(&l.plugin_id, r).await {
                    similar.push(a);
                }
            }
        }
        (top, similar)
    }

    /// An artist with no photo: search the providers by name and take the
    /// photo of an exactly matching artist (Deezer has them for most).
    async fn fill_artist_photo(&self, artist: &Artist) {
        let q = ProviderSearchQuery {
            text: Some(artist.name.clone()),
            types: vec![ProviderSearchType::Artist],
            limit: Some(5),
            ..Default::default()
        };
        // The songs are waiting: ask the catalogue that has the photos, when it
        // is installed, not every source.
        let able = self
            .sources
            .plugins_providing(PluginFunction::Search)
            .await
            .unwrap_or_default();
        let photos: Vec<PluginId> = able
            .into_iter()
            .filter(|p| crate::search::ARTIST_PHOTO_PLUGINS.contains(&p.as_str()))
            .collect();
        let from = Some(photos).filter(|p| !p.is_empty());
        let asked = self.sources.search_all(&q, from);
        let results = match tokio::time::timeout(PAGE_EXTRA_WAIT, asked).await {
            Ok(Ok(r)) => r,
            Ok(Err(e)) => {
                tracing::warn!("artist photo search skipped: {e}");
                return;
            }
            Err(_) => {
                tracing::warn!("artist photo search skipped: too slow");
                return;
            }
        };
        let want = artist.name.trim().to_lowercase();
        // Only a real artist picture counts: not a video frame, and not the
        // cover of one of this artist's own albums or songs.
        let covers = self.own_covers(&artist.id).await;
        for (plugin, res) in results {
            let Ok(res) = res else { continue };
            for mut pa in res.artists {
                pa.artwork
                    .retain(|a| !is_video_thumbnail(&a.url) && !covers.contains(&a.url));
                if pa.name.trim().to_lowercase() != want || best_artwork(&pa.artwork).is_none() {
                    continue;
                }
                let _guard = self.ingest_lock.lock().await;
                if let Err(e) = self.ingest_artist_inner(&plugin, &pa, true).await {
                    tracing::warn!(plugin = %plugin, "artist photo not stored: {e}");
                }
                return;
            }
        }
    }

    // --- remote playlists -------------------------------------------------

    /// When a stored song's cover is really the picture of a playlist it came
    /// from, put the song's own album cover (or nothing) in its place and
    /// save it. None when the song is fine.
    pub(crate) async fn without_container_art(
        &self,
        tr: &Track,
        container_art: &[String],
    ) -> Option<Track> {
        let art = tr.artwork_url.as_deref()?;
        if !container_art.iter().any(|u| u == art) {
            return None;
        }
        let album_art = match &tr.album_id {
            Some(aid) => self
                .library
                .album(aid)
                .await
                .ok()
                .flatten()
                .and_then(|a| a.artwork_url)
                .filter(|u| !container_art.contains(u)),
            None => None,
        };
        let mut fixed = tr.clone();
        fixed.artwork_url = album_art;
        fixed.updated_at = now_ms();
        match self.library.upsert_track(&fixed).await {
            Ok(()) => Some(fixed),
            Err(_) => None,
        }
    }

    pub(crate) async fn remote_playlist_impl(
        &self,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<RemotePlaylist> {
        let started = Instant::now();
        let res = self
            .sources
            .runtime()
            .get_playlist(plugin_id, provider_ref)
            .await;
        self.record(plugin_id, PluginFunction::GetPlaylist, started, &res)
            .await;
        let p = res?.ok_or_else(|| {
            SereneError::NotFound(format!("playlist {provider_ref} on {plugin_id}"))
        })?;
        let blocked = self.blocked_artists().await?;
        // A source may hang the playlist's own picture on every song. That is
        // not the song's cover: leave it off, and repair rows that took it.
        let playlist_art: Vec<String> = p.artwork.iter().map(|a| a.url.clone()).collect();
        let mut tracks = Vec::new();
        for t in p.tracks.iter().flatten() {
            let mut t = t.clone();
            if !playlist_art.is_empty()
                && !t.artwork.is_empty()
                && t.artwork.iter().all(|a| playlist_art.contains(&a.url))
            {
                t.artwork.clear();
            }
            let tr = {
                let _guard = self.ingest_lock.lock().await;
                self.ingest_track_inner(plugin_id, &t, None).await
            };
            match tr {
                Ok(mut tr) => {
                    if let Some(fixed) = self.without_container_art(&tr, &playlist_art).await {
                        tr = fixed;
                    }
                    if !self.track_is_hidden(&tr, &blocked).await? {
                        tracks.push(tr);
                    }
                }
                Err(e) => tracing::warn!(plugin = plugin_id, "playlist track skipped: {e}"),
            }
        }
        Ok(RemotePlaylist {
            plugin_id: plugin_id.into(),
            provider_ref: p.id,
            title: p.title,
            description: p.description,
            owner: p.owner,
            artwork_url: best_artwork(&p.artwork),
            track_count: p.track_count.or(Some(tracks.len() as u32)),
            tracks,
        })
    }

    // --- enrich -------------------------------------------------------------

    pub(crate) async fn enrich_track_impl(&self, id: &SereneId) -> Result<Track> {
        let row = self
            .library
            .track(id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
        let track = self.load_track(row).await?;
        let rt = self.sources.runtime();
        let manifests = rt.loaded();
        let providers: Vec<PluginId> = self
            .sources
            .plugins_providing(PluginFunction::GetTrack)
            .await?
            .into_iter()
            .filter(|p| {
                manifests
                    .iter()
                    .find(|m| &m.id == p)
                    .is_none_or(|m| m.is_kind(PluginKind::Metadata))
            })
            .collect();
        for plugin in providers {
            let candidate = match self.link_ref(EntityType::Track, &track.id, &plugin).await? {
                Some(r) => {
                    let started = Instant::now();
                    let res = rt.get_track(&plugin, &r).await;
                    self.record(&plugin, PluginFunction::GetTrack, started, &res)
                        .await;
                    match res {
                        Ok(t) => t,
                        Err(e) => {
                            tracing::warn!(plugin = %plugin, "get_track skipped: {e}");
                            None
                        }
                    }
                }
                None => self.find_on_provider(&plugin, &track).await,
            };
            if let Some(pt) = candidate {
                let _guard = self.ingest_lock.lock().await;
                if let Err(e) = self.ingest_track_inner(&plugin, &pt, Some(&track.id)).await {
                    tracing::warn!(plugin = %plugin, "enrich result not stored: {e}");
                }
            }
        }
        let row = self
            .library
            .track(&track.id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
        self.load_track(row).await
    }

    /// Search one provider for the same recording (ISRC, MBID or title + artist + length).
    async fn find_on_provider(&self, plugin: &str, track: &Track) -> Option<ProviderTrack> {
        let q = ProviderSearchQuery {
            title: Some(track.title.clone()),
            artist: track.artists.first().map(|a| a.name.clone()),
            duration_ms: track.duration_ms,
            isrc: track.isrc.clone(),
            types: vec![ProviderSearchType::Track],
            limit: Some(5),
            ..Default::default()
        };
        let results = self
            .sources
            .search_all(&q, Some(vec![plugin.to_string()]))
            .await
            .ok()?;
        let mut best: Option<(f32, ProviderTrack)> = None;
        for (_, res) in results {
            let r = match res {
                Ok(r) => r,
                Err(e) => {
                    tracing::warn!(plugin, "enrich search skipped: {e}");
                    continue;
                }
            };
            for pt in r.tracks {
                let (method, conf) = classify_track(track, &pt);
                if method != MatchMethod::Manual && best.as_ref().is_none_or(|(s, _)| conf > *s) {
                    best = Some((conf, pt));
                }
            }
        }
        best.map(|(_, t)| t)
    }

    // --- related, similar, new releases ---------------------------------------

    pub(crate) async fn related_tracks_impl(
        &self,
        id: &SereneId,
        limit: u32,
    ) -> Result<Vec<Track>> {
        let row = self
            .library
            .track(id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
        let t = self.load_track(row).await?;
        let blocked = self.blocked_artists().await?;
        let rt = self.sources.runtime();
        let lim = limit as usize;
        // Ask every related-capable plugin at once, each with a short time
        // limit; a plugin that fails or is too slow is skipped.
        let mut queries: Vec<(PluginId, RelatedQuery)> = Vec::new();
        for plugin in self
            .sources
            .plugins_providing(PluginFunction::Related)
            .await?
        {
            let q = RelatedQuery {
                seed_type: RelatedSeedType::Track,
                id: self
                    .link_ref(EntityType::Track, &t.id, &plugin)
                    .await?
                    .unwrap_or_default(),
                title: Some(t.title.clone()),
                artist: t.artists.first().map(|a| a.name.clone()),
                limit: Some(limit),
            };
            queries.push((plugin, q));
        }
        let calls = queries.iter().map(|(plugin, q)| {
            let rt = rt.clone();
            async move {
                let started = Instant::now();
                let res = match tokio::time::timeout(RELATED_TIMEOUT, rt.related(plugin, q)).await {
                    Ok(r) => r,
                    Err(_) => Err(SereneError::Plugin {
                        plugin_id: plugin.clone(),
                        code: PluginErrorCode::Timeout,
                        message: "related timed out".into(),
                    }),
                };
                (plugin.clone(), started, res)
            }
        });
        let answers = futures::future::join_all(calls).await;
        // Per plugin, in provider-priority order: its songs, added to the library.
        let mut lists: Vec<Vec<Track>> = Vec::new();
        for (plugin, started, res) in answers {
            self.record(&plugin, PluginFunction::Related, started, &res)
                .await;
            let r = match res {
                Ok(r) => r,
                Err(e) => {
                    tracing::warn!(plugin = %plugin, "related skipped: {e}");
                    continue;
                }
            };
            let mut list = Vec::new();
            for pt in r.tracks {
                let tr = {
                    let _guard = self.ingest_lock.lock().await;
                    self.ingest_track_inner(&plugin, &pt, None).await
                };
                match tr {
                    Ok(tr) => {
                        if !self.track_is_hidden(&tr, &blocked).await? {
                            list.push(tr);
                        }
                    }
                    Err(e) => tracing::warn!(plugin = %plugin, "related track skipped: {e}"),
                }
            }
            lists.push(list);
        }
        Ok(interleave_tracks(&t, lists, lim))
    }

    pub(crate) async fn similar_artists_impl(
        &self,
        id: &SereneId,
        limit: u32,
        wait: Option<Duration>,
    ) -> Result<Vec<Artist>> {
        let row = self
            .library
            .artist(id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("artist {id}")))?;
        let a = self.load_artist(row).await?;
        let blocked = self.blocked_artists().await?;
        let rt = self.sources.runtime();
        let lim = limit as usize;
        let mut out: Vec<Artist> = Vec::new();
        let mut seen = HashSet::from([a.id.clone()]);
        let began = Instant::now();
        for plugin in self
            .sources
            .plugins_providing(PluginFunction::Related)
            .await?
        {
            if out.len() >= lim {
                break;
            }
            let q = RelatedQuery {
                seed_type: RelatedSeedType::Artist,
                id: self
                    .link_ref(EntityType::Artist, &a.id, &plugin)
                    .await?
                    .unwrap_or_default(),
                title: None,
                artist: Some(a.name.clone()),
                limit: Some(limit),
            };
            let started = Instant::now();
            let asked = rt.related(&plugin, &q);
            let res = match wait {
                None => asked.await,
                Some(all) => {
                    let left = all.saturating_sub(began.elapsed());
                    match tokio::time::timeout(left, asked).await {
                        Ok(r) => r,
                        Err(_) => {
                            tracing::info!(plugin = %plugin, "similar artists left out: too slow");
                            break;
                        }
                    }
                }
            };
            self.record(&plugin, PluginFunction::Related, started, &res)
                .await;
            let r = match res {
                Ok(r) => r,
                Err(e) => {
                    tracing::warn!(plugin = %plugin, "related skipped: {e}");
                    continue;
                }
            };
            for ar in r.artists {
                let x = {
                    let _guard = self.ingest_lock.lock().await;
                    self.ingest_artist_ref_inner(&plugin, &ar).await
                };
                match x {
                    Ok(x) => {
                        if seen.insert(x.id.clone()) && !blocked.contains(&x.id) {
                            out.push(x);
                        }
                    }
                    Err(e) => tracing::warn!(plugin = %plugin, "similar artist skipped: {e}"),
                }
            }
        }
        out.truncate(lim);
        Ok(out)
    }

    pub(crate) async fn new_releases_impl(
        &self,
        artist_ids: &[SereneId],
        since: &str,
    ) -> Result<Vec<Album>> {
        let mut refs = Vec::new();
        for id in artist_ids {
            if let Some(row) = self.library.artist(id).await? {
                let a = self.load_artist(row).await?;
                let links = self
                    .library
                    .provider_links(EntityType::Artist, id)
                    .await
                    .unwrap_or_default();
                refs.push((a, links));
            }
        }
        if refs.is_empty() {
            return Ok(Vec::new());
        }
        let rt = self.sources.runtime();
        let mut out: Vec<Album> = Vec::new();
        let mut seen = HashSet::new();
        for plugin in self
            .sources
            .plugins_providing(PluginFunction::NewReleases)
            .await?
        {
            // Each source with its own ids, a few artists at a time: a source only reads the
            // first few it is given.
            let asked: Vec<ProviderArtistRef> = refs
                .iter()
                .map(|(a, links)| ProviderArtistRef {
                    id: links
                        .iter()
                        .find(|l| l.plugin_id == plugin)
                        .map(|l| l.provider_ref.clone()),
                    name: a.name.clone(),
                    mbid: a.mbid.clone(),
                })
                .collect();
            let mut albums = Vec::new();
            for group in asked.chunks(NEW_RELEASES_GROUP) {
                let q = NewReleasesQuery {
                    artists: group.to_vec(),
                    since: since.into(),
                    limit: Some(50),
                };
                let started = Instant::now();
                let res = rt.new_releases(&plugin, &q).await;
                self.record(&plugin, PluginFunction::NewReleases, started, &res)
                    .await;
                match res {
                    Ok(a) => albums.extend(a),
                    Err(e) => {
                        tracing::warn!(plugin = %plugin, "new_releases stopped: {e}");
                        break;
                    }
                }
            }
            for pa in albums {
                let al = {
                    let _guard = self.ingest_lock.lock().await;
                    self.ingest_album_inner(&plugin, &pa, false).await
                };
                match al {
                    Ok(al) => {
                        if seen.insert(al.id.clone()) {
                            out.push(al);
                        }
                    }
                    Err(e) => tracing::warn!(plugin = %plugin, "new release skipped: {e}"),
                }
            }
        }
        for id in artist_ids {
            for row in self.library.artist_albums(id).await? {
                if seen.insert(row.id.clone()) {
                    out.push(self.load_album(row).await?);
                }
            }
        }
        out.retain(|a| a.release_date.as_deref().unwrap_or("") >= since);
        out.sort_by(|a, b| b.release_date.cmp(&a.release_date));
        Ok(out)
    }
}

/// How long one related-songs plugin may take before it is skipped.
const RELATED_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(8);

fn norm_key(s: &str) -> String {
    s.chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(|c| c.to_lowercase())
        .collect()
}

/// Round-robin over the plugins' lists (provider-priority order), leaving out
/// the seed song and duplicates (same ISRC, else same title and artist), up
/// to `lim` songs. Pure, so it is unit-tested.
pub(crate) fn interleave_tracks(seed: &Track, lists: Vec<Vec<Track>>, lim: usize) -> Vec<Track> {
    let key = |t: &Track| -> String {
        match t.isrc.as_deref().filter(|i| !i.is_empty()) {
            Some(i) => format!("isrc:{}", i.to_uppercase()),
            None => format!("ta:{}|{}", norm_key(&t.title), norm_key(&t.artist_display)),
        }
    };
    let mut seen_ids = HashSet::from([seed.id.clone()]);
    let mut seen_keys = HashSet::from([key(seed)]);
    let mut iters: Vec<_> = lists.into_iter().map(|l| l.into_iter()).collect();
    let mut out = Vec::new();
    while out.len() < lim {
        let mut any = false;
        for it in iters.iter_mut() {
            for tr in it.by_ref() {
                any = true;
                if seen_ids.contains(&tr.id) {
                    continue;
                }
                let k = key(&tr);
                if seen_keys.contains(&k) {
                    continue;
                }
                seen_ids.insert(tr.id.clone());
                seen_keys.insert(k);
                out.push(tr);
                break;
            }
            if out.len() >= lim {
                break;
            }
        }
        if !any {
            break;
        }
    }
    out
}

#[cfg(test)]
mod related_tests {
    use super::*;

    fn tr(id: &str, title: &str, artist: &str, isrc: Option<&str>) -> Track {
        Track {
            id: SereneId::from(id),
            title: title.into(),
            artist_display: artist.into(),
            isrc: isrc.map(Into::into),
            ..Default::default()
        }
    }

    #[test]
    fn two_plugins_both_contribute_round_robin_without_duplicates() {
        let seed = tr("seed", "Seed", "Me", None);
        let a = vec![
            tr("a1", "One", "X", Some("ISRC1")),
            tr("a2", "Two", "X", None),
            tr("a3", "Three", "X", None),
        ];
        let b = vec![
            tr("b0", "Seed", "Me", None),         // the seed itself
            tr("b1", "ONE!", "x", Some("isrc1")), // same ISRC as a1
            tr("b2", "Two", "X", None),           // same title and artist as a2
            tr("b3", "Four", "Y", None),
            tr("b4", "Five", "Y", None),
        ];
        let out = interleave_tracks(&seed, vec![a, b], 4);
        let ids: Vec<&str> = out.iter().map(|t| t.id.0.as_str()).collect();
        assert_eq!(ids, vec!["a1", "b2", "a3", "b3"]);
        // The first plugin alone can't fill the limit: the second still shows up.
        let a = vec![tr("a1", "One", "X", None), tr("a2", "Two", "X", None)];
        let b = vec![tr("b1", "Four", "Y", None)];
        let out = interleave_tracks(&seed, vec![a, b], 2);
        assert_eq!(out.len(), 2);
        assert_eq!(out[1].id.0, "b1");
    }
}
