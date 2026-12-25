# Changelog

All notable changes to PrePro are recorded here. Versions follow the release ladder in `docs/PLAN.md` §12.

## [Unreleased]

## [0.14.0] — 2026-12-25

### Added
- iPhone: type a note on the reel where it's paused ("faster", "let it breathe", "no music", "music quieter",
  "change song", "another cover", "cut this", "big text: …"). PrePro answers in a line and cuts the reel again, as
  the desktop does; delete the note to take its change out. Works offline. On an iPhone with Apple Intelligence, a
  note the rules don't understand ("make the beach bit snappier") is rewritten by Apple's on-device model as one
  they do, and the answer says how it was read; only the note's words go to the model, on the phone.
- iPhone: turning a left-out moment back on in a video reel puts it where it happened in the day, on the beat.
- iPhone: smooth preview. While you look at the cut, PrePro makes a small copy of the reel in the background with
  the same renderer as the export; once it's ready, playback runs from it, so it never stutters and is exactly what
  the video will be. Until then (and while paused or scrubbing) the frames are drawn live as before.
- Desktop: iPhone HEIC photos work. Their time and place are read from the photo, they stand upright (turned once,
  not twice), and the installer's ffmpeg decodes them. No new library: the usual one bundles a GPL encoder. With an
  older system ffmpeg, the photo is still listed and the warning says it needs ffmpeg 7.1 or newer.
- Review over Wi-Fi: any phone (Android too) can type notes on the cut, where the video is paused. The PC answers
  with its rules (nothing goes to an AI from the phone) and cuts again; delete a note to take its change out.

### Fixed
- Action moments are steady: the motion curve is smoothed over neighbouring frames and a burst's flat top counts
  as one moment, at its middle. With one grey level of noise (what separates the phone's video decoder from ffmpeg's)
  the moments moved on 4 of 32 test clips; now on none. Two fake moments in pans (a plain wall, a city) are gone, and
  the jump clip's moment is the middle of its burst, not its first frame.
- A jump is held at its top. Motion is fastest at take-off and landing, so the strongest motion was the wrong moment:
  when the subject climbs and falls in an arc (still camera), the top of the arc is the moment, and the cut and any
  slow-mo sit around it. In the sample day the beach jump now shows the ball in the air, not on the sand.
- Review over Wi-Fi: the status line had no background and sat over the list, unreadable; any file path in a reply
  now reaches the phone as the file's name only.

- Typed notes now say what really happens on a cut on the beat (a photo reel, a day in my life, your words on video).
  "Faster" and "let it breathe" change how many beats a shot holds, so it still lands on the beat; they used to reply
  "Shortened this shot by 40 %" while the shot stayed the same length. A photo with words on it says it stays until
  they can be read, a clip that can't be held longer says so (instead of ending off the beat), slow-mo on a photo says
  it needs video, "different cover" picks another cover, and "cut this" on the closing loop takes the loop out
  instead of calling it the hook.

## [0.13.0] — 2026-12-22
### Added
- **iPhone: reels from videos.** Pick the clips of a day (and a song) and the phone cuts a *day in my life* in the
  order it happened, on the beat, with the clips' own sound under the song; type lines and they go on your clips as
  *your words on video*. The phone offers the same cuts as the desktop, with the same lengths, openings and outline,
  and the video it makes has the frames ffmpeg would pick. "Try it with sample clips" shows it without your library.
- **Review a cut on your phone over Wi-Fi (any phone or tablet, no app needed).** In the review screen, *Review on
  phone* shows a QR code; scan it on the same Wi-Fi to watch the cut's latest render and turn its decisions on and
  off, while your PC cuts again. It's off until you share a cut, listens only on your home network's private address,
  pairs each phone with a one-time code (five wrong codes end it), shows that one cut and nothing else (clips by
  file name, never your folders), and stops when you stop it, quit, or leave it unused for 30 minutes.
- **Drop your shoot on PrePro.** Drag the shoot folder (or any clip from it) onto the start screen and the first cut
  starts; no path to paste.
- **Try a sample first.** On the first start, *Try a sample shoot first* makes a day of photos and a song on your PC
  and cuts it: a finished, rendered reel with its exports in under 30 seconds, before your own footage goes in.
- **Keyboard shortcuts in Review**, as in an editing app: Space or K plays, ←/→ or J/L step a frame (Shift: a
  second), ↑/↓ move through the decisions, A keeps the selected one and X rejects it. Press ? (or ⌨) to see them.
  The selection now stays on the same decision when a change re-makes the cut.
- **Lighter-PC mode** (Settings → Rendering): one job at a time, 360p previews and a below-normal priority, so a
  laptop stays usable while PrePro works. It turns on by itself on a PC with under 8 GB of memory or 4 cores or
  fewer; your cuts and final exports are exactly the same either way.

### Fixed
- **A video clip cropped to vertical is framed to the pixel the render uses.** The preview model of a still crop or a
  camera pan put the window a pixel off where ffmpeg's crop really puts it (it rounds to the nearest pixel, then to an
  even one in 4:2:0 video). The render was right; the phone, which draws that model, now shows exactly the same
  frames.
- **A music decision says where the song starts once**, not twice ("starts at 14.4s, the drop; starts at 14.4s …").
- **iPhone: a clip's brightness matches the desktop's.** Untagged clips were read with older (BT.601) colours, which
  shifted saturated colours by a few levels; every test clip now matches the desktop render within 0.4 levels.
- **iPhone: iPad.** The app runs on iPad in every orientation, with the reel beside its decisions and keyboard keys
  (Space plays, ← → step, ⌘E makes the video); exports keep going for a while if you switch apps; a light tap on
  each decision you change.

