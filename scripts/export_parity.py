"""Golden files for the iPhone app's parity tests: the desktop engine cuts the synthetic fixture shoots and writes what
it decided (timeline, story, polish) plus a few headline numbers, so PreProCore (Swift) can be checked against the
same decisions.

    python scripts/export_parity.py [--shoots DIR]

Writes ios/PreProCore/Tests/PreProCoreTests/Golden/<name>/: the inputs (analysis, brief, direction), what the rules
brain decided before the editor's checks (brain_story, brain_polish), the finished plans (story, polish, timeline) and a
few headline numbers (expect). Always the rules engine, whatever AI editor this PC uses, so the files never change with
the machine they were made on.
"""

from __future__ import annotations

import argparse
import json
import os
import tempfile
from pathlib import Path
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    import numpy as np

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "ios" / "PreProCore" / "Tests" / "PreProCoreTests" / "Golden"
METRICS = ROOT / "ios" / "PreProCore" / "Sources" / "PreProCore" / "Resources" / "text_metrics.json"
CASES = {  # golden name → (fixture kind, extra brief text)
    "photo_reel": ("photo_dump", None),
    "photo_single": ("photo_single", None),
    "day_in_life": ("day_in_life", None),
    "text_reel": ("aesthetic_cooking", "Text:\npov: you finally learned to cook\nand it's actually good\n"
                                       "sunday mornings hit different now\nsave this for your next slow weekend\n"),
}
# the desktop's line breaks and block heights the phone must reproduce: (text, style, width, height, scale)
TEXT_CASES = [
    *[("POV: you finally took the trip you kept postponing", "photo", 1080, 1920, s) for s in (1.0, 0.92, 0.84, 0.76)],
    ("3 days, 1 backpack, zero plans", "photo", 1080, 1920, 1.0),
    ("and it was everything", "photo", 1080, 1920, 1.0),
    ("Calangute · Oct 2026", "photo", 1080, 1920, 1.0),
    ("Goa → Jaipur → Udaipur · Dec 2026", "photo", 1080, 1920, 1.0),
    ("pov: you finally learned to cook and it's actually good", "photo", 1080, 1920, 1.0),
    ("save this for your next slow weekend", "photo", 1080, 1920, 0.84),
    ("“the best things happen when you stop planning them” — me, probably", "photo", 1080, 1920, 1.0),
    ("6:42 am", "stamp", 1080, 1920, 1.0),
    ("the one thing nobody tells you about travelling alone in the mountains", "hook", 1080, 1920, 1.0),
    ("SUBSCRIBE FOR THE NEXT ONE", "cta", 1080, 1920, 1.0),
    ("a quiet morning with coffee, rain on the window and absolutely nowhere to be", "aesthetic", 1080, 1920, 1.0),
    ("a very long line with lots of little words to see how the balancing works in a wide frame", "clean", 1920, 1080, 1.0),
    ("नमस्ते दुनिया, यह मेरा पहला वीडियो है और मैं बहुत खुश हूँ", "devanagari", 1080, 1920, 1.0),
    ("emoji at the end 😀🎉 still counts", "photo", 1080, 1920, 1.0),
]


# test songs for the iPhone's music analysis: the fixture synth's style with portable noise (scripts/portable_song.py),
# made at the analysis rate — chosen to cross the analysis's paths (major/minor, a bright drop, the doubling of a slow
# tempo, a song that is all drop)
SONGS = {
    "happy_100": dict(bpm=100, minor=False, seed=16, sections=[("intro", 2, 0.3), ("verse", 4, 0.6), ("chorus", 8, 0.9), ("outro", 2, 0.35)]),
    "warm_92": dict(bpm=92, minor=False, key="D", seed=3, sections=[("intro", 2, 0.25), ("verse", 4, 0.5), ("chorus", 6, 0.8), ("outro", 2, 0.3)]),
    "trap_140": dict(bpm=140, seed=10, sections=[("drop", 8, 1.0), ("outro", 2, 0.3)]),
    "ballad_64": dict(bpm=64, key="E", seed=4, sections=[("intro", 2, 0.3), ("verse", 4, 0.5), ("chorus", 4, 0.7), ("outro", 2, 0.3)]),
}
# songs also made at 44.1 kHz, as a creator's file would be: the desktop decodes them like librosa.load (soxr to
# 22.05 kHz) and the phone with AVAudioConverter; both must hear the same song (the analysis changes with the rate the
# song was made at, so this is checked against its own golden, not the 22.05 kHz one)
FROM_44K = {"happy_100"}


def song_golden(name: str) -> dict:
    """What the desktop hears in a test song: librosa's onset envelope, tempo and beat frames (the phone's tracker must
    land on the same frames), the desktop's whole music analysis, and probes of the samples (the phone's synth must
    make the same song)."""
    import librosa
    import numpy as np
    from portable_song import song

    from prepro.analyze.sound import music_info

    params = SONGS[name]
    y, truth = song(**params, sr=22050)
    onset = librosa.onset.onset_strength(y=y, sr=22050)
    tempo, frames = librosa.beat.beat_track(onset_envelope=onset, sr=22050, units="frames", tightness=120)
    probe = sorted({int(i) for i in np.linspace(0, len(y) - 1, 97)})
    return {
        "params": {**params, "sections": [list(s) for s in params["sections"]], "sr": 22050},
        "truth": {"beats": [round(b, 4) for b in truth["beats"]], "downbeats": [round(b, 4) for b in truth["downbeats"]],
                  "sections": [list(s) for s in truth["sections"]]},
        "samples": len(y), "probe": {str(i): float(y[i]) for i in probe}, "energy": float(np.sum(y.astype(np.float64) ** 2)),
        "onset": [float(v) for v in onset], "tempo": float(np.atleast_1d(tempo)[0]), "beat_frames": [int(f) for f in frames],
        "music": music_info(y, 22050).model_dump(mode="json"),
        **({"from_44k": _from_44k(params)} if name in FROM_44K else {}),
    }


def _from_44k(params: dict) -> dict:
    import librosa
    from portable_song import song

    from prepro.analyze.sound import music_info

    y44, _ = song(**params, sr=44100)
    y = librosa.resample(y44, orig_sr=44100, target_sr=22050)          # what librosa.load(sr=22050) hands the analysis
    return {"samples_44k": len(y44), "samples": len(y), "music": music_info(y, 22050).model_dump(mode="json")}


def write_song_goldens() -> None:
    out = OUT / "songs"
    out.mkdir(parents=True, exist_ok=True)
    for name in SONGS:
        g = song_golden(name)
        (out / f"{name}.json").write_text(json.dumps(g), encoding="utf-8")
        print(f"song {name}: {g['music']['bpm']} BPM, {len(g['beat_frames'])} beats, sections "
              f"{[s['label'] for s in g['music']['sections']]}, {g['music']['key']} {g['music']['mode']}")


# test photos for the iPhone's photo analysis (scripts/portable_picture.py): sizes that cross Pillow's paths (a 2× and
# 3× box reduction, odd sizes with a leftover row and column, bicubic alone, no resize at all), every way a phone
# stores a photo, out of focus, dark, a burst's second frame, faces: (name, picture, EXIF orientation, face boxes)
PHOTO_CASES = [
    ("wide", dict(w=2000, h=1500, seed=81, palette="beach"), 1, []),
    ("tall_face", dict(w=1500, h=2000, seed=82, palette="cafe", faces=[[460, 400, 300]]), 6, [[0.46, 0.40, 0.30, 0.39]]),
    ("pano", dict(w=2400, h=1350, seed=88, palette="sunset"), 1, []),
    ("odd", dict(w=1999, h=1333, seed=85, palette="food"), 8, []),
    ("big", dict(w=2880, h=2160, seed=90, palette="city"), 3, []),
    ("small", dict(w=640, h=480, seed=87, palette="forest"), 2, []),
    ("tiny", dict(w=400, h=300, seed=86, palette="market"), 1, []),
    ("flipped", dict(w=1203, h=901, seed=83, palette="beach"), 4, []),
    ("transposed", dict(w=1080, h=1350, seed=84, palette="cafe"), 5, []),
    ("transverse", dict(w=1350, h=1080, seed=91, palette="forest"), 7, []),
    ("blurry", dict(w=1500, h=2000, seed=86, palette="market", blur=8), 1, []),
    ("dark", dict(w=2000, h=1500, seed=90, palette="city", noise=24, dim=[3, 10]), 1, []),
    ("burst", dict(w=1500, h=2000, seed=82, palette="cafe", faces=[[460, 400, 300]], dx=14, dy=10, blur=1), 6, [[0.47, 0.41, 0.30, 0.39]]),
    ("group", dict(w=2000, h=1500, seed=92, palette="cafe", faces=[[200, 420, 140], [500, 420, 140], [800, 420, 140]]), 1,
     [[0.2, 0.42, 0.14, 0.24], [0.5, 0.42, 0.14, 0.24], [0.8, 0.42, 0.14, 0.24]]),
]
# a day in Goa like the photo_dump fixture, made of test photos: the burst copy, the out-of-focus and the dark photo an
# editor leaves out, two stored on their side, lunch with friends named last but taken mid-day. The faces are given:
# the phone finds faces with Vision, the desktop with its own detector, so both get the same boxes here and everything
# after the detector is compared on its own. (name, picture, orientation, local time, face boxes)
SHOOT_GPS = (15.5527, 73.7517)
SHOOT = [
    ("photos/IMG_0001.jpg", dict(w=2000, h=1500, seed=81, palette="beach"), 1, "08:02:10", []),
    ("photos/IMG_0002.jpg", dict(w=1500, h=2000, seed=82, palette="beach", faces=[[460, 400, 300]]), 6, "08:05:31", [[0.46, 0.40, 0.30, 0.39]]),
    ("photos/IMG_0003.jpg", dict(w=1500, h=2000, seed=82, palette="beach", faces=[[460, 400, 300]], dx=14, dy=10, blur=1), 6, "08:05:32",
     [[0.47, 0.41, 0.30, 0.39]]),
    ("photos/IMG_0004.jpg", dict(w=1500, h=2000, seed=84, palette="cafe"), 1, "09:31:00", []),
    ("photos/IMG_0005.jpg", dict(w=2000, h=1500, seed=85, palette="food"), 1, "10:12:45", []),
    ("photos/IMG_0006.jpg", dict(w=1500, h=2000, seed=86, palette="market", blur=8), 1, "11:03:20", []),
    ("photos/IMG_0007.jpg", dict(w=1500, h=2000, seed=87, palette="forest"), 8, "13:22:05", []),
    ("photos/IMG_0008.jpg", dict(w=2400, h=1350, seed=88, palette="sunset"), 1, "17:46:40", []),
    ("photos/IMG_0009.jpg", dict(w=1500, h=2000, seed=89, palette="sunset", faces=[[550, 400, 300]]), 1, "18:10:12", [[0.55, 0.40, 0.30, 0.39]]),
    ("photos/IMG_0010.jpg", dict(w=2000, h=1500, seed=90, palette="city", noise=24, dim=[3, 10]), 1, "21:34:50", []),
    ("photos/IMG_0011.jpg", dict(w=2000, h=1500, seed=92, palette="cafe", faces=[[200, 420, 140], [500, 420, 140], [800, 420, 140]]), 1,
     "12:31:15", [[0.2, 0.42, 0.14, 0.24], [0.5, 0.42, 0.14, 0.24], [0.8, 0.42, 0.14, 0.24]]),
]
# where the phone must name places as the desktop does: the fixture's beach, cities, the sea, the poles, the date line
PLACES = [(15.5527, 73.7517), (15.552700000000002, 73.7517), (26.9124, 75.7873), (24.5854, 73.7125), (28.6139, 77.209),
          (19.076, 72.8777), (12.9716, 77.5946), (48.8566, 2.3522), (40.7128, -74.006), (-33.8688, 151.2093),
          (35.6762, 139.6503), (51.5074, -0.1278), (-22.9068, -43.1729), (64.1466, -21.9426), (0.0, 0.0), (89.9, 179.9),
          (-89.9, -179.9), (-17.7134, 178.065), (52.52, 13.405), (1.3521, 103.8198), (30.0444, 31.2357), (-1.2921, 36.8219)]


