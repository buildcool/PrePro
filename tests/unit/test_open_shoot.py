"""Opening a shoot: a folder, or a clip dropped on the window (its folder is the shoot); never home or a drive root."""

from __future__ import annotations

from pathlib import Path


def test_a_dropped_clip_opens_its_folder(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from prepro.server import create_app

    monkeypatch.setenv("PREPRO_DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("PREPRO_CONFIG_DIR", str(tmp_path / "config"))
    shoot = tmp_path / "Goa trip"
    shoot.mkdir()
    (shoot / "VID_0001.mp4").write_bytes(b"\0")
    c = TestClient(create_app(token="t"), base_url="http://127.0.0.1")
    c.headers["x-prepro-token"] = "t"
    a = c.post("/api/projects", json={"path": str(shoot / "VID_0001.mp4")}).json()
    assert Path(a["path"]) == shoot.resolve() and a["name"] == "Goa trip"
    assert c.post("/api/projects", json={"path": str(shoot)}).json()["id"] == a["id"]        # the same shoot
    assert c.post("/api/projects", json={"path": str(tmp_path / "nope")}).status_code == 400
    assert c.post("/api/projects", json={"path": str(Path.home())}).status_code == 400
