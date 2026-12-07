# Serene plugin SDK

Everything that reaches the outside world in Serene is a plugin: JavaScript run inside the Rust core's QuickJS sandbox. This folder holds the contract between plugins and the core, the built-in plugins, an example source, and a Node runner that behaves like the core so plugins can be built and tested before the core exists.

```
plugin-sdk/
  schema/manifest.schema.json   what a manifest.json may contain
  schema/repo.schema.json       what a repo.json may contain
  types/serene-plugin.d.ts      host API, data types and every function signature
  plugins/                      built-in plugins + their repo.json
  examples/archive-org-source/  example source plugin (not shipped)
  runner/                       Node stand-in for the core: sandbox, host.fetch, tests
```

## Three kinds of plugin

A plugin declares any non-empty mix of kinds in its manifest:

| Kind | Does | Must provide |
|---|---|---|
| `source` | Finds songs and returns stream URLs | `search`, `resolveStream` |
| `metadata` | Song info only: names, covers, credits, ISRC, genres, similar artists, lyrics | at least one of the functions below |
| `importer` | Reads a playlist from another app and returns its song list | `importPlaylist`, plus `importUrlPatterns` |

Functions a plugin can export (list them in `provides`):

| Function | Called with | Returns |
|---|---|---|
| `search` | `SearchQuery`: free text, or structured `title`/`artist`/`album`/`durationMs`/`isrc` | `SearchResults` grouped into tracks, albums, artists, playlists |
| `getTrack` | the plugin's track id | `Track` with full detail (credits, ISRC) |
| `getAlbum` / `getArtist` / `getPlaylist` | the plugin's id | the object with its tracks / albums / top tracks |
| `related` | `{ type, id, limit }` | related tracks and artists (smart radio) |
| `resolveStream` | `{ id, quality }` | `{ url, format, bitrateKbps, expiresAt, headers }` |
| `getLyrics` | `{ title, artist, album, durationMs, isrc }` | `{ synced (LRC), plain, instrumental }` or `null` |
| `newReleases` | followed artists + `since` date | albums released since then (release radar) |
| `importPlaylist` | a playlist URL | `{ title, tracks: [{ title, artists, album, durationMs, isrc }], complete, warnings }` |

Full types are in [`types/serene-plugin.d.ts`](types/serene-plugin.d.ts).

**Importers only read.** The core does the matching: ISRC first, then MusicBrainz ID, then title, artist and length. It builds the not-found report from whatever doesn't match. An importer's job is to return the cleanest possible title and artist list (and ISRCs when the service has them), plus `warnings` that end up in the report.

## Files of a plugin

```
my-plugin/
  manifest.json   id, name, version, kinds, provides, domains, rateLimit, settings
  plugin.js       ES module exporting the functions in "provides"
```

Minimal manifest:

```json
{
  "sdk": 1,
  "id": "yourname.myprovider",
  "name": "My provider",
  "version": "0.1.0",
  "kinds": ["metadata"],
  "provides": ["search", "getLyrics"],
  "domains": ["api.example.com"],
  "rateLimit": { "requests": 5, "perSeconds": 1 }
}
```

Never change `id` after release. Stream picks, provider priority and settings are keyed on it.

## Rules the core enforces

- **Network only through `host.fetch`**, HTTPS only, and only to hosts in `domains` (`*.example.com` matches subdomains, not the bare domain). Every redirect hop is checked. Throttled responses (429/503) are retried twice by the host.
- **`rateLimit` is required.** Set it at or below the service's published limit. All calls of the plugin share it.
- **Cache everything.** Use `host.cache` (kept on disk by the core) for API responses, keyed by URL. Search results for about a day, entity lookups for about a week, "not found" for a few hours. All built-in providers do this, and the runner's tests check that a repeated call makes zero requests.
- **A time limit on every call** (`timeoutMs`, 3–60 s, default 15 s), so one slow service never freezes the app.
- **No file or system access.** The sandbox has only standard JavaScript plus `host`: no `fetch`, `URL`, `setTimeout`, `require` or `process`.
- **Results must be plain JSON.**
- **Hash checks.** A repo's `repo.json` lists every file with its SHA-256 and size. Nothing is installed or updated unless all of them match.
- **Source health.** Every call's success and duration is recorded per plugin. A source that fails falls back to the next one.
- **Expiring stream links.** Return `expiresAt`, and the core resolves again shortly before it.

## Settings, keys and sign-in

- `settings` in the manifest become fields on the plugin's page in Sources. Values reach the plugin as `host.settings`.
- `"type": "secret"` values (API keys) are encrypted with the user's passphrase before they sync.
- **Sign-in uses the service's official OAuth only.** Declare an `oauth` block (authorize URL, token URL, read-only scopes, the setting holding the user's own client ID). The core runs the flow in the system browser with PKCE and stores the tokens encrypted. The plugin only ever calls `host.auth.getAccessToken()` and never sees a password. Use it only for what needs the user's account, such as private playlists.
- **Prefer the official API with the user's own free key.** Reading a public web page is a fallback for when no key is set. When a key or sign-in is configured, use only the official API, and report its errors rather than working around them.

