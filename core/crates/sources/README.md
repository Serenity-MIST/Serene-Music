# sources

Source repos: add by URL, install/update/remove plugins with hash checks, source health and fallback. Build step A3.

Implements `serene_types::traits::SourceManager` with the struct `Sources`.

## Constructing

```rust
Sources::new(store, runtime, secrets, data_dir)                 // production: HTTPS only
Sources::with_config(store, runtime, secrets, data_dir, cfg)    // test seams
```

- `store: Arc<dyn PluginStore>`: repos, plugin rows, file hashes, settings, health.
- `runtime: Arc<dyn PluginRuntime>`: where plugins are loaded and called.
- `secrets: Arc<dyn Secrets>`: encrypts `secret` settings.
- `data_dir: PathBuf`: the app data folder; plugin files go under `plugins/`.

### `SourcesConfig`

| Field | Default | Meaning |
|---|---|---|
| `allow_http` | `false` | Allow `http://` repo links and redirects. Tests only (wiremock). |
| `fetch_timeout` | 20 s | Time limit per download (repo.json or one plugin file). |
| `max_file_bytes` | 8 MiB | Largest repo.json or plugin file accepted. |
| `call_grace` | 5 s | Added to a plugin's own `timeoutMs` before the manager abandons a call itself. The runtime enforces the real limit; this is a safety net that reports `Timeout`. |

## On-disk layout

```
<data_dir>/plugins/<plugin id>/manifest.json
<data_dir>/plugins/<plugin id>/plugin.js        (and any other files, same relative paths as repo.json)
<data_dir>/plugins/.tmp-*  /  .old-*            (only during an install; cleaned by load_all after a crash)
```

Installs write to a `.tmp-*` folder, then swap it in place of the old folder
(old one kept as `.old-*` until the plugin row is saved, restored on failure).
Plugin ids must be letters, digits, `.`, `-`, `_` (no leading dot).

## Install rules

- File URL = repo.json URL joined with `<entry.path>/<file.path>`.
- Every file is downloaded and checked for exact size and SHA-256 **before anything is written**. Any difference gives `HashMismatch("<id>/<file>")`; nothing is written, saved or loaded.
- `manifest.json` must be in the file list; its `id` and `version` must equal the repo entry (`InvalidInput` otherwise). The entry module must exist.
- Order: files written, plugin loaded into the runtime (if enabled), row saved. A failure at either step restores the previous version.
- Reinstall/update keeps `enabled`, `source_rank` and `installed_at`.
- repo.json is validated: `schemaVersion` 1, non-empty name, safe unique ids, semver versions, relative paths (no `..`, no leading `/`, no backslash, no `:`), 64 lower-case hex SHA-256, sizes under `max_file_bytes`. Any failure is `InvalidInput`.
- The fetched index is kept in memory: `available_plugins()` and `list_repos().last_fetched_at` come from the last fetch this session (not persisted). `update` re-fetches its repo first and falls back to the cached index if offline.

## Settings

- `settings()` returns manifest defaults plus stored values; secrets appear as `"••••"` (`SECRET_PLACEHOLDER`).
- `set_setting` checks the key and value type against the manifest. Secrets are encrypted with `Secrets` and stored as `EncryptedBlob` JSON with `is_secret = true` (`Locked` if secrets are locked). Saving the placeholder back is a no-op so a UI round trip never overwrites the real secret.
- On load, secrets are decrypted; if secrets are locked (or a blob can't be decrypted) the plugin loads without them. Manifest defaults apply when a value is unset.

## Ordering

`source_order()`: enabled plugins whose kinds include `source`, sorted by:
1. users's `source_rank` ascending (ranked before unranked),
2. health: **Working, then Unknown, then Slow, then Down** (an untested source gets a go before one known to be slow),
3. plugin id.

`plugins_providing(f)`: enabled, loaded plugins whose manifest provides `f`.
Sources come first in `source_order()`, then the other kinds in the built-in
priority `serene.musicbrainz, serene.deezer, serene.itunes, serene.lrclib, serene.lastfm, serene.listenbrainz, serene.spotify, serene.ytmusic` (`DEFAULT_PROVIDER_ORDER`), then any others alphabetically.
For `GetLyrics`, `serene.lrclib` is moved to the front.

## Health

`record_call` writes through `PluginStore::record_health`. `health()` sums the last 7 days for every installed plugin (a plugin with no calls appears as `Unknown`). Status: under 3 calls Unknown; success rate under 50% Down; under 90% or average over 3000 ms Slow; else Working (`health_status`).

`search_all` and `resolve_stream` time each call, record it (a `Timeout` error sets `timed_out`) and never fail because the health write failed. `search_all` runs every provider in parallel and returns one result per plugin.

## Tests

`cargo test -p serene-sources`. Tests serve the real `plugin-sdk/plugins/repo.json` and plugin files through wiremock (text files normalised to LF, as `build-repo.mjs` hashes them) and use `FakeLibraryStore`, `FakeSecrets` and `FakePluginRuntime`.
