import Foundation

/// Day in my life — the desktop's brain/basic.py (`day_moments`, `_day_beat`, `_moment_score`, `day_title`,
/// `_story_day_in_life`, `_polish_day_in_life`, with `good_shots`, `shot_clock`, `_window` and context.py's
/// `day_shape`): one day in the order it happened, every moment whole beats of the song, the first and the last held
/// longer, a time stamp whenever the day moves on. Checked against the desktop's decisions (Golden/day_in_life).
extension RulesBrain {
    static let moving: Set<String> = ["pan_left", "pan_right", "tilt_up", "tilt_down", "whip_in", "whip_out"]

    /// The shoot's own time zone, as the analysis found it (minutes east of UTC).
    var shootZone: TimeZone? {
        guard let off = pa.stats["utc_offset_min"] else { return nil }
        return TimeZone(secondsFromGMT: Int((off * 60).rounded()))
    }

    /// `good_shots`: B-roll shots worth using, in shooting order — one per burst, dark, blurry, shaky and pocket shots
    /// out unless the brief keeps them.
    func goodShots(kinds: Set<String> = ["broll"]) -> [Shot] {
        var out: [Shot] = []
        let assets = pa.assets.stableSorted { (pa.clips[$0.id]?.orderKey ?? 0) < (pa.clips[$1.id]?.orderKey ?? 0) }
        for a in assets where kinds.contains(a.kind) {
            for s in pa.clips[a.id]?.shots ?? [] {
                if excluded.contains(s.id) || excluded.contains(a.id) { continue }
                let bad = !Set(s.flags).intersection(["dark", "blurry", "shaky", "pocket"]).isEmpty
                if bad && !included.contains(s.id) && !included.contains(a.id) { continue }
                if Py.text(s.dupGroup) != nil && s.dupRank > 0 && !included.contains(s.id) { continue }
                out.append(s)
            }
        }
        return out
    }

    /// `shot_clock`: when a moment happened on the creator's clock (the clip's start plus how far into it).
    func shotClock(_ s: Shot, at: Double? = nil) -> LocalTime? {
        guard let a = pa.asset(s.assetId), let t = Clock.plausible(Clock.localTime(a.info.clipTimes, zone: shootZone)) else { return nil }
        if a.kind == "image" || a.info.isImage { return t }
        return t.adding(seconds: at ?? s.t0)
    }

    /// context.py `day_shape`: the footage's main shooting day (the day most dated video clips were shot on).
    func mainDay() -> String? {
        var order: [String] = []
        var count: [String: Int] = [:]
        for a in pa.assets where (a.kind == "broll" || a.kind == "aroll") && a.info.hasVideo && !a.info.isImage {
            guard let t = Clock.plausible(Clock.localTime(a.info.clipTimes, zone: shootZone)) else { continue }
            let day = Clock.shootingDay(t)
            if count[day] == nil { order.append(day) }
            count[day, default: 0] += 1
        }
        let top = count.values.max() ?? 0
        return order.first { count[$0] == top }
    }

    /// `day_moments`: every usable moment of the main shooting day, in the order it happened.
    func dayMoments() -> [Shot] {
        let day = mainDay()
        var out: [(t: Date, s: Shot)] = []
        for s in goodShots() + photos() {
            guard let t = shotClock(s) else { continue }
            let forced = included.contains(s.id) || included.contains(s.assetId)
            if let day, Clock.shootingDay(t) != day && !forced { continue }
            out.append((t.date, s))
        }
        return out.stableSorted { $0.t != $1.t ? $0.t < $1.t : $0.s.t0 < $1.s.t0 }.map(\.s)
    }

    /// `_moment_score`: sharp and well made, something happening, a person in it.
    func momentScore(_ s: Shot) -> Double {
        s.quality + (s.actionPeaks.isEmpty ? 0 : 0.25) + 0.2 * (s.aesthetic ?? 0) + 0.1 * min(1.0, s.motion / 0.12) + (s.faces.isEmpty ? 0 : 0.1)
    }

    /// `day_title`: the creator's first line, else "a day in my life".
    func dayTitle() -> String {
        if let first = textLines().first { return first }
        if let start = rules.first(where: { $0.kind == "add_text" && $0.anchor == "start" })?.target, !start.isEmpty { return start }
        return "a day in my life"
    }

    // MARK: picking the moment inside a clip (`_candidates`, `_activity`, `_align`, `_window`)

    func candidates(_ s: Shot, _ dur: Double) -> [Double] {
        var seen: [Double] = []
        for w in s.best.stableSorted(by: { $0.score > $1.score }) {
            let mid = (w.t0 + w.t1) / 2
            let a = min(max(s.t0, mid - dur / 2), s.t1 - dur)
            seen.append(Py.round(max(s.t0, a), 3))
        }
        var a = s.t0
        while a + dur <= s.t1 + 1e-6 {
            seen.append(Py.round(a, 3))
            a += max(0.5, dur / 2)
        }
        var out: [Double] = []
        for x in seen where !out.contains(x) { out.append(x) }
        return out
    }

