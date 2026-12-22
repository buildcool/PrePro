# PrePro roadmap: better, and usable on every device (from 2026-12-22)

This plan follows v0.12.4 and the iPhone milestones in `docs/IOS_PLAN.md` (M0–M7). It reorders what is left so
that each step leaves something a creator can use, on the phone or the PC, and adds what is missing for iPad, Mac,
Android and "any screen in the house". Every step ends the same way: tests green on GitHub (Ubuntu, Windows, the
Mac), a release (desktop version, iPhone test build), and HANDOFF, CHANGELOG and QA updated.

The bar does not change: think like the world's best professional editor. Nothing may feel like random stitching
(ghinn, chhidh). Every decision carries its reason and can be turned off. Footage never leaves the device; only text
and thumbnails go to an AI, never file names, paths or exact GPS.

## Where it stands
- **Desktop (Windows, Linux):** v0.12.4. Photo reels, day in my life, your words on video, talking formats,
  podcasts, gaming, exports to Premiere/Resolve/phone apps. Unreleased on `dev`: push-ins that zoom on their
  subject, reframing that pans like a camera operator, two distinct action moments per clip.
- **iPhone:** M1 (photo reels) is done in the test build: read and judge photos, cut, play live, export 1080×1920,
  ✓/✕ on every decision. M2's engine is ported and checked against the desktop (video analysis, a clip's sound,
  the day shoot, the two video formats' timelines, video framing). Not yet: drawing video frames into the export,
  the clips' own sound in the mix, and the app screens for video.
- **iPad, Mac, Android, web:** nothing specific yet. The iPhone app runs on iPad as a stretched phone app.

## Phase A: green and shipped (now)
1. **iOS CI green.** All 66 engine tests pass on the Mac; one simulator test (turn a decision off and back on)
   times out. Make the test say what the app shows when it fails, find the cause, fix it.
2. **Desktop v0.12.5:** push-ins, reframing and action moments (already on `dev`, green on Ubuntu and Windows).
3. **iPhone test build** with the vertical-clip and clock fixes, on `ios-nightly`.

## Phase B: video reels on the phone (finishes M2)
1. **Video frames in the export.** ReelRenderer reads each clip in order with AVAssetReader, picks the frame the
   desktop's ffmpeg would show, and frames it with `VideoFrame.window` (already matching the desktop to 1e-9).
   Checked against desktop renders of the day shoot frame by frame, as the photo reel is.
2. **The clips' own sound** under the song: the desktop's levels, ducking and fades, then loudness as now.
3. **The app screens:** one home screen with three big cards (Photo reel, Day in my life, Your words on video).
   - Videos come from Photos with their clock and place.
   - "Your words on video" takes typed lines.
   - Each has a sample to try without your own footage, as the photo reel has.
   - The review screen, live preview, ✓/✕ and export are shared by all three.
4. **Live preview for video reels:** an AVComposition built from the timeline (cuts, speed, framing as a layer
   instruction), so playback is instant and the export is the exact render.

## Phase C: usable on every device
**iPhone, one hand:**
- Big tap targets at the bottom, progress that survives leaving the app (background task with "your reel is
  ready" notification), resume after the app is closed.
- Dynamic Type, VoiceOver labels on every control, dark mode, haptics on ✓/✕.
- Share straight to Instagram Reels / YouTube Shorts with the share sheet; save to Photos.
- Heat and battery: lighter analysis when the phone is hot or on low power, and say so.

**iPad (same app, its own layout):**
- Preview and decisions side by side; the timeline under them.
- Drag and drop photos, videos and songs from Files or other apps.
- Keyboard: space plays, ← → step, X turns the selected decision off, ⌘E exports.
- Stage Manager and Split View sizes.

**Mac (no new app):** the iPad app on Apple Silicon Macs ("Designed for iPad"), checked to work with a mouse and
keyboard, at no extra cost.

**Desktop (Windows, Linux):**
- First-run guide: pick a shoot folder, see a sample project in under a minute.
- Drag a folder onto the window; recent projects on the home screen.
- The same keyboard shortcuts as the iPad review screen.
- A "lighter PC" mode for laptops without much memory (smaller analysis, one job at a time).

**Any phone or tablet in the house, including Android:**
- **Review from any browser on your Wi-Fi.** The desktop shows a QR code; scanning it opens the review screen in
  the phone's browser (Android, iPhone, a tablet) to watch the cut and ✓/✕ on the sofa. The PC does the work and
  keeps the footage; the phone only streams a small preview.
- Security: off by default; LAN only; a one-time code in the QR and a per-device token, revocable in Settings;
  read-only file access.
- This is also the first half of M6 (the iPhone handing heavy work to the PC).

**One project, both devices:**
- A `.prepro` project bundle (analysis, decisions, timeline, small proxies) that the phone and the PC both open.
  Start on the phone, finish on the PC with the full engine and your AI plan, and back.

## Phase D: taste and steadiness
- Action moments: rank near-equal moments steadily so tiny picture changes never swap them; find a jump's apex,
  not its take-off.
- Shot boundaries that don't move with one level of noise (the echo clip).
- The critic looks at every finished reel (storyboard in `.prepro/qa/`) and fixes what an editor would: a cut
  inside a word, a moment repeated, text too fast to read, a jump cut it couldn't hide.

## Phase E: the rest of the iPhone plan
M3 (AI editor: Apple on-device and bring-your-own-key), M4 (talking formats), M5 (real-phone polish with your
footage), M6 (PC companion, built on Phase C's Wi-Fi review), M7 (App Store, when you decide to pay for it).

## Order of work
A1 → A2 → A3 → B1 → B2 → B3 → B4 → Wi-Fi review (C) → iPad layout (C) → iPhone one-hand polish (C) → desktop
first-run (C) → D → E. Each item is committed and pushed as it goes (backups on `wip/render`), and released when
it is green.
