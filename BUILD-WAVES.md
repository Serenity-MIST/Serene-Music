# Serene Music: building in parallel chats

How `PLAN.md` gets split across several chats that run at the same time, so the first build comes together quickly. Each chat owns its own folders and uses 2 or 3 subagents, each owning its own files (the Zangetsu way, from `Zangetsu-work\plans\WORKFLOW.md`). One chat at the end joins everything and hunts for gaps with graphify.

Starts once Rust is installed.

## The idea in one picture

```
Wave 0   [ Contracts ]                       one chat, short, must finish first
              |
Wave 1   [ Plugins ] [ Library ] [ Catalog ] [ Insights ] [ Sync & device ] [ Flutter core ]
              |            |           |            |              |                |
Wave 2   [ Join & check ]                    one chat: wires it all, graphify, first build
              |
Wave 3   [ Phone UI ] [ PC UI ]              when the designs are ready
              |
Wave 4   [ Extras & release ]                B4 + B5
```

Chats in the same wave never wait on each other. That works because **Wave 0 writes the contracts first**: the shared types and the function signatures every module exposes. In Wave 1 each chat builds its own module against those contracts and uses fakes for the modules owned by other chats. Wave 2 swaps the fakes for the real thing.

## Wave 0: Contracts (1 chat)

Covers A1 plus the groundwork the other chats build on.

- **A1 setup:** the Rust workspace, the Flutter app, and one Rust function shown in the Windows app and on the phone.
- **`crates/types`:** the shared models every crate uses, such as `SereneId`, `Track`, `Album`, `Artist`, `Playlist`, `PlayEvent`, `StreamCandidate`, `PluginManifest` and the error types.
- **A trait (interface) for each crate,** such as `PluginRuntime`, `LibraryStore`, `Catalog`, `Matcher`, `QueueEngine`, `Stats` and `SyncEngine`. Each trait gets a fake version that returns test data, so chats can build against modules that don't exist yet.
- **All crates created empty** and listed in the workspace `Cargo.toml`, so no other chat ever edits that file.
- **Every dependency declared once** in `[workspace.dependencies]`, then `Cargo.lock` fetched in one go. Crates use `dep.workspace = true`. This stops parallel chats from fighting over `Cargo.lock` and downloading at the same time.
- **The `api` crate's outline:** the list of functions Flutter will call. The Flutter core chat builds against it.
- **Subagents:** (1) workspace, types and dependencies; (2) traits and fakes; (3) A1 Flutter bridge on Windows and Android.
- *Done when:* `cargo check` passes for the whole workspace, every trait has a fake, and A1's text shows on both devices.

## Wave 1: modules (6 chats at once)

| Chat | Owns (folders) | Plan steps | Subagents (each owns its files) |
|---|---|---|---|
| **Plugins** | `crates/plugin-host`, `crates/sources`, `crates/lyrics` | A2, A3, A9 | plugin-host · sources and health · lyrics |
| **Library** | `crates/library`, `crates/queue`, `crates/secrets` | A4, A7, secrets part of A11 | library and search · queue and resume · secrets |
| **Catalog** | `crates/catalog`, `crates/matcher` | A5, A6 | catalog merging · matcher and stream refresh |
| **Insights** | `crates/stats`, `crates/mixes` | A8 | stats · mixes and radio |
| **Sync & device** | `crates/sync`, `crates/downloads`, `crates/presence`, `supabase/` | A10, A11, A12 | sync and Supabase · downloads · local files and Discord |
| **Flutter core** | `app/lib/core/`, platform folders under `app/` | B1 | player and media controls · bridge and Riverpod state · audio settings, sleep timer, alarm |

Notes:
- The offline groundwork session already wrote the schemas, plugin SDK, metadata plugins and CI. Wave 1 chats build on those rather than redoing them.
- Each chat checks its own module with tests that use the fakes. It doesn't wait for the real modules from other chats.
- Local file scanning (A12) sits in Sync & device, but it writes into the library through the `LibraryStore` trait only.

## Wave 2: Join & check (1 chat)

Starts when all six Wave 1 chats say done.

1. **Wire it up:** fill in the `api` crate and the `cli`, and swap every fake for the real module.
2. **Graphify the whole repo**, then use it to find the gaps:
   - fakes still in use
   - functions nobody calls
   - two crates doing the same job
   - places where a crate reaches around a trait into another crate's internals
   - API functions Flutter expects that don't exist
3. **Run every "Done when" check** from `PLAN.md` A2 to A12 through the CLI.
4. **Tests** run on GitHub Actions, not on the PC.
5. **First build:** the Flutter core test screen runs the real core on Windows and on the phone.
- **Subagents:** 2 or 3 hunting gaps with graphify, then one fixer, then one checker (the Zangetsu bug pattern).
- *Done when:* the CLI passes every A-step check, and the B1 test screen plays a real queue on both devices.