def picture_spec(spec: dict) -> dict:
    """A picture's full recipe, every default spelled out (the phone reads it as is)."""
    return {"w": spec["w"], "h": spec["h"], "seed": spec["seed"], "palette": spec.get("palette", "beach"), "shapes": spec.get("shapes", 7),
            "noise": spec.get("noise", 8), "dx": spec.get("dx", 0), "dy": spec.get("dy", 0), "blur": spec.get("blur", 0),
            "dim": spec.get("dim"), "faces": spec.get("faces", [])}


def _face_boxes(faces: list) -> list:
    from prepro.schema.analysis import FaceBox

    return [FaceBox(t=0.0, x=x, y=y, w=w, h=h, conf=0.99) for x, y, w, h in faces]


def photo_case(name: str, spec: dict, orientation: int, faces: list) -> dict:
    """What the desktop measures on a test photo: its thumbnail's fingerprint and photo_measures."""
    import numpy as np
    from PIL import Image
    from portable_picture import fnv, picture, stored

    from prepro.analyze.pipeline import photo_measures

    up = picture(**spec)
    st = stored(up, orientation)
    im = Image.fromarray(up)                           # what exif_transpose gives back from the stored pixels
    im.thumbnail((480, 480))
    thumb = np.asarray(im)
    probe = [[x, y] for x in (0, up.shape[1] // 3, up.shape[1] - 1) for y in (0, up.shape[0] // 2, up.shape[0] - 1)]
    return {"name": name, "picture": picture_spec(spec), "orientation": orientation, "faces": faces, "stored": [st.shape[1], st.shape[0]],
            "probe": [[x, y, *(int(v) for v in up[y, x])] for x, y in probe], "thumb": [thumb.shape[1], thumb.shape[0]],
            "thumb_fnv": fnv(thumb), "measures": photo_measures(im, _face_boxes(faces))}


def shoot_golden() -> dict:
    """The fixture-like shoot as the desktop analyses and cuts it: every photo measured, bursts, days, places, the genre,
    then the rules brain's direction, story, polish and timeline (the song: the photo_reel golden's)."""
    from datetime import datetime

    from PIL import Image
    from portable_picture import picture, stored

    from prepro.analyze import context
    from prepro.analyze.pipeline import ANALYSIS_VERSION, photo_measures
    from prepro.analyze.visual import duplicate_groups
    from prepro.brain.basic import BasicBrain
    from prepro.schema.analysis import ClipAnalysis, ProjectAnalysis, Shot
    from prepro.schema.brief import CreatorBrief
    from prepro.schema.media import Asset, AssetKind, GeoPoint, MediaInfo
    from prepro.timeline.compiler import compile_timeline

    base = json.loads((OUT / "photo_reel" / "analysis.json").read_text(encoding="utf-8"))
    song = next(a for a in base["assets"] if a["kind"] == "music")
    pa = ProjectAnalysis(version=ANALYSIS_VERSION, root="", assets=[Asset.model_validate(song)],
                         clips={song["id"]: ClipAnalysis.model_validate(base["clips"][song["id"]])})
    photos = []
    for k, (name, spec, orientation, taken, faces) in enumerate(SHOOT):
        aid = f"I{k + 1:02d}"
        up = picture(**spec)
        h, w = stored(up, orientation).shape[:2]
        im = Image.fromarray(up)
        im.thumbnail((480, 480))
        boxes = _face_boxes(faces)
        m = photo_measures(im, boxes)
        when = f"2026-10-10T{taken}+05:30"
        info = MediaInfo(path=name, size=0, format_name="image2", duration=0.04, has_video=True, has_audio=False, is_image=True, width=w,
                         height=h, fps=25.0, rotation={3: 180, 6: 90, 8: 270}.get(orientation, 0), creation_time=datetime.fromisoformat(when),
                         location=GeoPoint(lat=SHOOT_GPS[0], lon=SHOOT_GPS[1]))
        pa.assets.append(Asset(id=aid, path=name, hash="", kind=AssetKind.IMAGE, kind_reason="photo", info=info))
        shot = Shot(id=f"{aid}.k0", asset_id=aid, t0=0.0, t1=0.04, keyframes=[0.0], phash=m["phash"], color=m["color"],
                    brightness=m["brightness"], contrast=m["contrast"], sharpness=m["sharpness"], quality=m["quality"], flags=m["flags"],
                    faces=boxes[:6], face_ratio=1.0 if boxes else 0.0, aesthetic=m["aesthetic"], shot_type="still",
                    track=[(0.0, round(b.x, 3), round(b.y, 3)) for b in sorted(boxes, key=lambda b: -b.w * b.h)[:1]])
        pa.clips[aid] = ClipAnalysis(asset_id=aid, shots=[shot])
        photos.append({"name": name, "picture": picture_spec(spec), "orientation": orientation, "creation_time": when,
                       "location": {"lat": SHOOT_GPS[0], "lon": SHOOT_GPS[1]}, "faces": faces})
    duplicate_groups([s for a in pa.assets if a.kind == AssetKind.IMAGE for s in pa.clips[a.id].shots], max_dist=12, prefix="burst")
    context.cluster_context(pa)
    pa.genres = context.guess_genres(pa)
    pa.stats["context_version"] = context.CONTEXT_VERSION
    pa.stats.update({"assets": len(pa.assets), "analysis_seconds": 0.0, "footage_seconds": 0.0})
    brief = CreatorBrief()
    brain = BasicBrain(pa, brief)
    d = next(x for x in brain.directions().directions if x.playbook == "photo_reel")
    story = brain.story(d)
    polish = brain.polish(d, story)
    tl = compile_timeline(pa, d, story, polish, brief)
    return {"photos": photos, "analysis": pa.model_dump(mode="json"), "brief": brief.model_dump(mode="json"), "direction": d.model_dump(mode="json"),
            "story": story.model_dump(mode="json"), "polish": polish.model_dump(mode="json"), "timeline": tl.model_dump(mode="json")}


FACE_VIDEO = ("head-pose-face-detection-female.mp4",
              "https://raw.githubusercontent.com/intel-iot-devkit/sample-videos/master/head-pose-face-detection-female.mp4")
FACE_TIMES = (5.0, 40.0, 90.0)


def face_video_golden() -> dict | None:
    """The desktop's video analysis of the real face video (faces sampled once a second): how often there is a face, and
    where it is over time. The phone runs the same analysis with Vision finding the faces."""
    import tempfile as tf

    from prepro.analyze.visual import analyse_video
    from prepro.fixtures.realmedia import cache_dir
    from prepro.media.probe import probe

    video = cache_dir() / "face" / FACE_VIDEO[0]
    if not video.exists():
        return None
    info = probe(video)
    with tf.TemporaryDirectory() as td:
        shots, _ = analyse_video("C01", video, Path(td), duration=info.duration, fps=info.fps, faces=True)
    return {"video": FACE_VIDEO[0], "url": FACE_VIDEO[1], "duration": info.duration,
            "shots": [{"t0": s.t0, "t1": s.t1, "camera_move": s.camera_move, "flags": s.flags, "face_ratio": s.face_ratio,
                       "track": [list(p) for p in s.track]} for s in shots]}


def faces_golden() -> dict | None:
    """Where the desktop's face detector finds a real face (Intel's sample video, CC BY 4.0) on frames of it, measured
    like a photo (the 480 px thumbnail): the phone's Vision boxes must land on the same face, the same way up."""
    import subprocess

    import numpy as np
    from PIL import Image

    from prepro.analyze.visual import face_detector
    from prepro.fixtures.realmedia import cache_dir

    video = cache_dir() / "face" / FACE_VIDEO[0]
    if not video.exists():
        return None
    frames = []
    with tempfile.TemporaryDirectory() as td:
        for t in FACE_TIMES:
            png = Path(td) / f"{t}.png"
            subprocess.run(["ffmpeg", "-v", "error", "-ss", f"{t}", "-i", str(video), "-frames:v", "1", "-y", str(png)], check=True)
            im = Image.open(png).convert("RGB")
            im.thumbnail((480, 480))
            boxes = face_detector()(np.asarray(im), 0.0)
            frames.append({"t": t, "size": list(im.size), "boxes": [b.model_dump(mode="json") for b in boxes]})
    return {"video": FACE_VIDEO[0], "url": FACE_VIDEO[1], "frames": frames}


def places_golden() -> list:
    from prepro.analyze.context import place_name
    from prepro.schema.media import GeoPoint

    return [{"lat": lat, "lon": lon, "name": place_name(GeoPoint(lat=lat, lon=lon))} for lat, lon in PLACES]


def write_photo_goldens() -> None:
    out = OUT / "photos"
    out.mkdir(parents=True, exist_ok=True)
    cases = [photo_case(*c) for c in PHOTO_CASES]
    (out / "measures.json").write_text(json.dumps(cases, indent=1), encoding="utf-8")
    for c in cases:
        m = c["measures"]
        print(f"photo {c['name']}: {c['thumb'][0]}x{c['thumb'][1]} sharp {m['sharpness']} striking {m['aesthetic']} {m['flags']}")
    shoot = shoot_golden()
    (out / "shoot.json").write_text(json.dumps(shoot, indent=1, ensure_ascii=False), encoding="utf-8")
    left = [s["ref"] for s in shoot["story"]["items"]]
    print(f"photo shoot: {len(shoot['photos'])} photos -> reel of {left}, {len(shoot['timeline']['items'])} timeline items")
    (out / "places.json").write_text(json.dumps(places_golden(), indent=1, ensure_ascii=False), encoding="utf-8")
    faces = faces_golden()
    if faces:
        (out / "faces.json").write_text(json.dumps(faces, indent=1), encoding="utf-8")
        print(f"faces: {[(f['t'], len(f['boxes'])) for f in faces['frames']]}")
    else:
        print("faces: the face video isn't downloaded (prepro testmedia fetch): faces.json left as it is")


def write_text_metrics() -> None:
    """The bundled fonts' advance widths as the desktop measures them (Pillow, basic layout, the font's default
    instance, size 100: a plain sum of per-character advances, checked in tests/unit/test_ios_goldens.py), plus the
    caption styles, safe areas, glue words and libass factors — so the phone breaks your lines where the desktop does
    and finds the same room beside a face. Characters a font lacks measure as its .notdef glyph, as on the desktop."""
    from PIL import ImageFont

    from prepro.config import assets_dir
    from prepro.timeline import captions as C

    ranges = [(0x20, 0x250), (0x2000, 0x2070), (0x20A0, 0x20D0), (0x2190, 0x2200), (0x900, 0x980)]
    fonts = {}
    for name in sorted({s[0] for s in C.STYLES.values()}):
        files = sorted((assets_dir() / "fonts").glob(name.replace(" ", "") + "*.ttf"))
        if not files:
            continue
        f = ImageFont.truetype(str(files[0]), 100, layout_engine=ImageFont.Layout.BASIC)
        asc, desc = f.getmetrics()
        notdef = f.getlength("\U0010fffd")                   # a private-use code point no font here has
        adv = {str(cp): f.getlength(chr(cp)) for lo, hi in ranges for cp in range(lo, hi)}
        fonts[name] = {"file": files[0].name, "line_h": asc + desc, "notdef": notdef,
                       "advances": {k: v for k, v in adv.items() if v != notdef}}
    data = {"safe": C.SAFE, "glue": sorted(C.GLUE), "libass_width": C.LIBASS_WIDTH, "fonts": fonts,
            "styles": {k: {"font": v[0], "size": v[1], "primary": v[2], "outline": v[3], "bold": v[4], "upper": v[5]} for k, v in C.STYLES.items()}}
    METRICS.parent.mkdir(parents=True, exist_ok=True)
    METRICS.write_text(json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":")), encoding="utf-8")
    blocks = []
    for text, style, w, h, scale in TEXT_CASES:
        lines, height = C.text_block(text, style, w, h, scale)
        blocks.append({"text": text, "style": style, "width": w, "height": h, "scale": scale, "lines": lines, "block": height})
    (OUT / "text_blocks.json").write_text(json.dumps(blocks, indent=1, ensure_ascii=False), encoding="utf-8")
    print(f"text metrics: {len(fonts)} fonts -> {METRICS.name}; {len(blocks)} text blocks")


