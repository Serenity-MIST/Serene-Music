GOAL:    the viewer sees how Settings works on the phone: four categories, each holding its settings in place, and only big things opening a further page.
OUTPUT:  HyperFrames, 1080 x 1920 (the video frame is the phone screen), 30 fps, silent (like the concept video).
TIME:    53 s x 30 = 1590 frames.
LOOK:    taken from design/DESIGN.md and design/mobile (tokens.css, 01, 02, 04). Inter only. No rounded rectangles: circles and full pills; grouped settings in 60 px-radius group pills as in the mockups.
MOTION:  arrivals expo.out 0.6-0.7 s; colour moves power2.inOut 0.8 s; scrolls power2.inOut 1.0 s; exits power3.in 0.4 s; lists stagger 60 ms. Taps: the pressed thing dips in scale and dims, no rings.
         Forward: the new page slides in from the right, the old page eases 200 px left and darkens. Back: the page slides out right, the old one returns.
SCENES:  profile (0-3), settings (2-53, stays underneath), playback (4.7-14.3), downloads (14.9-27.1), sources (27.7-40.5), yourdata (41.1-53). Status bar in the root, steady throughout.
SHOTS:   0-4.4     Profile; gear tapped 1.7; Settings slides in 2.0, categories stagger in.
         4.4-14.3  Tap Playback; page scrolls to its end (it is only ~120 px taller than the screen); Mono audio flips amber 9.0; balance knob moves to L 10 10.1; back 13.7.
         14.6-27.1 Tap Downloads; scroll to Downloaded songs · 212; tap it 19.3; managed list; Compass Rose ring fills 20.7-23.5; back 25.1; back 26.5.
         27.4-40.5 Tap Music sources; tap Harbor 29.7; Sources and plugins; back 32.7; Edit 34.1; sheet rises; iTunes dragged to first 35.7-37.2; Done 38.3; summary reads iTunes first; back 39.9.
         40.8-53   Tap Your data; tap sync capsule 43.1; Sync and restore; back 46.5; tap Hidden songs 47.9; Unhide Slow Engines 49.9; row fades and the list closes up 50.1-51.3; hold to 53.
BANNED:  click rings, bounce, glow, particles, glass, rounded-rectangle cards or press states, cuts between screens.
