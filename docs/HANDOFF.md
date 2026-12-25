# Handoff (read this first when resuming)

**Repo:** github.com/buildcool/PrePro · day-to-day work on `dev`; releases fast-forward `main` + tag `vX.Y.Z`
(the `release` workflow creates the tag, builds the wheel and publishes a GitHub Release from `docs/releases/<tag>.md` whenever main carries a new version — tag pushes from the container are denied by policy, HTTP 403).
**Plan:** `docs/PLAN.md` (approved). **Release ladder:** v0.1 offline engine → v0.2 AI brain + exports →
v0.3 review UI → v0.4 desktop app → v0.5+ Phase 2 → v1.0.

## Current state
- **Where this stopped (2026-12-25), all pushed:** the user asked to stop after the v0.14.0 release.
  - v0.14.0 is prepared on `dev` at **5d95978** (versions bumped, CHANGELOG [0.14.0], `docs/releases/v0.14.0.md`):
    desktop CI green there (Ubuntu, Windows, UI). If GitHub has no v0.14.0 release yet, release it with
    `git push origin 5d95978:main` (the push to `main` needed the user's approval in this session) and watch the
    release run: `desktop.yml`'s new HEIC check on the bundled ffmpeg runs there for the first time.
  - iPhone: still not compiled on the Mac. Every iOS run since 230dc1d was cancelled before starting because
    GitHub had no macOS arm64 runners. The run for bc60508 (which holds all the iOS work) was queued; if it was
    cancelled too, re-run it with `gh run rerun <id>`. Then fix whatever it finds.
- **2026-12-25: a jump's top (Phase D, done).** `visual._apex`: with a still camera, the local-motion centroid's
  height (`FrameStats.cy`, frames with local > 0.15) forming an arc (climb and fall ≥ `APEX_RISE` = 0.15 of the frame
  within `APEX_SIDE` = 2 s each side, `APEX_SLACK` 0.02 wobble) gives the top (parabola through the lowest three,
  snapped to the nearest analysis frame); it becomes the first peak and peaks inside the arc are dropped.
  Fires only on the two jump clips of 32 (VID_0010 0.5 → 2.0 s, action_ball 1.25 → 2.0 s; a 30 s dashcam no
  longer qualifies with the 2 s limit), steady with noise. ANALYSIS_VERSION 15. Ported (`VideoAnalysis.apex`).
  The day-in-life cut takes C10 1.06–2.92 s (was 0–1.86 s). The iOS runs keep failing to start: GitHub had no
  macOS arm64 runners ("capacity constraints") on 2026-12-22 and again on 2026-12-25; re-run with
  `gh run rerun <id>` when they are back. `test_m1_analysis::test_pocketsphinx_finds_false_start` fails in this
  container only because pocketsphinx isn't installed here (CI has it).
- **Where this stopped (2026-12-22, late night), all pushed to `dev`:** the user asked to stop autonomous work here.
  First check the CI runs for the latest `dev` commit (ci and ios). The iOS run for 230dc1d never started (GitHub had
  no macOS arm64 runners, "capacity constraints"), so these are **not yet compiled or tested on the Mac**:
  `Notes.swift`, `NoteReader.swift` (FoundationModels), the smooth preview (`ReelPlayback.makeSmooth`,
  `SmoothPlayerView`), the large-text UI test, and the steady-peaks port in `VideoAnalysis.peaks`. Fix what the Mac
  finds, then release (v0.14.0: Wi-Fi notes, HEIC, steady peaks, honest notes; desktop CI is green through 230dc1d,
  and ci.yml now prints skip reasons with `-rs`). Then carry on with `docs/ROADMAP.md`.
- **2026-12-22 (late night): steady action peaks (Phase D).** `visual._peaks` finds peaks on `_smooth(local)`
  (1-2-1; the first frame stays 0) and reports the middle of the burst's flat top (`_flat_centre`, within
  `PEAK_FLAT` = 2 %), also in the sustained-action fallback. Measured on 32 clips (16 day clips, 12 golden videos,
  4 test-media clips) recorded clean and with ±1-level noise (seeds 1, 2): unsteady 4 → 0; VID_0005 and VID_0014
  lose fake pan peaks, VID_0010 moves 0.25 → 0.5 s, VID_0002 3.75 → 4.0 s. ANALYSIS_VERSION 14. Ported to
  `VideoAnalysis.smooth`/`flatCentre`. Goldens regenerated (`dayshoot/unsteady_peaks.json` is now `[]`, so
  `VideoShootTests` requires exact peaks on every clip); face boxes and songs restored (float noise only).
  Tests: `test_camera_motion.py` (flat top, one noisy frame in a pan; both fail on the old code).
- **2026-12-22 (late night): smooth preview on the phone (B4, done differently).** Instead of an AVComposition
  (a second picture path that would drift from the export), `ReelPlayback.makeSmooth` exports the reel at 1/3 scale
  (360×640, 2.5 Mb/s) with `ReelRenderer.twin()` (own caches and clip readers) at utility priority, then plays it
  with AVQueuePlayer + AVPlayerLooper (`SmoothPlayerView`, an AVPlayerLayer). Paused and scrubbing still draw the
  exact frame live. A re-cut drops the old playback; `Canceller` cancels its job. Starting the full export first
  cancels an unfinished preview. The preview's accessibility value is "smooth playback" once ready; the first UI
  test waits for it, plays and pauses. The debug report says how long it took.
- **2026-12-22 (late night): HEIC photos on the desktop.** `src/prepro/media/heif.py`: `is_heif` (extension or `ftyp`
  brand), `size` (primary item's `ispe` turned by `irot`; ffprobe only sees an iPhone photo's 512 px tiles),
  `exif_bytes` (the `Exif` item via `iinf`/`iloc`), `decode`/`open_image` (ffmpeg ≥ 7.1 → PNG, already upright;
  EXIF orientation is ignored for HEIC as the spec says). `probe` builds a HEIC's MediaInfo without ffprobe;
  `_image_shot` and `photo_frames` open it through ffmpeg; an old ffmpeg gives the warning "HEIC photos need ffmpeg
  7.1 or newer" instead of dropping the photo. `pillow-heif` was rejected: its wheel bundles libx265 (GPL).
  `tests/data/portrait.heic` (made once with pillow-heif outside the repo) is an iPhone-style portrait (irot +
  EXIF 6); `tests/unit/test_heif.py`. `desktop.yml` decodes it with each candidate ffmpeg and falls back to BtbN's
  build if johnvansickle's is older than 7.1. The local ffmpeg is 6.1, so the decode tests run on CI only (Ubuntu
  8.0, Windows 9.1).
