"""User settings, app paths, secrets (OS keychain) and downloadable runtime models."""

from __future__ import annotations

import hashlib
import json
import os
import urllib.request
from pathlib import Path
from typing import Literal

from platformdirs import user_cache_dir, user_config_dir, user_data_dir
from pydantic import BaseModel, Field

APP = "prepro"
PrivacyLevel = Literal["local", "text", "thumbs"]


def config_dir() -> Path:
    d = Path(os.environ.get("PREPRO_CONFIG_DIR") or user_config_dir(APP))
    d.mkdir(parents=True, exist_ok=True)
    return d


def data_dir() -> Path:
    d = Path(os.environ.get("PREPRO_DATA_DIR") or user_data_dir(APP))
    d.mkdir(parents=True, exist_ok=True)
    return d


def models_dir() -> Path:
    d = Path(os.environ.get("PREPRO_MODELS_DIR") or Path(user_cache_dir(APP)) / "models")
    d.mkdir(parents=True, exist_ok=True)
    return d


def assets_dir() -> Path:
    """Bundled fonts/SFX/LUTs: next to the package (dev) or inside the frozen app."""
    import sys

    cands = []
    if getattr(sys, "frozen", False):
        cands.append(Path(getattr(sys, "_MEIPASS", Path(sys.executable).parent)) / "assets")
    cands.append(Path(__file__).resolve().parents[2] / "assets")
    cands.append(Path(__file__).resolve().parent / "assets")
    for c in cands:
        if c.exists():
            return c
    return cands[-1]


class ASRSettings(BaseModel):
    backend: Literal["auto", "faster-whisper", "pocketsphinx", "sidecar", "none"] = "auto"
    whisper_model: str = "small"        # tiny|base|small|medium|large-v3-turbo
    device: Literal["auto", "cpu", "cuda"] = "auto"
    compute_type: str = "auto"
    language: str | None = None         # None = auto-detect
    verbatim: bool = True               # bias Whisper to keep "um/uh" so fillers can be cut


class RenderSettings(BaseModel):
    preview_height: int = 540
    final_height: int = 1080
    crf_preview: int = 30
    crf_final: int = 20
    preset_preview: str = "veryfast"
    preset_final: str = "medium"
    target_lufs: float = -14.0
    true_peak: float = -1.0
    encoder: Literal["auto", "cpu", "nvenc", "qsv", "amf"] = "auto"   # auto = the GPU if it encodes here, else the CPU


class BrainRouting(BaseModel):
    """Which connector handles which pass: "auto" = the AI editor you chose (Settings.ai_editor), "basic" = rules
    only, or a connector name to give one pass to a different AI."""

    vision: str = "auto"
    director: str = "auto"
    story: str = "auto"
    polish: str = "auto"
    critic: str = "auto"
    brief: str = "auto"
    revise: str = "auto"


class ConnectorConfig(BaseModel):
    kind: str                            # claude_code|codex|anthropic|openai|gemini|xai|openrouter|ollama
    model: str | None = None
    base_url: str | None = None
    effort: str | None = None
    max_usd_per_project: float = 2.0
    extra: dict = Field(default_factory=dict)


class Settings(BaseModel):
    asr: ASRSettings = Field(default_factory=ASRSettings)
    render: RenderSettings = Field(default_factory=RenderSettings)
    routing: BrainRouting = Field(default_factory=BrainRouting)
    connectors: dict[str, ConnectorConfig] = Field(default_factory=dict)
    ai_editor: str = "basic"            # the AI that edits ("basic" = the rules engine); every "auto" pass uses it
    privacy: PrivacyLevel = "thumbs"
    blur_faces_in_thumbs: bool = False
    monthly_cap_usd: float = 10.0
    meme_flavour: str = "global"
    language_ui: str = "en"
    autocut_on_open: bool = True        # opening a new shoot makes the first cut straight away
    lighter: Literal["auto", "on", "off"] = "auto"   # lighter-PC mode; auto = on for a PC with little memory or few cores

    @classmethod
    def load(cls) -> Settings:
        p = config_dir() / "settings.json"
        if p.exists():
            try:
                s = cls.model_validate_json(p.read_text(encoding="utf-8"))
                r = s.routing.model_dump()
                if all(v == "basic" for v in r.values()):   # saved before "auto" existed and never customised
                    s.routing = BrainRouting()
                old = s.connectors.get("gemini-plan")
                if old is not None and old.kind == "gemini_cli":
                    # Google stopped Gemini CLI for personal accounts (18 June 2026): the Gemini plan goes through the
                    # Antigravity CLI now. Its model names differ (an unknown one fails), so Antigravity picks its own.
                    s.connectors["gemini-plan"] = old.model_copy(update={
                        "kind": "antigravity_cli", "model": None,
                        "extra": {k: v for k, v in old.extra.items() if k not in ("path", "command")}})
                return s
            except Exception:
                pass
        return cls()

    def save(self) -> Path:
        p = config_dir() / "settings.json"
        p.write_text(self.model_dump_json(indent=1), encoding="utf-8")
        return p


# ---------------------------------------------------------------- lighter-PC mode
LIGHT_RAM_GB = 8.0      # below this much memory, or with this many cores or fewer, "auto" means lighter
LIGHT_CORES = 4
LIGHT_PREVIEW = 360     # preview height in lighter mode (the final export is never made smaller)


