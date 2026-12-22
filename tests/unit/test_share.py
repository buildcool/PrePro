"""Review on a phone over the home Wi-Fi: only a private address, a one-time code per phone, one cut, ✓/✕ only."""

from __future__ import annotations

import json
import shutil
from pathlib import Path

import pytest

GOLDEN = Path(__file__).resolve().parents[2] / "ios" / "PreProCore" / "Tests" / "PreProCoreTests" / "Golden" / "day_in_life"
HOST, PORT = "192.168.1.20", 8766


@pytest.fixture
def shoot(tmp_path, monkeypatch):
    from prepro.project import Project

    root = tmp_path / "My Goa trip"
    root.mkdir()
    cache = Project(root).cache
    (cache / "timelines").mkdir(parents=True, exist_ok=True)
    shutil.copy(GOLDEN / "timeline.json", cache / "timelines" / "d1-day_in_life.json")
    shutil.copy(GOLDEN / "analysis.json", cache / "analysis.json")
    return root


@pytest.fixture
def phone(shoot):
    from fastapi.testclient import TestClient

    from prepro.server.share import Share, create_share_app

    share = Share(root=shoot, pid="p1", tid="d1-day_in_life", host=HOST, port=PORT)
    share.new_code()
    c = TestClient(create_share_app(share), base_url=f"http://{HOST}:{PORT}")
    c.share = share  # type: ignore[attr-defined]
    return c


def _pair(c, code: str):
    return c.post("/pair", json={"code": code}, headers={"x-prepro": "1"})


def test_only_home_addresses():
    from prepro.server.share import is_home_address

    assert is_home_address("192.168.1.20") and is_home_address("10.0.0.7") and is_home_address("172.20.3.4")
    for ip in ("127.0.0.1", "8.8.8.8", "0.0.0.0", "169.254.1.1", "224.0.0.1", "::1", "fe80::1", "not an ip"):
        assert not is_home_address(ip), ip


def test_start_refuses_anything_but_a_home_network(shoot):
    from prepro.server import share

    for host in ("127.0.0.1", "8.8.8.8", "0.0.0.0"):
        with pytest.raises(RuntimeError):
            share.start(shoot, "p1", "d1-day_in_life", host=host)
    with pytest.raises(ValueError):
        share.start(shoot, "p1", "no-such-cut", host=HOST)


def test_pairing_is_one_time_and_per_phone(phone):
    c, share = phone, phone.share
    page = c.get("/")
    assert page.status_code == 200 and "PrePro" in page.text
    assert "default-src 'self'" in page.headers["content-security-policy"]
    assert c.get("/api/review").status_code == 401                                  # not paired
    assert c.post("/pair", json={"code": share.code}).status_code == 403             # no custom header
    code = share.code
    assert _pair(c, code).status_code == 200
    assert c.cookies.get("prepro_phone")
    v = c.get("/api/review").json()
    assert v["name"] and v["suggestions"] and not v["video"]
    other = type(c)(c.app, base_url=f"http://{HOST}:{PORT}")
    assert _pair(other, code).status_code == 410                                    # the code is spent
    assert other.get("/api/review").status_code == 401
    share.new_code()
    assert _pair(other, share.code).status_code == 200 and len(share.devices) == 2  # a new code for a second phone


def test_wrong_codes_end_pairing(phone):
    c, share = phone, phone.share
    for _ in range(5):
        assert _pair(c, "guess").status_code == 403
    assert share.code is None
    assert _pair(c, "guess").status_code == 410


def test_a_code_runs_out(phone):
    c, share = phone, phone.share
    share.code_until = 0
    assert _pair(c, share.code).status_code == 410
    assert share.pair_url() is None


def test_foreign_hosts_are_refused(phone):
    from fastapi.testclient import TestClient

    for base in ("http://evil.example", f"http://{HOST}:9999", "http://127.0.0.1:8766"):
        assert TestClient(phone.app, base_url=base).get("/").status_code == 403, base


