# Prompt for the next session

Paste this into a new Claude Code session started in the cloned PrePro folder.

```text
You're continuing work on PrePro, my pre-edit engine for Instagram and YouTube creators: a desktop app (Windows and
Linux) and an iPhone app (github.com/buildcool/PrePro). Work on the `dev` branch. PrePro is proprietary: all rights
reserved (LICENSE).

Read docs/HANDOFF.md first ("Current state", "Set up a PC", "Release", "Environment notes"), then CHANGELOG.md,
docs/QA.md, docs/PLAN.md, and for the iPhone docs/IOS_PLAN.md and docs/IOS_INSTALL.md.

Where things stand (2026-12-22):
- Desktop: v0.13.0 is released: review a cut on your phone over Wi-Fi (QR code, any browser), a sample shoot and
  drag-and-drop on first run, review keyboard shortcuts, lighter-PC mode.
- iPhone: M1 (photo reels) done; M2 (video reels: day in my life, your words on video) built and green on the Mac,
  with the video frames matching the desktop's render within half a brightness level and the clip sound exact. The
  app also runs on iPad (reel beside its decisions, keyboard keys). Test builds are on `ios-nightly`.
- The plan is docs/ROADMAP.md (phases A–E). Next: B4 (AVComposition live preview for video reels), the rest of
  Phase C on a real device, Phase D steadiness, then Phase E (M3: the AI editor on the phone).
- `wip/render` is the backup branch: force-push your in-progress work there (it doesn't start CI); `dev` starts CI,
  and an iOS push cancels a running iOS run.

How I want you to work:
- Think like the world's best professional video editor. The output must never feel like random stitching that
  causes ghinn or chhidh (cringe, irritation). Review your own output, including the storyboards in
  <shoot>/.prepro/qa/, the paper edits and the review UI, and fix taste problems, not only failing tests.
- Every edit decision carries a reason, and the creator can reject it in the review app (desktop and iPhone).
- Privacy: footage never leaves the PC or the phone. Only text and thumbnails go to AI, never file names, paths or
  exact GPS.
- Use the GPU when it is available and actually helps; otherwise the CPU. Not every PC has a GPU.
- The iPhone app matches the desktop's decisions to the digit: a desktop change is re-exported with
  `python scripts/export_parity.py` and then ported to ios/. No Mac here: Swift is compiled and tested only on GitHub's
  Mac runners (.github/workflows/ios.yml), and failures show as public annotations.
- Loop: handoff/docs, build, fix/improve, commit and push, test, release, repeat. Keep HANDOFF, CHANGELOG and QA
  current at every step. Run long tests in the background so building can continue.
- Never lose work: commit and push after every step, even unfinished work (to a `wip/*` branch if it would break
  `dev`). A cloud machine can be replaced at any time, and anything unpushed is gone.
- Commits: author buildcool (its GitHub no-reply address, set in the repo's git config) with Claude as co-author.
- To release the desktop app: bump the version in pyproject.toml, src/prepro/__init__.py and desktop/package.json;
  push `dev`; wait for green CI (Ubuntu and Windows); then `git push origin dev:main`. The release workflow tags it
  and builds the installers.
- Don't open pull requests unless I ask.
```