## [0.12.5] — 2026-12-22
### Fixed
- **Pans are read as pans, at the speeds people really pan.** A phone pan moves the picture a fifth to half of its
  width a second, more than the motion tracker followed between two analysis frames. Such pans were read as shaky
  handheld shots (losing quality, so good pans were left out) or as still shots (so the edit could punch into them);
  16 of 28 test pans were misread. The camera's motion is now found by matching the whole picture first, and the
  tracker refines from there: every test pan up to half the width a second reads as a pan, with no shake. Real shake
  is still caught, also during a pan. Footage whose analysed frames are unevenly spaced (4 a second from 30 fps) no
  longer looks jittery, and a whip at the end of a shot (now detected where it was missed) counts as a transition,
  not shake. When a pan crosses a plain wall, where any shift matches about as well, the camera keeps the speed it
  had a moment before, as a real tracker would, instead of seeming to jolt.
- **Action moments are real moments.** A clip's "action peaks" decide which shot answers "the jump" or "slow-mo" in a
  brief, which shot opens the reel, and where a speed ramp or punch-in centres. Before, pans, tilts, push-ins, shaky
  handheld shots and even a still sunset could get one from noise: optical flow in a flat picture, a pan's steady
  motion, or the strongest of near-equal moments. Now a peak needs part of the picture to visibly change; while the
  camera itself moves it must be a short burst above the moments around it; and sustained action without a standout
  moment counts only with a still camera. Real action (a subject jumping in a still shot) is found as before.
  A clip's two peaks are now two different moments, at least a second apart, never one jump listed twice.
- **Push-ins zoom about their subject.** A slow push-in or pull-out on a clip is meant to close in on (or open out
  from) its subject. ffmpeg's crop reads its input's size only once, so as the picture grew, the crop stayed where it
  started: push-ins slid diagonally towards the top-left (about 47 pixels of the finished frame over a typical clip)
  and pull-outs were clipped at the frame's edge. The widest window is now cropped once and scaled frame by frame, and
  the frame is cut from the middle of that, so the move stays on its subject, in single-pixel steps.
- **Reframing a moving subject is one smooth pan, like a camera operator's.** When a wide clip is shown in a tall
  frame, the frame follows its subject. It used to hold, then jump to catch up in a fixed 0.7 s, hold again and jump
  again, and a jump near the end of a clip was crushed into whatever time was left, a lurch of up to 1,700 pixels a
  second. Now a virtual camera holds while the subject stays near the middle, then follows: gathering speed and
  settling, never faster than 0.9 frame-widths a second, aiming where the subject is going so it has room ahead of it.
  A clip that ends mid-move simply cuts on the move.

## [0.12.4] — 2026-12-18
### Fixed
- **Words on your videos are drawn in Montserrat on every PC.** The bundled Montserrat was a variable font whose
  default style is Thin, so the subtitle renderer (libass) never found a "Montserrat" to match the photo, stamp,
  caption and small styles. It quietly used another font instead: Inter Bold on Linux, and whatever the PC had
  elsewhere. Static Montserrat Regular and Bold now ship instead. Text in those styles is the intended Montserrat,
  the same everywhere, and a little smaller than the Inter fallback was. Line breaks are measured with the real widths,
  so a line like "3 days, 1 backpack, zero plans" now fits on one line, as it really does.
- **A "day in my life" with no song in the music folder no longer crashes.** It is cut on a steady beat, with a note
  on the kind of song that would carry it.
### Added
- **Licence:** PrePro is proprietary, all rights reserved (`LICENSE`).

## [0.12.3] — 2026-11-07
### Fixed
- **v0.12.2's changes reach Windows.** v0.12.2 published only its Linux builds. While its Windows installer was
  building, gyan.dev (where the Windows build gets ffmpeg) answered "503 Service Unavailable" for the ffmpeg checksum,
  and the build rightly refused an ffmpeg it couldn't verify. That left Windows update checks finding no update file.
  The Windows build now falls back to a second source, as the Linux build already did: BtbN's static build on GitHub,
  checked against its published checksum.