def machine() -> dict:
    """This computer's memory (GB, None if it can't be read) and logical cores."""
    import sys

    ram = None
    try:
        if sys.platform == "win32":
            import ctypes

            class MemStatus(ctypes.Structure):
                _fields_ = [("dwLength", ctypes.c_ulong), ("dwMemoryLoad", ctypes.c_ulong), ("ullTotalPhys", ctypes.c_ulonglong),
                            ("ullAvailPhys", ctypes.c_ulonglong), ("ullTotalPageFile", ctypes.c_ulonglong),
                            ("ullAvailPageFile", ctypes.c_ulonglong), ("ullTotalVirtual", ctypes.c_ulonglong),
                            ("ullAvailVirtual", ctypes.c_ulonglong), ("ullAvailExtendedVirtual", ctypes.c_ulonglong)]

            m = MemStatus()
            m.dwLength = ctypes.sizeof(MemStatus)
            if ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(m)):
                ram = m.ullTotalPhys / 2**30
        else:
            ram = os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES") / 2**30
    except Exception:
        ram = None
    return {"ram_gb": round(ram, 1) if ram else None, "cores": os.cpu_count() or 1}


def light_mode(s: Settings | None = None) -> bool:
    """Whether PrePro goes easy on this computer: one job at a time, smaller previews, below-normal priority.
    The analysis and the edit are the same either way (a shoot gives the same cut on any PC)."""
    s = s or Settings.load()
    if s.lighter != "auto":
        return s.lighter == "on"
    m = machine()
    return (m["ram_gb"] is not None and m["ram_gb"] < LIGHT_RAM_GB) or m["cores"] <= LIGHT_CORES


EASED = False           # set once this process runs at below-normal priority (lasts until PrePro restarts)


def go_easy() -> bool:
    """Run this process (and the ffmpeg it starts, which inherit it) at below-normal priority, so the laptop stays
    responsive while a render runs. Can't be undone without a restart; True if it took."""
    import sys

    global EASED

    try:
        if sys.platform == "win32":
            import ctypes

            BELOW_NORMAL = 0x00004000
            EASED = bool(ctypes.windll.kernel32.SetPriorityClass(ctypes.windll.kernel32.GetCurrentProcess(), BELOW_NORMAL)) or EASED
            return EASED
        if os.getpriority(os.PRIO_PROCESS, 0) < 10:
            os.setpriority(os.PRIO_PROCESS, 0, 10)
        EASED = True
        return True
    except Exception:
        return False


def preview_height(s: Settings | None = None) -> int:
    s = s or Settings.load()
    return min(s.render.preview_height, LIGHT_PREVIEW) if light_mode(s) else s.render.preview_height


# ---------------------------------------------------------------- secrets
def set_secret(name: str, value: str) -> None:
    try:
        import keyring

        keyring.set_password(APP, name, value)
        return
    except Exception:
        pass
    p = config_dir() / ".secrets.json"
    data = json.loads(p.read_text()) if p.exists() else {}
    data[name] = value
    p.write_text(json.dumps(data))
    try:
        os.chmod(p, 0o600)
    except OSError:
        pass


def delete_secret(name: str) -> None:
    """Forget a key everywhere PrePro may have put it (the keychain and the fallback file)."""
    try:
        import keyring

        keyring.delete_password(APP, name)
    except Exception:
        pass
    p = config_dir() / ".secrets.json"
    if p.exists():
        try:
            data = json.loads(p.read_text())
            if data.pop(name, None) is not None:
                p.write_text(json.dumps(data))
        except Exception:
            pass


def get_secret(name: str) -> str | None:
    env = os.environ.get(name.upper())
    if env:
        return env
    try:
        import keyring

        v = keyring.get_password(APP, name)
        if v:
            return v
    except Exception:
        pass
    p = config_dir() / ".secrets.json"
    if p.exists():
        try:
            return json.loads(p.read_text()).get(name)
        except Exception:
            return None
    return None


# ---------------------------------------------------------------- runtime models
MODELS = {
    "face_res10": [
        ("deploy.prototxt", "https://raw.githubusercontent.com/opencv/opencv/4.x/samples/dnn/face_detector/deploy.prototxt",
         "dcd661dc48fc9de0a341db1f666a2164ea63a67265c7f779bc12d6b3f2fa67e9"),
        ("res10_300x300_ssd_iter_140000.caffemodel",
         "https://raw.githubusercontent.com/opencv/opencv_3rdparty/dnn_samples_face_detector_20170830/res10_300x300_ssd_iter_140000.caffemodel",
         "2a56a11a57a4a295956b0660b4a3d76bbdca2206c4961cea8efe7d95c7cb2f2d"),
    ],
}


def _sha256(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        while b := f.read(1 << 20):
            h.update(b)
    return h.hexdigest()


def ensure_model(name: str, *, download: bool = True) -> list[Path] | None:
    """Return local paths for a model's files, downloading (and verifying SHA-256) if needed."""
    files = MODELS[name]
    out = []
    for fname, url, sha in files:
        p = models_dir() / fname
        if not p.exists() or _sha256(p) != sha:
            if not download:
                return None
            tmp = p.with_suffix(p.suffix + ".part")
            try:
                req = urllib.request.Request(url, headers={"User-Agent": "prepro/0.1"})
                with urllib.request.urlopen(req, timeout=120) as r, tmp.open("wb") as f:
                    while chunk := r.read(1 << 16):
                        f.write(chunk)
            except Exception:
                tmp.unlink(missing_ok=True)
                return None
            if _sha256(tmp) != sha:
                tmp.unlink(missing_ok=True)
                return None
            tmp.replace(p)
        out.append(p)
    return out
