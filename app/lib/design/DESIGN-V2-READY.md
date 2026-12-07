# Design system v2: ready to use (7 Dec 2026)

**Usable now:** the logo (`SereneLogo`), icons (`SereneIcon(SereneIcons.x)`), painted covers (`CoverArt(cover: SereneCover.x)`), sizing (`SereneFit`, already on in `main.dart`), `.px()` for font sizes, and the fixed chrome, buttons, rows, cards and stats.
**Also done now:** `settings.dart`, `sheet.dart`, `states.dart`, `widgets/marks.dart` (NavRow, grouped rows with `compact`, sliders, AvatarRing, tags, sheet, empty/loading/error states). All changes are additive. v2 is complete; switch whenever you are ready.

What changed and how to switch: `READY.md` ("What changed in v2" table).
How to check a screen against its mockup: `READY.md` "Comparison tool", and `app/tool/compare/README.md`.

Old code keeps working: Material `IconData` and `SereneCovers` gradients passed to shared widgets are drawn as the mockup icons and covers, and `BloomMark` draws the real logo.

## Your requests (REQUESTS.md)
- `SereneScaffold(tint: null)`: works (plain ground).
- SereneScaffold mini player / nav positions: now the tokens.css positions (mini top 1560, nav top 1720, 50 px under the nav); body is no longer cut off at the top by the tint.
- `SearchField(settings: true)`: the Settings search pill. `SegmentedChoice`: 4 px gaps.
- Icons: all listed ones are in `SereneIcons` (gear `settings`, `phone`, PC `desktop`, `barChart`, `star`, `chevronRight` / `chevronDown`, `back`, `play`, download tray `importTray` / `download`, `crosshair`, `sync`, `search`, `close`, music notes `musicNote` / `musicNoteAlt`, `share` / `upload`, nav `home` `search` `library` `profile`; full list in `assets/icons/README.md`). Logo: `SereneLogo`. Covers: `SereneCover.bloom` (Green Hour), `.lantern` (Paper Lanterns), `.artist`.
- NavRow (150 px Settings pill), AvatarRing (200 px, 8 px ring): done. StreakDisc: 160 px default, pass `size:` for Stats (170).
- Still open: `SereneTextField`, a QR widget, and exact CSS line boxes (text rows still drift 1 to 2 px over a page).