## [0.12.2] — 2026-11-07
### Fixed
- **"Change the song" on a photo reel, a day in my life or your words on video.** It used to keep two things from the
  old song:
  - **where the cut started in it** (the old song's drop, 14.4 s in, say), so the new song could start mid-phrase, or
    run out and restart from its top in the middle of the reel;
  - **how many beats each picture held,** chosen for the old tempo, so on a much faster song the reel suddenly cut
    much quicker.

  Now the cut is rebuilt on the new song, as if your brief had named it:
  - it starts on the new song's own strongest part (its drop or chorus);
  - every photo or moment is re-planned on its beats for its tempo;
  - your lines land on its grid.

  Your other review choices stay, and "change the song" again walks back to the one you had.
- **A cut on the beat never outlasts its song.** A song shorter than the cut used to run out and start again from the
  top, halfway through the day. Now:
  - each format first looks for a start in the song that carries the whole cut;
  - when no start can, a day in my life (or a photo reel) ends with the song; the best moment of each stretch of the
    day stays, and the rest wait in the review;
  - your words on video keep every line and start where the most song is left.
- **The cover's "where and when" is readable on a fast song.** On a 144 BPM song the cover lasted 1.7 s, too short to
  read "Calangute · Oct 2026". Any words on a photo now hold it until they can be read, after review changes too.

### Changed
- **"Another song" plays the songs you haven't heard yet first,** then goes back to the one you had. It used to
  bounce between the last two.

## [0.12.1] — 2026-11-07
### Fixed
- **Gemini sign-in failed with "This client is no longer supported for Gemini Code Assist for individuals".** Google
  stopped serving Gemini CLI to personal Google accounts (free, Google AI Pro, Ultra) on 18 June 2026. PrePro's Gemini
  option now goes through Google's replacement, the **Antigravity CLI** (`agy`):
  - Install runs Google's own installer, so Node.js is no longer needed.
  - Sign in once with your Google account; free, AI Pro and Ultra accounts all work.
  - PrePro then runs `agy` headless: your prompt goes in on stdin with no length limit, and the answer is checked
    against the expected shape.
  - It runs in an empty folder and nothing is pre-approved, so it can't touch your files.
  - Google doesn't document a way to pass pictures to it yet, so the Gemini editor works from shot descriptions and
    skips the thumbnail pass.
- **If you had set up Gemini before, PrePro moves you over on its own.** Your saved Gemini choice switches to
  Antigravity, and the old Gemini CLI error leaves the card. A Gemini CLI that's still installed explains Google's
  change in plain words instead of showing the raw error.

### Added
- **"Signed in as …" on each AI plan card,** and next to "Your plan" in the sidebar. PrePro asks each tool's own status
  command, never a login file:
  - Claude Code gives the email and the plan (Claude Pro or Max).
  - Codex only says "signed in with ChatGPT".
  - Antigravity shows the email when its status command reports one.
  - When a tool says it isn't signed in, the card says so and Sign in becomes the main button.

### Changed
- **A failing AI account is never offered at the top.** An account whose last test failed, or that isn't signed in:
  - leaves the "Who edits" picker, unless it's your current editor, which stays visible, marked "Not working — fix it
    below";
  - drops to the end of its section. The order is working, then not tried, then not set up, then failing.

## [0.12.0] — 2026-11-06
### Added — your words on video
- **POV / text on video.** Write your lines in the brief (a `Text:` block, "pov: …" lines or lines in quotes) and give
  PrePro a handful of clips and a song. You get a Reel where:
  - your first line opens on your most striking clip, from the first frame (the hook);
  - every next line arrives with a cut on the song's beat and stays up until it can be read. A long line runs over
    two clips, and the cut changes under it on the beat;
  - your words appear exactly as you wrote them, one line at a time, centred and moved clear of faces;
  - the last line holds a little longer, and the song plays through to the end.
  When the shoot is a whole day, the day-in-my-life cut stays first and your lines go on it; photos still get the
  photo reel.

### Changed
- The critic's "cut on the beat" check carries the song's grid on past the last beat it could hear (a quiet outro),
  like the compiler does, so cuts there no longer count as off the beat.

### Fixed
- A clip that carries only its local creation time (no UTC `creation_time`, as ffmpeg 9 writes it) counted as having
  no time when looking for retakes, so the same room in the morning and at night was dropped as a duplicate. Retakes,
  "bring it back" and the footage list's "taken" time now all read the creator's own clock (the list showed UTC
  for Android videos).

## [0.11.0] — 2026-11-06 (not published on its own; shipped in 0.12.0)
### Added — Day in my life
- **A new format for a day of phone clips.** When a shoot holds five or more clips from one day, spread over three
  hours or more and mostly without talking, PrePro cuts a **Day in my life** Reel (9:16):
  - **In the order it happened**, by each clip's own capture time, not by file name.
  - **On the beat of a light song.** Every moment lasts a whole number of beats (about a second and a half), and the
    first and last moments of the day hold longer. The song plays through without a loop seam. Hype and epic
    tracks are avoided.
  - **Spread over the day.** When the day doesn't fit, the best moment of each stretch of it stays in, so the
    morning doesn't eat the video. Everything left out says why and can be brought back.
  - **"a day in my life" on the first frame** (or your own first line from the brief).
  - **Small time stamps** ("6:42 am") where the day starts, whenever it moves on (a new part of the day, or 40
    minutes later) and where it ends. They are never on every clip and never closer than three seconds. One
    decision in the review turns them all off.
  - **The sounds of the day** (a pan, typing, waves, friends laughing) stay under the song.
- **Your own clock.** "6:42 am" is the time your phone showed. It comes from an iPhone video's local creation date, a
  photo's EXIF time and offset, or for Android's UTC-only videos, the zone the shoot's other files state (else this
  computer's). Shooting days run 4 am to 4 am, so the 1 am ride home belongs to the night before (this also fixes
  "Day 1 / Day 2" cards).

### Changed
- **With an AI editor connected, photo reels and days stay on the beat.** The AI used to reorder their moments "for
  causality" and replace the song cue, which took every cut off the beat and a day out of order. These formats now
  keep the rules engine's layout, and the AI still helps with directions and shot descriptions.
- **Look-alike shots are retakes only when shot within half an hour.** Your room at 6:42 am and again at 11:05 pm
  are two moments of the day, not a duplicate (re-checked without re-analysing your footage).
- A genre can set its own song tempo range (a day: 80–125 BPM).
- The music decision in the review says what the song does in plain words ("up front", "under the talking"), not
  the internal "as front / as bed".

### Fixed
- The "music under the voice" check counted natural sound (steps, waves) as a voice, so a wordless cut with its
  sounds kept was flagged.
- In the review, a moment brought back into a day goes where it happened, and every cut stays on the beat.

## [0.10.1] — 2026-11-06
### Changed
- **The real logos of Claude, ChatGPT, Gemini and the other AI services** in Settings → AI editor (each account,
  the "Who edits" picker) and in the sidebar, where you can see at a glance who edits your cuts. They replace the
  letter tiles. Logos that are a single colour follow light and dark mode; Claude and Gemini keep their own colours.
  The logo files are LobeHub lobe-icons (MIT, licence shipped with the app); the logos are their owners' trademarks,
  shown only to name the service (Settings → About says so).
- The installed tool's version reads cleanly ("Through Claude Code 2.1.318", not "2.1.318 (Claude Code)") and no
  longer disappears from the card after you click something.
- In a narrow window the sidebar's AI chip is just the logo, with its status dot as a badge, and Settings and the
  theme button stack instead of squeezing into one row.

## [0.10.0] — 2026-11-06
### Added — the autonomous pre-editor
- **One click from a shoot folder to a finished, exported cut.** Paste or choose a folder and press **Make my first
  cut**. PrePro watches and listens to every clip, finds the story (the best direction for this footage), edits,
  renders, and prepares the exports: the Premiere / Resolve timeline, OTIO, captions and the edit report. Then the
  review opens on its own with the video playing. Opening a new shoot starts it straight away (Settings → General
  can turn that off). The brief, directions and style are now refinements, not steps you must take first.
