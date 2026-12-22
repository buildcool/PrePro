import Foundation

/// The cuts to offer for a shoot — the desktop's BasicBrain.directions / target_length / hook_options / direction_name /
/// outline / coverage_gaps, for the formats the phone cuts: a photo reel, a day in my life, your words on video. A
/// shoot that only suits formats the phone can't cut yet (talking, montages) is refused, not guessed.
extension RulesBrain {
    static let lookByPlaybook = ["story_vlog": "warm", "travel_film": "teal_orange", "hype_reel": "punchy", "aesthetic": "pastel",
                                 "teaser": "teal_orange", "talking_head": "natural", "podcast_clip": "natural", "gaming": "punchy",
                                 "comedy": "natural", "day_in_life": "natural", "text_reel": "natural"]
    static let paceByPlaybook = ["hype_reel": 0.9, "teaser": 0.8, "aesthetic": 0.25, "travel_film": 0.6, "day_in_life": 0.55]

    /// The formats the phone cuts itself; the others (talking, montages) are the PC's for now.
    public static let onPhone: Set<String> = ["photo_reel", "day_in_life", "text_reel"]

    /// `directions`: the cuts this shoot suits, best first — what the brief asked for, the formats the footage suits
    /// (genre guesses of 0.35 and up), and your own lines as words on video. Ids are the desktop's (d1 …, in the
    /// desktop's order), so a format the phone leaves out keeps the others' ids as the PC names them.
    public func directions(max maxN: Int = 4) throws -> [Direction] {
        let prefs = brief.prefs
        var keys: [(playbook: String, score: Double, why: String, fromBrief: Bool)] = []
        if let p = Py.text(prefs.playbook) { keys.append((p, 1.0, "what your brief asked for", true)) }
        for g in pa.genres where g.score >= 0.35 && !keys.contains(where: { $0.playbook == g.playbook }) {
            keys.append((g.playbook, g.score, g.why, false))
        }
        // your own lines on a handful of clips: your words on video, line by line on the beat. A whole day keeps its
        // own format first (your lines go on it too); a photo dump keeps its photo reel.
        let lines = textLines()
        if !lines.isEmpty && Py.text(prefs.playbook) == nil && wordsFit() && !keys.contains(where: { $0.playbook == "text_reel" }) {
            let at = keys.first?.playbook == "day_in_life" ? 1 : 0
            keys.insert(("text_reel", 0.97, "your \(lines.count) line\(lines.count > 1 ? "s" : "") on your clips, each on the beat"
                         + " of the song for as long as it takes to read", false), at: at)
        }
        if keys.isEmpty { keys = [("story_vlog", 0.4, "default", false)] }
        var out: [Direction] = []
        for (i, k) in keys.prefix(maxN).enumerated() where Self.onPhone.contains(k.playbook) {
            let pb = try Knowledge.playbook(k.playbook)
            let aspect = (k.fromBrief || (Py.text(prefs.aspect) != nil && i == 0) ? Py.text(prefs.aspect) : nil) ?? pb.aspect
            var target = try targetLength(k.playbook)
            if k.fromBrief || i == 0, let t = Py.number(prefs.targetLength) { target = t }
            for r in rules where r.kind == "max_length" {
                if case .number(let v)? = r.value { target = min(target, v) }
            }
            let capDefault = pb.captions["default"]?.string ?? "clean"
            var knobs = Knobs(pace: prefs.pace ?? Self.paceByPlaybook[k.playbook] ?? 0.5, effects: Py.text(prefs.effects) ?? "balanced",
                              captions: Py.text(prefs.captions) ?? capDefault,
                              humour: Py.text(prefs.humour) ?? (["light", "allowed", "comedic_only"].contains(pb.memes) ? "light" : "off"),
                              targetLength: target, freedom: prefs.freedom, look: Py.text(prefs.look) ?? Self.lookByPlaybook[k.playbook],
                              memeFlavour: Py.text(prefs.memeFlavour) ?? "global")
            if rules.contains(where: { $0.kind == "captions" && $0.value?.string == "off" }) { knobs.captions = "off" }
            var d = Direction(id: "d\(i + 1)", playbook: k.playbook, name: try directionName(k.playbook, aspect: aspect, target: target),
                              aspect: aspect, targetMin: Py.round(max(5.0, target * 0.85), 1), targetMax: Py.round(target * 1.15, 1),
                              fitScore: Py.round(k.score, 3), why: k.why, hooks: try hookOptions(k.playbook), knobs: knobs,
                              fromBrief: k.fromBrief)
            d.outline = try outline(d)
            d.coverageGaps = coverageGaps(d)
            out.append(d)
        }
        guard !out.isEmpty else { throw BrainError.notOnPhoneYet(keys[0].playbook) }
        return out
    }