def test_no_file_names_reach_the_phone(phone, shoot):
    c = phone
    _pair(c, c.share.code)
    v = c.get("/api/review").json()
    paths = [a["path"] for a in json.loads((GOLDEN / "analysis.json").read_text(encoding="utf-8"))["assets"] if "/" in a["path"]]
    text = json.dumps(v)
    assert paths and not any(p in text for p in paths)                              # no folders
    assert any(p.rsplit("/", 1)[-1] in text for p in paths)                         # clips by their own name
    assert str(shoot) not in text and "Goa trip" not in text


def test_decisions_need_the_header_and_reach_the_revision(phone, monkeypatch):
    import prepro.revise as revise

    c = phone
    _pair(c, c.share.code)
    key = next(s["key"] for s in c.get("/api/review").json()["suggestions"] if s["key"])
    seen = []
    monkeypatch.setattr(revise, "toggle", lambda root, tid, k, status: seen.append((root, tid, k, status)) or "rev")
    monkeypatch.setattr(revise, "recompile", lambda root, tid, rev: seen.append(rev))
    assert c.post("/api/suggestions", json={"key": key, "status": "rejected"}).status_code == 403     # no header
    assert not seen
    r = c.post("/api/suggestions", json={"key": key, "status": "rejected"}, headers={"x-prepro": "1"})
    assert r.status_code == 200 and seen == [(c.share.root, "d1-day_in_life", key, "rejected"), "rev"]
    assert c.post("/api/suggestions", json={"key": key, "status": "maybe"}, headers={"x-prepro": "1"}).status_code == 400

    def broken(root, tid, rev):
        raise FileNotFoundError(f"{root}/.prepro/timelines/{tid}.story.json")

    monkeypatch.setattr(revise, "recompile", broken)
    r = c.post("/api/suggestions", json={"key": key, "status": "rejected"}, headers={"x-prepro": "1"})
    assert r.status_code == 409 and str(c.share.root) not in r.text                 # said plainly, no paths


def test_the_video_plays_with_byte_ranges(phone, shoot):
    from prepro.project import Project

    c = phone
    _pair(c, c.share.code)
    assert c.get("/api/video").status_code == 404
    rdir = Project(shoot).cache / "renders"
    rdir.mkdir(parents=True, exist_ok=True)
    (rdir / "d1-day_in_life_preview.mp4").write_bytes(bytes(range(256)) * 40)
    v = c.get("/api/review").json()
    assert v["video"]
    r = c.get("/api/video", headers={"Range": "bytes=0-99"})
    assert r.status_code == 206 and len(r.content) == 100                           # Safari needs ranges to play
    assert c.get("/api/video").headers["content-type"] == "video/mp4"


def test_stopping_ends_everything(phone):
    c, share = phone, phone.share
    _pair(c, share.code)
    share.stop()
    assert c.get("/api/review").status_code == 410
    assert c.get("/").status_code == 410
    assert not share.devices and share.pair_url() is None


def test_the_qr_holds_the_pairing_link(phone):
    out = phone.share.public()
    assert out["active"] and out["pair_url"].startswith(f"http://{HOST}:{PORT}/#k=")
    assert out["qr_svg"].startswith("<svg") and out["code_expires_in"] > 500


def test_the_phone_can_ask_for_a_new_preview(phone, monkeypatch):
    import time

    import prepro.export.render as render_mod

    c = phone
    _pair(c, c.share.code)
    made = []

    def fake_render(tl, pa, out, *, quality, project_root, progress, preview_height):
        progress("render", 1, 2, "half")
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(b"\0" * 1000)
        made.append((tl.id, quality, out.name))
        heights.append(preview_height)
        return None

    heights = []
    monkeypatch.setattr(render_mod, "render", fake_render)
    monkeypatch.setattr("prepro.config.light_mode", lambda s=None: True)        # a small laptop: a smaller preview
    assert c.post("/api/render", json={}).status_code == 403                        # no header
    r = c.post("/api/render", json={}, headers={"x-prepro": "1"})
    assert r.status_code == 200 and r.json()["state"] in ("running", "done")
    for _ in range(100):
        v = c.get("/api/review").json()
        if v["render"]["state"] != "running":
            break
        time.sleep(0.02)
    assert v["render"]["state"] == "done" and v["video"] and made == [(made[0][0], "preview", "d1-day_in_life_preview.mp4")]
    assert heights == [360]


