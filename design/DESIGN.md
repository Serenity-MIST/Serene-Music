# Serene Music: phone design

The look for the phone app. The PC layout comes later. This file is what fills `app/lib/design/`.

- Concept video: `design/concept-video/renders/serene-concept.mp4`.
- Screen mockups: open `design/mobile/01-library-profile.html` in a browser, and use the pills at the top to move between boards.
- All values are measured at 1080 px wide. In Flutter, divide by 2.7 to get logical pixels (dp) for a 400 dp-wide phone. For example, 60 px becomes 22 dp.

## The rules

1. **No rounded rectangles.** Covers and avatars are circles. Anything you can press is a full pill (corner radius equals half its height) or a circle. Grouped settings sit in pills too. Bottom sheets have one large curve along the top.
2. **The cover sets the colour.** The top of each screen fades from the playing song's cover colour into the dark ground. Calm mode turns this up to fill the whole screen.
3. **One accent.** Amber marks what is playing, progress, and anything switched on. Nothing else uses it.
4. **The logo red is for brand moments only.** It appears on the logo, the profile ring, Recap and the end card, never as a UI state.
5. **No Spotify look.** There are no square cover grids and no progress bar under a square cover. Now Playing progress is a ring around the round cover.
6. **Made-up content in mockups.** No real artists, albums or songs.

## Colour

| Token | Value | Use |
|---|---|---|
| ground | `#0B0D10` | screen background |
| surface | `#15181D` | pills, rows, groups, sheets |
| surface-2 | `#1D2128` | a pill inside a pill, pressed state |
| ink | `#F4F1EA` | main text, primary pill fill |
| ink2 | ink at 62% | secondary text |
| ink3 | ink at 38% | hints, inactive nav |
| line | ink at 10% | dividers inside a group |
| amber | `#F2A541` | accent: playing, progress, on |
| bloom | `#D71A20` | logo red, brand only |
| ok / warn / bad | `#6FCF8E` / `#F2C14E` / `#EF5B5B` | source health dots, errors |
| tint | taken from the cover's dark tone (Low Tide: `#0F4A55`) | top-of-screen fade, mini player fill |

The cover tint is worked out on the device from the cover art: use its darkest strong colour, kept dark enough for ink text to pass contrast.

## Type

Inter only, at weights 400, 700 and 900.

| Style | Size / weight | Use |
|---|---|---|
| hero | 96 / 900, tracking −3% | big numbers (listening time) |
| title | 64 / 700, −2% | screen titles |
| section | 40 / 700, −1% | section labels |
| row | 36 / 400 | list rows, settings rows |
| row strong | 34 / 700 | song title in the mini player, buttons |
| meta | 29 / 400, ink2 | second lines, captions |
| lyrics | 60–76 / 700 | lyrics view and Calm mode |
| wordmark | 150 / 900, −4% | "Serene" on the splash and end card |

Nothing a person must read is smaller than 28 px.

## Shapes and sizes

| Part | Size |
|---|---|
| side gutter | 60 |
| row / button pill height | 110 |
| chip height | 96 |
| round icon button | 96 circle |
| list row cover | 96 circle, row height 120 |
| Now Playing cover | 760 circle, progress ring 10 px stroke at radius 412 |
| Daily Mix capsule | 300 × 470, radius 150, 260 cover inside |
| mini player | 1000 × 120 pill, 40 from the sides, top at 1560 |
| nav | 1000 × 150 floating pill, top at 1720; the active tab sits in a 120-high pill |
| switch | 104 × 60 pill, 48 knob; amber when on |
| segmented choice | pill track with a pill thumb, 84 high |
| slider | 14 px pill track, 48 knob |
| bottom sheet | top radius 80, grab handle 120 × 12 |
| downloaded mark | 34 circle, amber at 18% fill, amber down arrow |

Depth: only covers cast shadows (0 40 80 at 45% black). Nothing else has shadows, glow or glass.

## Motion

- Arrivals use `expo.out` over 0.5–0.7 s. Colour and camera moves use `power2.inOut` over 0.8–1.0 s. Exits use `power3.in` over 0.3–0.4 s.
- List items stagger by 60 ms.
- Objects travel between screens instead of cutting: a cover flies into its tile, a search result grows into its album page, and the mini player expands into Now Playing.
- The nav's active pill slides to the tapped tab.

## Navigation

- **Top level:** Home, Search, Library and Profile. These keep the mini player and the floating nav.
- **Content pages:** album, artist and playlist pages keep the mini player and nav.
- **Profile → Settings:** Settings and its sub-pages drop the nav and use a round back button.
- **Settings has four categories only:** Playback, Downloads, Music sources and Your data, plus a search bar. Each category page puts its settings right there, in small labelled pill groups of switches, sliders and choices. Only big things open a further page: a source's details, the provider priority sheet, Sync and restore, restoring on a new device, hidden songs, the sleep timer and alarm, car mode, and the downloaded-songs list.
  - Playback: quality (Wi-Fi, mobile data, downloads, data saver), volume (normalise, mono, balance), keep playing similar songs when the queue ends, sleep timer and alarm, car mode.
  - Downloads: the download rules, and a link to every downloaded song.
  - Music sources: sources with health dots, provider priority, Better picks keys, import playlists.
  - Your data: sync and restore, private session, hidden songs and artists, crash log, about.
- **Now Playing:** opens from the mini player. Queue, the sleep timer and switch source are bottom sheets over it.
- **Car mode:** full screen with its own exit pill.

## Downloads and offline

Downloads are not a place you go to listen. The app looks and works the same offline as online.

- Playlists and albums keep all their songs. No list, card or song carries a downloaded mark (the user, 26 Dec 2026: Serene is for playing music); a playlist or album says it on its own page. Offline, songs that aren't on the phone are greyed out (35% opacity) and skipped.
- Offline, Home puts what can play first: downloaded playlists, albums and mixes. A calm pill near the top says "Offline". There is no error screen and no offline-mode switch.
- Songs downloaded on their own, outside a downloaded playlist or album, sit in one "Downloaded songs" item in Library. That is the only downloads list.
- Search also searches downloaded songs. Online, source results and downloaded songs appear together. Offline, the same search shows only what can play.
- Settings › Downloads is for managing downloads, not listening. It holds the rules: download over Wi-Fi only or Wi-Fi and mobile data, the monthly data cap, smart downloads, how far back "recent" goes, the storage limit and only-while-charging. It also lists every downloaded song so you can remove them. Profile has a shortcut to it.

## Screens

| Board | Screens |
|---|---|
| Concept video | Calm mode, Now Playing with lyrics, Home, Search, Album |
| 01 | Library, Profile, Settings |
| 02 | Playback, Downloads, Music sources, Your data, Sources and plugins, Provider priority, Sync and restore, Restore on a new device, Hidden songs and artists |
| 03 | Artist, Playlist, Edit playlist, Queue, Stats, Recap 2026 |
| 04 | Downloads (managed list), Car mode, Sleep timer, Alarm, Import report, Switch source, Empty / Loading / Error |
| 05 | Home online and offline, a playlist online and offline, Search online and offline |

## Logo

`design/concept-video/assets/serene-logo.svg` is a red five-petal plum blossom with notched petals, a coral inner layer and cream stamens. It's drawn originally in the style of the reference images and doesn't copy them.