# ---------------------------------------------------------------- render (the phone's export must look like the PC's)
THUMB = 40                                          # frames boiled down to block means of THUMB×THUMB pixels (27×48)
# words on a photo as the reel puts them, and the time stamps: (text, style, position, text_y, text_scale)
RENDER_TEXTS = [
    ("Calangute · Oct 2026", "photo", "lower", 0.7079, None),           # the test shoot's own cover line (beside a face)
    ("3 days, 1 backpack, zero plans", "photo", "center", None, None),
    ("and it was everything", "photo", "upper", None, None),
    ("POV: you finally took the trip you kept postponing", "photo", "center", 0.3, 0.84),
    ("save this for your next slow weekend", "photo", None, None, None),    # the style's own place: bottom, above the UI
    ("6:42 am", "stamp", "upper", None, None),
    ("1:15 pm", "stamp", "lower", None, None),
]
MIX_SONG = "happy_100"                              # the song the mix golden plays (made at 44.1 kHz, as a creator's file)


def _thumb(rgb) -> str:
    """Block means (THUMB×THUMB) of an RGB frame, rounded, as base64 bytes (rows top first, R G B)."""
    import base64

    import numpy as np

    h, w = rgb.shape[:2]
    m = rgb.astype(np.float64).reshape(h // THUMB, THUMB, w // THUMB, THUMB, 3).mean(axis=(1, 3))
    return base64.b64encode(np.rint(m).astype(np.uint8).tobytes()).decode()


def _ink(rgb) -> dict:
    """Where the white words are on a black frame: the box of pixels brighter than half, and the ink (Σ luma / 255)."""
    import numpy as np

    y = rgb.astype(np.float64) @ np.array([0.299, 0.587, 0.114])
    on = y > 128
    if not on.any():
        return {"box": None, "ink": 0.0}
    rows, cols = np.where(on.any(axis=1))[0], np.where(on.any(axis=0))[0]
    return {"box": [int(cols[0]), int(rows[0]), int(cols[-1]) + 1, int(rows[-1]) + 1], "ink": round(float(y.sum() / 255.0), 1)}


def render_frames_golden(shoot: dict) -> dict:
    """How the desktop frames each photo of the test shoot's reel (render.photo_plan / photo_window, the numbers to
    the digit) and what the frames look like (render.photo_frames, as block means)."""
    import cv2
    from PIL import Image
    from portable_picture import picture

    from prepro.export.render import fit_canvas, photo_frames, photo_plan, photo_window
    from prepro.schema.timeline import Item, Timeline, Transform, TransformKey

    tl = Timeline.model_validate(shoot["timeline"])
    W, H, fps = tl.width, tl.height, tl.fps
    pics = {f"I{k + 1:02d}": p["picture"] for k, p in enumerate(shoot["photos"])}
    # and a phone's portrait photo as the working copy keeps it (1920×2560): big enough to be shrunk once before the
    # frames are drawn, which none of the test shoot's photos is
    pics["P01"] = picture_spec(dict(w=1920, h=2560, seed=93, palette="sunset", faces=[[700, 900, 520]]))
    extra = Item(id="p1", track="V1", kind="image", asset_id="P01", rec_in=0.0, duration=1.5, role="photo",
                 transform=Transform(keys=[TransformKey(t=0.0, cx=0.45, cy=0.42, zoom=1.0), TransformKey(t=1.5, cx=0.45, cy=0.42, zoom=1.09)]))
    out = []
    with tempfile.TemporaryDirectory() as td:
        for it in [*tl.track("V1"), extra]:
            up = picture(**pics[it.asset_id])
            png = Path(td) / f"{it.asset_id}.png"
            Image.fromarray(up).save(png)
            tf = it.transform or Transform()
            img = fit_canvas(up, W, H) if tf.fit else up
            sh, sw = img.shape[:2]
            pre, cw, ch = photo_plan(sw, sh, W, H, tf)
            if pre < 0.999:
                sw, sh = max(2, int(round(sw * pre))), max(2, int(round(sh * pre)))
                cw, ch = cw * pre, ch * pre
            n = max(1, int(round(it.rec_out * fps)) - int(round(it.rec_in * fps)))
            picks = sorted({0, n // 2, n - 1})
            frames = list(photo_frames(png, it, W, H, fps, n))
            out.append({"id": it.id, "asset_id": it.asset_id, "picture": pics[it.asset_id], "item": it.model_dump(mode="json"),
                        "fit": tf.fit, "nframes": n, "size": [int(up.shape[1]), int(up.shape[0])],
                        "pre": pre, "shrunk": [sw, sh], "cw": cw, "ch": ch,
                        "windows": [[i, *photo_window(tf, i / fps, sw, sh, cw, ch)] for i in picks],
                        "thumbs": {str(i): _thumb(cv2.cvtColor(frames[i], cv2.COLOR_BGR2RGB)) for i in picks}})
    return {"width": W, "height": H, "fps": fps, "thumb": THUMB, "items": out}


def render_text_golden() -> dict:
    """The words as libass draws them on the desktop's render (the bundled fonts, the photo/stamp styles): on a black
    frame, the box of the white letters and their ink, fully faded in and part way through the fade."""
    import subprocess

    import numpy as np

    from prepro.config import assets_dir
    from prepro.export.render import ff_escape
    from prepro.schema.timeline import Item, Timeline
    from prepro.timeline.captions import text_block, write_ass

    W, H, fps, slot = 1080, 1920, 30.0, 2.0
    items = [Item(id=f"t{k}", track="T1", kind="text", rec_in=k * slot, duration=1.6, text=text, style=style, position=pos,
                  text_y=ty, text_scale=sc, role="text") for k, (text, style, pos, ty, sc) in enumerate(RENDER_TEXTS)]
    tl = Timeline(id="text", name="text", direction_id="d", playbook="photo_reel", fps=fps, width=W, height=H, items=items)
    cases = []
    with tempfile.TemporaryDirectory() as td:
        ass = write_ass(tl, Path(td) / "t.ass")
        fonts = assets_dir() / "fonts"
        for it in items:
            shots = {}
            for name, t in (("full", it.rec_in + 0.8), ("fade", it.rec_in + 0.1)):
                n = int(round(t * fps))
                vf = f"ass=filename='{ff_escape(ass)}':fontsdir='{ff_escape(fonts)}',select=eq(n\\,{n})"
                raw = subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", f"color=c=black:s={W}x{H}:r={int(fps)}:d={t + 0.2:.3f}",
                                      "-vf", vf, "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                                     capture_output=True, check=True).stdout
                frame = np.frombuffer(raw, np.uint8).reshape(H, W, 3)
                shots[name] = {"frame": n, **_ink(frame)}
            lines = text_block(it.text, it.style, W, H, it.text_scale or 1.0)[0] if it.style == "photo" else [it.text]
            cases.append({"text": it.text, "style": it.style, "position": it.position, "text_y": it.text_y, "text_scale": it.text_scale,
                          "rec_in": it.rec_in, "duration": it.duration, "lines": lines, **shots})
    return {"width": W, "height": H, "fps": fps, "cases": cases}


def render_mix_golden(shoot: dict) -> dict:
    """The reel's sound as the desktop mixes it (render.mix_audio): the test shoot's music item on a portable song made
    at 44.1 kHz, its loudness before and after, the gain, the true peak and the level every 100 ms."""
    import numpy as np
    import soundfile as sf
    from portable_song import song

    from prepro.export.render import SR, mix_audio
    from prepro.project import Project
    from prepro.schema.analysis import ProjectAnalysis
    from prepro.schema.media import Asset, AssetKind, MediaInfo
    from prepro.schema.timeline import Timeline

    tl = Timeline.model_validate(shoot["timeline"])
    music = next(i for i in tl.items if i.track == "A2")
    params = SONGS[MIX_SONG]
    y44, _ = song(**params, sr=44100)
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        sf.write(str(root / "song.wav"), np.stack([y44, y44], axis=1).astype(np.float32), 44100, subtype="FLOAT")
        info = MediaInfo(path="song.wav", size=0, format_name="wav", duration=len(y44) / 44100, has_video=False, has_audio=True)
        pa = ProjectAnalysis(version=1, root=str(root), assets=[Asset(id=music.asset_id, path="song.wav", hash="", kind=AssetKind.MUSIC,
                                                                        kind_reason="music", info=info)])
        got: dict = {}
        lufs, tp, _sm = mix_audio(pa, Project(root), tl, root / "mix.wav", info=got)
        y, sr = sf.read(str(root / "mix.wav"), dtype="float64")
    hop = SR // 10
    k = len(y) // hop
    rms = np.sqrt((y[: k * hop].reshape(k, hop, 2) ** 2).mean(axis=(1, 2)))
    return {"song": {**params, "sections": [list(x) for x in params["sections"]], "sr": 44100, "channels": 2, "samples": len(y44)},
            "rate": SR, "item": music.model_dump(mode="json"), "duration": tl.duration, "samples": len(y),
            "lufs_in": got["lufs_in"], "gain_db": float(20 * np.log10(got["gain"])), "lufs": lufs, "true_peak": tp,
            "rms_db": [round(float(20 * np.log10(max(v, 1e-9))), 2) for v in rms]}


def natural_mix_golden() -> dict:
    """The day-in-life reel's own sound as the desktop mixes it (render.mix_audio, without the song): each clip's sound
    under its picture, faded, at its gain, brought to −14 LUFS — read from the day shoot's footage (the same files the
    reel was cut from). Its loudness before and after, the gain, the true peak and the level every 100 ms."""
    import numpy as np
    import soundfile as sf

    from prepro.export.render import SR, mix_audio
    from prepro.project import Project
    from prepro.schema.analysis import ProjectAnalysis
    from prepro.schema.timeline import Timeline

    tl = Timeline.model_validate_json((OUT / "day_in_life" / "timeline.json").read_text(encoding="utf-8"))
    pa = ProjectAnalysis.model_validate_json((OUT / "day_in_life" / "analysis.json").read_text(encoding="utf-8"))
    root = OUT / "dayshoot"
    pa.root = str(root)
    with tempfile.TemporaryDirectory() as td:
        got: dict = {}
        lufs, tp, _sm = mix_audio(pa, Project(root), tl, Path(td) / "mix.wav", music=False, info=got)
        y, _sr = sf.read(str(Path(td) / "mix.wav"), dtype="float64")
    hop = SR // 10
    k = len(y) // hop
    rms = np.sqrt((y[: k * hop].reshape(k, hop, 2) ** 2).mean(axis=(1, 2)))
    return {"rate": SR, "duration": tl.duration, "samples": len(y), "lufs_in": got["lufs_in"], "gain_db": float(20 * np.log10(got["gain"])),
            "lufs": lufs, "true_peak": tp, "rms_db": [round(float(20 * np.log10(max(v, 1e-9))), 2) for v in rms]}


def video_windows_golden() -> dict:
    """Where each video clip of the cut timelines is framed, frame by frame: the part of the source ``crop_window`` says is
    on screen (the window ffmpeg's crop shows; tests/unit/test_video_framing.py checks that on real renders). Times
    are item time, at the start, through the middle and on the last frame, as (x, y, w, h) in source pixels."""
    from prepro.export.render import _panel, crop_window
    from prepro.schema.analysis import ProjectAnalysis
    from prepro.schema.timeline import Timeline

    cases = []
    for name in ("day_in_life", "text_reel"):
        tl = Timeline.model_validate_json((OUT / name / "timeline.json").read_text(encoding="utf-8"))
        pa = ProjectAnalysis.model_validate_json((OUT / name / "analysis.json").read_text(encoding="utf-8"))
        W, H = tl.width, tl.height
        for it in tl.items:
            if it.kind != "video" or it.track != "V1":
                continue
            a = pa.asset(it.asset_id)
            sw, sh = a.info.display_size or (W, H)
            pw, ph = (_panel(it.place, W, H)[2:] if it.place else (W, H))
            dur = it.rec_dur
            times = sorted({0.0, round(dur * 0.25, 4), round(dur * 0.5, 4), round(dur * 0.75, 4), round(max(dur - 1 / tl.fps, 0), 4)})
            cases.append(dict(timeline=name, id=it.id, asset=it.asset_id, sw=sw, sh=sh, W=pw, H=ph,
                              windows=[dict(t=t, window=list(crop_window(it, sw, sh, pw, ph, t))) for t in times]))
    return dict(cases=cases)


VIDEO_PICK_CLIPS = {"r30": ("30", False), "r60": ("60", False), "r2997": ("30000/1001", False), "r24": ("24", False),
                    "r25": ("25", False), "vfr": ("30", True)}
VIDEO_PICK_CASES = [(0.0, 1.0, 30), (0.5, 1.0, 30), (1.234, 1.0, 40), (1.017, 1.0, 25), (0.3, 0.5, 40), (0.2, 2.0, 30),
                    (0.71, 1.5, 24), (0.05, 0.25, 30)]


def _numbered_clip(path: Path, rate: str, vfr: bool, n: int = 200) -> None:
    """A 64×64 clip whose every frame says its own number: brightness 16 + 2·(N mod 100), blue for the second hundred.
    The variable-rate one wobbles its frame times (N/30 + 6 ms·(N mod 3)). Made by x264 with B-frames, as phones do."""
    from prepro.media.ffmpeg import run_ffmpeg

    vf = "geq=lum='16+2*mod(N,100)':cb='90+80*floor(N/100)':cr=128" + (",settb=1/15360,setpts='(N/30+0.006*mod(N\\,3))/TB'" if vfr else "")
    run_ffmpeg(["-f", "lavfi", "-i", f"color=c=black:s=64x64:r={rate}", "-vf", vf, "-frames:v", str(n),
                *(["-fps_mode", "passthrough", "-enc_time_base", "1/15360"] if vfr else []), "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "8",
                "-profile:v", "high", str(path)])


def _numbers(path: Path) -> list[int]:
    """Each frame of a numbered clip, in the order it is shown → its number."""
    import subprocess

    import numpy as np

    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(path), "-f", "rawvideo", "-pix_fmt", "yuv420p", "-fps_mode", "passthrough", "-"],
                         capture_output=True, check=True).stdout
    a = np.frombuffer(raw, np.uint8).reshape(-1, 64 * 64 * 3 // 2)
    return [int(round((y - 16) / 2)) + (100 if u > 130 else 0) for y, u in zip(a[:, :4096].mean(1), a[:, 4096:5120].mean(1), strict=True)]


def _frame_times(path: Path) -> tuple[int, list[int]]:
    """The clip's time base (ticks a second) and every frame's presentation time in ticks, as ffmpeg reads them."""
    import subprocess
    from fractions import Fraction

    o = json.loads(subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=time_base:frame=pts,best_effort_timestamp",
                                   "-of", "json", str(path)], capture_output=True, text=True, check=True).stdout)
    tb = Fraction(o["streams"][0]["time_base"])
    assert tb.numerator == 1, tb
    return tb.denominator, [int(f.get("pts", f.get("best_effort_timestamp"))) for f in o["frames"]]


