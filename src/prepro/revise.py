"""Revisions: accept/reject suggestions and timeline comments → plan edits → instant recompile.

The build's story/polish plans stay untouched. A revision is a list of operations replayed on top of them, so
every choice can be undone, and the same choices are re-applied after a rebuild (keys are stable analysis ids).
No AI is needed for the common notes an editor gets ("remove that zoom", "big text: ₹500 only", "meme here",
"faster here", "cut this", "change the song"); an AI connector can interpret the rest.
"""

from __future__ import annotations

import re
from pathlib import Path
from typing import Literal

from pydantic import BaseModel, Field

from . import knowledge as K
from .project import Project
from .schema.analysis import ProjectAnalysis
from .schema.media import AssetKind
from .schema.plan import Direction, EffectCue, PolishPlan, StoryItem, StoryPlan
from .schema.timeline import Suggestion, Timeline

OpKind = Literal["reject", "accept", "add", "drop", "trim", "speed", "whole", "swap_track", "music_gain", "captions", "hook"]


class Op(BaseModel):
    op: OpKind
    key: str | None = None            # suggestion key: fx:zoom:C01.w14 · seg:C01.s3 · shot:C04.k1 · item:C02.k0 · music:a,b · captions …
    ref: str | None = None            # story ref for drop/trim/speed/whole, sections for music ops ("a,b")
    cue: EffectCue | None = None      # for add
    value: float | str | None = None
    why: str = ""
    comment_id: str | None = None     # set when the op came from a timeline comment


class Comment(BaseModel):
    id: str
    t: float
    text: str
    status: Literal["applied", "partly", "not_understood"] = "applied"
    reply: str = ""                   # what the engine did, in words
    source: str = "rules"             # rules | ai


class Revision(BaseModel):
    timeline_id: str
    ops: list[Op] = Field(default_factory=list)
    comments: list[Comment] = Field(default_factory=list)


# ------------------------------------------------------------------ applying ops to plans
def _find(story: StoryPlan, ref: str) -> int | None:
    return next((k for k, it in enumerate(story.items) if it.ref == ref), None)


def _fx_match(c: EffectCue, key: str) -> bool:
    body = key[3:]                                   # "zoom:C01.w14" or "text:end|Follow for part 2"
    typ, _, rest = body.partition(":")
    at, _, text = rest.partition("|")
    if c.type != typ:
        return False
    if c.at != at and not (typ in ("broll",) and c.asset == at):
        return False
    return not text or (c.text or "")[:24] == text


def _seg_or_shot(pa: ProjectAnalysis, ref: str):
    try:
        return pa.segment(ref), None
    except KeyError:
        pass
    try:
        return None, pa.shot(ref)
    except KeyError:
        return None, None


def _insert_ref(story: StoryPlan, pa: ProjectAnalysis, ref: str, role: str) -> None:
    """Put a line/shot back where it belongs: next to its neighbours from the same clip, else the same day/place."""
    if _find(story, ref) is not None:
        return
    seg, shot = _seg_or_shot(pa, ref)
    obj = seg or shot
    if obj is None:
        return
    aid, t0 = obj.asset_id, obj.t0
    same = []
    for k, it in enumerate(story.items):
        s2, h2 = _seg_or_shot(pa, it.ref)
        o2 = s2 or h2
        if o2 is not None and o2.asset_id == aid:
            same.append((k, o2.t0))
    pos = None
    if same:
        before = [k for k, tt in same if tt < t0]
        pos = (max(before) + 1) if before else min(k for k, _ in same)
    else:
        ca = pa.clips[aid]
        cl = (ca.day_index, ca.place_cluster)
        hits = []
        for k, it in enumerate(story.items):
            s2, h2 = _seg_or_shot(pa, it.ref)
            o2 = s2 or h2
            if o2 is not None and (pa.clips[o2.asset_id].day_index, pa.clips[o2.asset_id].place_cluster) == cl:
                hits.append(k)
        pos = (max(hits) + 1) if hits else max(1, len(story.items) - 1)
    if story.items and pos >= len(story.items) and story.items[-1].role in ("cta", "outro"):
        pos = len(story.items) - 1
    pos = max(1, min(pos, len(story.items))) if story.items else 0
    section = story.items[pos - 1].section if pos and story.items else "main"
    # the creator asked for this exact line back — keep it as spoken (even a lone "uh" can be a beat they want)
    story.items.insert(pos, StoryItem(ref=ref, role=role, section=section, note="kept by you", whole=seg is not None))


def _is_reel(s: StoryPlan) -> bool:
    """A photo reel: its pictures hold whole beats of the song (the compiler lays them on the beat grid)."""
    return any(it.beats for it in s.items) and all(it.section == "reel" for it in s.items)


def _is_day(s: StoryPlan) -> bool:
    """A day in my life: moments in the order they happened, each holding whole beats of the song."""
    return any(it.beats for it in s.items) and not _is_reel(s)