    /// `target_length`: a photo reel ≈ 1.2 s a photo and a held cover (one photo: as long as your lines take); a day
    /// in my life every moment k beats long, the first and the last twice that; your words on video each line for as
    /// long as it takes to read, in whole beats, the last a little longer.
    func targetLength(_ playbook: String) throws -> Double {
        let pb = try Knowledge.playbook(playbook)
        var est: Double
        switch playbook {
        case "photo_reel":
            let n = photos().count
            est = n <= 1 ? 10.0 + 3.5 * Double(max(0, textLines().count - 2)) : 2.4 + 1.2 * Double(n)
        case "day_in_life":
            let n = dayMoments().count
            let p = try reelGrid(need: 30.0, playbook: "day_in_life").beat
            let k = [1, 2, 3, 4].min { abs(Double($0) * p - 1.6) < abs(Double($1) * p - 1.6) } ?? 2
            est = n > 0 ? Double((n + 2) * k) * p : 0.0
        case "text_reel":
            let p = try reelGrid(need: 15.0, playbook: "text_reel").beat
            let lines = textLines()
            est = 0
            for (i, t) in lines.enumerated() {
                est += (((Self.readTime(t) + (i == lines.count - 1 ? 0.5 : 0.0)) / p - 1e-6).rounded(.up)) * p
            }
        default:
            throw BrainError.notOnPhoneYet(playbook)
        }
        let lo = pb.target.first ?? est, hi = pb.target.count > 1 ? pb.target[1] : est
        return Py.round(min(max(est, min(lo, est)), hi), 1)      // np.clip(est, min(lo, est), hi)
    }

    func directionName(_ playbook: String, aspect: String, target: Double) throws -> String {
        let pb = try Knowledge.playbook(playbook)
        let fmt = aspect == "9:16" ? "Reel/Short" : "YouTube"
        let t = target >= 120 ? Py.fixed(target / 60, 0) + " min" : Py.fixed(target, 0) + " s"
        return "\(pb.name) · \(fmt) · ~\(t)"
    }

    // MARK: talking and places

    /// `talk_assets`: clips with someone talking in them (a transcript), in shooting order.
    func talkAssets() -> [Asset] {
        pa.assets.filter { ["aroll", "screen", "voiceover"].contains($0.kind) && !(pa.clips[$0.id]?.transcript?.segments.isEmpty ?? true) }
            .stableSorted { (pa.clips[$0.id]?.orderKey ?? 0) < (pa.clips[$1.id]?.orderKey ?? 0) }
    }

    /// `is_cut_candidate`: why a line would be cut (nil: it stays).
    func cutReason(_ s: Segment) -> String? {
        if included.contains(s.id) { return nil }
        if excluded.contains(s.id) || excluded.contains(s.assetId) { return "excluded by your brief" }
        if s.retakeRank > 0 { return "earlier take of a line you repeated (kept the last, cleanest take)" }
        if s.falseStart { return "false start" }
        if s.tags.contains("greeting") { return "greeting before the hook (viewers leave during slow intros)" }
        if s.tags.contains("hesitation") { return "hesitation / filler" }
        if s.tags.contains("micro") && !s.tags.contains("numbers") && !s.text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("!") {
            return "stray fragment"
        }
        if s.fillerRatio > 0.6 { return "mostly filler words" }
        return nil
    }

    /// `usable_segments`: every line that stays.
    func usableSegments() -> [Segment] {
        talkAssets().flatMap { a in (pa.clips[a.id]?.transcript?.segments ?? []).filter { cutReason($0) == nil } }
    }

    func segment(_ id: String) -> Segment? {
        for c in pa.clips.values {
            if let s = c.transcript?.segments.first(where: { $0.id == id }) { return s }
        }
        return nil
    }

    struct Cluster: Equatable {
        let day: Int
        let place: Int
    }

    /// `cluster_of`: which day and which place a clip is from.
    func clusterOf(_ assetId: String) -> Cluster {
        let ca = pa.clips[assetId]
        return Cluster(day: ca?.dayIndex ?? 0, place: ca?.placeCluster ?? -1)
    }

    /// `clusters`: the days and places of the video, in shooting order.
    func clusters() -> [Cluster] {
        var seen: [Cluster] = []
        for a in pa.assets.stableSorted(by: { (pa.clips[$0.id]?.orderKey ?? 0) < (pa.clips[$1.id]?.orderKey ?? 0) })
        where ["aroll", "broll", "screen"].contains(a.kind) {
            let c = clusterOf(a.id)
            if !seen.contains(c) { seen.append(c) }
        }
        return seen
    }