- **Progress that always shows it's working.** A card names the task and what it's doing in plain words ("Finding
  the beat in warm_acoustic_92.wav", "Cutting piece 3 of 9", "Mixing the sound"). It shows a stepper for the one-click
  cut (watching → story → edit → render → exports), elapsed time and an estimate of time left. The bar keeps moving;
  if a step is slow to report, a glow sweeps the track with "Still working". The engine now reports steps inside a
  song's analysis, the edit and the render, so the bar no longer sits still for long stretches or jumps backwards.
- **Stop** any running task; nothing you had before is changed.

### Added — AI editor and accounts
- **Connect the AI you already pay for**, in Settings → AI editor:
  - **Claude Pro or Max** (through Claude Code), **ChatGPT Plus or Pro** (through the Codex CLI), and **Gemini**
    (Google AI Pro or a Google account, through the Gemini CLI, which is new).
  - Install and sign-in open a terminal window running the provider's own command, shown in the app with a Copy
    button. Your logins stay with the provider.
  - Installed CLIs are found where their installers put them, even when they aren't on PATH.
- **Bring your own API key** for Anthropic, OpenAI, Google Gemini, xAI and OpenRouter. Keys go to your computer's
  keychain and are never shown again (only "•••• last 4"). Each key has a model field, a **Test** button and Remove.
- **One AI editor.** Whatever you connect becomes the AI editor, and every editing task uses it. Before, connecting
  did nothing until seven per-task dropdowns were changed by hand. Per-task routing is still there under Advanced.
  The sidebar always shows who edits.
- With nothing connected, PrePro still edits on its own with its free, offline rules engine.

### Added — a redesigned app
- A desktop-style app with a sidebar: your shoots, the shoot you're in, the AI editor's status, updates and
  Settings.
- **Settings window:** General, AI editor, Privacy, Speech recognition, Rendering (GPU/CPU encoder, with the times
  measured on your PC), Updates and About.
- **Light, dark, or match my computer.** The desktop window's own title bar follows too.
- A new home page with recent shoots shown as cover images, the Inter typeface, and a consistent design system:
  buttons, inputs, segmented controls, switches, cards and skeleton loading states.

### Fixed
- **One person who moves around was read as two people.** A vlogger leaning or walking between two spots got two
  "seats", so their retakes were treated as a conversation and kept, and a vertical cut could jump between the two
  spots. A second seat now needs two faces on screen at the same time. (Analysis version 13: shoots are re-analysed
  once.)
- **Deleting `.prepro/analysis` crashed the next analysis** (FileNotFoundError on its cache). It is rebuilt now.

## [0.9.1] — 2026-11-06
### Added — app updates
- **The desktop app updates itself, on your terms.** A new **Updates** button in the top bar shows your version,
  what's new, and a three-way setting:
  - **Automatic:** checks once a day and downloads in the background. It installs only when you click "Restart to
    update" or next close PrePro, so it never interrupts a render.
  - **Tell me** (the default): checks once a day and shows what's new. Downloading and installing are your call.
  - **Off:** never asks the internet. "Check now" still works by hand.
- Checking only asks GitHub which version is latest; no footage, file names or projects are sent.
- The Windows installer and the Linux AppImage can install updates themselves; the `.deb` opens the download page.
- Releases now carry the update files (`latest.yml`, `latest-linux.yml`), and the desktop build fails without
  them.
- Note: v0.9.0 and earlier don't have the updater, so the version that adds it is installed by hand once.

## [0.9.0] — 2026-11-06
### Added — photo reels
- **A folder of photos and a song becomes a photo-dump Reel.** It's cut on the song's beat, about 1.2 s a photo,
  from the start of the song's chorus or drop (found from its bar lines). Photos play in the order they were taken
  (EXIF capture time, not file name). The cover goes first: a striking photo of a person that fills the 9:16 frame.
  The Reel ends back on the cover, continuing the cover's own move, so it replays without a seam. With no words of
  yours, the cover gets where and when from the photos ("Calangute · Oct 2026").
- **One photo, a few lines and a song.** Put your lines in the brief under `Text:` (one per line; a "POV: …" line
  or a line in quotes counts too). Your first line is on screen from the first frame, since it's the hook. Each next
  line arrives on the beat and stays up long enough to read; the last one holds to the end. They appear word for
  word, and brief compliance checks that.
- **Photos are read like a phone's camera roll.** Sideways-stored photos are turned upright from EXIF, capture times
  keep their time zone, and the place comes from GPS. Burst duplicates, blurry photos and dark photos are left out
  (you can bring any back). A photo is judged by its sharpest part, so a portrait-mode photo with a soft background
  is not "blurry".
- **Photos move like a camera.** A slow push-in, a pull-out, or a drift onto the subject, at about 6% of the frame a
  second. Frames are drawn at sub-pixel precision, so the motion glides instead of stepping a pixel at a time.
- **Nobody is cut out of a group photo.** When the faces won't all fit a 9:16 crop (or the photo is a panorama), it's
  shown whole, like a print, on a soft wash of its own colours. Such a photo is never picked as the cover.
- **Words on photos have their own look.** A clean sans with a soft shadow; lines are broken by measured width, never
  ending on "the" or "a". Text goes where the face isn't (above the head or below the chin, inside the platform's
  safe area), and is set a little smaller when a close-up leaves little room.
- **Every photo-reel decision can be undone in the review app.** Each photo left out says why (a burst shot, blurry,
  dark, or to keep the reel tight) and can be brought back; it returns in the order it was taken. Rejecting the
  cover opens on the next most striking photo, with the loop following it. The loop ending, the photos' motion,
  the title and your lines can each be turned off. However the reel changes, every photo still holds whole beats of
  the song, your lines move with their photos, and the last photo still holds longest.
