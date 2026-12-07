# Side-by-side comparison tool

Puts a Flutter render of a screen next to its mockup phone, with a third panel that
shows every differing pixel in magenta and a "% of pixels differ" figure. Use it on
every screen you touch: done means it matches.

## 1. Render the mockups (once, or after the mockups change)

From `app/`:

```
node tool/compare/render_mockups.mjs            # all 33 phones, about 15 s
node tool/compare/render_mockups.mjs 02 04      # only boards 02 and 04
```

Headless Edge renders each `.phone` at 1080 x 1920 to `design/mobile/renders/`
(gitignored), named `<board>-<slot title>.png`, e.g. `01-library.png`,
`02-1-playback.png`, `03-playlist.png`, `04-sleep-timer.png`, `05-search-offline.png`.
`index.json` there lists them all. `--html any.html --out dir` renders another page
built with the same `.slot`/`.phone` markup (e.g. a video composition you copied into
that shape).

## 2. Write a compare test

```dart
import 'package:flutter/material.dart';
import 'package:serene_music/design/design.dart';
import '../../../tool/compare/harness.dart'; // relative to your test file

void main() {
  // name of the output, the widget to render, and the mockup file name
  compareTest('library', () => const MyLibraryWithFakeData(), mockup: '01-library');
}
```

- The widget is rendered at 1080 x 1920 px (400 x 711 dp at 2.7), with real Inter,
  the SVG icons and the cover shadows, inside `MaterialApp(theme: sereneTheme())`.
- The mockup status bar (21:14, signal, wifi, battery) is drawn on top and
  `MediaQuery.padding.top` is the mockup's 80 px, so `SafeArea` behaves like the phone.
  `offline: true` draws the offline status bar; `statusBar: false` leaves it out.
- Use fake data with the mockup's exact content (titles, numbers, the named covers
  `SereneCover.lowTide` etc). Provider overrides go inside your widget.
- Turn looping animations off (`animate: false`, `StaggerIn.enabled = false`, ...).
- For a whole app or a custom navigator pass `frame: false`.
- For a taller render (a long scroll) pass `height:`; the mockup is still 1920 high.
- Lower-level: `captureAndCompare(tester, name, widget, mockup: ...)` returns a
  `CompareResult` with the percentage if you want to assert on it.

Run it: `flutter test path/to/your_compare_test.dart`. Output:

- `app/build/screens/<name>.png`: the Flutter render alone
- `app/build/screens/compare/<name>.png`: mockup | Flutter | difference

Open the compare image and fix what the magenta shows. Text anti-aliasing always
leaves a thin outline (about 1-3% on a busy screen); solid magenta shapes, doubled
text or shifted blocks are real differences.

## 3. A phone screenshot against a mockup

```
adb exec-out screencap -p > phone.png
powershell -File tool/compare/join.ps1 -Mockup ..\design\mobile\renders\01-library.png -Shot phone.png -Out build\screens\phone-library.png
```

`join.ps1` scales the screenshot to 1080 wide, puts it next to the mockup (top
aligned) and adds the same difference panel. A real phone is taller than 1920, so
compare the top 1920 px, and the status bar and system bars will differ.

## Existing examples

`app/test/design/compare/*_test.dart` rebuild Library, Home, Search and the
Settings, sheet and state boards from design widgets only.
