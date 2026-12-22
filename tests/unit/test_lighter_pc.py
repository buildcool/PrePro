"""Lighter-PC mode: on by itself for a small laptop, one job at a time, smaller previews; never a different cut."""

from __future__ import annotations

import threading
import time

import pytest

import prepro.config as config
from prepro.config import Settings, light_mode, preview_height


@pytest.mark.parametrize(("ram", "cores", "want"), [(4.0, 8, True), (16.0, 4, True), (16.0, 8, False), (None, 8, False)])
def test_auto_is_on_for_a_small_pc(monkeypatch, ram, cores, want):
    monkeypatch.setattr(config, "machine", lambda: {"ram_gb": ram, "cores": cores})
    assert light_mode(Settings()) is want
    assert light_mode(Settings(lighter="on")) and not light_mode(Settings(lighter="off"))


def test_previews_are_smaller_and_exports_are_not(monkeypatch):
    assert preview_height(Settings(lighter="on")) == config.LIGHT_PREVIEW
    assert preview_height(Settings(lighter="off")) == Settings().render.preview_height
    assert Settings(lighter="on").render.final_height == Settings().render.final_height


@pytest.mark.parametrize("light", [True, False])
def test_jobs_take_turns_only_in_lighter_mode(light):
    from prepro.server.jobs import Jobs

    jobs, live, most, lock = Jobs(2, light=lambda: light), [0], [0], threading.Lock()

    def work(job):
        with lock:
            live[0] += 1
            most[0] = max(most[0], live[0])
        time.sleep(0.3)
        with lock:
            live[0] -= 1
        return "ok"

    js = [jobs.submit("t", "p", work) for _ in range(2)]
    t0 = time.time()
    while any(j.status != "done" for j in js) and time.time() - t0 < 10:
        time.sleep(0.02)
    assert [j.status for j in js] == ["done", "done"]
    assert most[0] == (1 if light else 2)


def test_a_waiting_job_can_be_stopped():
    from prepro.server.jobs import Jobs

    jobs, go = Jobs(2, light=lambda: True), threading.Event()
    first = jobs.submit("t", "p", lambda job: go.wait(5))
    time.sleep(0.1)
    second = jobs.submit("t", "p", lambda job: "ran")
    time.sleep(0.1)
    assert "one at a time" in second.message
    second.cancel = True
    go.set()
    t0 = time.time()
    while second.status in ("queued", "running") and time.time() - t0 < 5:
        time.sleep(0.02)
    assert first.status == "done" and second.status == "cancelled"


def test_settings_show_and_save_it(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from prepro.server.app import create_app

    monkeypatch.setenv("PREPRO_CONFIG_DIR", str(tmp_path / "config"))
    monkeypatch.setenv("PREPRO_DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setattr(config, "go_easy", lambda: True)
    monkeypatch.setattr("prepro.server.app.go_easy", lambda: True)
    c = TestClient(create_app(token="t"), base_url="http://127.0.0.1")
    c.headers["x-prepro-token"] = "t"
    g = c.get("/api/settings").json()
    assert g["lighter"] == "auto" and set(g["machine"]) == {"ram_gb", "cores"}
    g = c.put("/api/settings", json={"lighter": "on"}).json()
    assert g["lighter"] == "on" and g["lighter_on"] is True
    assert c.put("/api/settings", json={"lighter": "off"}).json()["lighter_on"] is False
    assert c.put("/api/settings", json={"lighter": "fast"}).json()["lighter"] == "off"     # unknown: ignored
