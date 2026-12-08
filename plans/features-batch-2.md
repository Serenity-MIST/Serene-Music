# Feature batch 2: UI and animation details (8 Dec 2026, the user's go-ahead)

The user said: "add all of them as long as there won't be clashes, do them now, and design with this in mind. Consistency in animations, consistency throughout the whole app. Don't rush; rushing makes mistakes." Numbers 93–184 refer to `plans/feature-research-2026-12-08.md`, in the "UI and animation details" section. The user is asleep, so don't ask them questions.

Same rules as `plans/fix-round-2.md`: builders write the code, each item is tested and proven on the phone (a recording for motion), and each is listed in the report with a one-line reason and Added / Changed / Fixed / Removed lines for `CHANGELOG.md`.

## Step 1: one motion system first (Design system, before anyone animates)
**Consistency is the user's main ask.** Before the screen chats build any batch 2 motion, the design chat publishes a single motion and feel system, and **every chat uses only that**: no one-off durations, curves or haptics in screens.
- **`SereneMotion`:** the three curves (enter, leave, move, #93) and the duration scale (#94). Leaving is shorter than entering (#95). Springs (#102) and the stagger rules (#104–#106).
- **`SereneHaptics`:** one vibration per meaning (#169), fired on the same frame as the visual (#170), never for automatic events, and one switch in Settings (#171).
- **`SereneFeedback`:** the snackbar pill (#166, #167) and confirm-in-place (#168).
- **Press and states:** the soft press highlight (#125), instant pressed look (#126), switch (#127), segmented choice (#128), slider (#130).
- **Loading and empty:** the loading rules (#160), skeleton shapes (#161), the empty-state petal (#164), and late results that never shuffle rows already on screen (#162).
- **Type and spacing:** steady-width numbers (#154), the scrolling-title rules (#155, #156), natural time formats (#158), and the 4 dp spacing grid (#159).
- **Reduced motion:** every piece follows the phone's "remove animations" setting (#86, #179).
- **Write the rules down** in `design/MOTION.md` (plain words, every value in one table), then tell all chats it's ready.

## Clashes resolved
- **#129 (filled nav icons):** Lucide has no filled icons. Show the active tab with a thicker stroke plus the existing pill, not a filled icon.
- **#141 (lyrics over a blurred cover):** the old design said "no glass". Add it as an **option** in Settings → Lyrics ("Background: Ambience / Blurred cover"), with Ambience as the default. That way nothing clashes.
- **#142 (playing bars) and the "now playing equaliser" from batch 1:** they're the same piece. Design builds it once and every screen uses it.
- **#139 (record spin):** off by default, and off with reduced motion.
- **#148 (two-layer cover shadow):** changes the old shadow values. The user allowed the design to move on, so take it, and use it everywhere covers appear.
- **#96 (fade-through between tabs):** the nav pill still slides. Only the page content fades through.

## Who builds what (the lead chat)
- **Design system:**
  - 93–95, 101, 102, 125–130, 144–153, 154–161, 164, 166, 169–172 (the system above)
  - the cover widget pieces: shadow, hairline ring, fade-in on its own colour, the letter disc, decoding at the size shown
  - 180–182 (splash hand-over, with the start-up work)
- **Browse (owns shell/):**
  - 96 (tab fade-through), 98 (tile grows into its page), 99 (predictive back), 103
  - 104–119 (lists, headers, shelves, swipe and reorder)
  - 162, 163, 167, 168 on its screens
  - 183 (warm start skips the bloom, in shell)
  - 184 (first-run steps)
- **Playing:**
  - 100 (mini player follows your finger)
  - 120–124 (play/pause morph, buffering ring, skip nudge, shuffle and repeat states, the heart kept in step)
  - 131–143 (the Now Playing details)
  - 165 (the mini player buffering shimmer)
- **Settings and you:**
  - 97 (Settings pages slide in from the right)
  - 173–179 (Stats and Recap motion)
  - the new settings: Vibration (#171), Lyrics background (#141), record spin (#139), and showing time left (#133, remembered)
- **Core and data:** saving cover colours per album (#146) if the app's own cache isn't enough. Design decides, and asks Core only if it needs the database.

## Order
1. Round 2 fixes stay first.
2. Then the design chat's motion system (Step 1).
3. Batch 1 and batch 2 then run together, each using that system.
4. Final check's analysis checks frame times and consistency at the end: the same curves, durations, haptics and snackbars everywhere.