- Photo cards on the Footage page show portrait/landscape and the time taken, instead of "0.0 s · 25 fps".
### Fixed — the desktop app
- **v0.8.0's desktop app could not start on Windows** ("engine exited during start-up", `UnicodeEncodeError … '→'`).
  The app reads the engine's output through a pipe, and Windows encodes piped output in the system code page
  (cp1252), which has no "→"; the engine died printing its first line. Output now goes out as UTF-8 to pipes and
  files, and a character a console can't show is replaced instead of crashing. `prepro --help` had the same crash.
  A test now starts the engine exactly that way, and the desktop build starts the frozen engine's `ui` before
  packaging, so a build like this can't ship again.

### Fixed — every video
- **Bar lines were two beats off** in songs whose kick plays beats 1 and 3. Downbeats now come from chord changes as
  well as the kick; all fixture songs but one (half-time drum'n'bass, a beat-tracking limit) now get every bar line
  right.
- **Cuts drifted off the beat over a long cut.** Each piece was rounded to whole frames on its own; frame counts now
  come from the rounded cut points.
- **True peak.** The limiter now measures peaks between samples too, so -1 dBTP holds. When limiting costs loudness
  (a dense music-only mix), the level is topped up, by at most 3 dB. A music-only Reel had measured -15.2 LUFS with a
  -0.1 dBTP peak; it now measures -14.3 LUFS and -1.3 dBTP.
- **A zoom that pulled out crashed the render** (ffmpeg scaled the picture under its own crop window).

### Added — gaming Shorts
- **The webcam in a stream is found.** A streamer's picture-in-picture is located from a steady face in a corner and
  the border that stays put around it (checked per colour channel, and at higher resolution than the rest of the
  analysis, because a webcam face is small). On the test streams, with a drawn face and with a real one, it lands
  within 3 px of the true box.
- **Vertical gaming Shorts are offered next to the YouTube cut.** When there is a webcam they are stacked: the
  webcam on top at its own shape, the game below. Hook text and titles sit under the webcam, never over the face.
  Rejecting the layout gives one plain 9:16 crop.
- **The webcam gets big on the biggest win** (half the frame in a Short; a picture-in-picture twice the size on
  YouTube). It happens once per video, and as a decision you can reject.
- **Fails get their meme.** A death ("Noooo! How did he even hit that?") stays its own beat and is followed by a
  fail meme from your folder. It never opens the video and never gets a hype callout.
- Timeline items can be placed in a panel of the frame (`place`), which is how layouts render.
### Fixed
- **GIF memes failed to render.** Every image was opened with `-loop 1`, which GIFs don't accept; they now loop with
  `-stream_loop`.
- **A callout and the caption drew the same words on top of each other** ("DCDOUBLE KILL!LL!"). The callout now
  replaces the captions while it is on screen, and any other bottom text stacks above a caption.
- **"REPLAY"** is a corner tag like a broadcast replay; it was tiny centred text.
- **On-screen text that only repeats the captioned words is dropped** ("DOUBLE KILL! LET'S" over "DOUBLE KILL!"),
  and a reaction is shown whole, never as a dangling "LET'S".

## [0.8.0] — 2026-11-05
### Added — podcast and interview two-shots
- **Who is talking.** In a shot with two or more people sitting still (one wide camera on a podcast), PrePro finds
  each person's seat. It then works out who says each line from whose mouth moves, with nodding and bobbing
  subtracted. Unclear lines get no speaker rather than a guess. 11/11 lines right on the two-person test podcast.
- **9:16 Shorts from a two-shot follow the conversation:**
  - The frame is on whoever is talking, and the cut lands at the end of a line.
  - A quick "yeah" doesn't trigger a cut.
  - An exclamation ("Eleven times!") gets a short reaction shot.
  - The frame never sits on the empty gap between the people.
  - Each cut is a decision with its reason. Reject it and the frame stays on who was on screen.
- **Conversations are cut in the order they were said:**
  - one stretch, opening on a line that stands on its own (never on a reply)
  - every answer stays with its question
  - it ends on a landing, not on a hanging question
- **Faster renders with your GPU when it helps.** NVIDIA NVENC, Intel Quick Sync and AMD AMF are used only when a
  one-time test on your PC shows they are clearly faster than the CPU; otherwise the CPU is used. If the GPU fails
  mid-render, the CPU finishes the job. `prepro doctor` shows the choice and the measured times.
- Review app: a "framing" filter for the speaker cuts.
### Fixed
- **Captions hopped above and below the face** from cut to cut. Placement looked at the biggest face anywhere in the
  source, often the person not on screen, and ignored the crop and punch-ins. Now it uses the face actually on
  screen, keeps one position for the whole video, and moves a caption only where it would cover the mouth.
