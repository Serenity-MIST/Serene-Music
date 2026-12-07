# serene-mixes

Made-for-you mixes and smart radio (build step A8). Implements
`serene_types::traits::Mixes` as `MixService`.

## What it does

- **Daily mixes** (up to 6, ~50 songs): non-private history grouped by main genre
  (case-insensitive), groups ranked by recency-weighted plays (half-life 30
  days). Each mix = the group's played songs (most played first), liked songs of
  that style, then discovery (catalog related songs of its top 3 songs, songs by
  artists similar to its top artist), interleaved with familiar songs. A song is
  in at most one mix. Deterministic per local day (seeded shuffle).
- **Top Songs** (`top-songs:<year>`, up to 100), **On Repeat** (`on-repeat`, last
  30 days, 2+ plays, up to 30), **Release Radar** (`release-radar`, followed
  artists, last 14 days, albums newest first).
- **Radio** from a track, artist, album or playlist seed (not cached).
- Cached through `LibraryStore::save_mixes`; `all()` reads the cache.

## For the Join chat

```rust
let mixes = MixService::new(library /* Arc<dyn LibraryStore> */, catalog /* Arc<dyn Catalog> */);
// Tests: fixed clock for every "now" / "today".
let mixes = mixes.with_clock(Arc::new(|| 1_793_491_200_000));
```

`MixService` is `Clone` and has no network dependencies.

## Judgement calls

- **API keys.** Last.fm / ListenBrainz arrive as metadata plugins behind
  `Catalog::related_tracks` / `similar_artists` / `new_releases`. The crate uses
  them when they return data; any error or empty answer is "no extra data"
  (logged with `tracing::warn!`) and never fails a mix. Without keys every mix is
  built from history, likes and follows.
- **Private plays** are never requested (`play_events(range, false)`) and any
  event marked private is dropped again defensively.
- **No history:** daily mixes are built from liked songs (each like counts as one
  play). No history and no likes: empty list.
- **Genre-less songs** join the style of their main artist's other songs, else the
  artist's own first genre, else an "artist" group.
- **Stale slots:** `save_mixes` only upserts (no delete), so when a rebuild makes
  fewer mixes than before, old slots (e.g. `daily:5`) are overwritten with empty
  mixes. `all()` and `daily_mixes` hide empty mixes. A radar with nothing in it is
  likewise left out of `all()`.
- **Local day** uses the UTC offset of the most recent non-private play (0 if
  none). Cached daily mixes are reused only if all were generated on today's local
  day.
- Ties in top lists: more plays, then most recent play, then title.
- Radio: one artist gets at most a third of the songs (min 3) and 3 in a row while
  there are alternatives; a short pool is topped up from most-played history.
  Hidden songs and everything in `exclude` (plus the seed, for a track seed) never
  appear.
- `refresh_all` logs a failing builder and carries on with the rest.