    /// `cluster_label`: "Day 2 · Goa", or "" when there is one day and no place.
    func clusterLabel(_ c: Cluster) -> String {
        let place = pa.assets.first { clusterOf($0.id) == c && Py.text(pa.clips[$0.id]?.place) != nil }.flatMap { Py.text(pa.clips[$0.id]?.place) }
        var bits: [String] = []
        if c.day != 0 && (pa.stats["days"] ?? 0) > 1 { bits.append("Day \(c.day)") }
        if let place { bits.append(place) }
        return bits.joined(separator: " · ")
    }

    // MARK: hooks

    /// `shot_hook_why`: why a shot could open the video, in words (asset ids only, never file names).
    func shotHookWhy(_ s: Shot, kind: String) -> String {
        let ca = pa.clips[s.assetId]
        let what = Py.text(s.desc) ?? (s.tags.isEmpty ? nil : s.tags.prefix(2).joined(separator: " / "))
        let moves = ["pan_right": "a pan", "pan_left": "a pan", "tilt_up": "a tilt up", "tilt_down": "a tilt down", "push_in": "a push-in",
                     "static": "a steady frame", "shaky": "a handheld shot", "whip_out": "a whip pan"]
        let move = moves[s.cameraMove] ?? "a shot"
        let place = Py.text(ca?.place).map { " at \($0)" } ?? ""
        let fps = pa.asset(s.assetId)?.info.fps ?? 30
        if kind == "peak_moment", let t = s.actionPeaks.first {
            let extra = fps >= 48 ? ", \(Py.fixed(fps, 0)) fps so it can go real slow-mo" : ""
            return "open on the action\(place): \(what ?? move) (\(s.assetId) at \(Py.fixed(t, 1)) s\(extra)) — movement in frame 1 stops the scroll"
        }
        return "open on the most striking frame\(place): \(what ?? move) (\(s.assetId)) — a strong image before any words"
    }

    /// `hook_options`: how the video could open, best first (at most three): a hook your brief asked for, the photo
    /// reel's cover and the next two, a day's first moment, your first line on your most striking clip, or the most
    /// striking shots.
    func hookOptions(_ playbook: String) throws -> [HookOption] {
        let pb = try Knowledge.playbook(playbook)
        var opts: [HookOption] = []
        if let forced = rules.first(where: { $0.kind == "hook" && !$0.target.isEmpty }) {
            opts.append(HookOption(id: "h0", kind: "from_brief", refs: [forced.target], textHook: nil, why: "you asked: “\(forced.anchor)”",
                                   score: 1.0))
        }
        if playbook == "photo_reel" {
            let covers = photos().stableSorted { a, b in
                let x = coverScore(a), y = coverScore(b)
                return x.0 != y.0 ? x.0 > y.0 : x.1 > y.1
            }
            let title = photoTitle()
            for (k, cover) in covers.prefix(3).enumerated() {
                let why = (k == 0 ? "open on your most striking photo" : "or open on this photo") + " (\(cover.assetId)): colour, contrast"
                    + (cover.faces.isEmpty ? "" : " and a face") + " stop the scroll"
                opts.append(HookOption(id: "h\(opts.count)", kind: "visual_spectacle", refs: [cover.id], textHook: title, why: why,
                                       score: Py.round((0.6 + 0.4 * (cover.aesthetic ?? 0)) * (1.0 - 0.1 * Double(k)), 3)))
            }
        }
        if playbook == "day_in_life", let first = dayMoments().first {
            // a day opens where it starts: the first moment, with what this is on screen
            let when = shotClock(first)
            opts.append(HookOption(id: "h\(opts.count)", kind: "first_moment", refs: [first.id], textHook: dayTitle(),
                                   why: "open on the first moment of your day" + (when.map { " (\(Clock.stamp($0)))" } ?? "")
                                       + ", with what this is on screen",
                                   score: Py.round(0.6 + 0.3 * min(1.0, first.quality), 3)))
            return opts
        }
        if playbook == "text_reel", let line = textLines().first {
            let clips = goodShots()
            if var cover = clips.first {
                for c in clips.dropFirst() where momentScore(c) > momentScore(cover) { cover = c }    // max(): the first of the best
                opts.append(HookOption(id: "h\(opts.count)", kind: "visual_spectacle", refs: [cover.id], textHook: line,
                                       why: "your first line on your most striking clip, from the first frame",
                                       score: Py.round(0.65 + 0.3 * min(1.0, cover.quality), 3)))
                return opts
            }
        }
        // the formats the phone cuts don't open on talking; the most striking shots
        let shots = goodShots(kinds: ["broll", "screen"])
        func visual(_ s: Shot) -> Double {
            let fast = (pa.asset(s.assetId)?.info.fps ?? 30) >= 48 ? 1.0 : 0.6
            return s.quality * 0.5 + min(1.0, s.motion / 0.12) * 0.25 + 0.25 * (s.actionPeaks.isEmpty ? 0 : 1) * fast
        }
        for s in shots.stableSorted(by: { visual($0) > visual($1) }).prefix(2) {
            let kind = s.actionPeaks.isEmpty ? "visual_spectacle" : "peak_moment"
            opts.append(HookOption(id: "h\(opts.count)", kind: kind, refs: [s.id], textHook: nil, why: shotHookWhy(s, kind: kind),
                                   score: Py.round(0.3 + 0.25 * s.quality + (s.actionPeaks.isEmpty ? 0 : 0.15) + 0.2, 3)))
        }
        let allowed = Set(pb.hooks).union(["from_brief"])
        func key(_ o: HookOption) -> Double { -(o.score + (allowed.contains(o.kind) ? 0.1 : 0)) }
        return Array(opts.stableSorted { key($0) < key($1) }.prefix(3))
    }

