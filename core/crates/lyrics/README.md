# lyrics

`serene-lyrics`: lyrics from plugins plus LRC parsing. Build step A9.
Implements `serene_types::traits::LyricsProvider` as `LyricsService`.

## Constructor

```rust
LyricsService::new(sources: Arc<dyn SourceManager>, store: Arc<dyn PluginStore>)
```

- `sources`: the only way plugins are called (`plugins_providing(GetLyrics)`,
  `runtime().get_lyrics(..)`); every call is reported with `record_call`
  (ok, timed_out for `Timeout`, duration, error text).
- `store`: persistent cache via `cache_get`/`cache_set`.

## Provider order

1. `serene.lrclib` first when it is in the list.
2. The others in the order `plugins_providing` returns them.

A synced result stops the search. Otherwise the first plain or instrumental
result is kept as the fallback while the remaining providers are tried. A
provider that errors is recorded and skipped. Synced text that parses to zero
lines counts as not synced; empty plain text counts as missing.

The query sends the track title, the first credited artist (falling back to
`artist_display`), album title, duration and ISRC.

## Cache

- In memory per service, plus `PluginStore` cache under plugin id
  `serene.lyrics`, key = track id, value = serialised `Lyrics`.
- Found: 30 days. None found: 1 day (stored as `{"none": true}`).
- "None found" is only cached when at least one provider was asked and none
  errored, so an outage never hides lyrics for a day.
- Cache read or write errors are logged and ignored.

## LRC parsing (`parse_lrc`, `line_at`, also exported as free functions)

`[mm:ss]`, `[mm:ss.x]`, `[mm:ss.xx]`, `[mm:ss.xxx]`; minutes of 1+ digits may
exceed 59; several tags per line; `[offset:+/-ms]` (positive = lines show
earlier, subtracted, clamped at 0); metadata tags and lines without time tags
are skipped; CRLF and a leading BOM are handled; text is trimmed and empty text
is kept as a gap line; stable sort by time. `line_at` is a binary search for the
last line with `start_ms <= position`.
