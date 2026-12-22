"""HEIC/HEIF photos, the iPhone's default: pixels decoded by the ffmpeg PrePro already ships (7.1 or newer reads HEIF,
including Apple's tiled photos), EXIF (when, where) read straight from the file's ``Exif`` item here. No new library:
the usual Pillow plugin bundles a GPL encoder, which a proprietary app can't ship.

ffmpeg applies the photo's own rotation (``irot``) as it decodes, so the decoded picture is upright; HEIF says the
EXIF orientation must then be ignored, and it is.
"""

from __future__ import annotations

import struct
import subprocess
import tempfile
from pathlib import Path

from .ffmpeg import FFmpegError, ffmpeg_bin

HEIF_EXT = {".heic", ".heif", ".hif"}
HEIF_BRANDS = {b"heic", b"heix", b"heim", b"heis", b"hevc", b"hevx", b"mif1", b"msf1"}
OLD_FFMPEG = "HEIC photos need ffmpeg 7.1 or newer (the one PrePro's installer ships reads them)"


class HeifError(RuntimeError):
    """A HEIC photo that can't be decoded here; its message is meant for the creator as it stands."""


def is_heif(path: str | Path) -> bool:
    """A HEIF photo by its extension, or by its ``ftyp`` brand whatever it is called."""
    p = Path(path)
    if p.suffix.lower() in HEIF_EXT:
        return True
    try:
        with open(p, "rb") as f:
            head = f.read(32)
    except OSError:
        return False
    return len(head) >= 12 and head[4:8] == b"ftyp" and head[8:12] in HEIF_BRANDS


def _boxes(buf: bytes, start: int = 0, end: int | None = None):
    """(type, payload start, payload end) of each ISO-BMFF box between start and end."""
    end = len(buf) if end is None else end
    i = start
    while i + 8 <= end:
        size, typ = struct.unpack(">I4s", buf[i:i + 8])
        head = 8
        if size == 1:
            if i + 16 > end:
                return
            size = struct.unpack(">Q", buf[i + 8:i + 16])[0]
            head = 16
        elif size == 0:
            size = end - i
        if size < head or i + size > end:
            return
        yield typ, i + head, i + size
        i += size


def _uint(buf: bytes, at: int, n: int) -> int:
    return int.from_bytes(buf[at:at + n], "big") if n else 0


def exif_bytes(path: str | Path) -> bytes | None:
    """The photo's EXIF block (from ``Exif``: the TIFF header on), or None. Reads the ``meta`` box: which item is the
    EXIF (``iinf``/``infe``) and where its bytes are (``iloc``)."""
    try:
        buf = Path(path).read_bytes()
    except OSError:
        return None
    m = _meta(buf)
    if m is None:
        return None
    exif_id, locs = None, {}
    for t, s, e in _boxes(buf, *m):
        if t == b"iinf":
            ver = buf[s]
            n_at = s + 4
            first = n_at + (2 if ver == 0 else 4)
            for t2, s2, _e2 in _boxes(buf, first, e):
                if t2 != b"infe" or buf[s2] < 2:
                    continue
                v = buf[s2]
                idw = 2 if v == 2 else 4
                item = _uint(buf, s2 + 4, idw)
                kind = buf[s2 + 4 + idw + 2:s2 + 4 + idw + 6]
                if kind == b"Exif":
                    exif_id = item
        elif t == b"iloc":
            ver = buf[s]
            p = s + 4
            off_sz, len_sz = buf[p] >> 4, buf[p] & 15
            base_sz, idx_sz = buf[p + 1] >> 4, (buf[p + 1] & 15) if ver in (1, 2) else 0
            p += 2
            count = _uint(buf, p, 2 if ver < 2 else 4)
            p += 2 if ver < 2 else 4
            for _ in range(count):
                item = _uint(buf, p, 2 if ver < 2 else 4)
                p += 2 if ver < 2 else 4
                method = (_uint(buf, p, 2) & 15) if ver in (1, 2) else 0
                p += 2 if ver in (1, 2) else 0
                p += 2                                  # data_reference_index
                base = _uint(buf, p, base_sz)
                p += base_sz
                n_ext = _uint(buf, p, 2)
                p += 2
                extents = []
                for _ in range(n_ext):
                    p += idx_sz
                    off = _uint(buf, p, off_sz)
                    p += off_sz
                    ln = _uint(buf, p, len_sz)
                    p += len_sz
                    extents.append((base + off, ln))
                if method == 0:                         # in the file (1 = in idat, 2 = by reference: not EXIF on phones)
                    locs[item] = extents
    if exif_id is None or exif_id not in locs:
        return None
    data = b"".join(buf[o:o + n] for o, n in locs[exif_id] if n and o + n <= len(buf))
    if len(data) < 4:
        return None
    skip = struct.unpack(">I", data[:4])[0]             # exif_tiff_header_offset: from after these 4 bytes to "MM"/"II"
    tiff = data[4 + skip:]
    if not tiff.startswith((b"MM\x00*", b"II*\x00")):
        k = data.find(b"MM\x00*")
        k = k if k >= 0 else data.find(b"II*\x00")
        if k < 0:
            return None
        tiff = data[k:]
    return tiff


