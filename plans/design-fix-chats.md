# Design fix: chats to open (waiting for the user's go)

**Why:** the phone app is a watered-down version of the mockups:
- a drawn stand-in logo
- standard Android icons
- plain cover colours
- sizes not fitted to the phone's screen
- missing motion

The fix runs as separate chats, opened only when the user says so.

## Order
1. **Design system** (one chat, first)
2. **Browse**, **Playing** and **Settings and you** (three chats at once, after 1)

The music sources problem (nothing to search or play) is a separate chat, after the design fix.

## Rules for every chat
- **The design package is `design/handoff/serene-design/`**, unpacked from `serene-design-handoff.zip`. Use the files there when they differ from older copies elsewhere in `design/`.
- **Read `design/HANDOFF.md` first.** It is the Designs chat's handoff and the source of truth. Its "Things that must not change" list is a checklist every screen must pass:
  - no rounded rectangles: only pills, circles, and sheets with one big top curve
  - round covers, with an amber progress ring on Now Playing
  - amber `#F2A541` as the only accent
  - the cover tint fading into `#0B0D10`
  - the floating pill nav
  - Inter only, nothing under 28 px
  - shadows only on covers
  - the motion curves and hero transitions
  - the Settings structure and the downloads rules
- Then read `CLAUDE.md`, `design/DESIGN.md`, `design/mobile/tokens.css` and the mockups `design/mobile/0*.html`. Look at `design/mobile/previews/b1–b5.png`, then the videos `design/videos/serene-concept.mp4` and `serene-settings.mp4`. For exact markup and timing, use `design/concept-video/compositions/*.html`, `design/settings-video/compositions/*.html` and each video's `SPEC.md`. Use graphify first.
- Read exact sizes from the mockups (DevTools or the CSS); don't eyeball them.
- Opus main chat; `serene-builder` (Sonnet) and `serene-scout` (Haiku) subagents, each owning its own files. No worktrees, no commits, no push.
- **Builds:**
  - `JAVA_HOME=Serene\tools\jdk17` and `GRADLE_USER_HOME=Serene\tools\gradle-home`
  - run long builds in the background, never cut them off
  - the debug app is `music.serene.app.debug`
- **Done means it matches:** put each phone screenshot side by side with its mockup, and fix every visible difference in size, spacing, colour, icon, type and cover art. "Close enough" is not done. The user checks the screenshots.
- `flutter_svg` is already in `pubspec.yaml`.

## 1. Design system chat
Owns `app/lib/design/**`, `app/assets/**`, the asset lines in `pubspec.yaml`, `app/test/design/**` and the comparison tooling.

**Comparison tool, built first:**
- Render each mockup phone (`.phone`, 1080×1920) to PNG with headless Edge (`msedge --headless --screenshot`). Output goes to `design/mobile/renders/`, which is gitignored.
- A Flutter test harness renders any screen at the same size with fake data matching the mockup's content (same titles, numbers, covers). It must load real Inter and the icons, not the test font, and writes PNGs to `app/build/screens/`.
- A script puts the two side by side into one image.

**Fixes:**
- **Logo:** the real SVG from `design/logo/serene-logo.svg` as a `SereneLogo` widget. It replaces `BloomMark` everywhere.
- **Shapes:** remove every rounded rectangle, Material `Card` and default `ListTile` look. Use pills, circles, and grouped settings in one pill-shaped group.
- **Colours:** one `SereneColors` class and no other colours anywhere. Amber is never a Material primary colour elsewhere.
- **Icons:** every icon in the mockups, extracted from their inline SVGs into `app/assets/icons/`. A `SereneIcon` widget uses stroke 2.2 and takes the current colour. Material icons go.
- **Cover art:** the layered CSS covers (Low Tide sun and water, Lantern, North, Bloom, Dust, Liked, Ember, Mist, artist) redrawn exactly as painters.
- **Sizing:** `dp()` scales to the real screen width (mockup 1080 px = full width), not a fixed 2.7.
- **Fonts:** check the Inter conversion and the letter spacing against the mockups.
- **Shared widgets:** every one checked against `tokens.css` measurements (rows, pills, switches, sliders, mini player, nav, sheets).
- The Liked Songs row padding bug in Library.

**Done when:** the gallery and a side-by-side of each shared widget match, and `READY.md` is updated.

## 2–4. Screen chats (after the design system chat finishes)
Each chat uses the comparison tool on every one of its screens and states:

| Chat | Owns | Mockups |
|---|---|---|
| Browse | `app/lib/ui/mobile/browse/**`, `shell/**`, `extras/**` | `01` (Library), `03` (artist, playlist), `05` (Home, Search, offline) |
| Playing | `app/lib/ui/mobile/playing/**` | `04` (Now Playing, Car mode, timer, queue), the concept video for Calm mode and the motion |
| Settings and you | `app/lib/ui/mobile/you/**` | `01` (Profile, Settings), `02` (all Settings pages), `03` (Stats), `04` (import and states) |

Also:
- The motion from the concept video: the cover flight into Now Playing, the sliding nav pill, and the tint fades.
- The mockup rule that Settings pages drop the nav and mini player and show a back button.

**Done when:**
- every screen's side-by-side matches
- analyze is clean and all tests pass
- the APK is installed
- the screenshots are sent to the user

## Notes from Sources (7 Dec 2026)

The user decided how sources work on a fresh install:
- **Song-info plugins ship in the app.** Deezer, iTunes, MusicBrainz, LRCLIB, Spotify import and YouTube import are bundled in `app/assets/plugins/` and installed on first start by `app/lib/core/state/bundled_plugins.dart`. They are normal plugins: the user can remove them and they stay removed. Their `repoUrl` is null (installed from a folder).
- **No audio source ships.** People add their own by pasting a repo link on Music sources. The public repo is live: `https://raw.githubusercontent.com/Serenity-MIST/serene-plugins/main/repo.json` (the six plugins plus the free Internet Archive example source).
- At start the app now calls `refreshRepos()` in the background, so "available" plugins from added repos show without a pull to refresh.

Asks for the **Settings and you** chat (`app/lib/ui/mobile/you/**`), not done by Sources:
1. Settings > Music sources subtitle: with only the bundled song-info plugins installed it should still read "none installed" for audio *sources* (kind `source`), not count the metadata plugins as sources.
2. Music sources page: when no `source` plugin is installed, show a short hint near "Add repo", e.g. "No music source yet. Paste a repo link to add one." Keep the design line "Every source is a plugin. Serene ships with none."
3. Plugin rows with `repoUrl == null` for the bundled ones could say "Built in" instead of an empty repo line.
4. **Blocker (found on the phone, 7 Dec 12:18):** the redesigned Music sources page lost the list of plugins in added repos and their Install action, so after "Add repo" nothing can be installed. Restore it (availablePluginsProvider + installPlugin(repoUrl, id)). Settings > Music sources also says "6 working": that count includes the bundled song-info plugins, so count only `source` plugins.
