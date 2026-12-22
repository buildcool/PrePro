"use strict";
(function () {
  const $ = (id) => document.getElementById(id);
  const state = { view: null, filter: "all", busy: false };
  const LABEL = { cut: "Cut", retake: "Retake", filler: "Filler", silence: "Pause", zoom: "Zoom", sfx: "Sound", meme: "Meme",
    music: "Music", speed: "Speed", transition: "Transition", broll: "B-roll", text: "Text", caption: "Captions", look: "Look",
    vo: "Voice-over", gap: "Gap", bleep: "Bleep", hook: "Opening", reorder: "Order" };

  function say(text, error) {
    const s = $("status");
    s.textContent = text || "";
    s.className = "status" + (error ? " error" : "");
  }

  async function call(path, body) {
    const opts = body === undefined ? { credentials: "same-origin" }
      : { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/json", "X-PrePro": "1" }, body: JSON.stringify(body) };
    const r = await fetch(path, opts);
    let data = null;
    try { data = await r.json(); } catch (e) { data = null; }
    if (!r.ok) throw new Error((data && data.detail) || ("error " + r.status));
    return data;
  }

  function mmss(t) {
    const s = Math.max(0, Math.round(t || 0));
    return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
  }

  function render() {
    const v = state.view;
    if (!v) return;
    $("name").textContent = v.name;
    $("meta").textContent = v.duration.toFixed(1) + " s · " + v.aspect + " · " + v.suggestions.length + " decisions";
    const r = v.render || { state: "idle" };
    const running = r.state === "running";
    $("player").hidden = !v.video;
    $("novideo").hidden = !!v.video;
    $("stale").hidden = !v.video_stale || running;
    const make = $("make");
    make.hidden = !(running || !v.video || v.video_stale);
    make.disabled = running;
    make.textContent = running ? "Making the preview on your PC… " + Math.round((r.progress || 0) * 100) + " %" : "Make a new preview";
    const types = Array.from(new Set(v.suggestions.map((s) => s.type)));
    const f = $("filters");
    f.replaceChildren();
    ["all"].concat(types).forEach((t) => {
      const b = document.createElement("button");
      b.type = "button";
      b.setAttribute("role", "tab");
      b.setAttribute("aria-selected", String(state.filter === t));
      const n = t === "all" ? v.suggestions.length : v.suggestions.filter((s) => s.type === t).length;
      b.textContent = (t === "all" ? "All" : (LABEL[t] || t)) + " " + n;
      b.addEventListener("click", () => { state.filter = t; render(); });
      f.appendChild(b);
    });
    const list = $("list");
    list.replaceChildren();
    v.suggestions.filter((s) => state.filter === "all" || s.type === state.filter).forEach((s) => {
      const li = document.createElement("li");
      const b = document.createElement("button");
      b.type = "button";
      b.className = "item " + s.status;
      b.disabled = state.busy || !s.key;
      const on = s.status === "applied";
      b.setAttribute("aria-pressed", String(on));
      b.setAttribute("aria-label", (on ? "On: " : s.status === "optional" ? "Optional: " : "Off: ") + s.reason);
      const mark = document.createElement("span");
      mark.className = "mark";
      mark.setAttribute("aria-hidden", "true");
      mark.textContent = on ? "✓" : s.status === "optional" ? "+" : "✕";
      const text = document.createElement("span");
      const kind = document.createElement("span");
      kind.className = "kind";
      kind.textContent = (LABEL[s.type] || s.type) + (s.t != null ? " · " + mmss(s.t) : "");
      const why = document.createElement("span");
      why.className = "why";
      why.textContent = s.reason;
      text.append(kind, why);
      b.append(mark, text);
      b.addEventListener("click", () => flip(s));
      li.appendChild(b);
      list.appendChild(li);
    });
  }

  async function flip(s) {
    if (state.busy || !s.key) return;
    state.busy = true;
    render();
    say("Cutting again on your PC…");
    try {
      state.view = await call("/api/suggestions", { key: s.key, status: s.status === "applied" ? "rejected" : "applied" });
      say("Done. Make a new preview to watch it.");
    } catch (e) {
      say("That change couldn't be made: " + e.message, true);
    }
    state.busy = false;
    render();
  }

  let polling = null;
  let wasRunning = false;

  function showVideo(fresh) {
    const vid = $("video");
    if (state.view && state.view.video && (fresh || !vid.getAttribute("src"))) vid.setAttribute("src", "/api/video?v=" + Date.now());
  }

  function follow() {
    const running = !!(state.view && state.view.render && state.view.render.state === "running");
    if (wasRunning && !running) {
      const r = state.view.render;
      if (r.state === "done") { showVideo(true); say("The new preview is ready."); }
      else if (r.state === "error") say(r.error || "The preview couldn't be made.", true);
    }
    wasRunning = running;
    if (running && !polling) polling = setInterval(load, 2000);
    if (!running && polling) { clearInterval(polling); polling = null; }
  }

  async function load() {
    try {
      state.view = await call("/api/review");
      showVideo(false);
      if (!wasRunning) say("");
      render();
      follow();
    } catch (e) {
      say(e.message, true);
    }
  }

  async function makePreview() {
    try {
      const r = await call("/api/render", {});
      if (state.view) state.view.render = r;
      render();
      follow();
    } catch (e) {
      say(e.message, true);
    }
  }
  document.getElementById("make").addEventListener("click", makePreview);

  async function start() {
    const m = /[#&]k=([A-Za-z0-9_-]+)/.exec(location.hash);
    if (m) {
      history.replaceState(null, "", location.pathname);   // the code leaves the address bar and history
      try {
        await call("/pair", { code: m[1] });
      } catch (e) {
        say(e.message, true);
      }
    }
    await load();
  }

  document.addEventListener("visibilitychange", () => { if (!document.hidden && !state.busy) load(); });
  start();
})();