    /// `outline`: the hook, the days and places with how much talking and how many shots each, then the structure.
    func outline(_ d: Direction) throws -> [String] {
        let pb = try Knowledge.playbook(d.playbook)
        var lines: [String] = []
        if let h = d.hooks.first {
            let ref = h.refs.first ?? ""
            let what = segment(ref).map { "“\(String($0.text.prefix(60)))”" } ?? "shot \(ref)"
            lines.append("Hook (\(h.kind.replacingOccurrences(of: "_", with: " "))): " + what)
        }
        let segs = usableSegments(), shots = goodShots()
        for c in clusters().prefix(6) {
            let label = clusterLabel(c)
            let nseg = segs.filter { clusterOf($0.assetId) == c }.count
            let nshot = shots.filter { clusterOf($0.assetId) == c }.count
            lines.append("\(label.isEmpty ? "Main" : label): \(nseg) talking beats, \(nshot) shots")
        }
        lines.append("Structure: " + pb.structure.joined(separator: " → "))
        return lines
    }

    /// `coverage_gaps`: what the footage is missing for this format, as advice for the next shoot (at most eight).
    func coverageGaps(_ d: Direction) -> [String] {
        var gaps: [String] = []
        let shots = goodShots(), segs = usableSegments()
        if ["story_vlog", "travel_film"].contains(d.playbook) {
            for c in clusters() {
                let est = shots.filter { s in
                    clusterOf(s.assetId) == c && s.faceRatio < 0.2 && (s.cameraMove.hasPrefix("pan") || ["static", "tilt_up"].contains(s.cameraMove))
                        && s.quality >= 0.6
                }
                if est.isEmpty {
                    let label = clusterLabel(c)
                    gaps.append("No establishing shot for \(label.isEmpty ? "this place" : label) — a steady 3-second wide helps viewers orient.")
                }
            }
        }
        if ["story_vlog", "talking_head", "podcast_clip"].contains(d.playbook) && !segs.contains(where: { $0.tags.contains("cta") }) {
            gaps.append("No call-to-action line — record a 5-second 'follow for part 2' outro.")
        }
        if let h = d.hooks.first, h.score < 0.35, ["story_vlog", "talking_head", "podcast_clip", "comedy"].contains(d.playbook) {
            gaps.append("No strong hook line — record one sentence that teases the best moment or the payoff.")
        }
        if ["hype_reel", "travel_film", "teaser", "aesthetic"].contains(d.playbook) && !shots.isEmpty && shots.count < 6 {
            gaps.append("Only \(shots.count) distinct B-roll shot\(shots.count > 1 ? "s" : "") — film more angles and details "
                        + "(a wide, a medium and a close-up per place) so the montage doesn't keep cutting back to the same view.")
        }
        if ["hype_reel", "travel_film", "teaser"].contains(d.playbook) && !shots.contains(where: { (pa.asset($0.assetId)?.info.fps ?? 30) >= 48 }) {
            gaps.append("No high-frame-rate clips — shoot 60/120 fps for real slow-motion.")
        }
        for a in talkAssets() {
            if let issue = pa.clips[a.id]?.audio.issues.first {
                gaps.append("\(a.name): \(issue) — a clip-on mic or a quieter spot will help next time.")
            }
        }
        if ["story_vlog", "talking_head"].contains(d.playbook) && !segs.isEmpty {
            let covered = goodShots().count
            if covered < max(2, segs.count / 3) {
                gaps.append("Only \(covered) usable B-roll shots for \(segs.count) talking beats — film close-ups of what you talk about.")
            }
        }
        return Array(gaps.prefix(8))
    }
}