def _insert_moment(s: StoryPlan, pa: ProjectAnalysis, ref: str) -> None:
    """A moment brought back into a day in my life: where it happened in the day, as many beats as most moments hold
    (the compiler lays it on the beat grid from where it starts)."""
    if _find(s, ref) is not None:
        return
    _, shot = _seg_or_shot(pa, ref)
    if shot is None:
        return

    def when(r: str, t0: float | None) -> float:
        _, sh = _seg_or_shot(pa, r)
        img = sh is not None and pa.asset(sh.asset_id).info.is_image
        return _taken(pa, r) + (0.0 if img or sh is None else (t0 if t0 is not None else sh.t0))

    at = when(ref, shot.t0)
    pos = next((k for k, it in enumerate(s.items) if when(it.ref, it.t0) > at), len(s.items))
    counts = [it.beats for it in s.items if it.beats and it.role == "moment"] or [2]
    near = s.items[max(0, pos - 1)] if s.items else None
    s.items.insert(pos, StoryItem(ref=ref, role="moment" if pos else "hook", t0=shot.t0, section=near.section if near else "day",
                                  beats=max(set(counts), key=counts.count), note="brought back by you"))
    if pos == 0 and len(s.items) > 1 and s.items[1].role == "hook":
        s.items[1].role = "moment"


