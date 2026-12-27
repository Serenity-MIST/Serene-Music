# Serene Music on a PC

`DESIGN.md` still decides colours, type, shapes and wording. This page is only what a PC does differently.

## Layout

- The window draws its own title bar (48): name, Back and Forward, search in the middle, Profile, then Windows' own three buttons.
- Title bar, sidebar (240) and player bar (76) are one flat frame in a dark shade of the cover that is playing. The page lies on it, darker, with an 8 px corner where it meets the frame.
- Side panel (300, queue or lyrics) is docked beside the page.
- Under 960 wide the sidebar becomes a strip of icons. Under 1160 the panel lies over the page. The smallest window is 800 x 560.
- Sizes in the code are real pixels, `px(…)`. Shared widgets are drawn at 0.8 (`SereneFit.desktopScale`).
- Pages line up on the left, 28 from the edge. Settings: list of sections (220), then rows no wider than 1000.
- A page that shows music or numbers fills the window: parts side by side, choices at the left and what they found at the right. Only a form (import, a new smart playlist) stays at a reading width.

## Pieces

They live in `app/lib/design/desktop` (`pc_kit.dart`, `pc_menu.dart`). The shared design widgets (dialogs, switches, buttons, settings rows) switch to them by `isDesktop`, so a page used by both looks right on each.

- Corners: controls 4, groups 6, menus and dialogs 8. Covers and the play button are round. The switch is the only pill.
- Controls are 32 high. Menu rows 32, song rows 36, library rows 52, settings rows 56 or more.
- Songs are a table: columns can be sorted and resized, and the widths are kept.
- A list with one thing chosen shows that thing beside it (Library).
- A choice is a drop-down at the right of its row, never a row of pills.
- Quick things (sleep timer) open in a small panel by their button. Dialogs are for naming and confirming: 440 wide, buttons in a darker band, the main one first.
- Now Playing: cover in its ring at the left; Lyrics, Up next and About this song at the right.
- Mini player: 400 x 148, or 220 with three lines of lyrics. It stays on top unless unpinned.

## Mouse and keyboard

- One click selects a song, two play it. Ctrl and Shift select more. Right-click opens the menu where you clicked.
- Songs can be dragged to a playlist, Liked Songs or the queue. Music files and folders can be dropped on the window.
- Play buttons and hearts on rows show on hover. Nothing can only be reached by hovering: it is in the right-click menu too.
- Every button has a tooltip. The focus ring shows only when the keyboard is used.
- Shortcuts are listed in Settings > This PC. A new one goes there too.

## Colour

- Covers and their tint are the only strong colour. Amber means "this is playing" or "this is on", never decoration.
- Everything is flat: one step of grey between layers, no glow, no gradients, no blur behind dialogs.

## Words

- "PC", never "phone": use `$deviceWord`. "Click", never "tap": use `$tapWord`.

## The same features as the phone

The PC has what the phone has. A new feature on one is built on the other in the same change, or named here with the reason. `isPhoneOnly` in `settings_registry.dart` holds the settings that are hidden on a PC.

Phone only, because a PC has no such thing: vibration, home screen widgets and icon shortcuts, the lock screen and the notification, pausing for calls, mobile data limits, the car (Car mode, My car), the glow and the swipes of the mini player, voice typing in Ask Serene (Windows types speech in any box with Win+H).

Done another way on a PC:

- A long press is a right click. A swipe is a button or a menu row.
- Home's shelves are moved and hidden from the menu of their name.
- The equaliser is the player's own filters (`desktop_equaliser.dart`), as Windows has none to borrow.
- The alarm rings only while the PC is awake and Serene is open (`desktop_alarm.dart`).
- The work the phone does at night is done once a day while Serene is open and quiet, and is off until asked for (`desktop_nightly.dart`).
- The DJ speaks with the voice Windows has (`desktop_voice.dart`).
