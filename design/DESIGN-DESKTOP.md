# Serene Music on a PC

`DESIGN.md` still decides colours, type, shapes and wording. This page is only what a PC does differently.

## Layout

- Sidebar (240) | page | side panel (340, queue or lyrics) | player bar (84) along the bottom.
- Under 960 wide the sidebar becomes a strip of icons and the panel lies over the page. The smallest window is 800 x 560.
- Sizes in the code are real pixels, `px(…)`. The phone's own widgets are drawn at 0.8 (`SereneFit.desktopScale`).
- Pages line up on the left, 28 from the edge. Settings and other pages shared with the phone sit in one column.

## Mouse and keyboard

- One click selects a song, two play it. Ctrl and Shift select more. Right-click opens the menu where you clicked.
- Songs can be dragged to a playlist, Liked Songs or the queue. Music files and folders can be dropped on the window.
- Play buttons and hearts on rows show on hover. Nothing can only be reached by hovering: it is in the right-click menu too.
- Every button has a tooltip. The focus ring shows only when the keyboard is used.
- Shortcuts are listed in Settings > This PC. A new one goes there too.

## Colour

- Covers and their tint are the only strong colour. Amber means "this is playing" or "this is on", never decoration.
- Panels are flat: one step of grey, no borders round cards, no glow, no gradients except the cover's tint.

## Words

- "PC", never "phone": use `$deviceWord`. "Click", never "tap".