def _half_away(num: int, den: int) -> int:
    """num/den to the nearest whole number, halves away from zero (ffmpeg's AV_ROUND_NEAR_INF)."""
    return (2 * num + den) // (2 * den) if num >= 0 else -_half_away(-num, den)


def pick_frames(scale: int, ticks: list[int], src_in: float, speed: float, n: int, fps: float) -> list[tuple[int, int]]:
    """Which source frame ffmpeg shows on each of the `n` frames of a V1 piece (`_segment`: ``-ss src_in``, then
    ``setpts=(PTS-STARTPTS)/speed``, then ``fps``), as (frame index in presentation order, its piece time in ticks).
    Frames before ``-ss`` (to the tick, rounded) are dropped; the first kept is time 0; a slowed or sped-up frame's
    time is cut to whole ticks (setpts truncates); each output frame shows the last frame whose time, in output
    frames rounded half away from zero, is not after it."""
    from fractions import Fraction

    order = sorted(range(len(ticks)), key=lambda i: ticks[i])
    ss = Fraction(f"{max(0.0, src_in):.3f}")
    start = _half_away(ss.numerator * scale, ss.denominator)
    kept = [i for i in order if ticks[i] >= start]
    first = ticks[kept[0]]
    rate = Fraction(fps).limit_denominator(1001)
    out, k = [], 0
    times = []
    for i in kept:
        rel = ticks[i] - first
        if abs(speed - 1) > 1e-3:
            rel = int(rel / float(speed))
        times.append(rel)
    slots = [_half_away(r * rate.numerator, scale * rate.denominator) for r in times]
    for j in range(n):
        while k + 1 < len(kept) and slots[k + 1] <= j:
            k += 1
        out.append((kept[k], times[k]))
    return out


