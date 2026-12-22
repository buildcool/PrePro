"""The framing of a video clip in the reel: ``crop_window`` says which part of the source is on screen at each moment,
and ffmpeg's real render through ``_crop_filter`` must show exactly that part. The phone draws ``crop_window``, so this
is also what keeps the phone's framing the desktop's. A push-in must zoom about its subject, not slide to a corner."""
from __future__ import annotations

import shutil
import subprocess
import tempfile
from pathlib import Path

import numpy as np
import pytest

from prepro.export.render import _crop_filter, crop_window
from prepro.schema.timeline import Item, Transform, TransformKey

SW, SH, W, H, FPS = 640, 360, 180, 320, 30

CASES = {
    "push-in": Transform(cx=0.5, cy=0.5, zoom=1.0, keys=[TransformKey(t=0, zoom=1.0), TransformKey(t=2.0, zoom=1.04)]),
    "pull-out": Transform(cx=0.3, cy=0.6, zoom=1.0, keys=[TransformKey(t=0, cx=0.3, cy=0.6, zoom=1.2),
                                                          TransformKey(t=2.0, cx=0.3, cy=0.6, zoom=1.0)]),
    "reframe": Transform(cx=0.2, cy=0.5, keys=[TransformKey(t=0, cx=0.2), TransformKey(t=1.0, cx=0.6), TransformKey(t=2.0, cx=0.8)]),
    "still": Transform(cx=0.7, cy=0.5, zoom=1.1),
    "plain": None,
}


def _picture() -> np.ndarray:
    """Detail everywhere, so a window a couple of pixels off shows."""
    rng = np.random.default_rng(7)
    small = rng.integers(0, 256, (SH // 8, SW // 8, 3)).astype(np.float32)
    cv2 = pytest.importorskip("cv2")
    return np.clip(cv2.resize(small, (SW, SH), interpolation=cv2.INTER_CUBIC), 0, 255).astype(np.uint8)


def _draw(img: np.ndarray, win: tuple[float, float, float, float]) -> np.ndarray:
    import cv2
    x, y, w, h = win
    m = np.float32([[W / w, 0, -x * W / w], [0, H / h, -y * H / h]])
    return cv2.warpAffine(img, m, (W, H), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE).astype(int)


@pytest.mark.parametrize("name", list(CASES))
def test_ffmpeg_shows_the_crop_window(name: str) -> None:
    if not shutil.which("ffmpeg"):
        pytest.skip("ffmpeg not installed")
    import cv2
    img = _picture()
    it = Item(id="v1", track="V1", kind="video", asset_id="C01", src_in=0, src_out=2.0, rec_in=0, transform=CASES[name])
    with tempfile.TemporaryDirectory() as td:
        src = Path(td) / "src.png"
        cv2.imwrite(str(src), cv2.cvtColor(img, cv2.COLOR_RGB2BGR))
        # a still crop or a pan lands on even pixels in 4:2:0 video (crop_window knows), not in an RGB picture
        fmt = "" if CASES[name] and len(CASES[name].keys) >= 2 and CASES[name].keys[0].zoom != CASES[name].keys[-1].zoom else "format=yuv420p,"
        vf = f"{fmt}{_crop_filter(it, SW, SH, W, H, 2.0)},scale={W}:{H}:flags=bicubic,format=rgb24"
        raw = subprocess.run(["ffmpeg", "-v", "error", "-loop", "1", "-framerate", str(FPS), "-t", "2", "-i", str(src),
                              "-vf", vf, "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True, check=True).stdout
    frames = np.frombuffer(raw, np.uint8).reshape(-1, H, W, 3)
    for j in (0, 15, 30, 45, len(frames) - 1):
        x, y, w, h = crop_window(it, SW, SH, W, H, j / FPS)
        here = np.abs(frames[j].astype(int) - _draw(img, (x, y, w, h))).mean()
        off = np.abs(frames[j].astype(int) - _draw(img, (x + 3, y, w, h))).mean()
        if fmt:                                  # where the 4:2:0 window sits: right on, not a pixel either side
            left = np.abs(frames[j].astype(int) - _draw(img, (x - 1, y, w, h))).mean()
            right = np.abs(frames[j].astype(int) - _draw(img, (x + 1, y, w, h))).mean()
            assert here < min(left, right), f"{name} frame {j}: {here:.2f} here, {left:.2f} a pixel left, {right:.2f} right"
        assert here < (7.0 if fmt else 6.0) and here * 4 < off, f"{name} frame {j}: {here:.2f} levels from the window, {off:.2f} 3 px off"


def test_a_push_in_stays_on_its_subject() -> None:
    it = Item(id="v1", track="V1", kind="video", asset_id="C01", src_in=0, src_out=2.0, rec_in=0, transform=CASES["push-in"])
    wins = [crop_window(it, SW, SH, W, H, j / FPS) for j in range(61)]
    centres = [(x + w / 2, y + h / 2) for x, y, w, h in wins]
    assert max(abs(c[0] - centres[0][0]) + abs(c[1] - centres[0][1]) for c in centres) < 1.0
    widths = [w for _, _, w, _ in wins]
    assert all(b < a for a, b in zip(widths, widths[1:], strict=False)) and widths[0] / widths[-1] == pytest.approx(1.04, abs=0.002)
