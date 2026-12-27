# Serene Music on a PC

`DESIGN.md` still decides colours, type, shapes and wording. This page is only what a PC does differently.

## Layout

- The window draws its own title bar (48): name, Back and Forward, search in the middle, Profile, then Windows' own three buttons.
- The window is made of rounded panels with 8 between them: the app's places, the playlists, the page, and the panel at the right. Sidebar 240, or 296 in a window of 1240 and wider. Player bar 80.
- Side panel (320): the playing song (cover, lyrics, what is next, the artist), the queue or the lyrics. From 1440 wide the playing song is there until you close it.
- A page about one thing opens with its cover (176), its kind and its name as big as fits (60 down to 26). The row with Play stays at the top while the songs scroll.
- Home opens with a wide picture and what you left off. Shelves go on to the right.
- Under 960 wide the sidebar becomes a strip of icons. Under 1160 the panel lies over the page. The smallest window is 800 x 560.
- Sizes in the code are real pixels, `px(…)`. Shared widgets are drawn at 0.8 (`SereneFit.desktopScale`).
- Pages line up on the left, 28 from the edge. Settings: list of sections (220), then rows no wider than 1000.
- A page that shows music or numbers fills the window: parts side by side, choices at the left and what they found at the right. Only a form (import, a new smart playlist) stays at a reading width.

## Pieces

They live in `app/lib/design/desktop` (`pc_kit.dart`, `pc_menu.dart`). The shared design widgets (dialogs, switches, buttons, settings rows) switch to them by `isDesktop`, so a page used by both looks right on each.

- Everything is rounded, as on the phone: buttons and chosen rows are pills, groups and menus 18, panels and cards 20. Covers are circles.
- Controls are 32 high. Menu rows 32, song rows 52, library rows 52, settings rows 56 or more.
- Songs are a table: columns can be sorted and resized, and the widths are kept.
- The Library opens as covers. As a list, it shows the chosen thing beside it.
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

- The app has one colour, chosen in Settings > Look and feel (`pc_theme.dart`): one of eight, or mixed. It never follows the music.
- An accent of its own can be picked for what is on and playing (`PcLook.on`); a dark one is made light enough to read. "How much colour" goes from strong to nearly black.
- Every surface is a shade of it (`PcColors`, `PcTones`). `SereneColors.on` is that colour on a PC and amber on a phone: playing, chosen, switched on, and the main button.
- Album art keeps its own colours. The made-up covers and the picture on Home are grey pictures (`app/assets/scenes`, made by `scripts/scenes`) that `pc_scene.dart` gives the app's colour. The user's own Home picture is shown as it is.
- Corners, the size of everything (`SereneFit.zoomIn`) and the size of covers and big names (`pxBig`) are choices too. A small window is never drawn bigger than it has room for.
- The colour is strongest at the top of a page and fades into the dark. No blur behind dialogs.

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