- **A reply that echoes the other person** ("…one video I almost did not upload." → "Wait, you almost did not upload
  it?") was treated as a retake of the same line, and the setup was cut.
- **A greeting sentence took its whole line with it.** "Welcome back. Today I have a creator who…" was cut entirely;
  now only "Welcome back." goes. "Thanks for having me" counts as a greeting.
- **Seat detection is not limited to the faces the detector finds easily.** In our test podcast it found the
  darker-skinned guest in far fewer frames, so seats now use lower-confidence detections at a consistent position.
- **On-screen hook text could garble the line it came from.** "It started with one video I almost did not upload"
  became "Started with 1 video almost did?!": it was cut at 6 words mid-phrase and lost the "not" that carried the
  meaning. Now:
  - a phrase never ends on a word like "did", "with" or "every", and is never cut just before a "not"
  - it keeps the number and runs to the clause's end ("Zero to 1M subscribers in 1 year?!")
  - "did not" becomes "didn't"
  - the text stays up long enough to read
  - in a conversation it teases the line that actually opens the cut
- **GPU renders without overlays weren't exactly constant frame rate.** NVENC pieces end a timestamp tick short, and
  joining them by stream copy carried that into the file (30.0006 fps), which phone editors reject. GPU pieces are
  now joined with one more GPU encode.
- Test fixture: the gaming facecam placeholder was drawn top-left instead of top-right.

## [0.7.0] — 2026-11-04
### Added — gaming pack
- **Impact detection** (`analyze/sound.impacts`): explosions, shots and hits.
  - **Booms:** a third or more of the energy under 60 Hz. **Shots:** noise-like with a jump of 15 dB or more.
  - Voices never qualify; they have no sub-bass, and breathy consonants at word starts are ignored.
  - Gameplay fixture: exactly the 3 planted explosions. Talking, podcast and comedy clips: zero.
- **Highlights** = impact + the streamer's reaction ("Double kill! Let's go!"). A big reaction alone or an impact
  alone counts less.
- **Gaming cut:**
  - a cold open on the best play
  - every play with a 3 s build-up into it, at full volume and captioned
  - dead gameplay in between is cut
  - a 0.5× slow-mo replay of the best play, labelled REPLAY
  - the last play is always kept as the payoff
  - a callout in the streamer's own words ("DOUBLE KILL!")
  - "open on the best play" offered as the top hook
- **Length.** A gaming cut's length now comes from its plays, not its talk.
### Fixed
- **Dull-stretch fixes sped up a gameplay cold open,** silently. Speed-ups now only apply to wordless B-roll, and
  moving content (gameplay, pans, action) is no longer treated as a dead zone.
- **The cringe guard** no longer flags a cold-open preview or the cuts between plays in screen recordings.
### Fixed — Windows (first full run on a Windows PC, with espeak-ng; Windows CI had skipped most tests)
- **The offline speech recogniser never worked on Windows with Python 3.12.** pocketsphinx 5.1.x has no Windows
  wheel for 3.12, so it was compiled on install; a MinGW build can't load (`libgcc_s_seh-1.dll`). It is pinned
  below 5.1 (5.0.4 has wheels for 3.11–3.13 on every platform).
- **Speech that couldn't be recognised was silent.** The clip got an empty transcript and the cut was made blind.
  Now it is a project warning with the fix (download a speech model), and those clips are transcribed again as soon
  as Whisper is there. `prepro doctor` says "won't load" (with the error) instead of "not installed".
- **Whisper on a PC with an NVIDIA GPU but no CUDA libraries** (most gaming PCs) chose the GPU, failed, and dropped
  to the rough recogniser without a word. "Auto" now uses the GPU only when CUDA 12's cuBLAS and cuDNN 9 load,
  finishes on the CPU if the GPU fails on first use, and the transcript and `prepro doctor` say which ran and why.
- **Claude Code / Codex connectors:**
  - npm installs them as `.cmd` shims, and cmd.exe mangled the JSON schema we pass. A shim is now resolved to
    the program it launches.
  - The system prompt goes through `--system-prompt-file`, because Windows caps command lines.
  - Prompts and replies travel as UTF-8 bytes: Windows pipes default to cp1252 and CRLF, which broke ₹, “quotes”
    and Hindi.
  - The install hint now points to the native Claude Code installer (`winget install Anthropic.ClaudeCode`).
- **Desktop release (Linux):** v0.6.0 shipped without the AppImage/.deb because one ffmpeg download from
  johnvansickle.com failed. It now retries, and falls back to BtbN's static build, checked against its sha256.
- **Tests on Windows:**
  - TTS lines go to espeak-ng as a UTF-8 file. Devanagari passed as an argument became "????", so the Hindi
    fixture lines were 0.3 s of noise.
  - The CLI stubs run through an interpreter on every OS.
  - Exported `file://` URLs are read back with `url2pathname`.
  - Shoots built with real media are cached apart from fully drawn ones.
### Added
- `scripts/check_asr.py`: word error rate per speech backend on real speech with a known transcript.

## [0.6.0] — 2026-11-04
### Added — Editor's Craft v2 (what top editors do; every technique is a reasoned, rejectable decision)
- **Technique cards** (`knowledge/craft.yaml`): one card per technique with its trigger, recipe, "not when"
  guardrails, budget and source. The rules engine follows them, they go into the AI brain's system prompt, and the
  critic checks against them.
- **J/L split edits.** The voice starts under the previous shot (J) or runs on under the next picture (L) at
  talking ↔ B-roll and place changes.
  - Only the picture cut moves, so words are never clipped.
  - Amounts are set per genre; comedy and hype stay crisp.
  - Exported to every NLE as is.
- **Open loops.**
  - A 1–1.3 s flash-forward of the payoff right after the hook, with "later…" on screen.
  - It must be paid off later in the cut; the new `open_loop_unpaid` lint removes it otherwise.
  - Rejecting it keeps the payoff.
- **Re-hooks.** In long talks, at the start of a later part, the part's own number/question/"but" line goes on
  screen (with a soft riser). Shorts get one every 20–30 s after the first 30 s; long-form every 2–3 minutes. The
  text is readable and stays up long enough.
- **Dull stretches get fixed, not just flagged:**
  - talking: a same-place B-roll cutaway, else a punch-in on the strongest word
  - wordless B-roll: a gentle speed-up
  - aesthetic holds are left alone
- **Jump cuts on talking heads alternate framing (100 ↔ 112 %)** on every cut, based on the framing actually on
  screen. Reframes no longer count as zoom "effects", so the over-stimulation check stopped stripping them.
- **Comedy.**
  - Detected automatically: dialogue-led footage with short punchy lines and a meme/SFX kit.
  - Punchlines are the "!" line, the comeback and the short button line.
  - A beat before each punchline and a hold after it, and the pause is never played twice.
  - The meme from your folder that matches the line goes after it ("Emotional damage." → `emotional_damage_fail.mp4`).
  - The text hook teases the premise, never the punchline.
- **Montages:**
  - moments ordered for motion/colour flow, with the same angle never back to back
  - vertical cuts end on a fresh moment of the opening image, so Shorts loop seamlessly
- **Cringe guard** (`lint/ghinn.py`). A `no_cringe` score with every failed check named:
  - empty frames
  - a repeated moment
  - effects without a reason
  - effect density beyond the genre
  - music that stops dead
  - text too short to read
  - loudness jumps
  - jump cuts without reframing
  - memes in serious moments
- **Path previews.** "Show me each path" renders the first 6 s of every direction (360p, free, local) right in its
  card.
- Shot-size lint (`samesize`). New decision filters in the review app: open loop, split, timing, loop.
### Fixed
- **Style DNA** missed captions drawn over a dark shirt. An outlined-text detector fixes it; this was a CI-only
  case with the drawn presenter.
- **A test needing espeak-ng** wasn't marked; Windows CI failed on it.

## [0.5.0] — 2026-11-04
### Added
- **Packaging** (Export → "Packaging", Review → More → "Make thumbnails & titles", `--formats package`):
  - **Thumbnails.** Three thumbnail picks of different kinds: a big clear face, the peak action moment, a striking
    shot. Each has a text mock-up at 1280×720 or 1080×1920. The text is centred on the number ("₹5000 for 3
    days", "1M views phone camera?") and never ends on "your" or "the".
  - **Titles.** Up to 5 options, at most 70 characters, built from the hook's own promise:
    - natural rewrites: "The real reason …", "How I lost $10,000 …", "Stop making these 3 editing mistakes"
    - journey titles: "Calangute → Jaipur on ₹5,000?"
    - no "(watch till the end)" clickbait
  - **YouTube chapters.** First at 0:00, 3 or more, each at least 10 s; otherwise none, with the reason. A short
    intro folds into the first real chapter.
  - **Description and hashtags.**
  - All of it also appears in the editor brief and in `packaging/packaging.md`.
- **Style DNA** (`prepro style`, Brief step → "Style DNA"). Drop 1–5 videos you like into `style/`; they are
  measured locally and never edited or uploaded.
  - **What is measured:** cut rate, shot lengths, talking share, pause lengths, music share, on-screen text share
    and length.
  - **What it sets:** pace, B-roll shot length, how tightly speech is cut, captions, effects intensity and
    target length. The creator's own knobs and brief rules still win.
  - **Checked against references with known answers:**
    - a 0.6 s-shot montage measured 95 cuts/min against a true 95
    - a captioned talking head had text on screen 100 % of the time, against 0 % for the raw clip
- The scanner keeps `style/` / `references/` videos out of the footage.
- **Speech models.** Speech models can be downloaded with real progress: Brains & privacy → Speech recognition, or
  `prepro models --download small`.
  - Before this, a fresh install never used Whisper and silently fell back to PocketSphinx.
  - The Footage step now says when the rough recogniser was used.
  - Once Whisper is available, those transcripts are redone automatically; other clips stay cached.
  - Model names map correctly (`large-v3-turbo`).
- `words_to_digits` understands "a million" / "two billion" (→ 1M / 2B).
### Fixed
- **Real footage** (new `tests/e2e/test_realmedia.py`: Intel/OpenCV sample clips, JFK speech, Kevin MacLeod music):
  - **Montage reuse.** The montage gave up after one pass over its shots, producing a 3 s "film" from three long
    clips. Long shots now yield several distinct moments.
  - **Empty moments.** Montages could cut to an empty conveyor belt or an empty parking lot. Moments are now
    chosen by activity (tracked subject / action peak), start when the subject enters, and slow-mo lands only on
    the moment with the action.
  - **Repeated moment.** The same slow-mo moment was repeated 5×. Now there is one slow-mo per shot.
  - **Montage length** now follows the variety of angles (at most 3 moments per angle). There is a new
    "film more angles" gap when there are fewer than 6.
  - **Day numbering.** Days were counted as a date span ("3082 days"). They are now distinct shooting dates, and
    dead-clock timestamps are ignored. Cached analyses get only this cheap stage re-run (`CONTEXT_VERSION`).
- **CI collection had failed since M0.** The bare `pytest` script couldn't import `tests.conftest`; pytest now
  sets `pythonpath`. CI status is now checked from the public API every release.

## [0.4.0] — 2026-11-04
### Added
- **Desktop app** (`desktop/`): an Electron shell for Linux and Windows that runs the frozen engine on a free
  127.0.0.1 port and shows the review app in a sandboxed window.
  - Security: context isolation, no Node in the page, and a two-call bridge (native folder picker, "Show in
    folder"). External links open in the system browser.
  - Runs a single instance; the engine stops when the window closes.
- **Frozen engine** (`scripts/build_engine.py`): PyInstaller, one folder. It bundles fonts, knowledge files, the
  built UI and the OTIO adapters. ffmpeg comes from the system or from `engine/bin`; CI bundles
  checksum-verified static builds with their licence.
- **Packaging:** Linux AppImage + .deb, built here and checked. The Windows NSIS installer is built in GitHub
  Actions (`desktop.yml`), which `release.yml` calls for every new version and attaches to the GitHub
  Release.
- **Long → Shorts** (`prepro shorts`, "Shorts from long talks" in the Directions step). It finds self-contained
  20–60 s moments in long talking footage:
  - the first line has a number, question or claim, never "and so… like I said";
  - one idea, ending on its landing;
  - no overlap between Shorts.
  Each becomes a vertical, captioned cut that can be reviewed, revised and exported like any other. On a planted
  podcast fixture it found all three moments with exact boundaries and skipped the rambling.
- The frozen engine is about 100 MB smaller: a stub replaces PyAV (we hand Whisper decoded audio).
- `prepro doctor` now lists the available OTIO adapters.
- Desktop smoke test (`tests/desktop`): Electron + frozen engine under Xvfb. It checks the bridge, that no Node
  reaches the page, that the page is local-only, and that the engine stops on quit.
### Fixed
- **Kdenlive export in the frozen app.** It failed because OTIO loads plugin adapters from `.py` files by path;
  they are now shipped as source. Kdenlive export failures are now reported instead of silently skipped.
- **Kdenlive projects of vertical cuts** opened as 1920×1080 landscape (the adapter hard-codes it). The profile
  is now rewritten to the cut's real size and frame rate.
- **Duplicate OpenCV.** The unused `scenedetect` dependency pulled in a second OpenCV (`opencv-python` next to
  `opencv-python-headless`), which can break `cv2`. It is removed.

## [0.3.0] — 2026-11-04
### Added
- **Review app** (`prepro ui`): a React app served by a local FastAPI server on 127.0.0.1 only.
  - Steps: Footage (analysis progress, asset grid, search), Brief (live parse into rules), Directions
    (cards with hook thumbnails and shoot-next-time gaps), Review, Export.
  - Review step: player, timeline lanes, decision dots, retention heat strip, ✓/✕ on every decision, notes at
    the playhead, hook picker, knobs, scorecard, brief checklist, lint, music plan, paper edit.
- **Revise layer** (`prepro.revise`): every decision carries a stable key.
  - Accepting or rejecting a decision recompiles the cut in about a second with no AI call. Rejected
    decisions stay listed so they can be turned back on.
  - Timeline notes become edit ops from rules (English and Hinglish). Examples: "remove zoom",
    "big/small text: …", "meme here", "whoosh", "faster/slower", "cut this", "change song", "music
    quieter", "another hook", "keep the pauses".
  - Unclear notes go to an AI "revise" pass when one is connected; otherwise they are reported as not
    understood rather than guessed.
  - Notes that override the brief say so. Your choices survive a rebuild.
- Server security:
  - per-launch token
  - Host-header check against DNS rebinding
  - media served only from inside opened shoot folders (path traversal tested)
  - no CORS
- Retention heat strip (`timeline/attention.py`); `engine.directions()` (Director pass only); knob
  overrides on `build`.
- Hook and direction explanations in plain words ("open on the action at Calangute … 60 fps so it can go
  real slow-mo").
- Browser end-to-end test (`tests/ui`) that drives the real UI through the whole flow in Chromium.
### Fixed
- **`Project()` race.** Concurrent `Project()` calls could delete each other's write-probe and silently move the
  cache to another folder. Server threads hit this; it showed up as missing thumbnails.
- **Project registry.** It is now held in memory and saved atomically.

## [0.2.0] — 2026-11-04
### Added
- M4 exports (`prepro export <shoot> --formats all`):
  - **Premiere Pro / DaVinci Resolve:** FCP7 XML (xmeml v5) with organised bins (A-roll, B-roll by day · place,
    rejects with the reason, music, SFX, memes), punch-ins/reframes as Basic Motion, slow-mo/speed-ups as Time
    Remap, ducking as Audio Levels keyframes, cross dissolves, and a marker with its reason for every decision.
  - **Kdenlive:** OTIO + `.kdenlive` (via the OTIO Kdenlive adapter). **Shotcut:** MLT XML with timewarp
    producers for speed changes (verified by rendering it headless with `melt`).
  - **Phone apps (InShot / VN / KineMaster / Edits):** captioned MP4, clean MP4 without text, a no-music version
    for trending audio, dialogue/music/SFX stems, SRT, a cue sheet (what text to add where, ideas needing a
    decision, B-roll to shoot) and a beat plan (BPM + cut points for picking a trending sound).
  - Captions as SRT/VTT and as a transparent ProRes 4444 overlay for any NLE; the grade's `.cube` LUT.
  - Self-contained HTML **editor brief**: storyboard, scorecard, brief checklist, every decision with its reason,
    optional ideas, music plan, missing material, lint, paper edit, file list.
- B-roll requests read like an editor's notes ("close-up of the food being served — show the price too",
  search terms with the place name) from a concept map in `knowledge/broll.yaml`.
- `export` extra (`pip install prepro[export]`) for the OTIO FCP-XML and Kdenlive adapters.
- M3 AI brain: provider-neutral contract with connectors for Claude Code CLI (your Claude plan), Codex CLI (your
  ChatGPT plan), Anthropic API (claude-opus-5-5, structured outputs, prompt caching, server-side refusal fallback),
  OpenAI, xAI Grok, OpenRouter (data_collection=deny), Gemini (free/paid), Ollama (local) and a stub.
- AI passes (vision tags from contact sheets, director, story, polish, critic, brief parsing) that improve the rules
  draft; strict JSON schemas, ID validation, one repair round, fallback to rules on any failure; brief rules always win.
- Privacy levels (local / text / thumbs, optional face blur), sent-data log (`.prepro/sent/`), training badges,
  cost/plan-usage meter; `prepro brains list|add|key|route|privacy|compare`.
- Hook tightening (enter late at the payload clause); critic fixes targetable by `type:anchor`.
### Fixed
- The scanner ignores `PrePro_exports/`; our own renders were re-ingested as footage on the next build.
- Rendered MP4s are now 4:2:0 (`yuv420p`); the overlay pass produced 4:4:4 H.264 that many phones and
  phone editors refuse.

## [0.1.0] — 2026-11-04
### Added
- M0 scaffold: package layout, CLI, docs, synthetic shoots with ground truth (7 genres), real test-media fetcher, CI.
- M1 local analysis: ASR (sidecar / faster-whisper / PocketSphinx) + Silero VAD, fillers, retakes, false starts,
  greetings, emphasis; shots, quality flags, camera moves, whips, faces, subject tracks, action peaks, duplicates;
  music BPM/beats/downbeats/sections/key/mood; audio report; days/places; genre guesses; brief parser (EN + Hinglish).
- M2 Basic brain (directions, hooks, coverage gaps, per-genre stories, polish), compiler (speech tightening with
  acoustic snapping, jump-cut punch-ins, operator reframing, transitions, overlays, memes, text, SFX, music with
  drop alignment/backtiming and ducking, captions), EditLint + critic, renderer (−14 LUFS, storyboards).