## Built-in plugins

The app ships with these and **no audio sources**. They live in [`plugins/`](plugins) and are published as a repo ([`plugins/repo.json`](plugins/repo.json)), so they update like any other plugin.

| Plugin | Kind | Key needed | Notes |
|---|---|---|---|
| `serene.musicbrainz` | metadata | no | The backbone: MBIDs, ISRCs, credits, Cover Art Archive. 1 request/s. |
| `serene.deezer` | metadata | no | ISRC/UPC lookups, big covers, BPM, related artists, artist radio |
| `serene.itunes` | metadata | no | Up to 3000 px covers, genres. Tight limit (20/min), so it caches a lot. |
| `serene.lrclib` | metadata | no | Synced LRC lyrics |
| `serene.spotify-import` | importer | optional | Your own Spotify developer key gives full playlists with ISRCs. Without one it reads the public embed page (no ISRCs). |
| `serene.youtube-import` | importer | recommended | Google's official YouTube Data API with your own free key. Google sign-in for private playlists and Liked videos. Public page as a fallback only when no key is set. |

Still to come (from PLAN.md): Last.fm, ListenBrainz, Spotify metadata, YouTube Music metadata.

### Default provider priority

When providers disagree, each field takes the value from the highest-priority provider that has one. The user can reorder this in settings, and their own edits always win. The default order is set in the library database (`settings` key `catalog.provider_priority`):

1. MusicBrainz
2. Deezer
3. iTunes
4. LRCLIB (lyrics)
5. Last.fm
6. ListenBrainz
7. Spotify
8. **YouTube Music, always last.** MusicBrainz, Deezer and iTunes cover most song info, so YouTube Music only fills gaps.

## Writing and testing a plugin with Node

Needs Node 22.12 or newer and no npm packages. Run these from `plugin-sdk/`. They are plain `node` commands rather than `npm run`, so they work wherever `node` is on PATH.

```sh
# Offline: schemas, manifests, sandbox load, repo.json
node runner/build-repo.mjs --check
node --experimental-vm-modules --no-warnings runner/validate.mjs

# Call one function against the real service
node --experimental-vm-modules --no-warnings runner/cli.mjs plugins/deezer search '{"text":"daft punk","types":["track"],"limit":3}'
node --experimental-vm-modules --no-warnings runner/cli.mjs plugins/lrclib getLyrics '{"title":"Get Lucky","artist":"Daft Punk","durationMs":369000}'

# Live tests of every built-in (light requests). Add --with-youtube / --with-examples for the heavier ones.
node --experimental-vm-modules --no-warnings runner/test-plugins.mjs

# After changing any plugin file, regenerate the hashes:
node runner/build-repo.mjs
```

Keys for testing come from environment variables so they stay out of shell history and the repo: `SERENE_SETTING_<PLUGIN_ID>_<key>`, with the id upper-cased and dots and dashes as `_`. For example, `SERENE_SETTING_SERENE_YOUTUBE_IMPORT_apiKey`.

The runner runs each plugin in its own JavaScript realm (`node:vm`) with only `host` added, enforces `domains`, `rateLimit` and `timeoutMs`, and passes arguments and results through JSON just like the core will. A plugin that passes here should behave the same in the core.

## Making your own repo

1. Put each plugin in its own folder next to a `repo.json`.
2. List every file with its `sha256` and `size` (copy `runner/build-repo.mjs`).
3. Host the folder anywhere over HTTPS, for example GitHub Pages or a raw GitHub URL.
4. In Serene, go to Sources → Add repo and paste the URL of `repo.json`.

To update a plugin, bump `version` in its manifest and regenerate `repo.json`. Users get the update on their next check.

## Publishing the plugin repo

The public repo (suggested name `Serenity-MIST/serene-plugins`) holds the six built-in plugins plus the free Internet Archive example source (folder `archive-org`). Generate a ready-to-push folder with:

```sh
node runner/export-repo.mjs                  # writes dist/serene-plugins/
node runner/export-repo.mjs ../some/folder   # or any folder you choose
```

It copies every plugin with LF line endings, builds `repo.json`, and adds `.gitattributes`, `LICENSE` and a `README.md` that includes the push steps. It then re-reads the folder and checks every SHA-256 and size against `repo.json`. The URL users paste into Serene is `https://raw.githubusercontent.com/Serenity-MIST/serene-plugins/main/repo.json`. `dist/` is git-ignored.

## Bundled plugins

The six built-in plugins ship inside the app. After changing any of them, run:

```sh
node runner/sync-bundled.mjs
```

This copies `manifest.json` and `plugin.js` of each plugin into `app/assets/plugins/<dir>/` and writes `app/assets/plugins/bundled.json` (`{ "plugins": [{ "id", "version", "dir" }] }`). No audio source is bundled.
