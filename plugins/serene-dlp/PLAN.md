# Plan: direct YouTube Music source

Status: **proposal, not approved.** Nothing in core or app has changed. Written 7 Dec 2026 by the Source maker chat.

> **Update, 7 Dec 2026 (later): a simpler way works. The plan below is on hold.**
> - yt-dlp 2026.12.06 (public domain) downloads full songs from the user's connection with **no PO token and no JS runtime**. It uses the **VISIONOS** client (`clientVersion 1.02`, `deviceModel RealityDevice17,1`) plus a `visitorData` id.
> - Reproduced without yt-dlp:
>   1. `GET https://www.youtube.com/sw.js_data` (2.8 KB) gives the visitorData.
>   2. `POST /youtubei/v1/player` as VISIONOS returns plain audio links (no `n`, no `pot`) plus an `hlsManifestUrl`. 3 of 3 songs OK.
>   3. The links accept open-ended ranges (`bytes=0-` → 206, whole file). FFmpeg with default settings decoded a whole 4:41 song. The HLS audio playlist works too.
> - So it can be **a plugin only**, with no contract, core or app changes. Keep the design below for if YouTube blocks VISIONOS.

## Goal

Play YouTube Music audio straight from the phone, with no volunteer servers in between. Song info still comes from Deezer, iTunes and MusicBrainz. YouTube Music only supplies the audio.

## Why a plugin alone can't do it (tested 7 Dec 2026 from the user's connection)

| Test | Result |
|---|---|
| `/youtubei/v1/player` as ANDROID_VR, VISIONOS, TVHTML5_SIMPLY, ANDROID_MUSIC | "Sign in to confirm you're not a bot" |
| As IOS 20.10.4 | Plain audio links, but only the first piece (≤ 0.5–1 MB) downloads; every later or open-ended request gets 403 |
| As IOS 21.26.4 (current) | No plain links at all, only YouTube's own streaming protocol (SABR) |
| HLS playlist | Not offered for music |

What working apps do (NewPipe, Metrolist):
1. Run Google's BotGuard check in a **hidden Android WebView** to make **PO tokens** (proof the request comes from a real app).
2. Ask for the audio as the **YouTube Music web client (WEB_REMIX)** with those tokens.
3. Decode the scrambled parts of the link (`s` signature and `n` parameter) with code taken from YouTube's player script.
4. Download in **bounded pieces** (`Range: bytes=a-b`, never open-ended): a 64 KB first piece so playback starts fast, then 1–4 MB pieces.

Serene's plugins only have `host.fetch`, and its player (media_kit/mpv) always asks for "the rest of the file". Steps 1 and 4 therefore need small, general additions to the core and app.

## The pieces

```
 Deezer/iTunes song ──► core matcher ──► youtube-music plugin (search: WEB_REMIX "songs", ISRC first)
                                              │
                                              │ resolveStream
                                              ▼
                       host.attest("youtube", {videoId, visitorData})  ◄── app: hidden WebView (BotGuard)
                                              │ tokens + WebView user agent
                                              ▼
                       /player as WEB_REMIX + tokens, decode s/n, return
                       { url, headers, rangeChunkBytes: 4 MB }
                                              │
                                              ▼
            core relay on 127.0.0.1 ──► fetches bounded pieces from googlevideo ──► mpv plays a normal http URL
```

### 1. Contract additions (Join chat)

All optional and general-purpose, so nothing in them is YouTube-specific:

- **`Stream.rangeChunkBytes`**: in the SDK `Stream`, `ProviderStream` and `ResolvedStream` (`core/crates/types`). When set, the source can't be opened with an open-ended request.
  The core then gives the player a `http://127.0.0.1:<port>/s/<random id>` link instead of the real URL. Downloads fetch in pieces of at most that size.
