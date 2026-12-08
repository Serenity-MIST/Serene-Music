# Fix round 2 (8 Dec 2026): who does what

Started on the user's word before bed: "start round 2 of fixes, then an analysis of the app: animations and frame time, switching between profile and debug builds. Keep testing until it works. Add touch-ups; Home looks bland, so improve it." The user is asleep, so **work without asking questions** and note anything that needs them in your report.

Item numbers refer to `plans/next-fixes.md`. The same chats and folders as round 1 apply (see `plans/fix-round-1.md`, "Chats"). **No new chats.**

## Rules (same as round 1, plus these)
- **Opus plans and reviews only.** `serene-builder` (Sonnet) writes all code, and `serene-scout` (Haiku) does lookups, runs checks and taps through the phone. 2 or 3 subagents at most.
- **Only edit your own folders.** Ask the owner chat, or the main chat, for anything else.
- **Done means proven on the phone:** a screenshot or short recording, plus side-by-sides for anything visual. Run analyze and the tests for your own folders.
- **Storage:** about 106 GB of build folders were just deleted.
  - Only Core and data runs cargo and rebuilds the Android core (`scripts/build-android-core.ps1`), with `CARGO_TARGET_DIR=C:/Users/USER1/Serene/core/target/core-data` as an absolute path.
  - Other chats don't run cargo at all.
  - Never use relative target paths.
  - Build APKs with `scripts/build-app.ps1` (it includes `.env`), and delete old APKs you no longer need.
- **Locks:** hold `app/.build-lock` to build and `app/.phone-lock` to use the phone (write your chat name in it). Delete each one when you're done, and never touch another chat's lock.
- **Phone queue:** Core and data, then Playing, then Browse, then Settings and you, then Design system, then Final check. Each chat hands on with a "your turn" message to the next. If you have nothing for the phone yet, pass it on at once and rejoin at the end of the queue.
- **Phone safety:** the user is asleep.
  - Never enter the PIN and never send the power key.
  - If the screen is locked, stop phone work and note it.
  - Don't change Wi-Fi, airplane mode or other phone settings, and never touch other apps.
  - Use fake `serene://auth` links only, with no real login details.
  - Private session must stay off.
- **Profile builds:** `flutter build apk --profile` makes a separate app (`music.serene.app`, or whatever the profile id is), installed beside the debug app. That's fine, and nothing else on the phone is touched.
- **No commits, no pushes.**
- **Report** to the main chat: done, not done, proof paths, test count and numbers.