def video_pick_golden() -> dict:
    """Which frame of a clip each reel frame shows, as ffmpeg really cuts it: numbered test clips at 30, 60, 29.97, 24
    and 25 fps and a variable-rate one, each cut as ``_segment`` cuts a V1 piece (from several points, at normal,
    slow and fast speeds), and every output frame read back by its number. ``pick_frames`` must say the same."""
    import tempfile as tf

    from prepro.media.ffmpeg import run_ffmpeg

    out = OUT / "render" / "clips"
    out.mkdir(parents=True, exist_ok=True)
    clips = []
    for name, (rate, vfr) in VIDEO_PICK_CLIPS.items():
        path = out / f"{name}.mp4"
        _numbered_clip(path, rate, vfr)
        scale, ticks = _frame_times(path)
        shown = _numbers(path)
        assert shown == list(range(len(ticks))), f"{name}: frames out of order"
        cases = []
        for src_in, speed, n in VIDEO_PICK_CASES:
            with tf.TemporaryDirectory() as td:
                seg = Path(td) / "seg.mp4"
                sp = f"setpts=(PTS-STARTPTS)/{speed}," if abs(speed - 1) > 1e-3 else "setpts=PTS-STARTPTS,"
                run_ffmpeg(["-ss", f"{src_in:.3f}", "-t", f"{n / 30 * speed + 0.1:.3f}", "-i", str(path), "-filter_complex",
                            f"[0:v]{sp}scale=64:64:flags=bicubic,fps=30.0,format=yuv420p,setsar=1[v]", "-map", "[v]",
                            "-frames:v", str(n), "-an", "-c:v", "libx264", "-crf", "8", "-pix_fmt", "yuv420p", "-r", "30.0", str(seg)])
                got = _numbers(seg)
            want = pick_frames(scale, ticks, src_in, speed, n, 30.0)
            assert got == [i for i, _ in want], f"{name} from {src_in} at {speed}x: ffmpeg shows {got}, pick_frames says {want}"
            cases.append(dict(src_in=src_in, speed=speed, n=n, frames=got, ticks=[t for _, t in want]))
        clips.append(dict(name=name, file=f"clips/{name}.mp4", scale=scale, ticks=ticks, cases=cases))
    return dict(fps=30.0, clips=clips)


VIDEO_RENDER_BLOCK = 10