- **`host.attest(kind, request)`**: a new host function, allowed only if the manifest lists `"attest": ["youtube"]`.
  - Backed by a new `Attestor` trait in `plugin-host`. The app registers it through the `api` crate.
  - Returns `{ tokens…, userAgent, expiresAt }`, or the error `unsupported` when no attestor exists (CLI, PC).
- **Manifest schema**: an `attest` array. The Sources page shows "Uses a hidden web page to prove it's a real app".

### 2. Core relay (Join chat, or whoever owns `api` and player wiring), about 1 day

- A small local HTTP server inside the core: tokio and hyper, already in the dependency tree via reqwest. It listens on 127.0.0.1 only, and each link has a random id that expires.
- Turns the player's `Range: bytes=N-` into bounded upstream pieces: 64 KB first, then `rangeChunkBytes`, 2–3 in flight. Supports seeking.
- Sends the stream's `headers` upstream (the WebView's user agent; tokens made under a different user agent stop after about 1 MB).
- `downloads` uses the same piece-by-piece fetch for these streams.
- Tests: a fake upstream that refuses open-ended ranges.

### 3. Token maker (App bridge and player chat, `app/android/` + `app/lib/core/`), about 1 day

- A hidden WebView loads Google's BotGuard script (the `jnn/v1/Create` and `GenerateIT` endpoints) on a youtube.com base URL.
- Makes:
  - a **streaming token** per visitor id (`pot=` on the audio link)
  - a **player token** per video, cached for about 10 minutes
- Rebuilds itself before the integrity token expires, and after the app returns from the background.
- Keeps the WebView's real user agent and hands it to the core.
- Written from scratch: NewPipe and Metrolist are GPL-3.0 and Serene is MIT, so their code can't be copied, only the idea.

### 4. The plugin `serene.youtube-music` (Source maker chat), 1–2 days

- **Search:** `music.youtube.com/youtubei/v1/search` as WEB_REMIX.
  - First try the ISRC. If exactly one "song" comes back, take it.
  - Then the "songs" filter with title and artist (official audio only, no music videos).
- **resolveStream:**
  1. Get the visitor data.
  2. Call `host.attest`.
  3. Call `/player` as WEB_REMIX with the tokens.
  4. Decode `s` and `n` with the two small functions cut out of YouTube's player script and run in the plugin's own QuickJS. Cache them per player version.
  5. Return the link with `rangeChunkBytes: 4194304` and the WebView user agent.
- **Fallbacks:** if anything fails, say so plainly. The core then moves on to the next source (the Invidious source can stay installed as a backup).
- Tests: offline against saved replies, the same way as `youtube-audio`.

### 5. Later, only if the above keeps breaking: SABR

Metrolist found WEB_REMIX over SABR (YouTube's own binary streaming protocol) works **without tokens**. It's a bigger job (several days) and lives in the core relay, not a plugin.

## Order and a go/no-go check first

0. **Proof on the PC first (Source maker, about half a day).** Before anyone touches core or app, run the full chain in a throwaway Node script:
   - a token from `rustypipe-botguard` (MIT, PC only)
   - WEB_REMIX `/player`
   - decoding `s` and `n`
   - downloading a whole song in 4 MB pieces

   If this doesn't give a complete, playable file, stop here.
1. Contract changes (Join).
2. Relay (core) and token maker (app). These can run in parallel.
3. Plugin (Source maker), then a phone test.

Rough total: **4–6 working days across 3 chats**, after step 0 passes.

## Risks

- **Against YouTube's terms.** The user already accepted this risk for the Invidious source.
- **YouTube changes things often:** the player script, BotGuard and client rules. Expect a fix every few weeks. Plugin fixes ship through the repo, but token maker or relay fixes need an app update.
- **WebView start-up** costs a few seconds and some battery the first time.
- **CLI and PC have no WebView.** For tests, `host.attest` can call `rustypipe-botguard` through an env setting (PC only).
- No account and no sign-in: nothing to ban, no passwords.
