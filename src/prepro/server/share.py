"""Review a cut from a phone's browser on the same Wi-Fi (any phone: iPhone, Android, a tablet).

The creator turns it on for one cut from the desktop app, which shows a QR code. Security model:

- **Off until asked, for one cut.** Nothing listens on the network until the creator shares a cut; it stops when they
  stop it, when they quit, after 30 minutes without a request, or 10 minutes after the code is shown if no phone
  pairs.
- **The home network only.** It listens on this PC's private address (192.168.x.x, 10.x.x.x, 172.16–31.x.x), never on
  every address and never on a public one, and it answers only requests addressed to that address (no DNS rebinding).
- **A one-time code per phone.** The QR holds a random code after the `#`, which browsers never send in the request
  line or to other sites. The page trades it once for the phone's own token (an HttpOnly, SameSite=Strict cookie); the
  code is then spent. Five wrong codes end the sharing. Another phone needs a new code from the desktop.
- **One cut, three things.** A paired phone can watch that cut's latest render, turn its decisions on and off (✓/✕)
  and ask the PC for a new preview,
  nothing else: no other cut, no other file, no folder names (clips appear by their file name). Writes need a custom header, so another site's page
  can't send them (no CORS headers are ever sent).
- Plain HTTP on the home network: anyone on that Wi-Fi could watch the traffic, so share on a network you trust.
"""

from __future__ import annotations

import ipaddress
import re
import secrets
import socket
import threading
import time
from dataclasses import dataclass, field
from pathlib import Path

from fastapi import Body, FastAPI, HTTPException, Request
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse, Response

CODE_TTL = 600.0           # a code not used within 10 minutes stops being accepted
IDLE_STOP = 1800.0         # no request for 30 minutes: sharing stops
MAX_TRIES = 5              # wrong codes before sharing stops
COOKIE = "prepro_phone"
PAGE = Path(__file__).parent / "phone"


