# Review, first build

Checked frames at 1.2, 2.2, 2.5, 3.8, 4.2, 6.0, 6.5, 9.8, 11.4, 13.2, 14.05, 17, 19, 19.3, 21, 21.5, 24.5, 25.4, 26.8, 30.5, 34.4, 35, 36.5, 37, 39.5, 44.5, 49.5, 50.4, 50.6, 50.9 and 52.8 s.

- `check` passes with 0 errors.
- Fixed: covered pages now go `visibility: hidden` once a page fully covers them (removed cross-page text overlap and off-canvas findings); scroll distances measured from frames; the Hidden list collapse clip-path was cropping the right edge mid-move (now a fromTo with explicit inset values); "day streak" on Profile raised from 24 px to 28 px (two lines).
- Kept on purpose:
  - Safe-zone warnings: the video is a full phone screen.
  - Transition overlaps (warnings only): two pages overlap while one slides over the other.
  - Contrast warning on the Music sources page under the sheet's scrim: it is meant to be dimmed.
  - line_unread on secondary notes and on the drag rows' swapping subtitles.
  - Silent: no music source, same as the concept video.
- Calls I made:
  - Category pages use the design system's regular spacing (the mockups' tighter `.pbp`/`.dlp` spacing only exists to fit a mockup frame), so they scroll. Even so, Playback is only ~120 px and Downloads ~150 px taller than the screen, so the scrolls are short.
  - Headers on the scrolling pages are pinned; the list scrolls under them, so Back stays reachable.
  - Mono audio is the switch that flips; the balance knob moves to "L 10".
  - The managed list keeps the mockup's title "Downloads".
- Not checked: full-speed playback feel.