    func activity(_ s: Shot, _ a: Double, _ b: Double) -> Double {
        if Self.moving.contains(s.cameraMove) { return 1.0 }
        if s.track.isEmpty && s.actionPeaks.isEmpty { return 0.5 }
        let pts = s.track.filter { !$0.isEmpty && a - 0.25 <= $0[0] && $0[0] <= b + 0.25 }.count
        var cov = min(1.0, Double(pts) / max(1.0, (b - a) * 2.0))
        if s.actionPeaks.contains(where: { a - 0.3 <= $0 && $0 <= b + 0.3 }) { cov = max(cov, 0.8) }
        return cov
    }

    func align(_ s: Shot, _ a0: Double, _ dur: Double) -> Double {
        if Self.moving.contains(s.cameraMove) || s.track.isEmpty { return a0 }
        var a = a0
        let pts = s.track.compactMap { $0.first }.filter { a0 <= $0 && $0 <= a0 + dur }.sorted()
        if let first = pts.first, first - a > 0.4 { a = min(first - 0.2, s.t1 - dur) }
        return max(s.t0, a)
    }

    func window(_ s: Shot, _ want: Double, around: Double? = nil) -> (Double, Double) {
        let dur = min(want, s.t1 - s.t0)
        var t0: Double
        if let around {
            t0 = min(max(s.t0, around - dur / 2), s.t1 - dur)
        } else {
            let cands = candidates(s, dur)
            if let busy = cands.first(where: { activity(s, $0, $0 + dur) >= 0.5 }) {
                t0 = busy
            } else if var best = cands.first {
                for c in cands.dropFirst() where activity(s, c, c + dur) > activity(s, best, best + dur) { best = c }
                t0 = best
            } else {
                t0 = s.t0 + (s.t1 - s.t0 - dur) / 2
            }
            if activity(s, t0, t0 + dur) < 0.8 { t0 = align(s, t0, dur) }
        }
        t0 = max(s.t0, t0)
        return (Py.round(t0, 3), Py.round(t0 + dur, 3))
    }

    // MARK: the story and its polish

    func storyDayInLife(_ d: Direction) throws -> StoryPlan {
        let pool = dayMoments()
        guard pool.count >= 3 else { throw BrainError.notOnPhoneYet("aesthetic") }
        var target = Py.number(d.knobs.targetLength) ?? 30.0
        var grid = try reelGrid(need: target, playbook: "day_in_life")
        let p = grid.beat
        let k = [1, 2, 3, 4].min { abs(Double($0) * p - 1.6) < abs(Double($1) * p - 1.6) } ?? 2
        var cap = d.targetMax != 0 ? d.targetMax : target * 1.15
        if let room = grid.room, room != 0 {             // the day ends before its song does
            cap = min(cap, room - 0.5)
            target = min(target, cap)
        }
        let first = pool[0], last = pool[pool.count - 1]
        var middle = Array(pool[1..<(pool.count - 1)])
        var nMid = max(1, PhotoFrame.pyInt(target / p) - 4 * k) / k
        if Double((4 + middle.count) * k) * p <= cap { nMid = middle.count }
        if nMid < middle.count {
            var picks: [Shot] = []
            for b in 0..<nMid {
                let lo = PhotoFrame.pyInt(Double(b * middle.count) / Double(nMid))
                let hi = PhotoFrame.pyInt(Double((b + 1) * middle.count) / Double(nMid))
                let bucket = Array(middle[lo..<min(middle.count, max(hi, lo + 1))])
                let prev = picks.last?.assetId ?? first.assetId
                var best = bucket[0]
                func score(_ s: Shot) -> Double { momentScore(s) - (s.assetId == prev ? 0.3 : 0.0) }
                for s in bucket.dropFirst() where score(s) > score(best) { best = s }
                picks.append(best)
            }
            middle = picks
        }
        let chosen = [first] + middle + [last]
        var items: [StoryItem] = []
        for (i, s) in chosen.enumerated() {
            let photo = pa.asset(s.assetId)?.kind == "image"
            let sdur = s.t1 - s.t0
            var n = (i == 0 || i == chosen.count - 1) ? 2 * k : k
            while !photo && n > 1 && Double(n) * p > sdur - 0.05 { n -= 1 }
            if !photo && Double(n) * p > sdur - 0.05 { continue }
            let dur = Py.round(Double(n) * p, 3)
            let (t0, t1) = photo ? (0.0, dur) : window(s, dur, around: s.actionPeaks.first)
            let when = shotClock(s, at: t0)
            let role = items.isEmpty ? "hook" : "moment"
            let note = items.isEmpty ? "the first moment of your day" : (i == chosen.count - 1 ? "the last moment of your day" : "")
            let stamp = when.map(Clock.stamp)
            let full = stamp.map { note.isEmpty ? $0 : "\($0) · \(note)" } ?? note
            items.append(StoryItem(ref: s.id, role: role, t0: t0, t1: t1, section: when.map(Clock.partOfDay) ?? "day", note: full, beats: n))
        }
        var names: [String] = []
        for it in items where !names.contains(it.section) { names.append(it.section) }
        grid.k = k
        reel = grid
        let a = shotClock(chosen[0]), b = shotClock(chosen[chosen.count - 1])
        let song = grid.track != nil ? "the song (\(Py.fixed(grid.bpm, 0)) BPM)" : "a steady beat (there's no song in your music folder)"
        let more = pool.count - items.count
        var why = "your day in the order it happened"
        if let a, let b { why += ", \(Clock.stamp(a)) to \(Clock.stamp(b))" }
        why += ": every moment lasts \(k) beat\(k > 1 ? "s" : "") of \(song), the first and the last moment hold longer"
        if more > 0 { why += "; \(more) more moment\(more > 1 ? "s wait" : " waits") in the review if you want a longer day" }
        return StoryPlan(directionId: d.id, hookId: d.hooks.first?.id, items: items,
                         sections: names.map { StorySection(name: $0, musicMode: "front") }, why: why)
    }