## Added by the user before bed
- **Creating an account fails, top priority.** The user tried to create an account in the app and couldn't, and so couldn't sign in either.
  - **Owners:** Settings and you (the sign-in panel, error text) and Core and data (the `sign_up` call and Supabase auth).
  - **Find out why from the code and a local fake server.** Check whether sign-up is reachable from the panel and calls the core, and whether Supabase needs email confirmation (sign-up "succeeds" but the user can't sign in until they confirm). Also look for a hidden error, a wrong redirect, a missing "Create account" mode, and the password rules.
  - **The app must say clearly what happened:** "Check your email to confirm your account", the real reason it failed, and how to resend the confirmation.
  - **Don't create real accounts on the user's Supabase project:** creating an account needs the user's OK. Test against the local fake server only.
  - Anything that needs the Supabase dashboard (email confirmation on or off, SMTP, rate limits) goes in the morning report for the user.
- **Features the user might like:** each chat may add small features that fit Serene's calm style. Ideas:
  - sleep-timer fade presets
  - "Up next" peek
  - a long-press preview
  - smart shuffle
  - a "Continue where you left off" card
  - swipe to queue
  - a haptic tick on the ring seek
  - lyrics share cards
  - a listening-streak nudge

  Keep each one small, tested and proven on the phone. List every addition in your report with one line on why.
- **Design is not frozen.** The mockups were a template, so improve where it's better for the app: icons, animations, spacing, depth, Home.
  - The design chat owns the system (tokens, icons, motion) and leads.
  - Screen chats may restyle their own screens to use it.
  - Keep side-by-sides of before and after.
- **Morning report:** what was added, removed and changed, each with a one-line reason ("I thought this would be good because…"). Send it to the main chat, which writes the final report.

## Who does what

### Core and data
- **#1 Start-up, core side:** make core start-up and plugin loading not block the first frame. Defer anything not needed for Home (plugin warm-up, mix rebuild, artwork fill, sync). Measure core init on the phone.
- **#3 Speed:** profile the slowest core calls the screens make: search, artist, album, playlist open and Home.
- **#6 Already imported:** core support to know whether a source playlist is already imported (by source id or url), and an "update this playlist" call that adds only the new songs.
- **#7 Duplicates:** a call that says which of a list of songs are already in a playlist.
- **#9 Covers:** a playlist's cover from its songs (a 2×2 grid or the first song's art) when it has no cover of its own. Fill the 7 search albums that have no cover link. The mini player track always has real art when it exists.
- **#10 Switch source:** give each source version a real label (plugin name plus quality, length or channel, such as "Serene DLP · Official audio · 4:41") and say which one is playing. Coordinate with Source maker if the plugin needs to return more detail.
- **#11** Confirm the live-lyrics duration check on the phone.
- **#15** Provider priority must change which source plays.
- **#16** Smart radio switch: make sure the core reads it.
- **#17** Storage limit: 4.1 vs 4.3 GB. Find the rounding or units bug (GiB vs GB).
- **#24–#26 Clean-up:** delete `app/lib/core/debug/player_test_screen.dart` once nothing links to it, plus the leftovers. For #26, write a `CONTRACT-CHANGES.md` entry; don't edit the frozen `Cargo.toml`s.

### Design system
- **#1 Start-up, design side:** the bloom must start at once on launch, not after 8–9 s.
  - Show the native splash, then hand over to the bloom as soon as Flutter draws its first frame, and do the heavy start-up behind the animation.
  - Work with Core and data, and with `app/lib/main.dart` (one-line changes are allowed, but report them).
  - Target: petals moving within about 1 s of the tap on a profile build.
- **#8** CoverArt: the "New playlist" plus icon must not sit behind a painted disc.
- **#12 Visuals that react to the music:** a gentle reactive glow or ambience for Now Playing and Calm, driven by real audio level if the player gives one, otherwise by the beat or position. Keep it calm. Offer it to Playing.
- **#21** PageHeader back button at least 48 dp touch area, with the drawn size unchanged. Help Settings with the edge-filling pills.
- **Home polish (with Browse):** the user says Home looks bland. Propose and build richer pieces in the design language (`design/DESIGN.md`):
  - cover-tinted depth
  - a stronger hero for Made for you
  - a "Jump back in" grid
  - subtle motion
  
  Browse places them on Home.

### Browse (owns `browse/**`, `shell/**`, `extras/**`)
- **#2 Search speed:** results take 28–38 s to show, while the core answers in under 1 s.
  - Find what blocks: a list that isn't lazy, building every row, image decode, a rebuild loop, or waiting for every plugin before showing anything.
  - Show results as they arrive.
  - Fix the keyboard reopening when you go back to the Search tab.
- **#4** Mark what's playing in Library: an accent title and a playing icon, plus the current song row inside that playlist.
- **#5** Import progress bar: make it smooth and even (import is in `extras`).
- **#6 and #7** Screens for "Imported / Update" and the duplicate song warning, using Core's new calls.
- **#9** Use playlist covers from their songs wherever playlists show.
- **#18–#20**
  - the greeting after midnight
  - 4 album circles in Search
  - spacing above Related artists
- **Home polish:** make Home less bland with the design chat's new pieces. Keep it calm and on-brand, then side-by-side it with board 05 and with the earlier Home.

### Playing
- **#9** The mini player, the alarm cover and the cover flight start must use real covers.
- **#10** Switch source screen: show the new labels and tick the version that's playing.
- **#11** Check Terrapin Station lyrics after Core's fix.
- **#12** Use the design chat's reactive ambience on Now Playing and Calm.
- **Frame time:** keep every animation (ring, lyrics glide, Calm blobs, cover flight) at 60 fps on a profile build.

### Settings and you
- **#13** The expired-link message on a cold start: take the pending result when the Profile tab becomes visible.
- **#16** The smart radio switch on the Settings side, if one is needed.
- **#17** Show the storage limit correctly.
- **#21** Bigger touch areas for the Downloads sort/select pills and the alarm day circles, with no change to the layout.

### Source maker
- **#10** If needed, have Serene DLP return the label details Core asks for, such as official audio or video, channel and length. Publish as before.

### Final check (last in the phone queue)
**App analysis.** Run it once all the chats above have reported. Write the result to `plans/analysis-2026-12-08.md`.
- **Builds:** a debug build for behaviour, and a profile build for timing (`flutter build apk --profile`, or `flutter run --profile` with DevTools if possible).
- **Start-up:** cold and warm start (`am start -W`), and the time to the first bloom frame and to Home.
- **Frame time:** per screen and animation, use `adb shell dumpsys gfxinfo <package> framestats`, or Flutter's frame timings in the profile build. Cover:
  - Home scroll
  - Search typing and results
  - Library and long playlist scroll
  - Now Playing ring drag
  - lyrics glide
  - Calm
  - the cover flight
  - the nav pill
  - the launch bloom
  - import progress

  Report the median and p90/p99 frame build and raster times, and the janky frame %.
- **Animations:** check each one against the design and concept videos for smoothness, timing and easing.
- **Speed:** time song start, search, opening an artist, album and playlist, and Home load.
- **Memory:** read `dumpsys meminfo` after 10 minutes of use.
- **The verdict:** a list of what's slow or janky, worst first, and which chat owns each.

The main chat then sends those items back to their owners, and the loop repeats until the checks pass.
