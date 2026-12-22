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


def test_the_first_run_sample_is_made_and_opened(tmp_path, monkeypatch):
    import time

    from fastapi.testclient import TestClient

    from prepro.server import create_app

    monkeypatch.setenv("PREPRO_DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("PREPRO_CONFIG_DIR", str(tmp_path / "config"))
    c = TestClient(create_app(token="t"), base_url="http://127.0.0.1")
    c.headers["x-prepro-token"] = "t"
    job = c.post("/api/sample").json()
    for _ in range(600):
        job = c.get(f"/api/jobs/{job['id']}").json()
        if job["status"] in ("done", "error"):
            break
        time.sleep(0.1)
    assert job["status"] == "done", job
    pid = job["result"]["id"]
    row = next(r for r in c.get("/api/projects").json() if r["id"] == pid)
    assert row["name"].startswith("Sample") and row["exists"]
    assert len(list((Path(row["path"])).rglob("*.jpg"))) >= 5
    again = c.post("/api/sample").json()                                  # made once, opened again
    for _ in range(100):
        again = c.get(f"/api/jobs/{again['id']}").json()
        if again["status"] in ("done", "error"):
            break
        time.sleep(0.05)
    assert again["status"] == "done" and again["result"]["id"] == pid