- **2026-12-22 (night): typed notes on the phone (Phase E, M3's rules part), on `wip/render` → `dev`.**
  - Desktop fix: `revise.interpret` told the truth badly on cuts on the beat. "Faster" / "let it breathe" replied
    "Shortened by 40 %" while the shot kept its beats; now a `trim` on an item with `beats` changes its beats
    (`_beats_after`: half, at least one / half again, at least one more) and the reply says so. Refused, with the
    reason: a photo whose words need the time, a clip too short to hold longer (it would end off the beat), slow-mo
    on a photo, faster/slower on the closing loop. "different cover" = another hook; "cut this" on the loop rejects
    `loop:<ref>`; a photo reel says "cover". `tests/unit/test_notes_honest.py` checks every reply against what the
    compiled reel does.
  - Goldens: `scripts/export_parity.py --revise` also writes `<reel>/notes.json` (22 notes × 3 points × photos,
    day_in_life, text_reel) and `day_in_life/revise.json`, `text_reel/revise.json` (✓/✕ on the video reels).
  - iPhone: `Notes.swift` = `interpret`; `Revise.apply` gained add, drop, trim (beats or window), whole,
    swap_track (with `_on_song`: the RulesBrain rebuilds the cut on the new song; no lint on the phone, which leaves
    these formats' plans unchanged on the desktop too), music_gain, captions, hook (reel and video), and the other
    reject keys; `insertMoment` brings a left-out moment back into a video reel. `Revise.Op` carries ref, cue,
    value, why and comment_id. App: a note box under the decisions (at the paused point; the answer is listed;
    deleting a note takes its edits out). Tests: `NotesParityTests`, `ReviseParityTests` (video reels), UI test
    types "no music" and deletes it.
- **2026-12-22 (evening): v0.13.0 released from 27b60e1+docs, everything green (Ubuntu, Windows, UI, iOS with UI
  tests and the iPad check; iPhone test build 50).** Earlier the same day:
- **2026-12-22: v0.12.5 released; M2 (video reels on the phone) built, waiting for the Mac's verdict.** Plan:
  `docs/ROADMAP.md` (phases A–E). Done on `dev`/`wip/render` since v0.12.5:
  - **B1 video frames:** `Render/VideoFrame.pick` = ffmpeg's frame choice (`-ss`, `setpts`, `fps`; verified exact on
    48 real cuts incl. VFR, `Golden/render/video_pick.json`), `Render/VideoStream` reads each clip once in order, and
    `ReelRenderer` draws clips (crop window at the chosen frame's time). `VideoRenderTests` compares luma blocks with
    ffmpeg's frames for push-in, pull-out (60 fps), pan, still crop, half speed and a rotated clip.
  - **B2 the clips' own sound:** `AudioMix.decodeTrack` (AVAssetReader) so clips' audio mixes in;
    `VideoReelTests` checks the day reel's mix against `Golden/render/natural_mix.json` and exports it.
  - **B3 directions + screens:** `Directions.swift` ports `directions/target_length/hook_options/outline/
    coverage_gaps` for day in my life and words on video (formats the phone can't cut are skipped, ids kept);
    `DirectionTests` checks every case against `<case>/directions.json`. App: `VideoReel.swift` (clips from Photos,
    optional lines → brief, sample clips made on the phone, the shared review/preview/export); `VideoReelTests` UI test.
  - **C: review on a phone over Wi-Fi** (`server/share.py`, `server/phone/`, `ui/src/components/PhoneShare.tsx`):
    a second, tiny server per shared cut on the private LAN address only (Host-checked), one-time pairing code in the
    QR's `#` → per-phone HttpOnly SameSite=Strict cookie, writes need `X-PrePro: 1`, 5 wrong codes / 10 min unused
    code / 30 min idle stop it. Phone sees one cut: decisions (✓/✕ → `revise.toggle` + `recompile`) and the latest
    render (byte ranges for Safari). QR by `segno` (new dependency, BSD). Tests: `tests/unit/test_share.py`.
    The phone can also ask the PC for a new preview (`/api/render`, one at a time, progress shown).
  - **Desktop first run:** "Try a sample shoot first" (`POST /api/sample`: the photo_dump fixture made once in the data
    folder, opened, autocut: 26 s to a rendered reel in a real run); drop a folder or a clip on the start card
    (preload `pathForFile` = `webUtils.getPathForFile`; the server opens a dropped file's folder).
  - **Framing parity:** ffmpeg's `crop` puts x/y at `lrint(value)` and, without `exact=1`, `& ~1` on 4:2:0;
    `crop_window` and `VideoFrame.window` now do the same for still crops and pans (`_crop_corner`, numbers as the
    filter text writes them). Zooms stay the smooth model (within a pixel of ffmpeg's whole-pixel steps; a step model
    fitted push-ins better but pull-outs worse). Mono clip sound upmixes at √½ per side like `-ac 2`.
  - iOS run on d8423be: 72 tests, 6 failures. Clip sound now exact (−26.227 both); pan, push-in, pull-out and
    rotated frames pass (0.7–1.9). Left: `still_crop` (3.07) and `half_speed` (4.6–5.6), both untagged 640×360
    clips: Apple's decoder converts untagged SD with BT.601 while ffmpeg keeps the YUV (brightness passes through).
    The phone now reads the decoder's 4:2:0 and tags untagged clips BT.709 before Core Image (`Source.untagged`).
  - Desktop review keyboard shortcuts (Space/K, ←/→ J/L, ↑/↓, A/X, ?) and lighter-PC mode (Settings → Rendering;
    auto under 8 GB or ≤4 cores: one job at a time, 360p previews, below-normal priority; same cut and export).
  - **Phase D finding (action moments):** 4 of 16 day-shoot clips change their moments under ±1 level of noise. The
    `local` motion measure (99.5th percentile of the flow residual) is the noisy part, not the ranking: flat areas
    give flow anything. A texture mask (gradient ≥6, dilated 3) steadied VID_0006 but unsettled VID_0004; the rest
    are near-ties at a threshold. Left as is (the parity test tolerates those clips); a real fix needs moments ranked
    over a burst, not one frame.
  - Confirmed on the Mac (27b60e1): 72 engine tests pass; video frames 0.06–0.34 levels from the desktop; the app's
    UI tests pass, sample video reel included (the UI step takes about an hour on the simulator). iPad: app on iPad
    in all orientations, reel beside decisions, keys; CI saves an iPad screenshot (artifact `PrePro-ipad-<run>`;
    artifact downloads are blocked from the cloud container, open it on GitHub).
  - **Next:** B4 (AVComposition live preview for video reels, smoother than drawing each frame); Dynamic Type and
    VoiceOver pass on a device; heat/low-power lighter analysis on the phone; Phase D steadiness (rank moments over
    a burst); then E (M3 AI editor on the phone).
- **On `dev`, not released (2026-12-19): video framing fixed on the desktop; the phone reads clips' clocks, frames video.**
  - Desktop (CHANGELOG "Unreleased"):
    - **Push-ins:** ffmpeg's `crop` reads its input size once (config time), so `crop=…:x='(iw-ow)*cx'` after a
      growing `scale … eval=frame` stayed put: push-ins slid to the top-left, pull-outs clipped. Now `_zoom_base` crops
      the widest window once, `scale` grows it to a little over W×H per frame, and `crop=W:H:x=…:exact=1` takes the
      middle with the position written out from t. `crop_window(item, sw, sh, W, H, t)` gives the same window in
      source pixels; `tests/unit/test_video_framing.py` checks it against ffmpeg's real output (all four framing
      kinds, also on Windows CI).
    - **Reframing** (`reframe_path`): a virtual camera stepped every 0.05 s (dead zone 22 % of the crop, gain 3/s,
      0.9 crop widths/s top speed, 0.35 s ramp, aims 0.6 s ahead of a moving subject), keys every 0.25 s while it
      moves. Before: hold–jump–hold, and the last jump squeezed before the cut (text_reel C04: 1,700 px/s). Only
      + − × ÷, so the Swift port gives the same keys (`Compiler.reframePath`, checked by the text_reel timeline).
  - iPhone:
    - `Video/MP4Meta` reads a clip's text tags from its boxes (mdta keys of `moov/meta` and `moov/udta/meta`, `©xyz`):
      AVFoundation leaves out the `udta/meta` keys ffmpeg writes, so the day footage had no local time or place.
    - `Area` (frame decode): swscale's "area" stretches linearly (a vertical clip's colour rows 320→568); a box there
      put sharp colour edges up to 19 levels out. Measured with impulse rows through ffmpeg.
    - `Farneback.gauss`: OpenCV blurs each pyramid level with `cvRound(5σ)|1` taps. Landscape frames (160×90) stop at
      3-tap levels; portrait ones (160×284) go a level deeper, where σ = 1.5 takes 9 taps. With 3 the vertical clip's
      whole flow was off.
    - `Render/VideoFrame.window` = `crop_window`, against `Golden/render/video_windows.json` (18 clips of the
      day-in-life and words-on-video timelines, 7 moving).
    - Action peaks: with ±1 grey level of noise (the gap between the phone's H.264 decoder and ffmpeg's) the desktop
      itself changes its peaks on 4 of the 16 day clips and on 6 of 12 real test videos (mostly which of two
      near-equal moments ranks first). `export_parity.unsteady_peaks` lists those clips
      (`Golden/dayshoot/unsteady_peaks.json`) and `VideoShootTests` requires exact peaks only elsewhere. Peaks move
      where a moment is trimmed, not which moments are cut (checked on the day-in-life story). **Next:** make the
      ranking of near-equal moments steady (e.g. prefer the earlier one within 10 %), then drop the list.
    - Peaks are now at least `PEAK_APART` = 1 s apart (both sides). With ±1-level noise, 8 of 41 clips still change
      peaks (was 10): real choices between distinct near-equal moments, or a frame's shift of the same moment.
  - **Where this stopped (2026-12-19), all pushed to `dev`:** first check the CI runs for the latest `dev` commit
    (ci and ios). The iOS run for dd3266e had failed only on the vertical clip's flow (`Farneback.gauss`, fixed since,
    not yet confirmed on the Mac); everything else on the phone passed, including the day shoot. If green: release
    v0.12.5 (desktop push-in and reframing fixes), then continue M2 on the phone: a video frame reader in
    `ReelRenderer` (sequential AVAssetReader, ffmpeg's fps pick: the last source frame with
    (pts − src_in)/speed·fps < j + 0.5, window from `VideoFrame.window` at that frame's time), the natural-sound
    mix, and the app's day-in-life and words-on-video flows.
- **On `dev`, not released (2026-12-18): video analysis fixed on the desktop and ported to the iPhone.**
  - Desktop fixes (CHANGELOG "Unreleased"):
    - **Pans:** camera motion is now found by matching the whole picture first (`_global_shift`: 4-px then 2-px block
      sums, sub-pixel parabola), and Farneback starts from that shift. Before, pans of 0.14 width/s and faster read
      as shaky handheld or as still shots (16 of 28 test pans). Motion per second uses the real gap between the
      source frames (`source_time`: ffmpeg's fps filter takes 8, 7, 8 … frames apart from 30 fps). Shake is the
      smaller of the jitter with real and with nominal gaps (footage that repeats frames), and a whip at either end
      is left out. Test: `tests/unit/test_camera_motion.py` (4 of its 6 fail on the old code).
    - **Action peaks:** a peak needs a visible change (99.5th-percentile frame change ≥ 0.03). While the camera pans,
      tilts or pushes, it must stand 1.4× above the moments around it, and the sustained-action fallback needs a
      still camera. Pans, push-ins, shaky shots and a still sunset had fake peaks.
    - **Plain walls:** on a textureless stretch every shift matched about equally and the search took the smallest,
      so the day-in-life pan VID_0005 read as shaky and was left out (CI failed on Ubuntu and Windows; it passed here
      only because the e2e shoot cache in /tmp/prepro-test-shoots still held the old analysis — **delete that cache
      after any analysis change**). A near-tie now goes to the previous frame's shift (`SHIFT_KEEP`, `FrameStats.shift`),
      and flow residuals on the strip that slid into view no longer count as subject motion. Both ported to Swift.
    - Known, older than this work (same in v0.10), not fixed yet: the day-in-life action clip VID_0010 peaks at 0.25 s
      (take-off speed), not at the jump's apex; the cafe push-in VID_0002 reads as static with a peak at 3.75 s; the city
      pan VID_0014 has a fake peak at 2.0 s.
  - iPhone `ios/PreProCore/Sources/PreProCore/Video/`:
    - `Farneback` (OpenCV's flow, float/double as OpenCV; a plain re-implementation matched cv2 to 1e-4 px first)
    - `VideoAnalysis` (analyse_video: measures, shift, cuts, move and shake, whips, best windows, peaks, track, flags,
      keyframe hash; no faces yet, no hud/seats/mouth)
    - `VideoFrames` (the decoder's own Y/CbCr planes, ffmpeg's frame picks, area shrink, swscale's BT.601 as fitted:
      0.3 levels mean from ffmpeg's frames, 70% exact; the desktop's analysis on frames made this way gives the
      same verdicts on all 13 clips).
  - iPhone, also new (2026-12-18):
    - `Sound/ClipSound` reads a clip's sound at 16 kHz as the desktop's ffmpeg wav reads back, finds speech as
      `energy_vad` does (the phone has no Silero runtime), and ports `audio_report` (hum and wind need numpy's
      any-length FFT: `Spectrum`, Bluestein on vDSP). Goldens `Golden/sounds/` (`--sound`), guard
      `test_clip_sounds_are_current`.
    - `Video/VideoShoot` analyses a shoot of videos: each clip's details from AVFoundation (the same tag names the
      clock reads), shots, sound, then refine_kind, relative_blur, retakes, bursts, days/places and the full
      guess_genres. `VideoShootTests` runs it on the day-in-life footage (`Golden/dayshoot/`, `--shoot`) against
      the desktop's analysis and cuts the day from the phone's own analysis. Faces in videos (Vision) still to do.
    - Decoded planes are cropped to the stored size (H.264 codes 360 px as 368; the extra columns changed per frame
      and gave a still vertical clip a fake action moment). CI now runs the Swift tests optimised (`-c release`).
  - **Regenerating goldens:** `rm -rf /tmp/prepro-parity` first (the brain cases cache their shoots' analysis there:
    the day-in-life and words-on-video goldens had been built from an analysis older than the pan fixes), and have
    `faster-whisper` installed (the desktop as shipped finds speech with Silero; without it the songs get "speech").
    Song goldens can differ in the last float bits between runs: restore them with git if nothing else changed.
  - Goldens: `Golden/videos/` (13 clips, `seen.json`, `frames/*.png` = the desktop's frames of 5 clips,
    `frames.json` = every frame's measurements), from `python scripts/export_parity.py --video`. Desktop guards:
    `test_video_frames_are_current` (exact, on the stored frames) and `test_video_analysis_is_current` (verdicts;
    CI's ffmpeg 8/9 differ from 6 in a hash bit or two). Swift: `VideoAnalysisTests.swift`.
- **v0.12.4 released (2026-12-18):** words on videos drawn in real Montserrat on every PC (static Regular/Bold), and
  a day in my life with no song no longer crashes (brief_for got its pace). Installers and update files are attached.
- **iPhone M2 started (2026-12-18):** `Brain/DayInLife.swift` and `Brain/TextReel.swift` port the day-in-life and
  words-on-video brains. The compiler lays out video moments (beats inside the clip, `frameFor`/`reframePath`, the
  static push-in, natural sound at −5 / −14 / −9 dB, the day's left-out moments). Brain and compiler parity tests now
  cover `day_in_life` and `text_reel`. Next: video analysis on the phone (Vision), then the app.
- **Session stopped at 9:10 IST on 2026-12-17, everything pushed.**
  - The iPhone photo reel (M1) is code-complete and green on the Mac CI, and test build 28 is on `ios-nightly`.
  - Start the next session with docs/NEXT_SESSION.md.
- **On `dev`, not released (2026-12-17): the iPhone renders the reel as the desktop does, green on the Mac CI**
  (54 PreProCore tests). CI's public notices give the measurements:
  - frames vs the desktop's OpenCV frames: mean 0.02–0.05 levels, max 2
  - mix: −25.50 vs −25.52 LUFS in, −14.32 both out, −1.26 both dBTP
  - exported file vs the frames drawn: mean 0.5 levels; 396 frames at 540×960 in 12 s (debug build)
  - read exported frames with AVAssetReader: AVAssetImageGenerator colour-manages BT.709 for display, a ~8-level
    shift
  - `ios/PreProCore/Sources/PreProCore/Render/`:
    - `PhotoFrame` (render.py's `photo_plan` / `photo_window` / `fit_canvas` / `photo_frames`)
    - `TextDraw` (write_ass + libass in Core Text: Windows-metric font sizes, lines one size apart, `\an`/`\pos`, edge,
      shadow, fades)
    - `Loudness` (pyloudnorm, `_limit`, `_true_peak`) and `AudioMix` (`mix_audio`)
    - `ReelRenderer` / `ReelExport` (frames for the preview and the export; AVAssetWriter H.264 + AAC)
  - Goldens: `Golden/render/{frames,text,mix}.json`, from `python scripts/export_parity.py --render`, guarded by
    `test_render_framing_is_current` and `test_render_mix_is_current`. Tests: `RenderParityTests.swift`.
  - Desktop: static Montserrat (assets/fonts README says how they're made), `LIBASS_WIDTH["Montserrat"]` 0.779. CI
    copies assets/fonts into PreProCore's resources.
  - This work was first written in November and lost unpushed when that cloud container was replaced. It was rebuilt
    from the session's record. Lesson: push work in progress (a `wip/*` branch) after every step.
  - **The app, on top (2026-12-17):**
    - `ios/PrePro/ReelPlayback.swift`: the live preview (TimelineView + ReelRenderer at 1/3 size, the mastered mix in
      an AVAudioPlayer looping in step), the 1080×1920 export with progress, then Share and Save to Photos (add-only
      permission).
    - `ios/PrePro/PhotoReelCard.swift`: picked photos keep a 2560 px working copy while the reel is open. "Try it with
      sample photos" (`SampleDay`) is the test day of Goa with EXIF times and GPS, plus a sample song.
    - ✓/✕ on each decision: `PreProCore/Revise.swift` ports revise.py's `apply_ops` (photo-reel keys) and
      `mark_choices`, against `Golden/photos/revise.json` (export_parity `--revise`, guard `test_revise_is_current`).
      `ReelMaker.toggle` re-cuts the reel and rebuilds the preview.
    - UI tests `ReelTests` / `ReviewTests` run the sample day: cut, play, export, a decision off and on.
    - Green on the Mac CI (2026-12-17, ec9f726): 56 PreProCore tests, both UI tests. Test build 28 is on
      `ios-nightly`.
  - Next (M1 left): run it on the testers' phones (docs/IOS_INSTALL.md "M1") and fix what they find; then M2.
    (`ios/PrePro/PhotoReelCard.swift`), then ✓/✕ on each decision.
- **Vision (the user's, 2026-11-06): an autonomous pre-editor** — one action from a shoot folder to ~90 % of the edit,
  export-ready; choices are refinements, never gates. See `docs/VISION.md`; judge features by it.
- **v0.12.3 (2026-11-07) = v0.12.2 + the Windows installer.** v0.12.2's release run failed on Windows only: gyan.dev
  answered 503 for `ffmpeg-release-essentials.zip.sha256`, so the GitHub release v0.12.2 has the Linux builds and the
  wheel but no `.exe` / `latest.yml` (left as is). `desktop.yml`'s Windows ffmpeg step now tries gyan.dev, then falls
  back to BtbN's `ffmpeg-n<ver>-latest-win64-gpl-<ver>.zip` checked against its `checksums.sha256` (like the Linux
  step). Note: the `.sha256` reads come back as bytes, hence `AsText`. Logic dry-run here in pwsh 7.6; the zip's layout
  checked from its central directory.
- **v0.12.2 (2026-11-07; CHANGELOG [0.12.2], QA "v0.12.2"): changing the song re-cuts a beat-cut cut on it.**
  `revise.apply_ops(..., brief)` (both callers pass the brief): when the base story is beat-cut (`_beat_cut`: playbook in
  `BEAT_CUT` and items with `beats`) and the ops hold a `swap_track` to a music asset, `_on_song` rebuilds story and
  polish with `BasicBrain` and a `use_music` rule for the last swapped track (then lint + `apply_fixes`, as a build
  does), sets the cue's alternatives to the unheard songs then the old ones and prefixes its why with "your pick: ";
  the other ops replay on top; `reject music:*` before the last swap is skipped, after it still applies. Plain swaps
  (talking formats) now put the old song last in `alternatives`. `_reel_grid` tries a start whose remaining song
  carries the whole cut first (photo reels: `need`, then the old `min(need, 8)`; day/words: `need × 1.15`) and returns
  `room` (song left after the start); `_story_photo_reel` caps its target to `room - 0.3`, `_story_day_in_life` its
  target and cap to `room - 0.5`. The cover's reading time counts the auto title (`photo_title`) when there are no
  lines; the compiler's `line_on` takes any applied photo-style words at `photo:i`, not only brief lines. Swift port
  updated alike (`ReelGrid.room`). Tests: `tests/unit/test_song_swap.py` (goldens, no media) and
  `test_change_the_song_rebuilds_the_reel_on_its_beat` (e2e, a second synthesized song).
- **v0.12.1 (2026-11-07; CHANGELOG [0.12.1], QA "v0.12.1"): Gemini via Antigravity, who's signed in.** Google stopped
  Gemini CLI for personal accounts (18 June 2026): `accounts.PLANS["gemini-plan"]` is now kind `antigravity_cli`
  (`providers.AntigravityCLI`: stream-json stdin/stdout, `--json-schema`, `sees_images = False`; installer
  `antigravity.google/cli/install.ps1`, exe `agy` in `%LOCALAPPDATA%\agy\bin` — `find_cli` looks there). `GeminiCLI`
  maps Google's "no longer supported" error to plain words. `Settings.load` migrates a saved `gemini_cli` connector;
  `record_test(kind=…)` + `_current_test` drop results made by another tool. Who's signed in: `accounts.account()`
  (status commands only: `claude auth status --json`, `codex login status`, `agy auth status` only if `--help` lists
  it; cached 120 s, forgotten on test/sign-in). `overview()` sorts `ready` working → untested → failing and returns
  `failing`; the UI hides failing ones from the "Who edits" picker (except the current editor) and sorts each section
  working → untested → not set up → failing. Not yet run against a real signed-in `agy`.
- **PrePro for iPhone (started 2026-11-07): plan `docs/IOS_PLAN.md` (approved), tester guide `docs/IOS_INSTALL.md`.**
  Native SwiftUI app (iOS 26), $0 toolchain: no Mac here. GitHub's macOS runners (`.github/workflows/ios.yml`,
  `runs-on: macos-26`, free for this public repo) generate the project with XcodeGen (`ios/project.yml`), run
  `swift test` for `ios/PreProCore` and UI tests on an iPhone 17 Pro simulator, and put an unsigned `PrePro.ipa` on
  the `ios-nightly` pre-release. Testers (primary iPhone 17 Pro, secondary iPhone 17) install it with SideStore and
  their own free Apple ID. `PreProCore` mirrors the desktop JSON (schema/timeline.py, plan.py) and reads
  `src/prepro/knowledge/*.yaml` (copied in by CI, gitignored); golden decisions from `scripts/export_parity.py`.
  Milestones M0–M7 in the plan; M0 = core skeleton + clock port + starter app (build number, Apple Intelligence status,
  clip-time check, test report). CI failures show as public annotations (logs need a sign-in).
  **M1 so far (2026-11-07): the photo reel brain.** `Schema/Analysis.swift` + `Brief.swift` (every field of
  schema/analysis.py, media.py, brief.py), `Music.swift` (assist/music.py: `brief(for:)`, `rankTracks`, `hasVocals`,
  `soundtrackMode`), `Brain/RulesBrain.swift` (BasicBrain: rules sets, `photos`, `textLines`, `photoTitle`,
  `musicPlan`, `reelGrid` → `ReelGrid`) and `Brain/PhotoReel.swift` (`_story_photo_reel` / `_polish_photo_reel`),
  `Py.swift` (Python's `round` via `%.nf`, `str.split`, code-point order, numpy median, stable sort — so every beat and
  reason matches to the digit). Goldens per case: `analysis/brief/direction.json` (inputs), `brain_story/
  brain_polish.json` (the brain before the editor's checks; identical to story/polish for all four today),
  `music.json` (front/bed/light briefs and rankings, the beat grid). `BrainParityTests.swift` checks them on the Mac;
  `tests/unit/test_ios_goldens.py` re-runs the desktop brain on the same inputs so a desktop change can't silently
  leave the phone behind (re-export, then port). The export always uses the rules engine.
  **Then the photo reel timeline:** `Compiler/Compiler.swift` (compiler.py's photo-reel path only — it throws
  `BrainError.notOnPhoneYet` for talking or video clips): left-out suggestions, `beatLength` (`_beat_len`, grid
  re-derived at 4 decimals), `photoMotion`, `seamlessLoop`, `faceLookup`, `besideFace`, text anchors (start/end/
  section/span/t:/clip:/photo:), stamps, `layMusic` (spans, groups, `Music.bestOffset`, the 50 ms envelope via
  `Py.arange` = numpy's fill, loop items, music suggestion). `TextLayout.swift` = captions.py `text_block` /
  `balance_lines` with `Resources/text_metrics.json` (committed; written by export_parity: every bundled font's
  per-code-point advance at size 100, Pillow basic layout, only those ≠ .notdef, plus STYLES/SAFE/GLUE/LIBASS_WIDTH —
  Pillow's measure is a plain sum of advances, so line breaks match exactly). Goldens: `text_blocks.json` (18 lines,
  all styles, scales, Devanagari, emoji). `CompilerParityTests.swift` compares both photo reel timelines field by
  field; the desktop guard now also recompiles all four golden timelines (pa.root = "", nothing read from disk) and
  re-measures every advance.
  **Then the music analysis (2026-11-07):** `Sound/DSP.swift` (librosa's front end with Accelerate at its precision:
  scipy's Hann formula to the bit, double FFT stored as float32, Slaney mel filters bit-identical, float32 dB, numpy's
  pairwise float32 sum/std, chroma filters, MFCC as ortho DCT-II, RMS, percentile, median), `Sound/BeatTracker.swift`
  (onset_strength, tempo, librosa's numba DP tracker step for step, the 70–180 folding), `Sound/MusicAnalysis.swift`
  (bar lines, energy curve, sections with a neighbours-only Ward merge = scikit-learn's on a chain, key, brightness,
  mood tags → `MusicInfo`). Test songs: `scripts/portable_song.py` ↔ `Fixtures/SongSynth.swift` (the fixture synth with
  SplitMix64 + Box–Muller noise, made at 22.05 kHz; its root is the labelled key — the fixture synth's `45 + NOTE[key]`
  puts its "A" songs in F#). `Golden/songs/*.json`: librosa's onset envelope, tempo bin, beat frames and the desktop's
  `music_info` for four songs; `BeatParityTests` (beats to librosa's exact frames from its envelope; end to end within a
  frame; the whole analysis) and the desktop guard `test_song_analysis_is_current`. Known simplifications on the phone:
  chroma tuning 0 (the desktop estimates it; no change on the test songs) and the key from a 4096-point STFT chroma, not
  constant-Q (same mode; Am–F–C–G: desktop F major, phone C major). Seen on the way, for both apps: librosa hears the
  all-drop 140 BPM trap test song at 112 BPM (tempo prior pulls a wrong peak; margin 0.014) — a reel on it would be cut
  off the beat; worth a check of the top tempo candidates against beat alignment.
  **Then reading a song file (2026-11-12):** `Sound/AudioDecoder.swift` = `librosa.load(sr=22050, mono=True,
  duration=600)`: AVAudioFile reads in pieces until every frame is in (a read may return less than asked), channels are
  averaged by hand, AVAudioConverter (mastering algorithm, max quality) resamples, fed in pieces of at most what it asks
  for, cut or padded to librosa's length ceil(n · 22050 / rate). `AudioDecoderTests`: a 3 s tone keeps its length,
  level and pitch to the end; a float32 WAV at 22.05 kHz reads back bit for bit and gives the golden's beats; the test
  song made at 44.1 kHz in stereo sounds as it does on the desktop (`from_44k` in `Golden/songs/happy_100.json` is the
  desktop's own decode of that file: the same 99.38 BPM, beats within a frame give or take one, the same sections). The
  tests write their WAVs byte by byte: a file written by AVAudioFile read back 179 frames short (which side lost them
  wasn't pinned down; the decoder now reads until the file has no more). Seen on the way: on the 44.1 kHz file the
  desktop hears 48 beats where the 22.05 kHz song has 56, because librosa's tracker stops before the quiet outro; a
  reel's grid carries on at the song's tempo past the last beat heard (`_beat_at`), so its cuts stay on the beat.
  **Then the photos (2026-11-13):** the desktop's photo math moved into `analyze/pipeline.py photo_measures(im, boxes)`
  (no behaviour change: fresh analyses of the fixture shoots are identical), and the phone does the same to the bit.
  `Photos/Pillow.swift`: Pillow's `Image.thumbnail((480, 480))` (Reduce.c box reduction with its fixed-point
  multiplier and the last row/column/corner, then Resample.c bicubic in 22-bit fixed point with the float32 box) and
  `exif_transpose` for all eight orientations. `Photos/PhotoMeasures.swift`: OpenCV's grey (15-bit: 9798/19235/3735)
  and Laplacian (BORDER_REFLECT_101), numpy's pairwise float64/float32 sums (np.var of a slice: mean exact, squares
  summed as a fresh contiguous array; the mean colour added row by row in float32), imagehash's phash (Pillow's grey,
  Lanczos to 32×32, the DCT's 8×8 against the median). numpy's float32 `** 2` uses the C library's powf, which can be
  one bit off x·x on a tie: the only allowed difference (the striking score's last digit). `Photos/Faces.swift`: Vision
  face rectangles reported like res10 (centre, y down, conf ≥ 0.6, ≥ 3 %). `Photos/PhotoFile.swift`: ImageIO EXIF
  (DateTimeOriginal + OffsetTimeOriginal, else this phone's zone like `astimezone()`; GPS signed; orientation), pixels
  decoded as stored without colour conversion, `fast_hash`. `Photos/Places.swift`: reverse_geocoder's lookup — the
  nearest of GeoNames' cities1000 in plain degrees (rg 1.5.1 builds its k-d tree on raw lat/lon, not ECEF) — from
  `Resources/places.bin`, packed on the Mac before every build by `scripts/export_places.py` (all coordinates are whole
  1/100000 degrees, so exact; 233 cities share a coordinate with another and rg always answers with the same one,
  which is the one kept). `Photos/PhotoShoot.swift`: `input(url)` (file → upright thumbnail → faces) and
  `analysis(photos:music:)` = assign ids (song first, photos in name order), `_image_shot`'s Shot, `duplicate_groups`
  (burst, 12 bits), `split_far_duplicates`, `cluster_context` (order, days, 25 km places), `guess_genres` for photos.
  Tests on pixels both apps make (`scripts/portable_picture.py` ↔ `Fixtures/PictureSynth.swift`, integer formulas +
  SplitMix64 noise): `Golden/photos/measures.json` (14 photos: reductions ×2/×3, odd sizes, every orientation,
  blurry, dark, a burst, faces — thumbnail fingerprints and measures), `shoot.json` (a Goa day like photo_dump with
  given face boxes → the desktop's analysis, direction, story, polish, timeline), `places.json`, `faces.json` (res10 on
  three frames of Intel's face video; the CI downloads it and `FacesTests` checks Vision lands on the same face). The
  desktop guards: `test_photo_measures_are_current`, `test_photo_shoot_is_current`, `test_place_names_are_current`;
  `python scripts/export_parity.py --photos` re-exports only these. `Brain/Directions.swift`: `directions()` for a
  shoot of photos (target_length ≈ 2.4 + 1.2 s a photo, one photo 10 + 3.5 s a line past two; hook_options = the three
  best covers by `coverScore`; direction_name; outline; knobs from the brief) — anything with video clips throws
  `notOnPhoneYet` rather than guess; `DirectionTests` against photo_reel, photo_single and the test day. The app:
  `ios/PrePro/PhotoReelCard.swift` (`ReelMaker`: PhotosPicker originals → `PhotoShoot.input` off the main actor → the
  song from Files (`.fileImporter`, copied in) → analysis → directions → story → polish → `Compiler.compile`;
  `ReelView` shows the cover with its title, the order and every decision; the test report gets the decisions with
  asset ids for file names, faces, bursts, flags, days/zone). Testers' steps: docs/IOS_INSTALL.md "M1". Next in M1:
  live preview, render, save/share, ✓/✕ on each decision.
- **v0.12.0 (2026-11-06; CHANGELOG [0.12.0], QA "v0.12"): your words on video.** Playbook `text_reel` (a
  brief-driven direction: `BasicBrain.directions` inserts it when the brief has `text_line` rules and `_words_fit()`
  — ≥ 2 good B-roll shots, not more photos than clips, little talking; after `day_in_life` when that leads).
  `_story_text_reel`: cover = best `_moment_score`, then clips in shooting order; each line gets one or more clips
  (k beats ≈ 1.3 s, up to 2k per clip, never a sliver left) until `_read_time(line)` (+0.5 s for the last) is
  covered; fresh windows when clips run out, a repeat only as a last resort; `self._words` = (line, first clip
  index, duration). `_polish_text_reel`: the song on the grid (section "words") and each line as a `photo`-style
  text at `clip:<k>` (new compiler anchor: the k-th V1 item). `BEAT_CUT` includes it. `_reel_grid` makes a day's or a
  reel's song cover the whole cut. Critic: text_reel signature checks; the beat check carries the grid past the
  last analysed beat. Tests `e2e/test_p9_words_on_video.py` (aesthetic_cooking + a brief).
- **v0.11.0 (2026-11-06; CHANGELOG [0.11.0], QA "v0.11"): Day in my life.** Playbook `day_in_life` (9:16, BPM
  80–125 via the new `music.bpm` key read by `assist.music.brief_for`). `analyze/clock.py`: the creator's local clock
  (`local_time`: iPhone `com.apple.quicktime.creationdate`, photo EXIF offset, else UTC in `shoot_zone` / the PC's
  zone; `pa.stats["utc_offset_min"]`), `shooting_day` (4 am to 4 am), `part_of_day`, `stamp`. `context.day_shape` +
  the genre guess (≥ 5 video clips of one day over ≥ 3 h, B-roll ≥ 50 %, not more photos than clips);
  `split_far_duplicates` (look-alikes are retakes only within 30 min; CONTEXT_VERSION 6, no re-analysis).
  `BasicBrain`: `day_moments`, `_day_beat` (k beats ≈ 1.6 s), `_story_day_in_life` (chronological, first/last 2k
  beats, evenly spread picks when it doesn't fit, sections = parts of the day, items carry `beats`),
  `_polish_day_in_life` (song cue with the grid's offset on every section, title, the brief's lines, stamps with
  `intent="stamp"`). `BEAT_CUT = ("photo_reel", "day_in_life")`: `AIBrain.story/polish` return the rules plan for
  them. Compiler: video items with `beats` are laid on the grid like photos; text anchored to a moment with `dur=None`
  lasts the moment; stamps avoid a face up top and share one review decision (`key="stamps"`, revise removes them);
  "Left out" suggestions for unused moments; natural sound −5 dB. `revise._is_reel` now needs section "reel";
  `_insert_moment` brings a moment back in time order. Captions: `stamp` style (Montserrat 0.030, top centre).
  `render.mix_audio`: speech-to-music only over talking A1 items. Fixture `day_in_life` (`still_clip/action_clip`
  `local_time=` writes the Apple tag); tests `unit/test_p8_day_clock.py`, `e2e/test_p8_day_in_life.py`.
- **v0.10.1 (2026-11-06; CHANGELOG [0.10.1]): brand logos for the AI accounts.** `ui/src/components/BrandLogo.tsx`
  (`BrandLogo`, `LogoTile`) inlines the vendored SVGs in `ui/src/assets/brands/` (LobeHub lobe-icons 1.95.1, MIT,
  see `NOTICE.md`; licence shipped as `ui/public/brands/LICENSE-lobe-icons.txt`) via Vite `?raw`; one-colour marks use
  `currentColor`, Gemini's gradient ids are made unique per copy (`useId`). Used by the account cards, the "Who edits"
  picker and the sidebar `AIChip`. Simple Icons was tried first but has no OpenAI or xAI logos. `accounts.cli_version`
  now returns just the version number and `ask=False` reads the cached one (so PUT responses keep it).
- **v0.10.0 (released 2026-11-06; CHANGELOG [0.10.0], QA "v0.10"): the autonomous pre-editor, AI accounts, a redesigned app.**
  - One click: `POST /projects/{pid}/autocut` (server/app.py) runs analysis → build("auto") → preview render → export
    (fcp7, otio, srt, report) as one job with steps (`Jobs.submit(steps=…)`, `Job.phase(k, lo, hi)` maps each step's
    own progress forward-only; `_analysis_progress` maps the analysis stages onto one scale). `Job.cancel` + `POST
    /jobs/{id}/cancel` (stop raises `JobCancelled` at the next progress report). Progress inside files: `analyse_asset(note=…)`,
    `music_info(note=…)`, build steps (plan/edit), render steps (pieces, join, overlays, mix, storyboard).
    `Settings.autocut_on_open` (Home starts the autocut on open).
  - AI accounts: `brain/accounts.py` (PLANS: claude_code / codex / gemini_cli via their CLIs, `find_cli` looks beyond
    PATH; KEYS: anthropic / openai / gemini / xai / openrouter in the keychain via `config.set_secret/delete_secret`;
    `terminal_command` + `open_terminal` run only fixed install/sign-in commands; `record_test` → `<config>/ai_status.json`).
    `Settings.ai_editor` + routing "auto" (`engine.make_brain` resolves it; all-"basic" saved routing migrates to "auto").
    New connector `providers.GeminiCLI` (stdin prompt, `--output-format json`, `@file` contact sheets; stub `tests/stubs/gemini`;
    not yet run against a real signed-in Gemini CLI). Endpoints `/api/ai`, `/api/ai/keys/{id}`, `/api/ai/{id}/test|open|model`,
    `/api/settings`.
  - UI (`ui/src`): shell with sidebar (`App.tsx`), `pages/Settings.tsx` (general, ai, privacy, speech, render, updates,
    about; `aiChanged()` event refreshes the sidebar chip), `components/TaskProgress.tsx` (stepper, sheen/stalled bar,
    elapsed + ETA, Stop), `components/Icon.tsx` (own line icons), `theme.ts` (system/light/dark → `data-theme`, desktop
    `nativeTheme` via the `setTheme` bridge), `styles.css` design tokens for both themes, Inter from `ui/public/fonts`.
    The Brains modal is gone (Settings replaces it). `tests/ui/flow.js` drives the new flow (needs node + playwright).
  - `analyze/visual._seats`: two seats only with two faces on screen together (ANALYSIS_VERSION 13).
- **v0.9.1 (released 2026-11-06; CHANGELOG [0.9.1]): app updates.** `desktop/updater.js` (electron-updater 6.3.9, GitHub provider from the
  `build.publish` config; modes auto / notify (default) / off in `<userData>/updates.json`; checks 15 s after start, then
  daily; installs only on "Restart to update" or the next quit). Installable: the NSIS build and the AppImage; a .deb or a
  dev run asks GitHub's API and opens the release page. Bridge `window.prepro.updates`; UI `ui/src/pages/Updates.tsx`.
  Checks: `tests/desktop/updater_check.js` (CI ui job); desktop.yml fails without `latest*.yml`.
- **v0.9.0 (released 2026-11-06; CHANGELOG [0.9.0], QA "v0.9"): photo reels** (the user's priority now: lifestyle and vlogs),
  the v0.8.0 desktop start-up crash fixed (`cli._safe_output`), gaming Shorts.
  - Photos: `media/probe.photo_exif` (orientation, capture time with its offset, GPS); `analyze/pipeline._image_shot`
    writes an upright working copy (`photo_copy`, ≤ 2560 px) and judges sharpness by the sharpest tile or the face;
    `visual.duplicate_groups(prefix="burst")`; ANALYSIS_VERSION 12; genre `photo_reel` (CONTEXT_VERSION 5).
  - Brain: `BasicBrain.photos/text_lines/photo_title/_cover_score/_reel_grid/_story_photo_reel/_polish_photo_reel`.
    The grid is the song's detected beats from the strongest section's downbeat; every item length is a whole number
    of beats (`_beat_at`). One photo: line slots in half bars. `MusicCue.offset` fixes the song's start.
  - Compiler: `photo_motion` (pans ≤ 6 %/s, push/pull 1.0↔1.07, `Transform.fit` for group photos and panoramas via
    `analyze.visual.photo_fills`), `_seamless_loop`, `_beside_face` (`Item.text_y` / `text_scale`), text anchors
    `t:<seconds>`.
  - Render: `export/render.photo_frames` draws photo frames with OpenCV (sub-pixel), piped through
    `media/encoders.encode_frames`; frame counts from rounded cut points; true-peak `_limit`; loudness top-up.
  - Captions: style `photo`, `balance_lines` / `text_block` measured with the bundled fonts (`LIBASS_WIDTH` calibration).
  - `analyze/sound.music_info` downbeats from chord changes + low end.
  - Brief: `Text:` block → `HardRule(kind="text_line")`; compliance checks each line word for word.
  - Revisions: `StoryItem.beats` (the compiler's `_beat_len` lays photos on the song's grid), lines anchored `photo:<i>`;
    keys `cover:<photo>` (next cover from `Direction.hooks`), `shot:<photo>` (bring back, `revise._insert_photo`),
    `photomotion` (`Knobs.photo_motion`), `loop:<photo>`; `revise._swap_cover/_reel_rhythm` keep the rhythm.
  - Fixtures `photo_dump` (11 photos: sideways, burst, blurry, dark, a group of three, EXIF times out of file order)
    and `photo_single` (one portrait + a `Text:` brief); `fixtures/visual.photo` writes phone-style EXIF and
    `photo_face` draws faces the detector finds (CI has no real media). Tests: `tests/e2e/test_p6_photo_reels.py`,
    `tests/unit/test_p6_photo_units.py`.
- **Gaming Shorts (in v0.9.0):**
  - `analyze/visual.find_facecam` → `ClipAnalysis.facecam` (ANALYSIS_VERSION 11)
  - `Item.place` panels in the renderer
  - `compiler._facecam_layout` (stacked 9:16, `Knobs.layout`, `layout:<asset>` rejection) and `_facecam_moments`
    (`facecam` cue on the biggest win)
  - gaming fails (`BasicBrain.FAIL/WIN`, a fail meme keyed `<shot>@<t0>`)
  - a 9:16 gaming direction is offered next to the 16:9 one
  - fixture: a drawn streamer webcam + a planted death; FIXTURE_VERSION 6
- **Next, at the user's request: more lifestyle and vlog formats** (photo reels are done). Gaming is paused.
- **v0.8.0 (released 2026-11-05; CHANGELOG [0.8.0], QA "v0.8"):**
  - GPU video encoding (`media/encoders.py`):
    - candidates NVENC → Quick Sync → AMF, each after a real test encode
    - "auto" times a grainy render-like encode once per PC/size (`<data>/encoders.json`) and uses a GPU only when
      it is ≥ 15 % faster than x264
    - a mid-render GPU failure is redone on the CPU
    - `Settings.render.encoder` / `PREPRO_ENCODER`
  - Podcast two-shots:
    - seats + mouth movement (`analyze/visual._seats/_mouth_series`), a speaker per line
      (`analyze/speakers.assign_speakers`), cross-speaker "retakes" undone
    - `BasicBrain._story_dialogue` cuts conversations in order; `responds()` finds replies/echoes
    - `compiler.speaker_frame` frames the speaker in 9:16 crops (turn-based hold 1.2 s, 0.8 s reaction shots for
      exclamations); `speaker:<line>` rejection keeps the current framing
    - cringe guard `framing_gap`
  - Captions: one position per video against the face on screen (`compiler._face_lookup` in output coordinates,
    `captions._place`).
  - Fixture `podcast_duo`; FIXTURE_VERSION 5; ANALYSIS_VERSION 10.
- **v0.7.0 (released): the gaming pack + Windows fixes.** The first full run on a Windows PC; see QA "v0.7 on Windows".
  - Gaming: `analyze/sound.impacts`, `BasicBrain._game_events` / `_story_gaming` (cold open, plays with build-up,
    replay, payoff), callouts; the compiler handles talky shot windows (full volume, captioned) and the `replay` role.
  - Windows fixes:
    - pocketsphinx pinned `<5.1`
    - a speech-failure warning (`asr.failed_note`)
    - Whisper picks the GPU only when cuBLAS/cuDNN load, with a CPU fallback (`asr.gpu_unusable`, `whisper_device`)
    - CLI connectors resolve npm `.cmd` shims (`providers.launch_command`), use `--system-prompt-file`, and pass
      UTF-8 bytes
    - espeak-ng fixtures read their text from a UTF-8 file
  - Desktop CI: the Linux ffmpeg download retries, then falls back to BtbN. v0.6.0 has no Linux installers; re-run
    its desktop job from the Actions tab if they're needed.
  - Verified on Windows: every engine test file, one at a time, slow render tests included.
    - Real footage passed with PocketSphinx and with Whisper.
    - `scripts/check_asr.py`: Whisper small 0 % WER on JFK, PocketSphinx 50 %.
    - Not run on Windows: the browser UI test (needs Playwright) and the desktop smoke test (Linux/Xvfb).
- v0.6.0: Editor's Craft v2 (released).
  - `knowledge/craft.yaml` technique cards
  - J/L splits (`compiler._apply_split_edits`), open loops and re-hooks (`basic._open_loop`/`_rehooks`)
  - dead-zone fixes (`editlint._fix_deadzone`), comedy timing (`speech_pieces` lead/hold) and comedy detection
  - montage flow + loop endings (`basic._flow_order`), cringe guard (`lint/ghinn.py`), path previews
    (`previews.py`)
- v0.5.0: Phase 2 has started.
  - `repurpose.py`: Long → Shorts.
  - `packaging.py`: thumbnails, titles, chapters, description.
  - `style.py`: Style DNA from `style/` reference videos → knobs (pace, `shot_len`, `tightness`, captions,
    effects, length).
- v0.4.0: M0–M6 done. The desktop app has three parts:
  - `desktop/`: Electron main/preload/splash + electron-builder config
  - `scripts/build_engine.py`: PyInstaller, one folder → `dist/prepro-engine`
  - CI (`.github/workflows/desktop.yml`, called by `release.yml`): AppImage + .deb + NSIS with bundled,
    checksum-verified ffmpeg
- v0.3.0: M0–M5. The review app is `prepro ui`:
  - `server/app.py`: FastAPI with jobs + SSE, token, Host guard
  - `ui/`: React + Vite + TS; the build goes to `src/prepro/server/static` and is committed
  - `revise.py`: suggestion keys, ops replay, comment rules, AI revise pass
- v0.2.0: M0–M4.
  - `prepro demo|testmedia|analyze|directions|build|export|brains|doctor` work end to end.
  - Basic (rules) brain, or an AI brain through any connector: Claude Code CLI, Codex CLI, Anthropic, OpenAI,
    xAI, OpenRouter, Gemini, Ollama.
  - Exports: FCP7 XML, OTIO/.kdenlive, MLT, phone pack, SRT/VTT, ProRes 4444 overlay, HTML editor brief.
  - See `CHANGELOG.md` and `docs/QA.md` (taste log).
- Main modules:
  - `analyze/` (pipeline, asr, speech, visual, sound, context)
  - `brain/basic.py` (rules) and `brain/ai.py` (AI passes)
  - `brain/providers/` (connectors, privacy, sent log)
  - `brief/` (parse, resolve), `assist/` (music, looks), `timeline/` (compiler, captions)
  - `lint/` (editlint, critic)
  - `export/` (render, nle = FCP7/OTIO/MLT/captions, package = phone pack + editor brief + export_all)
  - `engine.py` (high-level API)
  - `knowledge/` (playbooks, memes, hooks, emotions, sfx, broll concepts, constitution)
- Known gaps:
  - **Story re-ordering from the AI critic is not auto-applied.** It is only reported.
  - **FCP7 Basic Motion centre values** follow the Premiere convention (offset ÷ sequence size, per axis). This
    needs a real import check, as does the `.kdenlive` file.
  - **MLT files carry their `<profile>`.** Shotcut uses it; the `melt` CLI needs `-profile` (see the M4 test).

## Set up a PC
Run one test file per command; all at once can run out of memory. Use `.venv\Scripts\` on Windows.
- **Linux:** apt `espeak-ng melt sox fonts-noto-core ffmpeg`, then the commands below.
- **Windows** (done on the current dev PC, see *Environment notes*):
  - `winget install astral-sh.uv eSpeak-NG.eSpeak-NG`, and put `C:\Program Files\eSpeak NG` on PATH
  - ffmpeg via `choco install ffmpeg`
  - Shotcut for `melt` (optional; only the MLT render test needs it)
  - without espeak-ng, the speech-based tests are skipped, not run
```bash
git clone https://github.com/buildcool/PrePro.git && cd PrePro && git checkout dev
uv venv --seed --python 3.12 .venv
uv pip install --python .venv -e ".[asr,ai,geo,export,dev]"
.venv/bin/prepro doctor
.venv/bin/prepro testmedia fetch
.venv/bin/prepro models --download small                  # Whisper; ~480 MB from huggingface.co
.venv/bin/python scripts/check_asr.py                     # word error rate per recogniser on real speech
.venv/bin/pytest tests/e2e/test_p4_gaming.py -m "not live" # one file per command
```

## Release
1. Set the version in `pyproject.toml`, `src/prepro/__init__.py`, `desktop/package.json` (and the two root entries in
   `desktop/package-lock.json`).
2. In `CHANGELOG.md`, turn `## [Unreleased]` into `## [X.Y.Z] — <date>`; write `docs/releases/vX.Y.Z.md`.
3. Commit and push `dev`, wait for CI to be green on Ubuntu and Windows.
4. `git push origin dev:main`. The `release` workflow tags it and builds the wheel, sdist and installers. Check that
   the run *and* its desktop jobs succeeded and that the release has the `.exe`, `.AppImage` and `.deb`.

## How to test
- `uv pip install --python .venv -e ".[asr,ai,geo,export,dev]"`; apt `espeak-ng melt sox fonts-noto-core`.
- UI: `npm --prefix ui install && npm --prefix ui run build`. The browser test (`tests/ui`, slow) needs node +
  playwright.
- Run tests with `.venv/bin/pytest` (pytest's `pythonpath` puts the repo root on `sys.path` for `tests.conftest`).
- `.venv/bin/prepro testmedia fetch` (real media into ~/.cache/prepro/testmedia), then
  `.venv/bin/python -m pytest tests -q` (synthetic shoots are cached in /tmp/prepro-test-shoots).
- Review storyboards in `<shoot>/.prepro/qa/` after `prepro build`.

## Environment notes (Windows dev PC, from v0.7)
- Windows 11, i9-14900HX, 16 GB, RTX 4070 (driver only: no cuBLAS, so Whisper runs on the CPU), Intel UHD.
- PyPI and GitHub (Fastly) download at about 200 KB/s here; Hugging Face is fast (about 8 MB/s). uv puts every
  download on one HTTP/2 connection. For big installs, fetch the large wheels in parallel with `curl -Z`, check them
  against the PyPI JSON sha256, `uv pip install --no-deps` them, then run the normal install.
- C: has little free space; caches go on D:: `UV_CACHE_DIR`, `PREPRO_TEST_SHOOTS` (a path with a space, on purpose),
  `TMP`/`TEMP`.
- MinGW gcc is on PATH and MSVC is not. Anything compiled at install time is built with MinGW and may not load in
  Python, which is how pocketsphinx broke.
- The `gh` CLI isn't installed. Pushes use the stored `buildcool` credential (remote URL
  `https://buildcool@github.com/...`).
- **Commit authorship (asked by the owner):** author `buildcool <331665223+buildcool@users.noreply.github.com>`,
  set repo-locally with `git config user.name/user.email`, plus the trailer
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. The PC's global git identity is someone else's.
- CI status comes from the public API (`/repos/buildcool/PrePro/actions/runs`). Job logs need admin rights, so they
  can't be read anonymously.

## Environment notes (cloud container)
- Network policy blocks huggingface.co (Whisper models), wikimedia, archive.org, pexels/pixabay/freesound,
  blender.org, youtube. Reachable: PyPI, npm, apt, raw.githubusercontent.com, Google Fonts.
- So Whisper ASR cannot be exercised here; PocketSphinx (bundled English model) and transcript sidecars
  are used for end-to-end tests. Never report Whisper results as tested here.
- The `gh` CLI token is invalid in the container. git push works through the proxy, and the repo is public,
  so read CI status and job logs anonymously:
  - status: `curl https://api.github.com/repos/buildcool/PrePro/actions/runs`
  - logs: `.../actions/jobs/<id>/logs`
- Releases are created by the workflow on `main`.

## Desktop notes
- The frozen engine is about 810 MB unpacked:
  - llvmlite 153 MB (numba, used by librosa)
  - PyAV's ffmpeg 126 MB (used by faster-whisper)
  - OpenCV 150 MB
  - ctranslate2 140 MB
- Ideas to trim it:
  - stub `av` (we feed Whisper numpy audio)
  - drop pocketsphinx from desktop builds
  - UPX-compress on Windows
- OTIO plugin adapters must ship as `.py` files: OTIO loads them by path.
- electron-builder needs an `author.email`. It is set to `buildcool@users.noreply.github.com`; replace it with the
  real contact before public distribution.
- Not code-signed. Windows SmartScreen will warn until there is a signing certificate.
- ffmpeg is GPL. It ships as separate executables with its licence text, which is mere aggregation. A legal
  review is still needed before commercial distribution.

## Next steps
0. Two-shots, later: multi-camera podcasts (one camera per person, synced by audio), a stacked split-screen
   layout for rapid back-and-forth, and 16:9 "virtual multicam" (wide ↔ punch-in on the speaker).
1. **Genre packs, more:**
   - lifestyle/vlog (the user's priority): see "Lifestyle formats" in `docs/QA.md` (v0.9) for the researched list;
     photo reels are done. HEIC photos (iPhone default) need `pillow-heif`; Live Photos are a still + a 3 s clip.
   - lifestyle "satisfying moment" detection
   - gaming (paused): HUD/kill-feed flashes
   - known limit: a 174 BPM drum'n'bass track is tracked at half time (87 BPM) with the beat on the snare, so its
     bar lines are off; the beat tracker, not the downbeat finder, would need a tempo prior for fast genres
2. **Phase 2**, more:
   - AI titles/thumbnail text through the brain, as a `package` pass
   - stock/GIF search
   - VO recording + scratch TTS
   - privacy blur
3. UI ideas not done yet:
   - drag-to-trim on the timeline
   - a waveform in the voice lane
   - a meme/music browser with alternatives
   - saved brief templates
   - a creative-freedom slider in the brief step
