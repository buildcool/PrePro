"""A day in my life with no song in the music folder still gets cut: the moments on a steady beat, and a brief for the
song that would carry it (this used to crash: the brief was asked for without the cut's pace)."""

from __future__ import annotations

from pathlib import Path

from prepro.brain.basic import BasicBrain
from prepro.schema.analysis import ProjectAnalysis
from prepro.schema.brief import CreatorBrief
from prepro.schema.media import AssetKind
from prepro.schema.plan import Direction

GOLDEN = Path(__file__).resolve().parents[2] / "ios" / "PreProCore" / "Tests" / "PreProCoreTests" / "Golden" / "day_in_life"


def test_a_day_without_a_song_is_cut_on_a_steady_beat():
    pa = ProjectAnalysis.model_validate_json((GOLDEN / "analysis.json").read_text(encoding="utf-8"))
    pa.assets = [a for a in pa.assets if a.kind != AssetKind.MUSIC]
    d = Direction.model_validate_json((GOLDEN / "direction.json").read_text(encoding="utf-8"))
    brain = BasicBrain(pa, CreatorBrief())
    story = brain.story(d)
    assert len(story.items) >= 3 and "steady beat" in story.why
    polish = brain.polish(d, story)
    assert len(polish.music) == 1 and polish.music[0].track_id is None and polish.music[0].brief.search_terms