def video_render_golden() -> dict:
    """Video pieces as the desktop draws them, to compare the phone's frames with: real clips cut as ``_segment`` cuts a
    V1 piece (``-ss``, speed, ``_crop_filter``, bicubic scale, fps) at 270×480 — a push-in, a pull-out on 60 fps
    footage, a landscape pan reframed into the tall frame, a still crop off-centre, half speed, and a clip stored on
    its side with a rotation flag. Each checked frame is kept as the brightness (Y) the desktop encoded, in 10×10
    block means: colours pass through both renders as YUV, so brightness is what they must agree on."""
    import base64
    import subprocess
    import tempfile as tf

    import numpy as np

    from prepro.export.render import _crop_filter
    from prepro.media.ffmpeg import run_ffmpeg
    from prepro.schema.timeline import Item, Transform, TransformKey

    W, H, fps = 270, 480, 30.0
    rotated = OUT / "render" / "clips" / "rotated.mp4"
    run_ffmpeg(["-display_rotation", "90", "-i", str(OUT / "videos" / "push_in_sunset.mp4"), "-c", "copy", str(rotated)])

    def tf_keys(*ks: tuple[float, float, float]) -> Transform:
        return Transform(cx=ks[0][1], zoom=ks[0][2], keys=[TransformKey(t=t, cx=cx, zoom=z) for t, cx, z in ks])

    cases = [
        ("push_in", "dayshoot/footage/VID_0001.mp4", 0.4, 1.0, 60, tf_keys((0.0, 0.5, 1.0), (2.0, 0.5, 1.04))),
        ("pull_out_60fps", "dayshoot/footage/VID_0010.mp4", 0.0, 1.0, 45, tf_keys((0.0, 0.5, 1.06), (1.5, 0.5, 1.0))),
        ("reframe_pan", "videos/pan_right_city.mp4", 0.5, 1.0, 75, tf_keys((0.0, 0.3, 1.0), (1.5, 0.62, 1.0), (2.5, 0.62, 1.0))),
        ("still_crop", "videos/static_beach.mp4", 0.2, 1.0, 45, Transform(cx=0.25)),
        ("half_speed", "videos/action_ball.mp4", 0.3, 0.5, 60, None),
        ("rotated", "render/clips/rotated.mp4", 0.0, 1.0, 45, None),
    ]
    out = []
    for name, rel, src_in, speed, n, tfm in cases:
        src = OUT / rel
        o = json.loads(subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height:stream_side_data=rotation",
                                       "-of", "json", str(src)], capture_output=True, text=True, check=True).stdout)
        st = o["streams"][0]
        sw, sh = st["width"], st["height"]
        if any(abs(int(d.get("rotation", 0))) % 180 == 90 for d in st.get("side_data_list", [])):
            sw, sh = sh, sw
        dur = n / fps
        it = Item(id=name, track="V1", kind="video", asset_id=name, src_in=src_in, src_out=src_in + dur * speed, rec_in=0.0, speed=speed,
                  transform=tfm)
        sp = f"setpts=(PTS-STARTPTS)/{speed}," if abs(speed - 1) > 1e-3 else "setpts=PTS-STARTPTS,"
        vf = f"[0:v]{sp}{_crop_filter(it, sw, sh, W, H, dur)},scale={W}:{H}:flags=bicubic,fps={fps},format=yuv420p,setsar=1[v]"
        with tf.TemporaryDirectory() as td:
            seg = Path(td) / "seg.mp4"
            run_ffmpeg(["-ss", f"{max(0.0, src_in):.3f}", "-t", f"{dur * speed + 0.1:.3f}", "-i", str(src), "-filter_complex", vf, "-map", "[v]",
                        "-frames:v", str(n), "-an", "-c:v", "libx264", "-crf", "8", "-pix_fmt", "yuv420p", "-r", f"{fps}", str(seg)])
            raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(seg), "-f", "rawvideo", "-pix_fmt", "yuv420p", "-"], capture_output=True,
                                 check=True).stdout
        ys = np.frombuffer(raw, np.uint8).reshape(-1, W * H * 3 // 2)[:, : W * H].reshape(-1, H, W)
        assert len(ys) == n, f"{name}: {len(ys)} frames, not {n}"
        b = VIDEO_RENDER_BLOCK
        frames = {}
        for j in sorted({0, n // 3, 2 * n // 3, n - 1}):
            m = ys[j].astype(np.float64).reshape(H // b, b, W // b, b).mean(axis=(1, 3))
            frames[str(j)] = base64.b64encode(np.rint(m).astype(np.uint8).tobytes()).decode()
        out.append(dict(name=name, file=rel, item=it.model_dump(mode="json"), n=n, frames=frames))
    return dict(width=W, height=H, fps=fps, block=VIDEO_RENDER_BLOCK, cases=out)


def write_render_goldens() -> None:
    out = OUT / "render"
    out.mkdir(parents=True, exist_ok=True)
    pick = video_pick_golden()
    (out / "video_pick.json").write_text(json.dumps(pick), encoding="utf-8")
    print(f"video pick: {len(pick['clips'])} clips, {sum(len(c['cases']) for c in pick['clips'])} cuts, as ffmpeg cuts them")
    vr = video_render_golden()
    (out / "video_render.json").write_text(json.dumps(vr), encoding="utf-8")
    print(f"video render: {len(vr['cases'])} pieces drawn as the desktop draws them")
    nat = natural_mix_golden()
    (out / "natural_mix.json").write_text(json.dumps(nat), encoding="utf-8")
    print(f"natural mix: {nat['lufs_in']:.2f} LUFS in, {nat['lufs']} out")
    shoot = json.loads((OUT / "photos" / "shoot.json").read_text(encoding="utf-8"))
    frames = render_frames_golden(shoot)
    (out / "frames.json").write_text(json.dumps(frames, indent=1), encoding="utf-8")
    print(f"render frames: {len(frames['items'])} photos, windows + {sum(len(i['thumbs']) for i in frames['items'])} frames")
    text = render_text_golden()
    (out / "text.json").write_text(json.dumps(text, indent=1, ensure_ascii=False), encoding="utf-8")
    print("render text: " + ", ".join(f"{c['style']}/{c['position']}: {c['full']['box']}" for c in text["cases"]))
    win = video_windows_golden()
    (out / "video_windows.json").write_text(json.dumps(win, indent=1), encoding="utf-8")
    print(f"render video windows: {len(win['cases'])} clips")
    mix = render_mix_golden(shoot)
    (out / "mix.json").write_text(json.dumps(mix, indent=1), encoding="utf-8")
    print(f"render mix: {mix['lufs_in']:.2f} LUFS in, gain {mix['gain_db']:+.2f} dB, {mix['lufs']} LUFS out, true peak {mix['true_peak']} dBTP")



# ---------------------------------------------------------------- review: ✓/✕ on each decision
def revise_golden(shoot: dict) -> dict:
    """What the desktop makes of each ✓/✕ on the test shoot's reel (revise.apply_ops, compile, mark_choices — what
    recompile does): every decision turned down (an optional one taken), with the story, polish and direction after it
    and the timeline that comes out. The phone's review must cut the same."""
    from prepro import revise as R
    from prepro.schema.analysis import ProjectAnalysis
    from prepro.schema.brief import CreatorBrief
    from prepro.schema.plan import Direction, PolishPlan, StoryPlan
    from prepro.schema.timeline import Timeline
    from prepro.timeline.compiler import compile_timeline

    pa = ProjectAnalysis.model_validate(shoot["analysis"])
    pa.root = ""
    brief = CreatorBrief.model_validate(shoot["brief"])
    d = Direction.model_validate(shoot["direction"])
    story, polish = StoryPlan.model_validate(shoot["story"]), PolishPlan.model_validate(shoot["polish"])
    base = Timeline.model_validate(shoot["timeline"])
    cases = []
    for sg in base.suggestions:
        key = sg.payload.get("key")
        if not key:
            continue
        op = "accept" if sg.status == "optional" else "reject"
        ops = [R.Op(op=op, key=key)]
        s2, p2, d2 = R.apply_ops(ops, story, polish, d, pa, brief)
        tl = compile_timeline(pa, d2, s2, p2, brief)
        R.mark_choices(tl, base, ops)
        cases.append({"op": op, "key": key, "story": s2.model_dump(mode="json"), "polish": p2.model_dump(mode="json"),
                      "direction": d2.model_dump(mode="json"), "timeline": tl.model_dump(mode="json")})
    return {"cases": cases}


NOTES = ["big text: goa forever", "small text: day one", "no music", "remove the text", "no captions", "cut this",
         "another hook", "different cover", "change song", "music quieter", "music louder", "faster", "too slow",
         "let it breathe", "slow-mo", "zoom here", "whoosh", "meme here", "keep the pauses", "make it pop!!",
         "hatao", "gaana badlo"]


def notes_golden(shoot: dict) -> dict:
    """What the desktop makes of typed notes on the reel (revise.interpret, then apply_ops, compile, mark_choices — what
    add_comment and recompile do): each note on its own, at the cover, a photo/moment in the middle and the last one.
    The phone's note box must answer and cut the same."""
    from prepro import revise as R
    from prepro.schema.analysis import ProjectAnalysis
    from prepro.schema.brief import CreatorBrief
    from prepro.schema.plan import Direction, PolishPlan, StoryPlan
    from prepro.schema.timeline import Timeline
    from prepro.timeline.compiler import compile_timeline

    pa = ProjectAnalysis.model_validate(shoot["analysis"])
    pa.root = ""
    brief = CreatorBrief.model_validate(shoot["brief"])
    d = Direction.model_validate(shoot["direction"])
    story, polish = StoryPlan.model_validate(shoot["story"]), PolishPlan.model_validate(shoot["polish"])
    base = Timeline.model_validate(shoot["timeline"])
    pics = sorted((i for i in base.items if i.track == "V1"), key=lambda i: i.rec_in)
    times = sorted({round(pics[0].rec_in + 0.3, 2), round(pics[len(pics) // 2].rec_in + 0.2, 2), round(pics[-1].rec_in + 0.2, 2)})
    cases = []
    for t in times:
        for text in NOTES:
            ops, reply = R.interpret(text, t, base, pa, d, story, brief.rules)
            s2, p2, d2 = R.apply_ops(ops, story, polish, d, pa, brief)
            tl = compile_timeline(pa, d2, s2, p2, brief)
            R.mark_choices(tl, base, ops)
            cases.append({"text": text, "t": t, "reply": reply, "ops": [o.model_dump(mode="json", exclude_none=True) for o in ops],
                          "story": s2.model_dump(mode="json"), "polish": p2.model_dump(mode="json"),
                          "direction": d2.model_dump(mode="json"), "timeline": tl.model_dump(mode="json")})
    return {"cases": cases}


def write_notes_goldens() -> None:
    shoots = {"photos": json.loads((OUT / "photos" / "shoot.json").read_text(encoding="utf-8"))}
    for case in ("day_in_life", "text_reel"):
        shoots[case] = {k: json.loads((OUT / case / f"{k}.json").read_text(encoding="utf-8"))
                        for k in ("analysis", "brief", "direction", "story", "polish", "timeline")}
    for case, shoot in shoots.items():
        g = notes_golden(shoot)
        (OUT / case / "notes.json").write_text(json.dumps(g, indent=1, ensure_ascii=False), encoding="utf-8")
        done = sum(1 for c in g["cases"] if c["ops"])
        print(f"notes {case}: {done}/{len(g['cases'])} turned into edits")


def write_revise_goldens() -> None:
    shoot = json.loads((OUT / "photos" / "shoot.json").read_text(encoding="utf-8"))
    g = revise_golden(shoot)
    (OUT / "photos" / "revise.json").write_text(json.dumps(g, indent=1, ensure_ascii=False), encoding="utf-8")
    print("revise: " + ", ".join(f"{c['op']} {c['key']} -> {len(c['timeline']['items'])} items" for c in g["cases"]))
    # the video reels: a left-out moment brought back goes where it happened in the day, on the beat
    for case in ("day_in_life", "text_reel"):
        d = OUT / case
        shoot = {k: json.loads((d / f"{k}.json").read_text(encoding="utf-8"))
                 for k in ("analysis", "brief", "direction", "story", "polish", "timeline")}
        g = revise_golden(shoot)
        (d / "revise.json").write_text(json.dumps(g, indent=1, ensure_ascii=False), encoding="utf-8")
        print(f"revise {case}: " + ", ".join(f"{c['op']} {c['key']} -> {len(c['timeline']['items'])} items" for c in g["cases"]))


# ---------------------------------------------------------------- video analysis: the phone looks at clips as the PC does
# clips with known properties (prepro.fixtures.visual), small: (name, scenery, seed, move, options)
VIDEO_CLIPS = [
    ("static_beach", "beach", 1, "static", {}),
    ("pan_left_forest", "forest", 2, "pan_left", {"dur": 4.0}),
    ("pan_right_city", "city", 3, "pan_right", {"dur": 4.0}),
    ("tilt_up_mountain", "mountain", 4, "tilt_up", {"dur": 4.0}),
    ("push_in_sunset", "sunset", 5, "push_in", {"dur": 4.0}),
    ("shaky_market", "market", 6, "shaky", {"dur": 4.0}),
    ("whip_out_beach", "beach", 7, "whip_out", {}),
    ("dark_cafe", "cafe", 8, "static", {"dark": True}),
    ("blurry_food", "food", 9, "static", {"blur": 6.0}),
    ("overexposed_beach", "beach", 10, "static", {"overexposed": True}),
    ("vertical_sunset", "sunset", 12, "static", {"vertical": True}),
]
VIDEO_SIZE = (640, 360)


def video_golden() -> dict:
    """The clips the phone's video analysis is checked on, and what the desktop's analyse_video finds in each: shots
    (cuts), camera moves, shake, flags, motion, action peaks, the subject's path, best windows and the mid frame's hash."""
    import shutil
    import subprocess

    from prepro.analyze.visual import analyse_video
    from prepro.fixtures import visual as V
    from prepro.media.probe import probe

    out = OUT / "videos"
    out.mkdir(parents=True, exist_ok=True)
    made: list[tuple[str, Path]] = []
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        for name, kind, seed, move, opts in VIDEO_CLIPS:
            dst = out / f"{name}.mp4"
            if not dst.exists():
                V.still_clip(V.scenery(kind, seed=seed), dst, dur=opts.get("dur", 3.0), move=move, size=VIDEO_SIZE,
                             blur=opts.get("blur", 0.0), dark=opts.get("dark", False), overexposed=opts.get("overexposed", False),
                             vertical=opts.get("vertical", False))
            made.append((name, dst))
        dst = out / "action_ball.mp4"                      # a subject jumping across a still scene: an action peak
        if not dst.exists():
            V.action_clip(V.scenery("forest", seed=11), dst, dur=4.0, fps=30, size=VIDEO_SIZE)
        made.append(("action_ball", dst))
        dst = out / "cut_two_scenes.mp4"                   # one file, two scenes: a cut at 2.5 s
        if not dst.exists():
            a, b = tmp / "a.mp4", tmp / "b.mp4"
            V.still_clip(V.scenery("city", seed=13), a, dur=2.5, size=VIDEO_SIZE)
            V.still_clip(V.scenery("beach", seed=14), b, dur=2.5, size=VIDEO_SIZE)
            subprocess.run(["ffmpeg", "-v", "error", "-i", str(a), "-i", str(b), "-filter_complex", "[0:v][1:v]concat=n=2:v=1[v]",
                            "-map", "[v]", "-c:v", "libx264", "-preset", "veryfast", "-crf", "24", "-y", str(dst)], check=True)
        made.append(("cut_two_scenes", dst))
        clips = []
        for name, path in made:
            info = probe(path)
            frames = tmp / "frames" / name
            frames.mkdir(parents=True, exist_ok=True)
            shots, meta = analyse_video("C01", path, frames, duration=info.duration, fps=info.fps, faces=False)
            clips.append({"name": name, "file": path.name, "duration": info.duration, "fps": info.fps,
                          "width": info.width, "height": info.height, "frames": meta.get("frames"),
                          "shots": [{k: v for k, v in s.model_dump(mode="json").items()
                                     if k in ("t0", "t1", "camera_move", "shake", "flags", "action_peaks", "track", "motion", "sharpness",
                                              "brightness", "contrast", "saturation", "quality", "best", "phash", "whip_in", "whip_out")}
                                    for s in shots]})
        shutil.rmtree(tmp / "frames", ignore_errors=True)
    return {"fps": 4.0, "width": 320, "clips": clips}


def write_video_goldens() -> None:
    g = video_golden()
    (OUT / "videos" / "seen.json").write_text(json.dumps(g, indent=1), encoding="utf-8")
    for c in g["clips"]:
        print(f"video {c['name']}: " + "; ".join(f"{s['t0']:.2f}-{s['t1']:.2f} {s['camera_move']} {s['flags']} peaks {s['action_peaks']}"
                                                  for s in c["shots"]))


# the desktop's own frames for a few clips, with what it measures in each: the phone's analysis is checked on exactly
# these (to the digit), apart from how its decoder makes them
FRAME_CLIPS = ["pan_right_city", "shaky_market", "cut_two_scenes", "action_ball", "vertical_sunset"]


def video_frames_golden() -> dict:
    import cv2
    import numpy as np
    from PIL import Image

    from prepro.analyze import visual as V
    from prepro.media.probe import probe
    from prepro.media.proxy import iter_frames

    out = OUT / "videos" / "frames"
    out.mkdir(parents=True, exist_ok=True)
    clips = []
    for name in FRAME_CLIPS:
        src = OUT / "videos" / f"{name}.mp4"
        info = probe(src)
        frames = [(t, rgb) for t, rgb in iter_frames(src, fps=V.FPS, width=V.WIDTH)]
        Image.fromarray(np.concatenate([rgb for _, rgb in frames], axis=0)).save(out / f"{name}.png", optimize=True)
        per, prev, last = [], None, (0, 0)
        for i, (t, rgb) in enumerate(frames):
            fs = V._stats(t, rgb)
            gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)
            if prev is not None:
                dt = V.source_time(i, info.fps) - V.source_time(i - 1, info.fps)
                V._flow(prev, gray, fs, dt if dt > 0 else 1 / V.FPS, last)
            prev, last = gray, fs.shift
            per.append({"t": t, "source": V.source_time(i, info.fps), "sharp": fs.sharp, "bright": fs.bright, "contrast": fs.contrast,
                        "sat": fs.sat, "rgb": list(fs.rgb), "hist": [float(x) for x in fs.hist], "dx": fs.dx, "dy": fs.dy,
                        "div": fs.div, "mag": fs.mag, "local": fs.local, "diff": fs.diff, "change": fs.change, "dt": fs.dt, "shift": list(fs.shift),
                        "cx": fs.cx, "cy": fs.cy})
        with tempfile.TemporaryDirectory() as td:
            shots, _ = V.analyse_video("C01", src, Path(td), duration=info.duration, fps=info.fps, faces=False)
        clips.append({"name": name, "duration": info.duration, "fps": info.fps, "height": int(frames[0][1].shape[0]),
                      "frames": per, "shots": [s.model_dump(mode="json", exclude={"phash"}) for s in shots]})
    return {"clips": clips}


def write_video_frames_goldens() -> None:
    fv = face_video_golden()
    if fv:
        (OUT / "videos" / "face_video.json").write_text(json.dumps(fv, indent=1), encoding="utf-8")
        print(f"face video: {len(fv['shots'])} shot(s), faces in {[s['face_ratio'] for s in fv['shots']]}")
    else:
        print("face video: not downloaded (prepro testmedia fetch): face_video.json left as it is")
    g = video_frames_golden()
    (OUT / "videos" / "frames.json").write_text(json.dumps(g, indent=1), encoding="utf-8")
    for c in g["clips"]:
        print(f"frames {c['name']}: {len(c['frames'])} frames, shots " + "; ".join(f"{s['camera_move']} {s['flags']}" for s in c["shots"]))

SOUND_CLIPS = ["voice", "voice_in_wind", "hum", "clipped", "clicks", "waves", "room"]


def _sound(name: str) -> np.ndarray:
    """The sound of one test clip, at the fixtures' 48 kHz: voice-like syllables (a buzzing 140 Hz voice, shaped like
    speech: 0.15–0.4 s bursts with pauses), mains hum, wind, clipping, the day's sounds, or only the room."""
    import numpy as np

    from prepro.fixtures import audio as A

    sr, dur = A.SR, 4.0
    n = int(sr * dur)
    rng = np.random.default_rng(len(name))
    y = A.room_tone(n, level_db=-56.0, seed=3).astype(np.float64)

    def voice(level: float) -> np.ndarray:
        out = np.zeros(n)
        t, k = 0.35, 0
        while t < dur - 0.45:
            ln = 0.15 + 0.25 * rng.random()
            i0, i1 = int(t * sr), int((t + ln) * sr)
            tt = np.arange(i1 - i0) / sr
            f0 = 140 * (1 + 0.08 * np.sin(2 * np.pi * 3 * tt + k))
            ph = 2 * np.pi * np.cumsum(f0) / sr
            v = sum(np.sin(h * ph) / h for h in range(1, 9))
            out[i0:i1] += level * v * np.sin(np.pi * tt / ln) ** 0.6
            t += ln + (0.12 if k % 3 else 0.45) + 0.1 * rng.random()
            k += 1
        return out

    if name == "voice":
        y += voice(0.12)
    elif name == "voice_in_wind":
        box = np.ones(800) / 800                       # rumble: noise through two box filters (under ~60 Hz)
        w = np.convolve(np.convolve(rng.standard_normal(n), box, mode="same"), box, mode="same")
        y += voice(0.3) + 0.06 * w / max(1e-9, np.abs(w).max())
    elif name == "hum":
        tt = np.arange(n) / sr
        y += 0.02 * np.sin(2 * np.pi * 50 * tt) + 0.006 * np.sin(2 * np.pi * 150 * tt)
    elif name == "clipped":
        y = np.clip(y + voice(3.0), -1.0, 1.0)
    elif name in ("clicks", "waves"):
        one = A.sfx("click" if name == "clicks" else "waves", seed=7).astype(np.float64)
        gap = np.zeros(int(sr * (0.18 if name == "clicks" else 0.6)))
        rep = np.concatenate([np.concatenate([one, gap])] * 40)[:n]
        y[: len(rep)] += rep
    return y.astype(np.float32)


def sound_golden() -> dict:
    """Clips with sound, and what the desktop hears in each: the 16 kHz mono samples it analyses (ffmpeg's), the
    energy voice finder's speech, and the sound report (loudness, peak, noise floor, voice clarity, clipping, hum,
    wind, the issues). The phone has no Silero model: it finds speech the way the desktop does without one."""
    import subprocess

    from prepro.analyze.asr import energy_vad, invert, load_wav16
    from prepro.analyze.sound import audio_report
    from prepro.fixtures import audio as A
    from prepro.media.proxy import extract_audio

    out = OUT / "sounds"
    out.mkdir(parents=True, exist_ok=True)
    clips = []
    with tempfile.TemporaryDirectory() as td:
        for name in SOUND_CLIPS:
            mp4, wav16 = out / f"{name}.mp4", out / f"{name}.16k.wav"
            if not mp4.exists():
                src = Path(td) / f"{name}.wav"
                A.write_wav(src, _sound(name))
                subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=c=0x406080:s=160x90:r=30:d=4", "-i", str(src),
                                "-c:v", "libx264", "-preset", "veryfast", "-crf", "30", "-pix_fmt", "yuv420p",
                                "-c:a", "aac", "-b:a", "128k", "-shortest", "-y", str(mp4)], check=True)
            if not wav16.exists():
                extract_audio(mp4, wav16, sr=16000)
            y = load_wav16(wav16)
            speech = energy_vad(y)
            rep = audio_report(y, 16000, speech)
            clips.append({"name": name, "file": mp4.name, "samples": int(len(y)),
                          "speech": [iv.model_dump() for iv in speech],
                          "silences": [iv.model_dump() for iv in invert(speech, len(y) / 16000, min_len=0.3)],
                          "report": rep.model_dump(mode="json")})
    return {"rate": 16000, "clips": clips}


def write_sound_goldens() -> None:
    g = sound_golden()
    (OUT / "sounds" / "sounds.json").write_text(json.dumps(g, indent=1), encoding="utf-8")
    for c in g["clips"]:
        r = c["report"]
        print(f"sound {c['name']}: {len(c['speech'])} speech spans, speech {r['speech_ratio']}, lufs {r['lufs']}, "
              f"floor {r['noise_floor_db']}, snr {r['snr_db']}, hum {r['hum_hz']}, wind {r['wind']}, {r['issues']}")


def video_shoot_golden() -> dict:
    """A whole shoot of videos as the desktop analyses it, for the phone's VideoShoot: the day-in-life fixture's
    footage (copied next to it) and the desktop's analysis, with speech found the phone's way (the energy finder; the
    phone has no Silero model). The songs' analysis is kept as the desktop's: the phone hears songs on its own tests."""
    import shutil

    from prepro.analyze import asr, pipeline
    from prepro.config import Settings
    from prepro.fixtures import shoots

    out = OUT / "dayshoot"
    (out / "footage").mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as td:
        shoots.build("day_in_life", Path(td), sidecars=True, quick=True)
        root = Path(td) / "day_in_life"
        for f in sorted((root / "footage").glob("*.mp4")):
            shutil.copy2(f, out / "footage" / f.name)
        keep = pipeline.vad
        pipeline.vad = asr.energy_vad
        try:
            pa = pipeline.analyse_project(root, settings=Settings.load(), force=True)
        finally:
            pipeline.vad = keep
    pa.root = ""
    g = pa.model_dump(mode="json")
    g["stats"].pop("analysis_seconds", None)
    return g


def unsteady_peaks(footage: Path) -> list[str]:
    """The clips whose action peaks the desktop itself cannot settle: analysed again with ±1 grey level of noise (about
    what separates the phone's H.264 decoder from ffmpeg's), they come out different. On such clips the phone may pick
    another of the near-equal moments, which only moves where that moment is trimmed; elsewhere it must match."""
    import numpy as np

    from prepro.analyze import visual as V
    from prepro.media.probe import probe

    keep, out = V.iter_frames, []
    try:
        for f in sorted(footage.glob("*.mp4")):
            info, runs = probe(f), []
            for seed in (None, 1, 2):
                rng = np.random.default_rng(seed or 0)

                def frames(*a, _rng=rng, _seed=seed, **k):
                    for t, rgb in keep(*a, **k):
                        yield t, rgb if _seed is None else np.clip(rgb.astype(int) + _rng.integers(-1, 2, rgb.shape), 0, 255).astype(np.uint8)
                V.iter_frames = frames
                with tempfile.TemporaryDirectory() as td:
                    shots, _ = V.analyse_video("C01", f, Path(td), duration=info.duration or 10, fps=info.fps, faces=False)
                runs.append([s.action_peaks for s in shots])
            if not runs[0] == runs[1] == runs[2]:
                out.append(f"footage/{f.name}")
    finally:
        V.iter_frames = keep
    return out


def write_video_shoot_goldens() -> None:
    g = video_shoot_golden()
    (OUT / "dayshoot" / "seen.json").write_text(json.dumps(g, indent=1), encoding="utf-8")
    shaky = unsteady_peaks(OUT / "dayshoot" / "footage")
    (OUT / "dayshoot" / "unsteady_peaks.json").write_text(json.dumps(shaky, indent=1), encoding="utf-8")
    print(f"shoot: peaks the desktop cannot settle on {shaky}")
    kinds = {}
    for a in g["assets"]:
        kinds[a["kind"]] = kinds.get(a["kind"], 0) + 1
    print(f"shoot: {len(g['assets'])} assets {kinds}, genres {[x['playbook'] for x in g['genres']]}, stats {g['stats']}")


def write_direction_goldens() -> None:
    """Every cut the desktop's rules engine offers for each test shoot (BasicBrain.directions, from the shoot's own
    analysis and brief), best first: the phone must offer the same ones it can cut, the same way."""
    from prepro.brain.basic import BasicBrain
    from prepro.schema.analysis import ProjectAnalysis
    from prepro.schema.brief import CreatorBrief

    for name in ("photo_reel", "photo_single", "day_in_life", "text_reel"):
        d = OUT / name
        pa = ProjectAnalysis.model_validate_json((d / "analysis.json").read_text(encoding="utf-8"))
        brief = CreatorBrief.model_validate_json((d / "brief.json").read_text(encoding="utf-8"))
        ds = BasicBrain(pa, brief).directions()
        (d / "directions.json").write_text(json.dumps([x.model_dump(mode="json") for x in ds.directions], indent=1, ensure_ascii=False),
                                           encoding="utf-8")
        print(f"directions {name}: " + ", ".join(f"{x.id} {x.playbook}" for x in ds.directions))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--shoots", default=os.environ.get("PREPRO_TEST_SHOOTS") or str(Path(tempfile.gettempdir()) / "prepro-parity"))
    ap.add_argument("--photos", action="store_true", help="only the photo goldens (photos/: measures, shoot, places, faces)")
    ap.add_argument("--render", action="store_true", help="only the render goldens (render/: framing, frames, words, mix)")
    ap.add_argument("--revise", action="store_true", help="only the review goldens (<reel>/revise.json: ✓/✕ on each decision; <reel>/notes.json: typed notes)")
    ap.add_argument("--video", action="store_true", help="only the video analysis goldens (videos/: clips and what the PC sees in them)")
    ap.add_argument("--shoot", action="store_true", help="only the video shoot golden (dayshoot/: footage and the whole analysis)")
    ap.add_argument("--sound", action="store_true", help="only the clip sound goldens (sounds/: speech found, the sound report)")
    ap.add_argument("--directions", action="store_true", help="only the directions goldens (<case>/directions.json: every cut offered)")
    args = ap.parse_args()
    if args.directions:
        write_direction_goldens()
        return 0
    if args.sound:
        write_sound_goldens()
        return 0
    if args.shoot:
        write_video_shoot_goldens()
        return 0
    if args.photos:
        write_photo_goldens()
        return 0
    if args.render:
        write_render_goldens()
        return 0
    if args.revise:
        write_revise_goldens()
        write_notes_goldens()
        return 0
    if args.video:
        write_video_goldens()
        write_video_frames_goldens()
        return 0
    from prepro import knowledge as K
    from prepro.assist.music import brief_for, rank_tracks
    from prepro.brain.basic import BasicBrain
    from prepro.config import Settings
    from prepro.engine import analysis, build
    from prepro.fixtures import shoots

    settings = Settings.load()
    settings.ai_editor = "basic"                     # the rules engine: the same goldens on every machine

    write_text_metrics()
    write_song_goldens()
    base = Path(args.shoots) / "parity"
    for name, (kind, brief) in CASES.items():
        root = base / kind
        if not (root / ".built").exists():
            shoots.build(kind, base, sidecars=True, quick=True)
            (root / ".built").write_text("ok")
        res = build(root, brief_text=brief, render=False, settings=settings,
                    routing={k: "basic" for k in settings.routing.model_dump()})
        tl = res.timeline
        out = OUT / name
        out.mkdir(parents=True, exist_ok=True)
        (out / "timeline.json").write_text(tl.model_dump_json(indent=1), encoding="utf-8")
        (out / "story.json").write_text(res.story.model_dump_json(indent=1), encoding="utf-8")
        (out / "polish.json").write_text(res.polish.model_dump_json(indent=1), encoding="utf-8")
        # the inputs the decisions were made from, so the phone can be run on exactly the same: the analysis (no local
        # paths in it), the brief and the direction
        pa = analysis(root)
        pa.root = "."
        for a in pa.assets:
            a.info.path = a.path
        (out / "analysis.json").write_text(pa.model_dump_json(), encoding="utf-8")
        (out / "brief.json").write_text(res.brief.model_dump_json(indent=1), encoding="utf-8")
        (out / "direction.json").write_text(res.direction.model_dump_json(indent=1), encoding="utf-8")
        # the brain's own decisions, before the editor's checks fix anything: the first thing the phone must match
        brain = BasicBrain(analysis(root), res.brief)
        story = brain.story(res.direction)
        (out / "brain_story.json").write_text(story.model_dump_json(indent=1), encoding="utf-8")
        (out / "brain_polish.json").write_text(brain.polish(res.direction, story).model_dump_json(indent=1), encoding="utf-8")
        # the pieces those decisions stand on: the music brief and ranking for each soundtrack job, and the beat grid
        pb = K.playbook(res.direction.playbook)
        need = float(res.direction.knobs.target_length or 15.0)
        music = {}
        for mode in ("front", "bed", "light"):
            mb = brief_for(mode, pb, res.brief.prefs.music_mood, need_secs=need, pace=res.direction.knobs.pace)
            ranked = rank_tracks(pa, mb, mode, avoid=pb.music.get("avoid", []))
            music[mode] = {"brief": mb.model_dump(), "ranked": [{"asset_id": t.asset_id, "score": t.score, "why": t.why} for t in ranked]}
        grid = brain._reel_grid(need, res.direction.playbook)
        music["grid"] = {"need": need, "playbook": res.direction.playbook, **grid}
        (out / "music.json").write_text(json.dumps(music, indent=1, ensure_ascii=False), encoding="utf-8")
        texts = sorted((i for i in tl.items if i.kind == "text"), key=lambda i: i.rec_in)
        expect = {
            "playbook": tl.playbook, "duration": round(tl.duration, 3), "width": tl.width, "height": tl.height,
            "tracks": {t: len(tl.track(t)) for t in tl.tracks()},
            "v1_rec_in": [round(i.rec_in, 3) for i in tl.track("V1")],
            "texts": [i.text for i in texts],
            "suggestion_keys": sorted({s.payload.get("key", "") for s in tl.suggestions}),
        }
        (out / "expect.json").write_text(json.dumps(expect, indent=1, ensure_ascii=False), encoding="utf-8")
        print(f"{name}: {tl.playbook}, {tl.duration:.2f} s, {len(tl.items)} items -> {out}")
    write_photo_goldens()                             # after photo_reel: its song goes into the test shoot
    write_render_goldens()                            # after the photos: the reel it renders is the test shoot's
    write_direction_goldens()
    write_revise_goldens()
    write_notes_goldens()
    write_video_goldens()
    write_video_frames_goldens()
    write_sound_goldens()
    write_video_shoot_goldens()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
