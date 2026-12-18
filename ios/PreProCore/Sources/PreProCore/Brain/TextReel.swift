import Foundation

/// Your words on video — the desktop's brain/basic.py (`_read_time`, `_words_fit`, `_fresh_window`,
/// `_story_text_reel`, `_polish_text_reel`): the most striking clip opens with your first line, each next line gets
/// the next clips in the order you shot them, cut on the song's beat, for as long as it takes to read it. Checked
/// against the desktop's decisions (Golden/text_reel).
extension RulesBrain {
    /// How long a line has to stay up to be read: about three words a second, plus a moment to find it.
    static func readTime(_ text: String) -> Double { 0.75 + Double(Py.words(text).count) / 3.0 }

    /// `_words_fit`: a handful of clips without much talking (photos have their own reel).
    func wordsFit() -> Bool {
        let vids = pa.assets.filter { $0.kind == "broll" && $0.info.hasVideo && !$0.info.isImage }
        let talk = pa.assets.filter { $0.kind == "aroll" }.reduce(0.0) { $0 + $1.info.duration }
        return goodShots().count >= 2 && photos().count <= vids.count && talk < 0.5 * vids.reduce(0.0) { $0 + $1.info.duration }
    }

    /// `_fresh_window`: a moment of `s` that doesn't overlap the moments already used (≥ 0.5 s apart) and has something
    /// happening in it.
    func freshWindow(_ s: Shot, _ want: Double, taken: [(Double, Double)]) -> (Double, Double)? {
        let dur = min(want, s.t1 - s.t0)
        func free(_ a: Double, _ b: Double) -> Bool { taken.allSatisfy { b <= $0.0 - 0.5 || a >= $0.1 + 0.5 } }
        var best: Double?, bestAct = 0.0
        for a in candidates(s, dur) {
            guard free(a, a + dur) else { continue }
            let act = activity(s, a, a + dur)
            if act > bestAct + 1e-6 {
                best = a
                bestAct = act
            }
            if act >= 0.8 { break }
        }
        guard var b0 = best, bestAct >= 0.4 else { return nil }
        if bestAct < 0.8 {
            let moved = align(s, b0, dur)
            if free(moved, moved + dur) { b0 = moved }
        }
        return (Py.round(b0, 3), Py.round(b0 + dur, 3))
    }

    func storyTextReel(_ d: Direction) throws -> StoryPlan {
        let lines = textLines()
        let clips = goodShots()
        guard !lines.isEmpty, !clips.isEmpty else { throw BrainError.notOnPhoneYet("aesthetic") }
        var grid = try reelGrid(need: Py.number(d.knobs.targetLength) ?? 15.0, playbook: "text_reel")
        let p = grid.beat
        let k = [1, 2, 3, 4].min { abs(Double($0) * p - 1.3) < abs(Double($1) * p - 1.3) } ?? 2
        var cover = clips[0]
        for s in clips.dropFirst() where momentScore(s) > momentScore(cover) { cover = s }
        let queue = [cover] + clips.filter { $0.id != cover.id }
        var taken: [String: [(Double, Double)]] = [:]
        var items: [StoryItem] = []
        var groups: [(line: String, first: Int, dur: Double)] = []
        var q = 0
        for (li, line) in lines.enumerated() {
            let need = Self.readTime(line) + (li == lines.count - 1 ? 0.5 : 0.0)
            let start = items.count
            var got = 0.0, tries = 0
            while got < need - 1e-6 && tries < 4 * queue.count {
                if tries == 2 * queue.count && items.count == start {
                    taken = [:]                     // more words than fresh moments: a moment comes back rather than a line going
                    q = 0
                }
                let s = queue[q % queue.count]
                q += 1
                tries += 1
                let left = max(1, Int(((need - got) / p - 1e-6).rounded(.up)))
                var n = min(left <= 2 * k ? left : 2 * k, max(1, Int((s.t1 - s.t0 - 0.05) / p)))
                if left - n >= 1 && left - n < k {                  // never leave a sliver of a clip for the end of a line
                    n = left > k ? max(1, left - k) : left
                }
                let dur = Py.round(Double(n) * p, 3)
                let win: (Double, Double)?
                if let used = taken[s.id] {
                    win = freshWindow(s, dur, taken: used)
                } else {
                    win = window(s, dur, around: s.actionPeaks.first)
                }
                guard let w = win, w.1 - w.0 >= dur - 0.05 else { continue }
                taken[s.id, default: []].append(w)
                let note = (items.count == start ? "your line \(li + 1)" : "") + (items.isEmpty ? " — the hook" : "")
                items.append(StoryItem(ref: s.id, role: items.isEmpty ? "hook" : "words", t0: w.0, t1: w.1, section: "words", note: note, beats: n))
                got += Double(n) * p
            }
            if items.count > start { groups.append((line, start, Py.round(got, 3))) }
        }
        grid.k = k
        reel = grid
        words = groups
        var why = "your \(groups.count) line\(groups.count > 1 ? "s" : "") on your clips, in the order you shot them, cut on the beat of "
        why += grid.track != nil ? "the song (\(Py.fixed(grid.bpm, 0)) BPM)" : "a steady beat"
        why += "; your first line opens on the most striking clip"
        return StoryPlan(directionId: d.id, hookId: d.hooks.first?.id, items: items,
                         sections: [StorySection(name: "words", musicMode: "front")], why: why)
    }

    func polishTextReel(_ d: Direction, story: StoryPlan, _ pp: inout PolishPlan) throws {
        var r: ReelGrid
        if let saved = reel {
            r = saved
        } else {
            r = try reelGrid(need: Py.number(d.knobs.targetLength) ?? 15.0, playbook: "text_reel")
            r.k = 2
        }
        if !no.contains("music"), let track = r.track {
            let label = Py.text(r.label).map { ", from its \($0)" } ?? ""
            pp.music.append(MusicCue(section: "words", mode: "front", trackId: track,
                                     why: "\(Py.fixed(r.bpm, 0)) BPM — the clips change on its beats\(label)", offset: r.offset))
        }
        if no.contains("text") { return }
        for (j, w) in words.enumerated() {
            pp.effects.append(EffectCue(type: "text", at: "clip:\(w.first)", text: w.line, style: "photo", dur: Py.round(w.dur - 0.05, 3),
                                        intent: "brief", why: "your line \(j + 1)" + (j == 0 ? ", from the first frame: it is the hook" : ", on the beat"),
                                        confidence: 1.0, position: "center"))
        }
    }
}