## Wave 3: UIs (2 chats at once, after the designs)

| Chat | Owns | Plan step |
|---|---|---|
| **Phone UI** | `app/lib/ui/mobile/` | B2 |
| **PC UI** | `app/lib/ui/desktop/` | B3 |

`app/lib/design/` is filled from your designs first, and both chats read it. Neither chat edits it alone. A change to it goes on the change list (see the rules).

## Wave 4: Extras and release (1 chat)

B4 (sharing, import, private session, hiding) and B5 (crash log, installer, signed APK, update check).

## Which model does what

| Who | Model | Job |
|---|---|---|
| Main chat in every wave | **Opus** | Plans, hands out the work, reviews everything the subagents wrote before saying done |
| Contracts chat (Wave 0) | **Opus**, subagents too | Every other chat builds on it |
| Join & check chat (Wave 2) | **Opus** | Joins the pieces and does the final checking |
| Code-writing subagents | **Sonnet** (`serene-builder`) | Writes the code for one area against the contracts |
| Lookup subagents | **Haiku** (`serene-scout`) | Read-only: graphify queries, finding files, running a check and reporting the output |

The two subagent types live in `.claude/agents/`, so every chat can use them by name.

## Rules for every chat

- **Stay in your folders.** Don't edit another chat's folders.
- **Contracts are frozen.** Don't change `crates/types`, the traits, the workspace `Cargo.toml` or the `api` outline. If a chat needs a change there, it writes it in `CONTRACT-CHANGES.md` (what, why, who needs it), and the Join chat applies it. A chat that's truly blocked asks you.
- **2 or 3 subagents per chat,** each owning its own files. No Workflow runs.
- **Use graphify first** to find code. Every agent prompt says so.
- **No worktrees.** Everyone shares the one `Serene` folder, since each chat has its own folders. (In Zangetsu, worktrees grew to 19 GB.)
- **Each chat gets its own Rust build folder** (`CARGO_TARGET_DIR=core/target/<chat>`), so parallel builds don't block each other.
- **Run unit tests for your own crate only.** Full test runs happen on GitHub Actions.
- **No commits or pushes** until you say so. Commits are yours alone: no Claude co-author line and no "Generated with Claude Code" anywhere.
- **Report back** with what's done, what isn't, and what the Join chat needs to know.

## How you'd start them

1. Install Rust.
2. Start the Contracts chat. Wait for it to finish (probably an hour or two).
3. Start the six Wave 1 chats together.
4. Start the Join chat when all six are done.
5. When the designs are ready, start Phone UI and PC UI.

Each chat uses the subagents built into the chat (2 or 3 each), not separate Workflow runs. Even so, six chats each running 2 or 3 subagents at once uses a lot of usage in a short time. If that's too much, run Wave 1 in two halves:
- **First half:** Plugins, Library, Flutter core.
- **Second half:** Catalog, Insights, Sync & device.

## Updates on 6 Dec 2026 (these win over anything above)

- **Android only for now.** Drop the PC UI chat, Discord presence, Windows media keys, the Windows installer and the Windows half of the A1 and B1 checks. "Sync & device" becomes **Sync and downloads** (sync, downloads, local files, `supabase/`). "Flutter core" becomes **App bridge and player** (`app/lib/core/`, `app/android/`).
- **Unattended run tonight:** Wave 0, then all six Wave 1 chats at once, then Join and check, ending at the first build. Stop before Wave 3.
- **Phone:** the user is setting up a phone. If none shows in `adb devices`, finish every other check and leave install-and-play for later. No emulator.
- **Commits:** one local commit at the end of each wave, never pushed, no Claude attribution.
- **Supabase:** project URL and anon key in `.env` (gitignored). Automated tests sign in anonymously; no chat ever types a real password. Schema changes go in a new numbered file in `supabase/migrations/` and are listed in the report for the user to run.
- **"Done" means working end to end,** sign-in included, not just compiling.
- The rules in `CLAUDE.md` apply to every chat. License: MIT.

## Updates on 7 Dec 2026

- **Wave 3 runs as three Phone UI chats at once**, after Join and check finishes: **Browse** (Home online/offline, Search, Library, album, artist and playlist pages), **Playing** (mini player, Now Playing, lyrics, Calm mode, queue, sleep timer and switch-source sheets, car mode), **Settings and you** (Profile, the four Settings categories and their pages, Stats, Recap, Sources, Sync and restore, Hidden songs). First one of them (Browse) fills `app/lib/design/` from `design/DESIGN.md` and `design/mobile/tokens.css`; the other two read it.
- **Wave 4 after Wave 3, without the signed APK:** playlist import with the not-found report, sharing, private session, hiding, the on-device crash log and the update check. The signed APK waits until the user says.
- A dedicated test phone (Honor NIC-LX2) is connected over USB and set to never sleep. Keep it awake and unlocked.