def lan_address() -> str | None:
    """This PC's address on the home network (the interface its traffic leaves by), if it is a private one."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))          # UDP: picks the route, sends nothing
        ip = s.getsockname()[0]
    except OSError:
        return None
    finally:
        s.close()
    return ip if is_home_address(ip) else None


def is_home_address(ip: str) -> bool:
    try:
        a = ipaddress.ip_address(ip)
    except ValueError:
        return False
    return a.version == 4 and a.is_private and not (a.is_loopback or a.is_link_local or a.is_unspecified or a.is_multicast)


@dataclass
class Share:
    root: Path
    pid: str
    tid: str
    host: str
    port: int
    code: str | None = None
    code_until: float = 0.0
    tries: int = 0
    devices: dict[str, float] = field(default_factory=dict)     # token → paired at
    last_seen: float = field(default_factory=time.time)
    started: float = field(default_factory=time.time)
    stopped: str | None = None                                   # why it stopped
    server: object | None = None
    rendering: dict = field(default_factory=lambda: {"state": "idle", "progress": 0.0})   # the phone's "new preview"
    lock: threading.Lock = field(default_factory=threading.Lock)

    @property
    def url(self) -> str:
        return f"http://{self.host}:{self.port}/"

    def new_code(self) -> str:
        with self.lock:
            self.code = secrets.token_urlsafe(9)
            self.code_until = time.time() + CODE_TTL
            self.tries = 0
            return self.code

    def pair_url(self) -> str | None:
        with self.lock:
            return f"{self.url}#k={self.code}" if self.code and time.time() < self.code_until else None

    def public(self) -> dict:
        link = self.pair_url()
        out = {"active": self.stopped is None, "pid": self.pid, "tid": self.tid, "url": self.url, "pair_url": link,
               "code_expires_in": max(0, round(self.code_until - time.time())) if link else 0, "phones": len(self.devices),
               "stopped": self.stopped}
        if link:
            out["qr_svg"] = qr_svg(link)
        return out

    def stop(self, why: str = "stopped") -> None:
        with self.lock:
            if self.stopped is None:
                self.stopped = why
            self.code = None
            self.devices.clear()
        if self.server is not None:
            self.server.should_exit = True


def qr_svg(text: str) -> str:
    import segno

    return segno.make(text, error="m").svg_inline(scale=6, border=2, dark="#111111", light="#ffffff")


# ------------------------------------------------------------------ what the phone sees
def _timeline_path(root: Path, tid: str) -> Path:
    from ..project import Project

    return Project(root).cache / "timelines" / f"{tid}.json"


def _latest_render(root: Path, tid: str) -> Path | None:
    from ..project import Project

    rdir = Project(root).cache / "renders"
    found = [p for p in (rdir / f"{tid}_final.mp4", rdir / f"{tid}_preview.mp4") if p.is_file()]
    return max(found, key=lambda p: p.stat().st_mtime) if found else None


# a path that ends in a file name with an extension ("/x/My Goa trip/song.wav", "C:\\Users\\a\\clip.mp4"): folders and
# all, even with spaces in them, up to the file's own name
_FILE_PATH = re.compile(r"(?:(?:[A-Za-z]:)?[\\/]|(?<![^\s“”\"(])[^\s\\/“”\"]+[\\/])(?:[^\\/\n“”\"]*[\\/])*"
                        r"([^\s\\/“”\"]+\.[A-Za-z0-9]{2,4})\b")


def review(root: Path, tid: str) -> dict:
    """The cut for the phone: its name, length and every decision with its reason (clips by file name, never a folder)."""
    from ..analyze.pipeline import load_analysis
    from ..schema.timeline import Timeline

    p = _timeline_path(root, tid)
    if not p.is_file():
        raise HTTPException(404, "this cut is gone")
    tl = Timeline.model_validate_json(p.read_text(encoding="utf-8"))
    pa = load_analysis(root)
    names = sorted((a.path for a in pa.assets if "/" in a.path), key=len, reverse=True) if pa else []

    def hide(text: str) -> str:                 # "footage/day 2/VID_0012.mp4" → "VID_0012.mp4": no folders
        for path in names:
            text = text.replace(path, path.rsplit("/", 1)[-1])
        text = text.replace(str(root), "")
        return _FILE_PATH.sub(r"\1", text)      # any other path to a file: its name only

    from ..revise import load_revision

    video = _latest_render(root, tid)
    return {"name": tl.name, "duration": round(tl.duration, 2), "aspect": tl.aspect, "playbook": tl.playbook,
            "suggestions": [{"id": s.id, "key": s.payload.get("key"), "type": s.type, "status": s.status, "reason": hide(s.reason),
                             "t": s.t} for s in tl.suggestions],
            "comments": [{"id": c.id, "t": c.t, "text": c.text, "reply": hide(c.reply), "status": c.status}
                         for c in load_revision(root, tid).comments],
            "video": video is not None,
            "video_stale": bool(video and video.stat().st_mtime < p.stat().st_mtime - 1)}


def render_preview(share: Share) -> dict:
    """Make a new preview of the shared cut on the PC (one at a time), so the phone sees its changes."""
    with share.lock:
        if share.rendering["state"] == "running":
            return dict(share.rendering)
        share.rendering = {"state": "running", "progress": 0.0}

    def work() -> None:
        from ..analyze.pipeline import load_analysis
        from ..config import preview_height
        from ..export.render import render
        from ..project import Project
        from ..schema.timeline import Timeline

        def progress(stage: str = "", i: float = 0, n: float = 1, msg: str = "") -> None:
            share.rendering["progress"] = round(max(0.0, min(1.0, float(i) / max(float(n), 1e-9))), 3)

        try:
            proj = Project(share.root)
            tl = Timeline.model_validate_json(_timeline_path(share.root, share.tid).read_text(encoding="utf-8"))
            render(tl, load_analysis(share.root), proj.sub("renders") / f"{share.tid}_preview.mp4", quality="preview",
                   project_root=share.root, progress=progress, preview_height=preview_height())
            share.rendering = {"state": "done", "progress": 1.0}
        except Exception:
            share.rendering = {"state": "error", "progress": 0.0, "error": "the preview couldn't be made: try it on your PC"}

    threading.Thread(target=work, name="prepro-share-render", daemon=True).start()
    return dict(share.rendering)


def create_share_app(share: Share) -> FastAPI:
    app = FastAPI(title="PrePro review", docs_url=None, redoc_url=None, openapi_url=None)
    allowed = {f"{share.host}:{share.port}"}

    @app.middleware("http")
    async def guard(request: Request, call_next):
        if share.stopped is not None:
            return JSONResponse({"detail": "sharing has stopped"}, status_code=410)
        if (request.headers.get("host") or "") not in allowed:
            return JSONResponse({"detail": "forbidden host"}, status_code=403)
        path = request.url.path
        if path.startswith("/api/"):
            token = request.cookies.get(COOKIE) or ""
            if not any(secrets.compare_digest(token, t) for t in list(share.devices)):
                return JSONResponse({"detail": "this phone isn't paired: scan the code on your PC again"}, status_code=401)
            if request.method != "GET" and request.headers.get("x-prepro") != "1":
                return JSONResponse({"detail": "missing header"}, status_code=403)
        share.last_seen = time.time()
        resp: Response = await call_next(request)
        resp.headers["Cache-Control"] = "no-store"
        resp.headers["X-Content-Type-Options"] = "nosniff"
        resp.headers["Referrer-Policy"] = "no-referrer"
        resp.headers["X-Frame-Options"] = "DENY"
        resp.headers["Content-Security-Policy"] = ("default-src 'self'; img-src 'self' data:; media-src 'self'; "
                                                   "style-src 'self'; script-src 'self'; frame-ancestors 'none'")
        return resp

    @app.get("/")
    def page():
        return HTMLResponse((PAGE / "index.html").read_text(encoding="utf-8"))

    @app.get("/phone.js")
    def script():
        return Response((PAGE / "phone.js").read_text(encoding="utf-8"), media_type="text/javascript")

    @app.get("/phone.css")
    def style():
        return Response((PAGE / "phone.css").read_text(encoding="utf-8"), media_type="text/css")

    @app.post("/pair")
    def pair(request: Request, body: dict = Body(...)):
        if request.headers.get("x-prepro") != "1":
            raise HTTPException(403, "missing header")
        got = str(body.get("code", ""))
        with share.lock:
            if not share.code or time.time() >= share.code_until:
                raise HTTPException(410, "this code has been used or has run out: show a new one on your PC")
            if not secrets.compare_digest(got, share.code):
                share.tries += 1
                if share.tries >= MAX_TRIES:
                    share.code = None
                raise HTTPException(403, "wrong code")
            share.code = None                                         # spent
            token = secrets.token_urlsafe(32)
            share.devices[token] = time.time()
        resp = JSONResponse({"ok": True})
        resp.set_cookie(COOKIE, token, httponly=True, samesite="strict", max_age=int(IDLE_STOP) * 4, path="/")
        return resp

    @app.get("/api/review")
    def get_review():
        return {**review(share.root, share.tid), "render": dict(share.rendering)}

    @app.post("/api/render")
    def make_preview():
        return render_preview(share)

    @app.post("/api/suggestions")
    def set_suggestion(body: dict = Body(...)):
        from ..revise import recompile, toggle

        key, status = str(body.get("key", "")), body.get("status")
        if status not in ("applied", "rejected") or not key:
            raise HTTPException(400, "need key and status applied|rejected")
        try:
            rev = toggle(share.root, share.tid, key, status)
        except ValueError as e:
            raise HTTPException(409, str(e)) from e
        try:
            recompile(share.root, share.tid, rev)
        except Exception as e:                      # e.g. the cut's saved plans are gone: say so, without paths
            raise HTTPException(409, "this cut can't be changed from here: open it on your PC and build it again") from e
        return {**review(share.root, share.tid), "render": dict(share.rendering)}

    def recut(rev) -> None:
        from ..revise import recompile

        try:
            recompile(share.root, share.tid, rev)
        except Exception as e:                      # e.g. the cut's saved plans are gone: say so, without paths
            raise HTTPException(409, "this cut can't be changed from here: open it on your PC and build it again") from e

    @app.post("/api/comments")
    def add_note(body: dict = Body(...)):
        """A typed note at a point of the cut ("faster", "no music", "big text: …"): the rules answer it on the PC
        (offline, nothing goes to an AI from the phone) and the cut is made again."""
        from ..revise import add_comment

        text = str(body.get("text", "")).strip()[:500]
        if not text:
            raise HTTPException(400, "empty note")
        try:
            t = max(0.0, float(body.get("t", 0.0)))
        except (TypeError, ValueError) as e:
            raise HTTPException(400, "t must be a number of seconds") from e
        try:
            rev, c = add_comment(share.root, share.tid, t, text, brain=None)
        except KeyError as e:
            raise HTTPException(409, "this cut can't be changed from here: open it on your PC and build it again") from e
        recut(rev)
        view = review(share.root, share.tid)
        return {**view, "render": dict(share.rendering), "comment": next(x for x in view["comments"] if x["id"] == c.id)}

    @app.delete("/api/comments/{cid}")
    def delete_note(cid: str):
        from ..revise import load_revision, remove_comment

        if not any(c.id == cid for c in load_revision(share.root, share.tid).comments):
            raise HTTPException(404, "that note is gone")
        recut(remove_comment(share.root, share.tid, cid))
        return {**review(share.root, share.tid), "render": dict(share.rendering)}

    @app.get("/api/video")
    def video():
        p = _latest_render(share.root, share.tid)
        if p is None:
            raise HTTPException(404, "not rendered yet: make a preview on your PC")
        return FileResponse(p, media_type="video/mp4")

    return app


# ------------------------------------------------------------------ one share at a time
_LOCK = threading.Lock()
_ACTIVE: Share | None = None


def current() -> Share | None:
    with _LOCK:
        s = _ACTIVE
    if s is not None and s.stopped is None:
        now = time.time()
        if now - s.last_seen > IDLE_STOP:
            s.stop("nothing for 30 minutes")
        elif not s.devices and not s.pair_url() and now - s.started > CODE_TTL:
            s.stop("no phone paired in time")
    return s


def start(root: Path, pid: str, tid: str, *, host: str | None = None) -> Share:
    """Share one cut on the home network (stopping any earlier share) and make its first code."""
    import uvicorn

    global _ACTIVE
    if not _timeline_path(root, tid).is_file():
        raise ValueError("this cut doesn't exist")
    host = host or lan_address()
    if not host or not is_home_address(host):
        raise RuntimeError("this computer isn't on a home or office network (no private address), so a phone can't reach it")
    stop()
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind((host, 0))
    sock.listen(16)
    share = Share(root=root, pid=pid, tid=tid, host=host, port=sock.getsockname()[1])
    share.new_code()
    server = uvicorn.Server(uvicorn.Config(create_share_app(share), log_level="warning", access_log=False))
    share.server = server
    threading.Thread(target=server.run, kwargs={"sockets": [sock]}, name="prepro-share", daemon=True).start()
    threading.Thread(target=_watch, args=(share,), name="prepro-share-watch", daemon=True).start()
    with _LOCK:
        _ACTIVE = share
    return share


def _watch(share: Share) -> None:
    while share.stopped is None:
        time.sleep(15)
        current()


def stop() -> None:
    global _ACTIVE
    with _LOCK:
        s, _ACTIVE = _ACTIVE, None
    if s is not None:
        s.stop()

