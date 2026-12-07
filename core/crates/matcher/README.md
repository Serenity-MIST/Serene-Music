# serene-matcher

Song to best stream, plus playlist import. Implements `serene_types::traits::Matcher` as `StreamMatcher`.

## Constructor (for the Join chat)

```rust
StreamMatcher::new(
    library: Arc<dyn LibraryStore>,   // stream picks, playlists, find_track_by_isrc, import report
    device:  Arc<dyn DeviceStore>,    // downloads + local files (the same SqliteStore object as `library`)
    sources: Arc<dyn SourceManager>,  // source_order, search_all, resolve_stream, runtime(), record_call
    catalog: Arc<dyn Catalog>,        // search (imports), track (link refresh)
)
StreamMatcher::with_clock(.., clock: Arc<dyn Fn() -> i64 + Send + Sync>)   // tests
```

Downloads and local files are read through `DeviceStore` (never `Downloads` / `LocalFiles`), so `Downloads` can depend on the matcher.

Modules: `normalise` (text clean-up, version flags), `score`, `resolve` (candidates, resolve order, `file://` URLs), `import`.

## Resolve order

1. Finished download (`status = Done`, file exists): `file://` URL, origin `Downloaded`; `touch_download`.
2. Local file (`local_file_for_track`, file exists): `file://`, origin `LocalFile`, plugin `"local"`.
3. Saved pick via `SourceManager::resolve_stream`. If it fails or returns nothing, log and fall through; the pick is kept.
4. The source that last played the song (in-memory, 30 minutes, skipped when a pick exists). Saves a search.
5. Candidates scoring at least 0.5, best first; next one when a source returns nothing. A source whose call errors is not asked again for that song.
6. `SereneError::NoStream`.

`refresh_if_expiring(stream, margin)`: remote streams only; if `expires_within(now, margin)` it re-resolves the same plugin and `source_ref` (via `Catalog::track` for the song), then falls back to a full `resolve`. Downloads and local files are returned unchanged.

`candidates` searches only the sources in `source_order()` (failed searches skipped), sorts best first (scores within 0.0001 tie, then source order), labels them "Title (m:ss) · Plugin name", and marks the saved pick `picked`. A pick the search did not return is appended with score 0.0 and its saved label.

## Scoring (`score`, pure, 0.0..=1.0)

- Weighted: 0.5 title + 0.3 artist + 0.2 length.
- Title: normalised (accents, case, punctuation), noise removed ("(feat. X)", "- Remastered 2011", "[Official Video]", "(Official Audio)", "lyrics", year brackets); similarity is the better of edit similarity and word overlap. "Artist - Title" and "Title - Artist" uploads are also tried with the artist part removed. Title similarity under 0.5 caps the score under 0.45.
- Artist: main artist against each candidate artist (containment counts 0.9; "- Topic" / "VEVO" stripped); the artist inside the title counts 0.8 to 0.9. Unknown artist: neutral 0.5 (candidate with none 0.4).
- Length: full marks within 3 s, falling linearly to 0 at 30 s; a missing length is 0.5.
- Version tags (live, remix, acoustic, instrumental, karaoke, cover, sped up, slowed, nightcore, demo): each tag only the candidate has multiplies by 0.45 (so a live version of a studio song never reaches 0.5); each tag only the song has multiplies by 0.75.
- ISRC: equal (normalised) gives `0.95 + 0.05 × weighted`, unless lengths differ by over 30 s (then weighted only). Both present but different: weighted × 0.9.
- `MIN_AUTO_SCORE = 0.5`: below this a candidate is listed but never auto-picked.

## Import

- Importers: `plugins_providing(ImportPlaylist)` whose manifest `importUrlPatterns` (JS regexes, compiled with the Rust `regex` crate; a pattern that does not compile is skipped) match the URL. A manifest with no patterns matches by `domains`. The first importer that works is used; failures are recorded with `record_call` and the next one is tried. No importer: `InvalidInput`.
- Each song (in `position` order): ISRC via `find_track_by_isrc`, then `Catalog::search` ("artist title", then the cleaned title alone), best score at least 0.5 wins. The same scorer is used.
- Confidence under 0.75 (`UNCERTAIN_BELOW`) lands in the report's `uncertain` list. Songs with no match, or whose search failed, go in `not_found` with a reason.
- `progress` is called once after each song. The playlist is created with the matched songs in order, the importer's description is set, and `set_import_report` saves the report (its `source_url` is the importer's `source_url`, else the pasted link).

## Judgement calls

- A same-ISRC match is accepted even if the title is spelled differently.
- The "last good source" cache is in memory only and cleared by `pick`, `clear_pick` and a failed refresh.
- The saved pick is always tried before candidates and is never dropped when it fails.
- Quality on a `ResolvedStream` is the quality asked for, not what the source delivered.
