GOAL:    the viewer understands Serene's look: the playing song's cover sets the colour of every screen, and Calm mode is that idea turned up to full.
OUTPUT:  HyperFrames, 1080 x 1920 (the video frame is the phone screen), 30 fps, silent for now (no music source signed in).
TIME:    33 s x 30 = 990 frames.
LOOK:    ground #0B0D10; ink #F4F1EA, secondary ink at 62% and 38%; Shapes: no rounded rectangles. Covers are circles; cards, search, controls, chips, mini player and nav are full pills (radius = half height); Daily Mixes are tall capsules (300 x 470). Now Playing progress is an amber ring around the round cover. Nav: Home, Search, Library, Profile.
         Cover tint: each screen's top fades from the current cover's dark colour (#0F4A55 for Low Tide) to the ground by 60% height.
         Accent amber #F2A541 (the Low Tide sun) only on: progress fill, the current lyric line, the playing track row, the Calm button when on.
         Type: Inter only. Screen titles 64 px / 700 / -2%; section labels 40 px / 700; rows 36 px / 400; meta 28-30 px / 400; lyrics 76 px / 700; wordmark 150 px / 900 / -4%.
         Medium: flat product UI with real depth only on covers (shadow 0 40 80 rgba(0,0,0,.45)). Calm mode is four blurred colour fields (blur 140 px) taken from the cover, nothing else.
OBJECTS: four made-up album covers drawn in CSS: Low Tide (amber sun setting into teal water with lines), Paper Lanterns (two lanterns on wine), North Window (cream window on navy), Slow Bloom (green petals). Android status bar, floating pill nav (Home, Search, Library, Profile), mini player.
MOTION:  arrivals expo.out 0.5-0.7 s; camera and colour moves power2.inOut 0.8-1.0 s; zooms and exits power3.in 0.3-0.4 s. UI lists stagger 60 ms. Typing 0.12 s a letter.
SHOTS:   0-3.0     Calm mode wash, lyric "Let the water find its way" current, lines drift up 60 px.
         3.0-4.0   Wash clips down into the Now Playing cover rect and resolves into the Low Tide cover; Now Playing UI arrives around it.
         4.0-6.5   Now Playing holds; progress moves.
         6.5-7.6   Swipe down: Now Playing panel drops away, cover flies into the Daily Mix 1 tile on Home (already behind it).
         7.6-11.4  Home: Made for you row scrolls to show Daily Mix 3; "This week 6 h 40 min" card.
         11.4-12.0 Tap Search tab; Home blurs out.
         12.0-16.8 Search: field arrives, "low tide" typed, results grouped Top result / Songs / Artists; tap the album card, it grows into the album page.
         16.8-21.2 Album page tinted teal; tap Play, First Light row turns amber, mini player swaps song; mini player expands to full screen.
         21.0-27.0 Now Playing with synced lyrics scrolling; tap a line, progress jumps; tap Calm.
         27.0-29.6 Calm mode floods from the cover; lyric drifts.
         29.6-33.0 Wash condenses into a circle and the red plum-blossom logo (assets/serene-logo.svg) blooms out of it; "Serene Music" lands per letter; "Coloured by every cover"; holds 2 s.
BANNED:  rounded-rectangle cards and square covers (they read cheap and Spotify-like), dark void with small floating UI (every screen is full-bleed UI), glow, particles, glass cards, purple/blue gradients, monospace caps labels, click rings, bounce on UI, titles that drift after landing, logo docked in a corner, everything fading up the same way.
QA:      1.5 (calm), 3.5 (mid clip), 5.0 (Now Playing), 7.1 (fly), 9.5 (Home), 13.8 (typing), 15.0 (results), 16.3 (card grows), 18.5 (album), 20.6 (expand), 24.0 (lyrics), 27.5 (flood), 31.5 (end card).
