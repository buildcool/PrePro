# Prompt for the next session

Paste this into a new Claude Code session started in the cloned PrePro folder.

```text
You're continuing work on PrePro, my pre-edit engine for Instagram and YouTube creators: a desktop app (Windows and
Linux) and an iPhone app (github.com/buildcool/PrePro). Work on the `dev` branch. PrePro is proprietary: all rights
reserved (LICENSE).

Read docs/HANDOFF.md first ("Current state", "Set up a PC", "Release", "Environment notes"), then CHANGELOG.md,
docs/QA.md, docs/PLAN.md, and for the iPhone docs/IOS_PLAN.md and docs/IOS_INSTALL.md.

Where things stand:
- Desktop: v0.12.3 is released. `dev` adds the Montserrat fix: words on videos are drawn in real Montserrat on every
  PC. Before, libass silently used a fallback such as Inter Bold. See CHANGELOG [Unreleased]. It was reviewed on a
  rendered reel (docs/QA.md) and reads well; release it as v0.12.4 when you're around to watch the release run.
- iPhone (milestone M1, the photo reel): the reel renders on the phone as on the desktop. It plays live with its
  song, becomes a 1080×1920 video, and can be shared or saved to Photos. Each decision has ✓/✕, and there's a sample
  day for trying it. All of it is green on the Mac CI; test build 28 is on `ios-nightly`. Next: the testers' run on
  the iPhone 17 Pro and 17 (docs/IOS_INSTALL.md "M1") and fixing what they find, then M2.
- The `wip/render` branch is an old backup (GitHub refused its deletion); everything in it is on `dev`.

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
