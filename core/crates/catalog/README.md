# catalog (`serene-catalog`)

The combined catalog (build step A5). `CatalogService` implements `serene_types::traits::Catalog`: it turns what plugins return into one Serene id per song, album and artist, merges every field by provider priority, applies the user's edits last, and keeps hidden songs and blocked artists out of search. The UI never sees which provider a value came from.

## Constructor (for the Join chat)

```rust
CatalogService::new(library: Arc<dyn LibraryStore>, sources: Arc<dyn SourceManager>) -> CatalogService
```

- `library`: the `SqliteStore` (as `Arc<dyn LibraryStore>`).
- `sources`: the real `Sources` (as `Arc<dyn SourceManager>`). Plugins are only called through it (`search_all`, `plugins_providing`, `record_call`, and `runtime()` for single calls). Every single call made through `runtime()` is reported with `record_call`.

No background tasks, nothing to start. Dependencies: only `serene-types` and the third-party crates already in `Cargo.toml`.

## Settings used

- `catalog.provider_priority` (synced, `LibraryStore::setting`): the default order as a JSON array of plugin ids, the shape `0001_initial.sql` seeds. A whole `ProviderPriority` object is also accepted when read. Default when unset (same list as the migration): `serene.musicbrainz, serene.deezer, serene.itunes, serene.lrclib, serene.lastfm, serene.listenbrainz, serene.spotify, serene.ytmusic`.
- `catalog.provider_priority_by_field` (synced): per-field orders, a JSON object of manifest field name to an array of plugin ids. `set_provider_priority` writes both keys in these shapes.
- Exported: `PRIORITY_SETTING`, `PRIORITY_BY_FIELD_SETTING`, `DEFAULT_PROVIDER_ORDER`, `default_priority`, `priority_from_settings`.

## Linking (provider item to Serene id)

Tracks: existing provider link, then ISRC (upper-case, dashes/spaces stripped, 12 characters), then recording MBID, then fuzzy: candidates from `LibraryStore::search` (title words + main artist; falls back to title only), accepted when
- the main artist is equal (normalised),
- the titles are equal or very close (Levenshtein 0.9+, same numbers) **and have the same version tags**,
- both lengths are within 3000 ms. If a length is missing, the titles must be exactly equal (confidence 0.7).

Title noise that is ignored: `(feat. ...)`, `- Remastered 2011`, `(Explicit)`, `(Album Version)`. Anything else in brackets or after ` - ` (Live, Remix, Acoustic, Demo, Radio Edit, ...) is a version tag, so a different version is never merged.

Albums: link, UPC (canonical 12 digits), release-group MBID, fuzzy (title + main artist, "- Single"/"- EP" ignored). Artists: link, MBID, exact normalised name (not when both sides have different MBIDs).

Each link is stored with `link_provider`: ISRC 1.0, MBID/UPC 0.98, exact artist name 0.85, fuzzy track 0.75 to 0.95 by similarity and length gap, fuzzy album 0.9 x similarity. The first link of a brand new entry records the id it was made from (ISRC/MBID/UPC, else Fuzzy) at 1.0. New ids are `SereneId::new()` (UUIDv7). Ingest is serialised with one lock, so the same (plugin, id) always gives the same Serene id.

## Merging

Every ingest stores the provider's raw item with `put_provider_data` (albums without their `tracks`, artists without top tracks/albums/similar). Merging reads `provider_links` + `provider_data` of an entity, so it needs no network.

Per field, the value comes from the best-ranked provider that has one. Rank for a field: the plugins in `per_field[field]` first, then `default_order`, then any other plugin alphabetically. Artwork: the winner's largest image (a track falls back to its album's cover). Credits and genres: the winner's whole list, never a union.

| Serene field | manifest field |
|---|---|
| `title` (track, album) | `title` |
| track `duration_ms` | `duration` |
| track `isrc` | `isrc` |
| `mbid` (all) | `mbid` |
| track `track_number`, `disc_number` | `trackNumber` |
| track `explicit` | `explicit` |
| `release_date` (track, album) | `releaseDate` |
| track `bpm` | `bpm` |
| `genres` (all) | `genres` |
| track `credits` | `credits` |
| `artwork_url` (all) | `artwork` |
| album `upc` | `upc` |
| album `label` | `label` |
| album `album_type`, `track_count` | `album` |
| artist `name`, `bio` | `artists` |

Not re-merged (decided when the entry is created): track `artists`/`artist_display`/`album_id`, album `artists`, artist `sort_name`. Track `album_title` follows the album row.

`set_provider_priority` saves the setting and empties the "merged under the current priority" set. Every read (`track`, `album`, `artist`, album tracks, search results) re-merges an entity that is not in the set from stored data, writes the row only if it changed, and marks it. The set is also keyed on the priority JSON, so a priority changed by sync is noticed on the next read.

## Overrides

`set_override` accepts only real columns: track `title, artist_display, album_title, duration_ms, isrc, mbid, track_number, disc_number, explicit, release_date, bpm, genres, credits, artwork_url`; album `title, artist_display, album_type, release_date, upc, mbid, label, artwork_url, track_count, genres`; artist `name, sort_name, mbid, artwork_url, genres, bio`. Wrong field or wrong type is `InvalidInput`; a missing entity is `NotFound`. The row is rewritten with overrides applied, and every read applies them again (so overrides that arrive by sync work). `clear_override` re-merges so the provider value returns.

## Search

`search_all` across plugins (a failed plugin is logged and skipped), every result ingested, plus matches already in the library (so it works offline). One entry per Serene id, ranked by how many providers returned it and at what rank (each voter adds `1/(10+rank)`). Hidden songs, songs and albums of blocked artists, and blocked artists are dropped. Playlists are returned as `RemotePlaylist` and not ingested.

## Judgement calls

- Local-file songs (`is_local`) are fill-only: providers fill gaps and never replace the file's tags.
- An entity with no stored provider data (e.g. made by the local scanner) is never re-merged, so clearing an override cannot bring back the original value for it.
- An album page also re-fetches when the stored track count is lower than the album's `track_count`; each album/artist page is fetched at most once per session.
- `enrich_track` asks plugins that provide `getTrack` and are of kind `metadata`: `getTrack` for linked ones, a title/artist/length search for the others (accepted only when it would link by ISRC/MBID/fuzzy), then merges.
- Artist names changed by merge or override are not pushed into the `artists` list of tracks already stored.
