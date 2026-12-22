"""Typed notes on the reels the phone makes (a photo reel, a day in my life, your words on video): every reply says
what really happens. A cut on the beat holds whole beats, so "faster" / "let it breathe" change how many beats a shot
holds; a photo with words stays until they can be read; a clip can't be held past its own end (that would end a shot
off the beat); slow-mo needs video; a photo reel's hook is its cover; "cut this" on the closing loop takes the loop
out. The same shoots are the iPhone app's test data (ios/.../Golden)."""
import json
from pathlib import Path

import pytest

from prepro import revise as R
from prepro.schema.analysis import ProjectAnalysis
from prepro.schema.brief import CreatorBrief
from prepro.schema.plan import Direction, PolishPlan, StoryPlan
from prepro.schema.timeline import Timeline
from prepro.timeline.compiler import compile_timeline

G = Path(__file__).resolve().parents[2] / "ios/PreProCore/Tests/PreProCoreTests/Golden"


def _shoot(name: str) -> dict:
    if name == "photos":
        return json.loads((G / "photos/shoot.json").read_text(encoding="utf-8"))
    return {k: json.loads((G / name / f"{k}.json").read_text(encoding="utf-8"))
            for k in ("analysis", "brief", "direction", "story", "polish", "timeline")}


def _load(name: str):
    sh = _shoot(name)
    pa = ProjectAnalysis.model_validate(sh["analysis"])
    pa.root = ""
    return (pa, CreatorBrief.model_validate(sh["brief"]), Direction.model_validate(sh["direction"]),
            StoryPlan.model_validate(sh["story"]), PolishPlan.model_validate(sh["polish"]), Timeline.model_validate(sh["timeline"]))


def _note(name: str, text: str, t: float):
    pa, brief, d, story, polish, base = _load(name)
    ops, reply = R.interpret(text, t, base, pa, d, story, brief.rules)
    s2, p2, d2 = R.apply_ops(ops, story, polish, d, pa, brief)
    return ops, reply, base, compile_timeline(pa, d2, s2, p2, brief)


def _starts(name: str) -> list[float]:
    base = _load(name)[-1]
    pics = sorted((i for i in base.items if i.track == "V1"), key=lambda i: i.rec_in)
    return [round(p.rec_in + 0.2, 2) for p in pics]


@pytest.mark.parametrize("name", ["photos", "day_in_life", "text_reel"])
@pytest.mark.parametrize("text", ["faster", "too slow", "let it breathe"])
def test_faster_and_slower_say_what_really_happens(name, text):
    for t in _starts(name):
        ops, reply, base, tl = _note(name, text, t)
        changed = abs(tl.duration - base.duration) > 0.01
        assert bool(ops) == changed, (name, text, t, reply)
        if ops:
            assert "still on the beat" in reply and "40 %" not in reply and "50 %" not in reply


def test_a_photo_with_words_and_the_loop_say_why_they_stay():
    _, reply, _, _ = _note("photos", "faster", 0.3)
    assert "carries words" in reply
    ops, reply, base, tl = _note("photos", "cut this", _starts("photos")[-1])
    assert [o.key for o in ops] == ["loop:I09.k0"] and "loop" in reply
    assert not any(i.role == "loop" for i in tl.items) and tl.duration < base.duration


def test_slow_mo_needs_video_and_a_photo_reels_hook_is_its_cover():
    ops, reply, base, tl = _note("photos", "slow-mo", 6.19)
    assert not ops and "needs video" in reply and tl.duration == base.duration
    ops, reply, _, _ = _note("photos", "different cover", 0.3)
    assert [o.op for o in ops] == ["hook"] and reply.startswith("Switched the cover")
    ops, reply, _, _ = _note("day_in_life", "another hook", 0.3)
    assert not ops and "hook" in reply


def test_a_clip_is_not_held_past_its_end():
    ops, reply, base, tl = _note("text_reel", "let it breathe", 0.3)
    assert not ops and "can't hold any longer" in reply and tl.duration == base.duration