def test_a_failed_preview_says_so_without_paths(phone, monkeypatch):
    import time

    import prepro.export.render as render_mod

    c = phone
    _pair(c, c.share.code)

    def broken(*a, **k):
        raise RuntimeError(f"ffmpeg failed on {c.share.root}/footage/VID_0001.mp4")

    monkeypatch.setattr(render_mod, "render", broken)
    c.post("/api/render", json={}, headers={"x-prepro": "1"})
    for _ in range(100):
        v = c.get("/api/review").json()
        if v["render"]["state"] != "running":
            break
        time.sleep(0.02)
    assert v["render"]["state"] == "error" and str(c.share.root) not in json.dumps(v)


def _save_rev(root, tid, rev):
    from prepro.project import Project
    from prepro.revise import _paths

    _paths(Project(root), tid)["rev"].write_text(rev.model_dump_json(), encoding="utf-8")


def test_typed_notes_go_to_the_rules_only_and_come_back_without_paths(phone, shoot, monkeypatch):
    import prepro.revise as revise

    c = phone
    _pair(c, c.share.code)
    seen = []

    def fake_add(root, tid, t, text, *, brain=None):
        seen.append((root, tid, t, text, brain))
        rev = revise.load_revision(root, tid)
        song = f"{root}/music/My Goa trip/hype_trap_140.wav"                # a reply that names a file by its path
        com = revise.Comment(id="c1", t=t, text=text, reply=f"Swapped the song to {song}.")
        rev.ops.append(revise.Op(op="swap_track", ref="day", value="A02", comment_id="c1"))
        rev.comments.append(com)
        return rev, com

    monkeypatch.setattr(revise, "add_comment", fake_add)
    monkeypatch.setattr(revise, "recompile", lambda root, tid, rev: _save_rev(root, tid, rev))
    assert c.post("/api/comments", json={"t": 3.5, "text": "change song"}).status_code == 403     # no header
    assert c.post("/api/comments", json={"t": 3.5, "text": "  "}, headers={"x-prepro": "1"}).status_code == 400
    assert c.post("/api/comments", json={"t": "soon", "text": "faster"}, headers={"x-prepro": "1"}).status_code == 400
    r = c.post("/api/comments", json={"t": 3.5, "text": "change song"}, headers={"x-prepro": "1"})
    assert r.status_code == 200
    assert seen == [(c.share.root, "d1-day_in_life", 3.5, "change song", None)]   # rules on the PC, never an AI from the phone
    v = r.json()
    assert v["comment"]["id"] == "c1" and v["comment"]["reply"].endswith("hype_trap_140.wav.")
    assert str(shoot) not in r.text and "Goa trip" not in r.text                  # no folders, no shoot name
    assert [x["text"] for x in c.get("/api/review").json()["comments"]] == ["change song"]


def test_deleting_a_note_takes_its_edits_out(phone, monkeypatch):
    import prepro.revise as revise

    c = phone
    _pair(c, c.share.code)
    tid = "d1-day_in_life"
    rev = revise.load_revision(c.share.root, tid)
    rev.ops += [revise.Op(op="trim", ref="C02.k0", value=0.6, comment_id="c1"), revise.Op(op="reject", key="stamps")]
    rev.comments.append(revise.Comment(id="c1", t=1.0, text="faster", reply="This shot now holds 3 beats instead of 6, still on the beat."))
    _save_rev(c.share.root, tid, rev)
    saved = []
    monkeypatch.setattr(revise, "recompile", lambda root, t, r: (saved.append(r), _save_rev(root, t, r)))
    assert c.delete("/api/comments/c9", headers={"x-prepro": "1"}).status_code == 404
    assert c.delete("/api/comments/c1").status_code == 403                         # no header
    r = c.delete("/api/comments/c1", headers={"x-prepro": "1"})
    assert r.status_code == 200 and r.json()["comments"] == []
    assert [(o.op, o.key) for o in saved[-1].ops] == [("reject", "stamps")]       # its trim is out, your ✓/✕ stays