    func polishDayInLife(_ d: Direction, story: StoryPlan, _ pp: inout PolishPlan) throws {
        var r: ReelGrid
        if let saved = reel {
            r = saved
        } else {
            r = try reelGrid(need: Py.number(d.knobs.targetLength) ?? 30.0, playbook: "day_in_life")
            r.k = 2
        }
        if !no.contains("music") {
            if let track = r.track {
                let label = Py.text(r.label).map { ", from its \($0)" } ?? ""
                for sec in story.sections {
                    pp.music.append(MusicCue(section: sec.name, mode: "front", trackId: track,
                                             why: "\(Py.fixed(r.bpm, 0)) BPM — your moments change on its beats\(label); the sounds of your day stay under it",
                                             offset: r.offset))
                }
            } else if let first = story.sections.first {
                let pb = try Knowledge.playbook("day_in_life")
                pp.music.append(MusicCue(section: first.name, mode: "front", trackId: nil,
                                         brief: Music.brief(for: "front", playbook: pb, mood: brief.prefs.musicMood,
                                                            needSecs: Py.number(d.knobs.targetLength) ?? 30, pace: d.knobs.pace),
                                         why: "a light, warm song would carry the day"))
            }
        }
        if no.contains("text") || story.items.isEmpty { return }
        let lines = textLines()
        let title = dayTitle()
        let read = Py.round(max(2.4, 0.8 + Double(Py.words(title).count) / 3.0), 1)
        pp.effects.append(EffectCue(type: "text", at: "start", text: title, style: "photo", dur: read,
                                    intent: lines.isEmpty ? "title" : "brief",
                                    why: lines.isEmpty ? "what this is, on the first frame — it works on mute" : "your line, on the first frame",
                                    confidence: lines.isEmpty ? 0.75 : 1.0, position: "center"))
        // your other lines, spread evenly over the day's moments
        let rest = Array(lines.dropFirst())
        for (j0, line) in rest.enumerated() {
            let j = j0 + 1
            let idx = min(story.items.count - 1, PhotoFrame.pyInt(Double(j * story.items.count) / Double(rest.count + 1)))
            pp.effects.append(EffectCue(type: "text", at: story.items[idx].ref, text: line, style: "photo",
                                        dur: Py.round(max(1.8, 0.8 + Double(Py.words(line).count) / 3.0), 1), intent: "brief",
                                        why: "your line \(j + 1), on the day's moment it falls on", confidence: 1.0, position: "center"))
        }
        // time stamps: where the day starts and ends, and between them whenever the day moves on (a new part of the day
        // or 40 minutes later), at least three seconds apart on screen, on moments long enough to read one
        var timed: [(t: Double, item: Int, when: LocalTime)] = []
        var t = 0.0
        for (i, it) in story.items.enumerated() {
            let dur = (it.t1 ?? 0) - (it.t0 ?? 0)
            if let sh = pa.shot(it.ref), let when = shotClock(sh, at: it.t0), dur >= 1.25 { timed.append((t, i, when)) }
            t += dur
        }
        guard let start = timed.first else { return }
        var picks = [start]
        let end = timed.count > 1 && timed[timed.count - 1].t - start.t >= 2.9 ? timed[timed.count - 1] : nil
        for row in timed.dropFirst().dropLast() {
            let prev = picks[picks.count - 1]
            let moved = story.items[row.item].section != story.items[prev.item].section || row.when.date.timeIntervalSince(prev.when.date) >= 2400
            if moved && row.t - prev.t >= 2.9 && (end == nil || end!.t - row.t >= 2.9) { picks.append(row) }
        }
        if let end { picks.append(end) }
        for (n, row) in picks.enumerated() {
            let why = n == 0 ? "where your day starts" : (end != nil && row.item == end!.item ? "where your day ends" : "the day moves on")
            pp.effects.append(EffectCue(type: "text", at: story.items[row.item].ref, text: Clock.stamp(row.when), style: "stamp", dur: nil,
                                        intent: "stamp", why: "when you shot it, from the clip's own capture time — \(why)",
                                        confidence: 0.8, position: "upper"))
        }
    }
}
