"""HEIC photos (the iPhone's default) on the desktop: time, place and upright size read from the file itself, pixels
decoded by ffmpeg 7.1+ with the photo's own rotation applied once. ``tests/data/portrait.heic`` is laid out as an iPhone
portrait shot: stored sideways with ``irot`` *and* EXIF orientation 6, which HEIF says to ignore. Upright it is 160×240
with a red block top right and a blue band down the left."""

from __future__ import annotations

import shutil
import subprocess
from datetime import timedelta
from pathlib import Path

import pytest

from prepro.media import heif
from prepro.media.probe import probe

PHOTO = Path(__file__).resolve().parents[1] / "data" / "portrait.heic"


def _ffmpeg_reads_heif() -> bool:
    try:
        from prepro.media.ffmpeg import ffmpeg_bin

        out = subprocess.run([ffmpeg_bin(), "-v", "error", "-i", str(PHOTO), "-frames:v", "1", "-f", "null", "-"],
                             capture_output=True, timeout=60)
        return out.returncode == 0
    except Exception:
        return False


needs_heif_ffmpeg = pytest.mark.skipif(not _ffmpeg_reads_heif(), reason="this ffmpeg can't read HEIF (needs 7.1+)")


def test_time_place_and_upright_size_come_from_the_file_without_ffprobe():
    info = probe(PHOTO)
    assert info.is_image and (info.width, info.height) == (160, 240)        # irot applied: portrait, not the sensor's
    assert info.rotation == 0                                                # ffmpeg turns it; nothing turns it again
    assert info.creation_time is not None and info.creation_time.utcoffset() == timedelta(hours=5, minutes=30)
    assert (info.creation_time.hour, info.creation_time.minute) == (9, 26)
    assert info.location is not None and (round(info.location.lat, 3), round(info.location.lon, 3)) == (15.55, 73.75)


def test_heif_is_known_by_its_brand_whatever_it_is_called(tmp_path):
    odd = tmp_path / "IMG_0001.jpg"
    shutil.copy(PHOTO, odd)
    assert heif.is_heif(odd) and probe(odd).width == 160
    jpg = tmp_path / "real.jpg"
    from PIL import Image

    Image.new("RGB", (8, 8)).save(jpg)
    assert not heif.is_heif(jpg) and heif.exif_bytes(jpg) is None and heif.size(jpg) is None


def test_a_broken_heic_says_so():
    from prepro.media.probe import _heif_info

    with pytest.raises(ValueError, match="HEIC"):
        _heif_info(PHOTO, None)


@needs_heif_ffmpeg
def test_decoded_upright_once():
    im = heif.open_image(PHOTO).convert("RGB")
    assert im.size == (160, 240)
    r, g, b = im.getpixel((150, 10))
    assert r > 180 and g < 90 and b < 90, "the red block belongs top right"
    r, g, b = im.getpixel((10, 120))
    assert b > 180 and r < 90, "the blue band runs down the left"


@needs_heif_ffmpeg
def test_a_heic_photo_is_analysed_like_any_photo(tmp_path):
    from prepro.analyze.pipeline import analyse_project, photo_copy
    from prepro.project import Project

    shutil.copy(PHOTO, tmp_path / "IMG_4521.HEIC")
    pa = analyse_project(tmp_path)
    (a,) = pa.assets
    assert a.kind.value == "image" and (a.info.width, a.info.height) == (160, 240)
    (shot,) = pa.clips[a.id].shots
    assert shot.shot_type == "still" and not pa.clips[a.id].errors
    from PIL import Image

    with Image.open(photo_copy(Project(tmp_path), a)) as im:              # the working copy the renderer uses
        assert im.size == (160, 240)
        assert im.convert("RGB").getpixel((150, 10))[0] > 180


@pytest.mark.skipif(_ffmpeg_reads_heif(), reason="this ffmpeg reads HEIF")
def test_an_old_ffmpeg_is_named_not_silently_dropped(tmp_path):
    from prepro.analyze.pipeline import analyse_project

    shutil.copy(PHOTO, tmp_path / "IMG_4521.HEIC")
    pa = analyse_project(tmp_path)
    assert len(pa.assets) == 1                                               # still listed, with its time and place
    assert any("ffmpeg 7.1" in w for w in pa.warnings), pa.warnings