def _meta(buf: bytes) -> tuple[int, int] | None:
    """Where the ``meta`` box's children are (after its version and flags)."""
    meta = next(((s, e) for t, s, e in _boxes(buf) if t == b"meta"), None)
    return (meta[0] + 4, meta[1]) if meta else None


def size(path: str | Path) -> tuple[int, int] | None:
    """The photo's upright (width, height): the primary item's ``ispe``, turned by its ``irot``. ffprobe reports an
    iPhone photo's 512 px tiles, not the picture, so this is what PrePro goes by."""
    try:
        buf = Path(path).read_bytes()
    except OSError:
        return None
    m = _meta(buf)
    if m is None:
        return None
    primary, props, assoc = None, [], {}
    for t, s, e in _boxes(buf, *m):
        if t == b"pitm":
            primary = _uint(buf, s + 4, 2 if buf[s] == 0 else 4)
        elif t == b"iprp":
            for t2, s2, e2 in _boxes(buf, s, e):
                if t2 == b"ipco":
                    props = list(_boxes(buf, s2, e2))
                elif t2 == b"ipma":
                    ver, flags = buf[s2], _uint(buf, s2 + 1, 3)
                    p = s2 + 4
                    n = _uint(buf, p, 4)
                    p += 4
                    for _ in range(n):
                        item = _uint(buf, p, 2 if ver < 1 else 4)
                        p += 2 if ver < 1 else 4
                        k = buf[p]
                        p += 1
                        idx = []
                        for _ in range(k):
                            if flags & 1:
                                idx.append(_uint(buf, p, 2) & 0x7FFF)
                                p += 2
                            else:
                                idx.append(buf[p] & 0x7F)
                                p += 1
                        assoc[item] = idx
    if primary is None or primary not in assoc:
        return None
    w = h = None
    turns = 0
    for i in assoc[primary]:
        if not 1 <= i <= len(props):
            continue
        t, s, _e = props[i - 1]
        if t == b"ispe":
            w, h = _uint(buf, s + 4, 4), _uint(buf, s + 8, 4)
        elif t == b"irot":
            turns = buf[s] & 3
    if not w or not h:
        return None
    return (h, w) if turns % 2 else (w, h)


def decode(path: str | Path, dst: str | Path, *, timeout: float = 120) -> Path:
    """The photo, upright, as a lossless PNG at its full size. Raises FFmpegError (with OLD_FFMPEG when this ffmpeg
    can't read HEIF)."""
    dst = Path(dst)
    cmd = [ffmpeg_bin(), "-hide_banner", "-nostdin", "-y", "-loglevel", "error", "-i", str(path), "-frames:v", "1",
           "-update", "1", "-c:v", "png", "-compression_level", "1", "-pix_fmt", "rgb24", str(dst)]
    try:
        proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=timeout, check=False)
    except subprocess.TimeoutExpired as e:
        raise FFmpegError(f"reading a HEIC photo timed out after {timeout:.0f} s") from e
    if proc.returncode != 0 or not dst.is_file() or dst.stat().st_size == 0:
        err = proc.stderr.decode("utf-8", "replace")[-400:]
        raise FFmpegError(f"{OLD_FFMPEG}: {err.strip()}" if proc.returncode else OLD_FFMPEG)
    return dst


def open_image(path: str | Path):
    """A PIL image of any photo PrePro takes: HEIC/HEIF through ffmpeg (decoded, upright, loaded into memory), the
    rest straight from Pillow."""
    from PIL import Image

    if not is_heif(path):
        return Image.open(path)
    with tempfile.TemporaryDirectory(prefix="prepro-heif-") as tmp:
        png = decode(path, Path(tmp) / "photo.png")
        with Image.open(png) as im:
            im.load()
            return im.copy()
