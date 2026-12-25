"""The camera's move is read right at the speeds people really move it.

A normal phone pan moves the picture a fifth to half of its width a second: 15 px or more between two analysis frames,
more than optical flow follows. Such pans used to read as "shaky" (losing quality) or as still shots (so the edit could
punch into them). And a whip at the end of a shot is a transition, not shake.
"""

from __future__ import annotations

import subprocess
from pathlib import Path

import numpy as np
import pytest

from prepro.analyze import visual as V
from prepro.fixtures import visual as F
from prepro.media.probe import probe

pytestmark = pytest.mark.skipif(subprocess.run(["which", "ffmpeg"], capture_output=True).returncode != 0, reason="ffmpeg")


def _clip(path: Path, xs, ys, fps: int = 30, kind: str = "forest", blur=None) -> Path:
    """A camera path over a still scenery, one source frame per position (real 30 fps footage, no repeated frames);
    ``blur`` gives a frame's horizontal motion blur in px."""
    import cv2

    bg = np.asarray(F.scenery(kind, seed=21).convert("RGB").resize((2400, 560)))
    p = subprocess.Popen(["ffmpeg", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "640x360", "-r", str(fps), "-i", "-",
                          "-c:v", "libx264", "-preset", "veryfast", "-crf", "22", "-pix_fmt", "yuv420p", "-y", str(path)],
                         stdin=subprocess.PIPE)
    assert p.stdin is not None
    for i, (x, y) in enumerate(zip(xs, ys, strict=True)):
        f = bg[int(y):int(y) + 360, int(x):int(x) + 640].copy()
        if blur is not None and blur[i] > 1:
            f = cv2.blur(f, (int(blur[i]), 1))
        p.stdin.write(f.tobytes())
    p.stdin.close()
    p.wait()
    return path


def _shot(path: Path):
    i = probe(path)
    shots, _ = V.analyse_video("C", path, path.parent, duration=i.duration, fps=i.fps, faces=False)
    return shots[0]


def _tremor(n: int, amp: float, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    w = np.cumsum(rng.normal(0, 1, n))
    w = np.convolve(w - np.convolve(w, np.ones(15) / 15, "same"), np.ones(3) / 3, "same")
    return amp * w / np.abs(w).max()


@pytest.mark.parametrize("speed", [90, 200, 350])
def test_a_smooth_pan_is_a_pan_at_any_normal_speed(tmp_path, speed):
    n = 120
    s = _shot(_clip(tmp_path / "pan.mp4", 40 + speed * np.arange(n) / 30, np.full(n, 100.0)))
    assert s.camera_move == "pan_right"
    assert s.shake < 0.3 and "shaky" not in s.flags


def test_a_pan_of_footage_that_repeats_frames_is_smooth_too(tmp_path):
    """A 25 fps video in a 30 fps file: the picture moves evenly between the frames analysed, not by their gaps."""
    n = 120
    xs = 40 + 160 * np.floor(np.arange(n) * 25 / 30) / 25
    s = _shot(_clip(tmp_path / "pan.mp4", xs, np.full(n, 100.0)))
    assert s.camera_move == "pan_right" and s.shake < 0.45 and "shaky" not in s.flags


def test_handheld_shake_is_shaky_even_while_panning(tmp_path):
    n = 120
    still = _shot(_clip(tmp_path / "hand.mp4", 800 + _tremor(n, 25, 1), 100 + _tremor(n, 18, 2)))
    assert still.camera_move == "handheld" and "shaky" in still.flags
    panning = _shot(_clip(tmp_path / "pan.mp4", 40 + 150 * np.arange(n) / 30 + _tremor(n, 25, 3), 100 + _tremor(n, 18, 4)))
    assert panning.camera_move == "pan_right" and "shaky" in panning.flags


def test_a_whip_at_the_end_is_a_transition_not_shake(tmp_path):
    n = 90
    t = np.arange(n) / 30
    xs = np.where(t < 2.6, 40 + 60 * t, 40 + 60 * 2.6 + 3000 * (t - 2.6))          # 100 px a frame: a blur
    s = _shot(_clip(tmp_path / "whip.mp4", xs, np.full(n, 100.0), blur=np.where(t < 2.6, 0, 100)))
    assert s.whip_out and "shaky" not in s.flags


def _curve(local, move="static", change=0.2):
    from types import SimpleNamespace

    return [SimpleNamespace(t=round(0.25 * i, 2), local=v, mag=0.02, change=0.0 if i == 0 else change, cx=None, cy=None)
            for i, v in enumerate(local)]


def test_a_burst_with_a_flat_top_peaks_at_its_middle_whatever_the_noise():
    """Two or three equal frames at a jump's top: which one a grey level of noise lifts is chance, where the top is is
    not. The peak is the middle of the top, with or without the noise (the day clip VID_0010 moved 0.25 s)."""
    from prepro.analyze.visual import _peaks

    base = [0.0, 0.1, 0.12, 0.9, 0.9, 0.9, 0.2, 0.1, 0.1, 0.12, 0.1, 0.1]
    want = _peaks(_curve(base))
    assert want == [1.0]
    for k in (3, 4, 5):
        noisy = list(base)
        noisy[k] += 0.01
        assert _peaks(_curve(noisy)) == want, k


def test_one_noisy_frame_in_a_pan_is_not_a_moment():
    """While the camera pans, what's left after taking the pan out is noisy; one frame standing out is not action
    (the plain-wall pan VID_0005 and the city pan VID_0014 had such peaks)."""
    from prepro.analyze.visual import _peaks

    pan = [0.0, 0.5, 0.55, 0.5, 0.95, 0.5, 0.52, 0.5, 0.55, 0.5, 0.5, 0.52]      # 1.9× for one frame
    assert _peaks(_curve(pan), "pan_left") == []
    burst = [0.0, 0.5, 0.55, 0.5, 2.0, 2.4, 2.1, 0.5, 0.55, 0.5, 0.5, 0.52]     # a real burst over several frames
    assert _peaks(_curve(burst), "pan_left") == [1.25]


def _jump(n=16, still=False):
    """A ball crossing a still scene in an arc, top at 2.0 s: motion fastest at take-off and landing, slowest at the
    top (as the day clip VID_0010)."""
    from types import SimpleNamespace

    fr = []
    for i in range(n):
        t = 0.25 * i
        h = max(0.0, 1 - ((t - 2.0) / 1.6) ** 2)                    # height above the ground, 0..1
        fr.append(SimpleNamespace(t=t, local=0.0 if i == 0 else 0.6 + 0.2 * abs(t - 2.0) / 2, mag=0.02,
                                  change=0.0 if i == 0 else 0.35, cx=t / 4, cy=0.6 if still else 0.92 - 0.55 * h))
    return fr


def test_a_jump_is_held_at_its_top_not_its_take_off():
    from prepro.analyze.visual import _peaks

    assert _peaks(_jump()) == [2.0]
    assert _peaks(_jump(), "pan_left") != [2.0]                     # the height on screen means nothing while panning
    assert 2.0 not in _peaks(_jump(still=True))                     # the same motion without an arc is no jump