def _beats_after(beats: int, factor: float) -> int:
    """A shot on a cut on the beat made faster (factor < 1: half its beats, at least one) or held longer (half as many
    again, at least one more) — it still lands on the beat."""
    return max(1, beats // 2) if factor < 1 else beats + max(1, beats // 2)


def _taken(pa: ProjectAnalysis, ref: str) -> float:
    from .analyze import clock

    try:
        when = clock.local_time(pa.asset(pa.shot(ref).asset_id).info)      # a clip may carry only its local time
        return when.timestamp() if when else float("inf")
    except KeyError:
        return float("inf")


def _insert_photo(s: StoryPlan, pa: ProjectAnalysis, ref: str) -> None:
    """A photo brought back into a photo reel: in the order it was taken, holding as many beats as most photos do."""
    if any(it.ref == ref and it.role == "photo" for it in s.items):
        return
    photos = [k for k, it in enumerate(s.items) if it.role == "photo"]
    counts = [s.items[k].beats for k in photos if s.items[k].beats]
    beats = max(set(counts), key=counts.count) if counts else 2
    pos = next((k for k in photos if _taken(pa, s.items[k].ref) > _taken(pa, ref)), (photos[-1] + 1) if photos else min(1, len(s.items)))
    section = s.items[0].section if s.items else "reel"
    s.items.insert(pos, StoryItem(ref=ref, role="photo", t0=0.0, section=section, beats=beats, note="brought back by you"))
    _reel_rhythm(s)


def _swap_cover(s: StoryPlan, pa: ProjectAnalysis, new: str, note: str = "cover you picked") -> None:
    """A photo reel opens on another photo: it holds the cover's beats, the loop ending follows it, and the old cover
    goes back among the photos in the order it was taken."""
    if not s.items or s.items[0].ref == new:
        return
    old = s.items[0]
    s.items = [it for it in s.items if not (it.ref == new and it.role == "photo")]
    s.items[0] = old.model_copy(update={"ref": new, "note": note})
    for it in s.items:
        if it.role == "loop":
            it.ref = new
    _insert_photo(s, pa, old.ref)
    _reel_rhythm(s)


def _reel_rhythm(s: StoryPlan) -> None:
    """After photos are added, dropped or swapped: the reel's rhythm again — the cover and the last photo hold two
    counts, every other photo one (a photo with a line on it is held longer by the compiler, until the line reads)."""
    photos = [it for it in s.items if it.role == "photo"]
    if not photos or not s.items[0].beats:
        return
    k = next((it.beats for it in s.items if it.role == "loop" and it.beats), None) or max(1, s.items[0].beats // 2)
    s.items[0].beats = 2 * k
    for it in photos:
        it.beats = k
    photos[-1].beats = 2 * k


def _beat_cut(s: StoryPlan, d: Direction) -> bool:
    """A photo reel, a day in my life or your words on video: every picture holds whole beats of its song."""
    from .brain.basic import BEAT_CUT

    return d.playbook in BEAT_CUT and any(it.beats for it in s.items)


def _on_song(story: StoryPlan, polish: PolishPlan, d: Direction, pa: ProjectAnalysis, brief, track: str) -> tuple[StoryPlan, PolishPlan]:
    """A cut on the beat, rebuilt on another song as if your brief had named it: the song's own strongest start (its
    drop or chorus, with room for the cut), every photo or moment re-planned on its beats for its tempo, your lines on
    its grid — then the editor's checks, as a build does. Swapping only the track would keep the old song's start
    point (a new song starting mid-phrase, or running out and looping back mid-reel) and the old tempo's beat counts."""
    from .brain.basic import BasicBrain
    from .lint.editlint import apply_fixes, lint_timeline
    from .schema.brief import CreatorBrief, HardRule
    from .timeline.compiler import compile_timeline

    b = (brief or CreatorBrief()).model_copy(deep=True)
    name = next((a.name for a in pa.assets if a.id == track), track)
    b.rules = [r for r in b.rules if r.kind != "use_music"] + [
        HardRule(kind="use_music", target=name, anchor="all", arg={"asset": track}, source="your pick in the review", resolved=True)]
    brain = BasicBrain(pa, b)
    s2 = brain.story(d)
    p2 = brain.polish(d, s2)
    findings = lint_timeline(compile_timeline(pa, d, s2, p2, b), pa, d, b)
    if any(f.fix for f in findings):
        p2, s2 = apply_fixes(findings, p2, s2, pa, d)
    before = list(dict.fromkeys(c.track_id for c in polish.music if c.track_id and c.track_id != track))
    unheard = [a.id for a in pa.assets if a.kind == AssetKind.MUSIC and a.id != track and a.id not in before]
    for c in p2.music:
        if c.track_id == track:
            c.alternatives = unheard + before          # "another song" walks through the ones you haven't heard, then back
            c.why = f"your pick: {c.why}"
    return s2, p2


def apply_ops(ops: list[Op], story: StoryPlan, polish: PolishPlan, d: Direction, pa: ProjectAnalysis,
              brief=None) -> tuple[StoryPlan, PolishPlan, Direction]:
    s, p, dd = story.model_copy(deep=True), polish.model_copy(deep=True), d.model_copy(deep=True)
    last_hook = max((k for k, o in enumerate(ops) if o.op == "hook"), default=None)   # the latest hook choice wins
    # another song for a cut on the beat: the cut is rebuilt on it first (as if your brief had named it) and your other
    # choices replay on top; turning the music off before the swap no longer applies — the swap brought music back
    songs = {a.id for a in pa.assets if a.kind == AssetKind.MUSIC}
    swaps = [k for k, o in enumerate(ops) if o.op == "swap_track" and o.value in songs]
    last_swap = swaps[-1] if swaps and _beat_cut(s, d) else None
    if last_swap is not None:
        s, p = _on_song(s, p, d, pa, brief, str(ops[last_swap].value))
    for k_op, o in enumerate(ops):
        if o.op == "hook" and k_op != last_hook:
            continue
        if last_swap is not None and (o.op == "swap_track" or (o.op == "reject" and (o.key or "").startswith("music:") and k_op < last_swap)):
            continue
        key = o.key or ""
        if o.op == "reject":
            if key.startswith("fx:"):
                p.effects = [c for c in p.effects if not _fx_match(c, key)]
            elif key.startswith("item:"):
                ref = key[5:]
                s.items = [it for it in s.items if it.ref != ref]
                p.effects = [c for c in p.effects if c.at not in (ref, f"before:{ref}")]
                if _is_reel(s):
                    _reel_rhythm(s)
            elif key.startswith("seg:"):
                _insert_ref(s, pa, key[4:], "body")
            elif key.startswith("shot:") and _is_reel(s):
                _insert_photo(s, pa, key[5:])
            elif key.startswith("shot:") and _is_day(s):
                _insert_moment(s, pa, key[5:])
            elif key.startswith("shot:"):
                _insert_ref(s, pa, key[5:], "broll")
            elif key.startswith("cover:"):              # another cover: the next best photo the brain offered
                cur = s.items[0].ref if s.items else None
                nxt = next((h for h in dd.hooks if h.refs and h.refs[0] != cur and h.refs[0] != key[6:]), None)
                if nxt is not None:
                    _swap_cover(s, pa, nxt.refs[0], note="cover: the next most striking photo (you turned the first one down)")
            elif key == "photomotion":
                dd.knobs.photo_motion = False
            elif key == "stamps":                       # no time stamps on this day in my life
                p.effects = [c for c in p.effects if not (c.type == "text" and c.intent == "stamp")]
            elif key.startswith("beat:"):
                k = _find(s, key[5:])
                if k is not None:
                    s.items[k].note = (s.items[k].note + " nobeat").strip()
            elif key.startswith("speaker:"):            # don't cut to the speaker here: keep who is on screen
                k = _find(s, key[8:])
                if k is not None:
                    s.items[k].note = (s.items[k].note + " nospeaker").strip()
            elif key.startswith("loop:"):
                ref = key.split(":", 1)[1]
                s.items = [it for it in s.items if not (it.ref == ref and it.role == "loop")]
            elif key.startswith("open_loop:"):
                ref = key.split(":", 1)[1]
                s.items = [it for it in s.items if not (it.ref == ref and it.role == "flashforward")]
                p.effects = [c for c in p.effects if not (c.type == "text" and c.intent == "open_loop" and c.at == ref)]
            elif key.startswith("whole:"):
                k = _find(s, key[6:])
                if k is not None:
                    s.items[k].whole = True
            elif key == "captions":
                dd.knobs.captions = "off"
            elif key.startswith("layout:"):             # no stacked facecam layout: one 9:16 crop of the game
                dd.knobs.layout = "crop"
            elif key.startswith("music:"):
                secs = set(key[6:].split(","))
                for c in p.music:
                    if c.section in secs:
                        c.mode, c.track_id = "none", None
        elif o.op == "accept":
            if key.startswith("fx:"):
                for c in p.effects:
                    if _fx_match(c, key):
                        c.confidence = max(c.confidence, 0.9)
        elif o.op == "add" and o.cue is not None:
            cue = o.cue.model_copy()
            cue.confidence, cue.intent = 1.0, "user"
            if cue.type == "speed":
                p.effects = [c for c in p.effects if not (c.type == "speed" and c.at == cue.at)]
            p.effects.append(cue)
        elif o.op == "drop" and o.ref:
            s.items = [it for it in s.items if it.ref != o.ref]
            p.effects = [c for c in p.effects if c.at not in (o.ref, f"before:{o.ref}")]
            if _is_reel(s):
                _reel_rhythm(s)
        elif o.op == "trim" and o.ref and (k := _find(s, o.ref)) is not None and s.items[k].beats and isinstance(o.value, (int, float)):
            s.items[k].beats = _beats_after(s.items[k].beats, float(o.value))   # on the beat: whole beats, fewer or more
        elif o.op == "trim" and o.ref:
            k = _find(s, o.ref)
            _, shot = _seg_or_shot(pa, o.ref)
            if k is not None and shot is not None and isinstance(o.value, (int, float)):
                it = s.items[k]
                a = it.t0 if it.t0 is not None else shot.t0
                b = it.t1 if it.t1 is not None else min(shot.t1, a + 3.0)
                centre = shot.action_peaks[0] if shot.action_peaks and a <= shot.action_peaks[0] <= b else (a + b) / 2
                new = max(0.8, min(shot.t1 - shot.t0, (b - a) * float(o.value)))
                a2 = max(shot.t0, min(centre - new / 2, shot.t1 - new))
                it.t0, it.t1 = round(a2, 3), round(a2 + new, 3)
        elif o.op == "whole" and o.ref:
            k = _find(s, o.ref)
            if k is not None:
                s.items[k].whole = True
        elif o.op == "swap_track" and o.ref and isinstance(o.value, str):
            for c in p.music:
                if c.section in set(o.ref.split(",")):
                    old = c.track_id
                    # the song you had goes last: "another song" walks through the ones you haven't heard, then back
                    c.alternatives = [x for x in c.alternatives if x not in (o.value, old)] + ([old] if old and old != o.value else [])
                    c.track_id = o.value
                    if c.mode == "none":
                        c.mode = "bed"
                    c.why = "your pick"
        elif o.op == "music_gain" and o.ref and isinstance(o.value, (int, float)):
            for c in p.music:
                if c.section in set(o.ref.split(",")):
                    c.gain_db = max(-12.0, min(6.0, c.gain_db + float(o.value)))
        elif o.op == "captions" and isinstance(o.value, str):
            dd.knobs.captions = o.value  # type: ignore[assignment]
        elif o.op == "hook" and isinstance(o.value, str) and _is_reel(s):
            idx = next((k for k, x in enumerate(dd.hooks) if x.id == o.value), None)
            if idx is not None and dd.hooks[idx].refs:
                _swap_cover(s, pa, dd.hooks[idx].refs[0])
                dd.hooks = dd.hooks[idx:] + dd.hooks[:idx]
        elif o.op == "hook" and isinstance(o.value, str):
            idx = next((k for k, x in enumerate(dd.hooks) if x.id == o.value), None)
            h = dd.hooks[idx] if idx is not None else None
            if h and h.refs and s.items:
                new, old_ref = h.refs[0], s.items[0].ref
                s.items = [it for k, it in enumerate(s.items) if k == 0 or it.ref != new]
                sec = s.items[0].section
                s.items[0] = StoryItem(ref=new, role="hook", section=sec, note=f"hook you picked: {h.kind}")
                old_seg, _ = _seg_or_shot(pa, old_ref)
                if old_seg is not None and old_ref != new and _find(s, old_ref) is None:
                    # the old hook line usually carries the video's promise: keep it, right after the new hook
                    s.items.insert(1, StoryItem(ref=old_ref, role="setup", section=sec, note="the old hook line keeps the promise"))
                dd.hooks = dd.hooks[idx:] + dd.hooks[:idx]      # rotate so "another hook" walks through every option
                if h.text_hook:
                    for c in p.effects:
                        if c.type == "text" and c.style == "hook":
                            c.text = h.text_hook
    return s, p, dd


# ------------------------------------------------------------------ comments → ops (rules)
NEG = r"\b(no|not|remove|delete|drop|cut|kill|lose|get rid of|without|don'?t|hata|hatao|hata do|nikal|nikalo|mat|band)\b"
TYPES = [
    ("zoom", r"\b(zoom|zooms|punch[\s-]?in)\b"),
    ("meme", r"\bmemes?\b"),
    ("sfx", r"\b(sfx|sound effects?|whoosh|swoosh|pop|ding|boom|riser|impact)\b"),
    ("captions", r"\b(captions?|subtitles?|subs)\b"),
    ("text", r"\b(text|title|card)\b"),
    ("transition", r"\b(transitions?|dissolve|whip)\b"),
    ("speed", r"\b(slow[\s-]?mo|slow motion|speed ramp)\b"),
    ("music", r"\b(music|song|track|gaana|bgm)\b"),
    ("broll", r"\b(b[\s-]?roll|overlay|cutaway)\b"),
    ("bleep", r"\b(bleep|beep)\b"),
]
SFX_NAMES = ("whoosh", "pop", "ding", "boom", "riser", "impact")


def _at(tl: Timeline, t: float, tracks=("A1",), roles_skip=("natural",)):
    for it in sorted(tl.items, key=lambda i: i.rec_in):
        if it.track in tracks and it.rec_in - 1e-3 <= t < it.rec_out and it.role not in roles_skip and it.ref:
            return it
    return None


def _word_near(tl: Timeline, t: float, within: float = 1.2) -> str | None:
    wt = tl.meta.get("word_t") or {}
    best = min(wt.items(), key=lambda kv: abs(kv[1] - t), default=None)
    return best[0] if best and abs(best[1] - t) <= within else None


def _near(tl: Timeline, typ: str, t: float, window: float = 3.0, status=("applied",)) -> Suggestion | None:
    c = [s for s in tl.suggestions if s.type == typ and s.payload.get("key") and s.status in status and s.t is not None and abs(s.t - t) <= window]
    return min(c, key=lambda s: abs((s.t or 0) - t)) if c else None


def _music_at(tl: Timeline, t: float) -> Suggestion | None:
    ms = [s for s in tl.suggestions if s.type == "music" and s.status == "applied" and s.payload.get("sections") and s.t is not None and s.t <= t + 0.5]
    return max(ms, key=lambda s: s.t or 0) if ms else None


def _n_beats(n: int) -> str:
    return f"{n} beat" + ("" if n == 1 else "s")


def _mmss(t: float) -> str:
    return f"{int(t // 60)}:{t % 60:04.1f}"


def interpret(text: str, t: float, tl: Timeline, pa: ProjectAnalysis, d: Direction, story: StoryPlan,
              rules: list | None = None) -> tuple[list[Op], str]:
    """One timeline comment → edit ops + a one-line reply. Empty ops = not understood."""
    rules = rules or []
    low = text.strip().lower()
    head = low.split(":", 1)[0]                    # "big text: no regrets" — only the instruction part counts
    neg = re.search(NEG, head) is not None
    typ = next((k for k, rx in TYPES if re.search(rx, head)), None)
    speech = _at(tl, t, ("A1",))
    pic = _at(tl, t, ("V1",), roles_skip=())
    seg_ref = speech.ref if speech else None
    shot_ref = pic.ref if pic and pic.ref and ".k" in pic.ref else None

    # big / small / plain text with the words after a colon (or quotes)
    m = re.match(r"^(?:add\s+)?(big|bold|large|huge|bada|badi|small|subtle|chhota|chhoti)?\s*(?:text|title|likho|likh do|caption)\s*[:\-–]\s*(.+)$", text.strip(), re.I)
    if m and not neg:
        size = (m.group(1) or "").lower()
        style = "big" if size in ("big", "bold", "large", "huge", "bada", "badi") else ("small" if size else "callout")
        words = m.group(2).strip().strip("\"“”'")
        anchor = _word_near(tl, t) or seg_ref or (pic.ref if pic else None)
        if not anchor:
            return [], "There is nothing to pin text to at this point."
        cue = EffectCue(type="text", at=anchor, text=words[:60], style=style, dur=2.2, why="your note")
        return [Op(op="add", cue=cue, why=text)], f"Added {style} text “{words[:40]}” at {_mmss(t)}."

    if neg and typ:
        if typ == "captions":
            return [Op(op="captions", value="off", why=text)], "Captions are off."
        if typ == "music":
            ms = _music_at(tl, t)
            if ms:
                secs = ",".join(ms.payload["sections"])
                return [Op(op="reject", key=f"music:{secs}", why=text)], f"Removed the music from {secs.replace(',', ', ')}."
            return [], "There is no music at this point."
        s = _near(tl, typ, t)
        if s:
            return [Op(op="reject", key=s.payload["key"], why=text)], f"Removed the {typ} at {_mmss(s.t or t)}."
        return [], f"No {typ} near {_mmss(t)} to remove."

    if re.search(r"\b(cut|remove|delete|drop|skip|hatao|nikalo|kaat|kaato|kato)\b", low) and not typ:
        ref = seg_ref or (pic.ref if pic else None)
        if pic is not None and pic.role == "loop" and not seg_ref and any(sg.payload.get("key") == f"loop:{pic.ref}" for sg in tl.suggestions):
            return [Op(op="reject", key=f"loop:{pic.ref}", why=text)], "Took out the loop back to the cover — the reel ends on its last photo."
        if ref and not ref.startswith("fx:"):
            seg, _ = _seg_or_shot(pa, ref)
            what = f"“{seg.text[:50]}”" if seg else "this shot"
            if story.items and story.items[0].ref == ref:
                word = "cover" if _is_reel(story) else "hook"
                return [], f"That is the {word} — pick another {word} instead of cutting it (say “another {word}”)."
            must = any(r.kind == "must_include" and r.target == ref for r in rules)
            return [Op(op="drop", ref=ref, why=text)], f"Cut {what}." + (" Note: your brief said to keep it." if must else "")
        if ref and ref.startswith("fx:"):
            return [Op(op="reject", key=ref, why=text)], "Removed it."
        return [], "Nothing to cut at this point."

    if re.search(r"\b(another|different|better|change|other|swap)\b.*\b(hook|cover)\b|\b(hook|cover)\b.*\b(another|different|better|change)\b", low):
        cur = story.items[0].ref if story.items else None
        alt = next((h for h in d.hooks if h.refs and h.refs[0] != cur), None)
        word = "cover" if _is_reel(story) else "hook"
        if alt:
            note = f" Note: your brief chose the {word} — delete this comment to go back." if any(r.kind == "hook" for r in rules) else ""
            return [Op(op="hook", value=alt.id, why=text)], (f"Switched the {word} to {alt.kind.replace('_', ' ')}"
                                                             + (f" (“{alt.text_hook}”)" if alt.text_hook else "") + "." + note)
        return [], f"There is no other {word} option in this footage."

    if typ == "music":
        ms = _music_at(tl, t)
        secs = ",".join(ms.payload["sections"]) if ms else None
        if re.search(r"\b(change|swap|another|different|other|badlo|dusra|next)\b", low):
            if not ms:
                return [], "There is no music at this point."
            alts = [a for a in ms.alternatives if a != ms.payload.get("track")]
            if not alts:
                alts = [a.id for a in pa.assets if a.kind == AssetKind.MUSIC and a.id != ms.payload.get("track")]
            if not alts:
                return [], "Your music folder has no other track — add one and say “change song” again."
            name = pa.asset(alts[0]).name
            note = " Note: your brief picked the song here — delete this comment to go back." if any(r.kind == "use_music" for r in rules) else ""
            return [Op(op="swap_track", ref=secs, value=alts[0], why=text)], f"Swapped the song to {name}.{note}"
        up = re.search(r"\b(louder|up|more|increase|badhao|tez)\b", low)
        down = re.search(r"\b(quieter|lower|down|softer|less|decrease|kam|dheere)\b", low)
        if ms and (up or down):
            v = 3.0 if up else -3.0
            return [Op(op="music_gain", ref=secs, value=v, why=text)], f"Music {'+' if v > 0 else ''}{v:g} dB here."

    on_beat = next((it.beats for it in story.items if it.ref == shot_ref and it.beats), None) if shot_ref else None
    faster = re.search(r"\b(faster|too slow|speed (it )?up|tighter|tighten|drags?|dragging|boring|jaldi|tez)\b", low) is not None
    slower = not faster and re.search(r"\b(slower|too fast|breathe|let it breathe|hold|longer|ruk|ruko)\b", low) is not None
    if (faster or slower) and shot_ref and on_beat and pic is not None:
        # a cut on the beat: the shot holds whole beats — say what really happens, and when it can't
        if pic.role == "loop":
            return [], "That is the loop back to the cover — it holds one count so the reel replays without a seam. Say “cut this” to take it out."
        if faster and on_beat == 1:
            return [], "This shot already holds a single beat — say “cut this” to drop it."
        n = _beats_after(on_beat, 0.6 if faster else 1.5)
        est = (pic.rec_out - pic.rec_in) * n / on_beat
        shot = pa.shot(shot_ref)
        if pa.asset(shot.asset_id).info.is_image:
            line = next((i.text for i in tl.items if i.kind == "text" and i.text and i.rec_in - 0.05 <= pic.rec_in < i.rec_out), None)
            if faster and line and est < 0.75 + len(line.split()) / 3.0 - 1e-3:
                return [], f"This photo carries words (“{line[:40]}”), so it stays until they can be read."
        elif slower and est > shot.t1 - shot.t0 + 0.05:
            return [], f"This clip is only {shot.t1 - shot.t0:.1f} s long, so it can't hold any longer."
        return [Op(op="trim", ref=shot_ref, value=0.6 if faster else 1.5, why=text)], f"This shot now holds {_n_beats(n)} instead of {on_beat}, still on the beat."

    if faster:
        if shot_ref and not (speech and speech.role != "natural"):
            return [Op(op="trim", ref=shot_ref, value=0.6, why=text)], "Shortened this shot by 40 %."
        return [], "This is talking — I won't speed up speech. Say “cut this” to drop the line, or comment on a B-roll shot."

    if slower and shot_ref:
        return [Op(op="trim", ref=shot_ref, value=1.5, why=text)], "Held this shot 50 % longer."

    if typ == "speed" and shot_ref and pa.asset(pa.shot(shot_ref).asset_id).info.is_image:
        return [], "Slow-mo needs video — this is a photo. Say “let it breathe” to hold it longer."

    if typ == "speed" and shot_ref:
        cue = EffectCue(type="speed", at=shot_ref, value=0.5, why="your note: slow-mo")
        return [Op(op="add", cue=cue, why=text)], "Slow-mo on this shot."

    if typ == "zoom":
        w = _word_near(tl, t)
        if w:
            return [Op(op="add", cue=EffectCue(type="zoom", at=w, value=1.16, why="your note: punch-in"), why=text)], f"Punch-in at {_mmss(t)}."
        return [], "Punch-ins work on talking shots — there is no speech here."

    if typ == "sfx":
        name = next((n for n in SFX_NAMES if n in low), "pop")
        lib = next((a.id for a in pa.assets if a.kind == AssetKind.SFX and name in a.name.lower()), None)
        anchor = _word_near(tl, t)
        if not anchor:
            return [], "SFX are pinned to words for now — put the note on a spoken word."
        cue = EffectCue(type="sfx", at=anchor, asset=lib or f"sfx:{name}", why=f"your note: {name}")
        return [Op(op="add", cue=cue, why=text)], f"Added a {name} at {_mmss(t)}."

    if typ == "meme":
        if not seg_ref:
            return [], "Memes go right after a line — put the note on a spoken line."
        memes = [a for a in pa.assets if a.kind in (AssetKind.MEME_IMAGE, AssetKind.MEME_VIDEO)]
        used = {i.asset_id for i in tl.items if i.role == "meme"}
        pick = next((a for a in memes if any(w in a.name.lower() for w in re.findall(r"[a-z]{3,}", low)) and a.id not in used), None)
        pick = pick or next((a for a in memes if a.id not in used), None) or (memes[0] if memes else None)
        if pick:
            cue = EffectCue(type="meme", at=seg_ref, asset=pick.id, why="your note: meme here")
            return [Op(op="add", cue=cue, why=text)], f"Added the meme {pick.name} after this line."
        cat = next(iter(K.memes()), None)
        hint = f" Try “{cat.name}” (search: {cat.search[0]})." if cat else ""
        return [], "Your folder has no memes yet — add one to a memes/ folder." + hint

    if re.search(r"\b(keep (the )?(pause|um|uh)s?|natural|don'?t cut (the )?pauses?)\b", low) and seg_ref:
        return [Op(op="whole", ref=seg_ref, why=text)], "Kept this line exactly as spoken."

    if _beat_cut(story, d):            # a reel on the beat: only what works on it
        word = "cover" if _is_reel(story) else "hook"
        return [], ("I couldn't turn this into an edit. Try: “faster”, “let it breathe”, “cut this”, “big text: …”, "
                    f"“no music”, “music quieter”, “change song”, “another {word}”.")
    return [], ("I couldn't turn this into an edit. Try: “remove zoom”, “big text: …”, “meme here”, “whoosh”, “faster”, "
                "“cut this”, “change song”, “music quieter”, “another hook”.")


# ------------------------------------------------------------------ recompile
def _paths(proj: Project, tl_id: str) -> dict[str, Path]:
    tdir = proj.sub("timelines")
    return {k: tdir / f"{tl_id}{suffix}" for k, suffix in
            (("tl", ".json"), ("base", ".base.json"), ("story", ".story.json"), ("polish", ".polish.json"), ("rev", ".revision.json"))}


def load_revision(root: str | Path, tl_id: str) -> Revision:
    p = _paths(Project(root), tl_id)["rev"]
    return Revision.model_validate_json(p.read_text(encoding="utf-8")) if p.exists() else Revision(timeline_id=tl_id)


def base_timeline(root: str | Path, tl_id: str) -> Timeline:
    ps = _paths(Project(root), tl_id)
    p = ps["base"] if ps["base"].exists() else ps["tl"]
    return Timeline.model_validate_json(p.read_text(encoding="utf-8"))


def recompile(root: str | Path, tl_id: str, rev: Revision | None = None, *, pa: ProjectAnalysis | None = None):
    """Replay the revision on the build's plans → (timeline, lint findings, rules critic). Saves timeline + revision."""
    from .engine import analysis
    from .lint.critic import rules_critic
    from .lint.editlint import lint_timeline
    from .schema.brief import CreatorBrief
    from .timeline.compiler import compile_timeline

    proj = Project(root)
    ps = _paths(proj, tl_id)
    if not ps["base"].exists():
        ps["base"].write_text(ps["tl"].read_text(encoding="utf-8"), encoding="utf-8")
    base = Timeline.model_validate_json(ps["base"].read_text(encoding="utf-8"))
    rev = rev or load_revision(root, tl_id)
    pa = pa or analysis(root)
    story = StoryPlan.model_validate_json(ps["story"].read_text(encoding="utf-8"))
    polish = PolishPlan.model_validate_json(ps["polish"].read_text(encoding="utf-8"))
    from .repurpose import find_direction

    d = find_direction(root, base.direction_id)
    if d is None:
        raise KeyError(f"direction {base.direction_id} not found for {tl_id}")
    brief = proj.load_model("brief.json", CreatorBrief) or CreatorBrief()
    s2, p2, d2 = apply_ops(rev.ops, story, polish, d, pa, brief)
    tl = compile_timeline(pa, d2, s2, p2, brief, project_root=root)
    mark_choices(tl, base, rev.ops)
    tl.meta["revision"] = {"ops": len(rev.ops), "comments": len(rev.comments)}
    findings = lint_timeline(tl, pa, d2, brief)
    critic = rules_critic(tl, pa, d2, findings)
    ps["tl"].write_text(tl.model_dump_json(indent=1), encoding="utf-8")
    ps["rev"].write_text(rev.model_dump_json(indent=1), encoding="utf-8")
    return tl, findings, critic


def mark_choices(tl: Timeline, base: Timeline, ops: list[Op]) -> None:
    """After a recompile: show what the creator turned off (so it can be turned back on) and mark what they took as
    theirs. The iPhone app does the same (ios/PreProCore Revise.swift, checked against goldens of this)."""
    rejected = {o.key for o in ops if o.op == "reject" and o.key}
    accepted = {o.key for o in ops if o.op == "accept" and o.key}
    live = {s.payload.get("key") for s in tl.suggestions if s.payload.get("key")}
    n = len(tl.suggestions)
    for s in base.suggestions:
        k = s.payload.get("key")
        if k in rejected and (k not in live or k.startswith(("seg:", "shot:", "whole:"))):
            n += 1
            tl.suggestions.append(s.model_copy(update={"id": f"sg{n}", "status": "rejected", "source": "user"}))
    for s in tl.suggestions:
        if s.payload.get("key") in accepted and s.status == "applied":
            s.source = "user"
        if s.payload.get("key", "").startswith(("seg:", "shot:")) and s.payload["key"] in rejected and s.status != "rejected":
            s.status = "rejected"


def toggle(root: str | Path, tl_id: str, key: str, status: Literal["applied", "rejected"]) -> Revision:
    """Accept/reject one suggestion by its key; toggling back removes the op (undo)."""
    rev = load_revision(root, tl_id)
    base = base_timeline(root, tl_id)
    orig = next((s for s in base.suggestions if s.payload.get("key") == key), None)
    rev.ops = [o for o in rev.ops if not (o.key == key and o.op in ("reject", "accept"))]
    was_applied = orig is None or orig.status == "applied"
    if status == "rejected" and was_applied:
        rev.ops.append(Op(op="reject", key=key))
    elif status == "applied" and not was_applied:
        if orig is not None and orig.payload.get("acceptable") is False:
            raise ValueError("this idea needs a file you don't have yet — see its search terms")
        rev.ops.append(Op(op="accept", key=key))
    return rev


def add_comment(root: str | Path, tl_id: str, t: float, text: str, *, brain=None) -> tuple[Revision, Comment]:
    """Interpret a timeline comment (rules first, then the AI 'revise' pass if one is connected)."""
    from .engine import analysis

    proj = Project(root)
    ps = _paths(proj, tl_id)
    rev = load_revision(root, tl_id)
    tl = Timeline.model_validate_json(ps["tl"].read_text(encoding="utf-8"))
    pa = analysis(root)
    from .repurpose import find_direction

    d = find_direction(root, tl.direction_id)
    if d is None:
        raise KeyError(f"direction {tl.direction_id} not found")
    story = StoryPlan.model_validate_json(ps["story"].read_text(encoding="utf-8"))
    from .schema.brief import CreatorBrief

    brief = proj.load_model("brief.json", CreatorBrief) or CreatorBrief()
    story, _, d = apply_ops(rev.ops, story, PolishPlan.model_validate_json(ps["polish"].read_text(encoding="utf-8")), d, pa, brief)
    cid = f"c{max([int(c.id[1:]) for c in rev.comments if c.id[1:].isdigit()] + [0]) + 1}"
    ops, reply = interpret(text, t, tl, pa, d, story, brief.rules)
    source = "rules"
    if not ops and brain is not None and hasattr(brain, "revise"):
        ai_ops, ai_reply = brain.revise(text, t, tl, pa)
        if ai_ops:
            ops, reply, source = ai_ops, ai_reply, "ai"
    for o in ops:
        o.comment_id = cid
    rev.ops += ops
    c = Comment(id=cid, t=round(t, 2), text=text, status="applied" if ops else "not_understood", reply=reply, source=source)
    rev.comments.append(c)
    return rev, c


def remove_comment(root: str | Path, tl_id: str, comment_id: str) -> Revision:
    rev = load_revision(root, tl_id)
    rev.ops = [o for o in rev.ops if o.comment_id != comment_id]
    rev.comments = [c for c in rev.comments if c.id != comment_id]
    return rev
