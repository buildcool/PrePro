import Foundation

/// ✓/✕ on each decision — the desktop's src/prepro/revise.py for the phone's reels: `apply_ops` for the keys their
/// decisions carry (a left-out photo or moment back in, another cover, no loop, still photos, no words, no stamps, no
/// music, an optional line taken), the reel compiled again, then `mark_choices` (what was turned down stays listed, so
/// it can be turned back on). Checked against the desktop's answer to every decision of the test reels
/// (Golden/photos/revise.json, Golden/day_in_life/revise.json, Golden/text_reel/revise.json).
public enum Revise {
    /// One edit: ✓/✕ on a decision (reject | accept, by its key) or what a typed note asked for (add | drop | trim |
    /// whole | swap_track | music_gain | captions | hook) — the desktop's revise.Op.
    public struct Op: Codable, Equatable, Sendable {
        public var op: String
        public var key: String = ""                // a decision's key: shot:I03.k0 · fx:text:photo:0|… · music:reel …
        public var ref: String?                    // the story ref for drop / trim / whole, the sections for music ops
        public var cue: EffectCue?                 // for add
        public var value: JSONValue?               // a number or a word
        public var why: String = ""                // the note it came from
        public var commentId: String?              // which typed note made it (deleting the note takes its edits out)

        public init(_ op: String, _ key: String) {
            self.op = op
            self.key = key
        }

        public init(op: String, ref: String? = nil, cue: EffectCue? = nil, value: JSONValue? = nil, why: String = "") {
            self.op = op
            self.ref = ref
            self.cue = cue
            self.value = value
            self.why = why
        }

        enum CodingKeys: String, CodingKey { case op, key, ref, cue, value, why, commentId = "comment_id" }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            op = try c.decode(String.self, forKey: .op)
            key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
            ref = try c.decodeIfPresent(String.self, forKey: .ref)
            cue = try c.decodeIfPresent(EffectCue.self, forKey: .cue)
            value = try c.decodeIfPresent(JSONValue.self, forKey: .value)
            why = try c.decodeIfPresent(String.self, forKey: .why) ?? ""
            commentId = try c.decodeIfPresent(String.self, forKey: .commentId)
        }
    }

    static func partition(_ s: String, _ sep: Character) -> (String, String) {
        guard let i = s.firstIndex(of: sep) else { return (s, "") }
        return (String(s[..<i]), String(s[s.index(after: i)...]))
    }

    /// `_fx_match`: does an effect cue answer to a key like "fx:text:photo:0|Calangute · Oct 2026"?
    static func fxMatch(_ c: EffectCue, _ key: String) -> Bool {
        let (typ, rest) = partition(String(key.dropFirst(3)), ":")
        let (at, text) = partition(rest, "|")
        if c.type != typ { return false }
        if c.at != at && !(typ == "broll" && c.asset == at) { return false }
        return text.isEmpty || Py.prefix(c.text ?? "", 24) == text
    }

    /// A photo reel: its pictures hold whole beats of the song.
    static func isReel(_ s: StoryPlan) -> Bool {
        s.items.contains { ($0.beats ?? 0) != 0 } && s.items.allSatisfy { $0.section == "reel" }
    }

    /// A day in my life (or your words on video): moments in order, each holding whole beats of the song.
    static func isDay(_ s: StoryPlan) -> Bool {
        s.items.contains { ($0.beats ?? 0) != 0 } && !isReel(s)
    }

    /// `_insert_moment`: a moment brought back into a day in my life, where it happened in the day, holding as many
    /// beats as most moments do (the compiler lays it on the beat grid from where it starts).
    static func insertMoment(_ s: inout StoryPlan, _ pa: ProjectAnalysis, _ ref: String) {
        if s.items.contains(where: { $0.ref == ref }) { return }
        guard let shot = pa.shot(ref) else { return }
        func when(_ r: String, _ t0: Double?) -> Double {
            guard let sh = pa.shot(r) else { return taken(pa, r) }
            let img = pa.asset(sh.assetId)?.info.isImage ?? false
            return taken(pa, r) + (img ? 0.0 : (t0 ?? sh.t0))
        }
        let at = when(ref, shot.t0)
        let pos = s.items.firstIndex { when($0.ref, $0.t0) > at } ?? s.items.count
        var counts = s.items.filter { $0.role == "moment" }.compactMap(\.beats).filter { $0 != 0 }
        if counts.isEmpty { counts = [2] }
        let near: StoryItem? = s.items.isEmpty ? nil : s.items[max(0, pos - 1)]
        s.items.insert(StoryItem(ref: ref, role: pos != 0 ? "moment" : "hook", t0: shot.t0, section: near?.section ?? "day",
                                 note: "brought back by you", beats: mostCommon(counts)), at: pos)
        if pos == 0 && s.items.count > 1 && s.items[1].role == "hook" { s.items[1].role = "moment" }
    }

    /// `_beats_after`: a shot on a cut on the beat made faster (half its beats, at least one) or held longer (half as
    /// many again, at least one more) — it still lands on the beat.
    static func beatsAfter(_ beats: Int, _ factor: Double) -> Int {
        factor < 1 ? max(1, beats / 2) : beats + max(1, beats / 2)
    }

    /// `_beat_cut`: a photo reel, a day in my life or your words on video, every picture on whole beats of its song.
    static func beatCut(_ s: StoryPlan, _ d: Direction) -> Bool {
        ["photo_reel", "day_in_life", "text_reel"].contains(d.playbook) && s.items.contains { ($0.beats ?? 0) != 0 }
    }

    /// `_on_song`: a cut on the beat rebuilt on another song as if your brief had named it — the song's own strongest
    /// start, every photo or moment re-planned on its beats for its tempo — then "another song" walks through the ones
    /// you haven't heard, then back.
    static func onSong(_ story: StoryPlan, _ polish: PolishPlan, _ d: Direction, _ pa: ProjectAnalysis, _ brief: CreatorBrief,
                       _ track: String) -> (StoryPlan, PolishPlan)? {
        var b = brief
        let name = pa.asset(track)?.name ?? track
        b.rules = b.rules.filter { $0.kind != "use_music" } + [
            HardRule(kind: "use_music", target: name, anchor: "all", arg: ["asset": .string(track)], source: "your pick in the review", resolved: true)]
        let brain = RulesBrain(pa, brief: b)
        guard let s2 = try? brain.story(d), var p2 = try? brain.polish(d, story: s2) else { return nil }
        var before: [String] = []
        for c in polish.music { if let t = c.trackId, t != track, !before.contains(t) { before.append(t) } }
        let unheard = pa.assets.filter { $0.kind == "music" && $0.id != track && !before.contains($0.id) }.map(\.id)
        for i in p2.music.indices where p2.music[i].trackId == track {
            p2.music[i].alternatives = unheard + before
            p2.music[i].why = "your pick: \(p2.music[i].why)"
        }
        return (s2, p2)
    }

    /// When a picture was taken (on the camera's clock), for putting a photo back in its place.
    static func taken(_ pa: ProjectAnalysis, _ ref: String) -> Double {
        guard let shot = pa.shot(ref), let a = pa.asset(shot.assetId) else { return .infinity }
        return Clock.localTime(a.info.clipTimes)?.date.timeIntervalSince1970 ?? .infinity
    }

    /// The value most of `xs` have (ties: the smallest, as Python's max over a small-int set picks).
    static func mostCommon(_ xs: [Int]) -> Int {
        var count: [Int: Int] = [:]
        for x in xs { count[x, default: 0] += 1 }
        let top = count.values.max() ?? 0
        return count.filter { $0.value == top }.keys.min() ?? 2
    }

    /// `_reel_rhythm`: after photos come and go, the cover and the last photo hold two counts, every other photo one.
    static func reelRhythm(_ s: inout StoryPlan) {
        let photos = s.items.indices.filter { s.items[$0].role == "photo" }
        guard let last = photos.last, let first = s.items.first?.beats, first != 0 else { return }
        let k = s.items.first(where: { $0.role == "loop" && ($0.beats ?? 0) != 0 })?.beats ?? max(1, first / 2)
        s.items[0].beats = 2 * k
        for i in photos { s.items[i].beats = k }
        s.items[last].beats = 2 * k
    }

    /// `_insert_photo`: a photo back in the reel, in the order it was taken, holding as many beats as most photos do.
    static func insertPhoto(_ s: inout StoryPlan, _ pa: ProjectAnalysis, _ ref: String) {
        if s.items.contains(where: { $0.ref == ref && $0.role == "photo" }) { return }
        let photos = s.items.indices.filter { s.items[$0].role == "photo" }
        let counts = photos.compactMap { s.items[$0].beats }.filter { $0 != 0 }
        let beats = counts.isEmpty ? 2 : mostCommon(counts)
        let when = taken(pa, ref)
        let pos = photos.first(where: { taken(pa, s.items[$0].ref) > when }) ?? (photos.last.map { $0 + 1 } ?? min(1, s.items.count))
        let section = s.items.first?.section ?? "reel"
        s.items.insert(StoryItem(ref: ref, role: "photo", t0: 0.0, section: section, note: "brought back by you", beats: beats), at: pos)
        reelRhythm(&s)
    }

    /// `_swap_cover`: the reel opens on another photo; the loop follows it and the old cover goes back among the photos.
    static func swapCover(_ s: inout StoryPlan, _ pa: ProjectAnalysis, _ new: String, note: String = "cover you picked") {
        guard let old = s.items.first, old.ref != new else { return }
        s.items = s.items.filter { !($0.ref == new && $0.role == "photo") }
        var cover = old
        cover.ref = new
        cover.note = note
        s.items[0] = cover
        for i in s.items.indices where s.items[i].role == "loop" { s.items[i].ref = new }
        insertPhoto(&s, pa, old.ref)
        reelRhythm(&s)
    }

    /// `apply_ops` for a photo reel's decisions.
    public static func apply(_ ops: [Op], story: StoryPlan, polish: PolishPlan, direction d: Direction, pa: ProjectAnalysis,
                             brief: CreatorBrief = .empty) -> (story: StoryPlan, polish: PolishPlan, direction: Direction) {
        var s = story, p = polish, dd = d
        let lastHook = ops.indices.last { ops[$0].op == "hook" }          // the latest hook choice wins
        // another song for a cut on the beat: the cut is rebuilt on it first and your other choices replay on top;
        // turning the music off before the swap no longer applies — the swap brought music back
        let songs = Set(pa.assets.filter { $0.kind == "music" }.map(\.id))
        let swaps = ops.indices.filter { ops[$0].op == "swap_track" && songs.contains(ops[$0].value?.string ?? "") }
        var lastSwap: Int? = nil
        if let k = swaps.last, beatCut(s, d), let rebuilt = onSong(s, p, d, pa, brief, ops[k].value?.string ?? "") {
            (s, p) = rebuilt
            lastSwap = k
        }
        for (k, o) in ops.enumerated() {
            if o.op == "hook" && k != lastHook { continue }
            if let ls = lastSwap, o.op == "swap_track" || (o.op == "reject" && o.key.hasPrefix("music:") && k < ls) { continue }
            let key = o.key
            let number = o.value?.number, word = o.value?.string
            if o.op == "reject" {
                if key.hasPrefix("fx:") {
                    p.effects = p.effects.filter { !fxMatch($0, key) }
                } else if key.hasPrefix("item:") {
                    let ref = String(key.dropFirst(5))
                    s.items = s.items.filter { $0.ref != ref }
                    p.effects = p.effects.filter { $0.at != ref && $0.at != "before:\(ref)" }
                    if isReel(s) { reelRhythm(&s) }
                } else if key.hasPrefix("shot:") && isReel(s) {
                    insertPhoto(&s, pa, String(key.dropFirst(5)))
                } else if key.hasPrefix("shot:") && isDay(s) {
                    insertMoment(&s, pa, String(key.dropFirst(5)))
                } else if key.hasPrefix("cover:") {              // another cover: the next best photo the brain offered
                    let current = s.items.first?.ref, turnedDown = String(key.dropFirst(6))
                    if let next = dd.hooks.first(where: { !$0.refs.isEmpty && $0.refs[0] != current && $0.refs[0] != turnedDown }) {
                        swapCover(&s, pa, next.refs[0], note: "cover: the next most striking photo (you turned the first one down)")
                    }
                } else if key == "photomotion" {
                    dd.knobs.photoMotion = false
                } else if key == "stamps" {
                    p.effects = p.effects.filter { !($0.type == "text" && $0.intent == "stamp") }
                } else if key.hasPrefix("beat:") || key.hasPrefix("speaker:") {
                    let (kind, ref) = partition(key, ":")
                    if let i = s.items.firstIndex(where: { $0.ref == ref }) {
                        s.items[i].note = (s.items[i].note + (kind == "beat" ? " nobeat" : " nospeaker")).trimmingCharacters(in: .whitespaces)
                    }
                } else if key.hasPrefix("loop:") {
                    let ref = String(key.dropFirst(5))
                    s.items = s.items.filter { !($0.ref == ref && $0.role == "loop") }
                } else if key.hasPrefix("open_loop:") {
                    let ref = partition(key, ":").1
                    s.items = s.items.filter { !($0.ref == ref && $0.role == "flashforward") }
                    p.effects = p.effects.filter { !($0.type == "text" && $0.intent == "open_loop" && $0.at == ref) }
                } else if key.hasPrefix("whole:") {
                    let ref = String(key.dropFirst(6))
                    if let i = s.items.firstIndex(where: { $0.ref == ref }) { s.items[i].whole = true }
                } else if key == "captions" {
                    dd.knobs.captions = "off"
                } else if key.hasPrefix("layout:") {
                    dd.knobs.layout = "crop"
                } else if key.hasPrefix("music:") {
                    let sections = Set(key.dropFirst(6).split(separator: ",").map(String.init))
                    for i in p.music.indices where sections.contains(p.music[i].section) {
                        p.music[i].mode = "none"
                        p.music[i].trackId = nil
                    }
                }
            } else if o.op == "accept" && key.hasPrefix("fx:") {
                for i in p.effects.indices where fxMatch(p.effects[i], key) { p.effects[i].confidence = max(p.effects[i].confidence, 0.9) }
            } else if o.op == "add", var cue = o.cue {
                cue.confidence = 1.0
                cue.intent = "user"
                if cue.type == "speed" { p.effects = p.effects.filter { !($0.type == "speed" && $0.at == cue.at) } }
                p.effects.append(cue)
            } else if o.op == "drop", let ref = o.ref {
                s.items = s.items.filter { $0.ref != ref }
                p.effects = p.effects.filter { $0.at != ref && $0.at != "before:\(ref)" }
                if isReel(s) { reelRhythm(&s) }
            } else if o.op == "trim", let ref = o.ref, let v = number, let i = s.items.firstIndex(where: { $0.ref == ref }) {
                if let beats = s.items[i].beats, beats != 0 {
                    s.items[i].beats = beatsAfter(beats, v)                      // on the beat: whole beats, fewer or more
                } else if let shot = pa.shot(ref) {
                    let it = s.items[i]
                    let a = it.t0 ?? shot.t0
                    let b = it.t1 ?? min(shot.t1, a + 3.0)
                    let centre = shot.actionPeaks.first.flatMap { a <= $0 && $0 <= b ? $0 : nil } ?? (a + b) / 2
                    let new = max(0.8, min(shot.t1 - shot.t0, (b - a) * v))
                    let a2 = max(shot.t0, min(centre - new / 2, shot.t1 - new))
                    s.items[i].t0 = Py.round(a2, 3)
                    s.items[i].t1 = Py.round(a2 + new, 3)
                }
            } else if o.op == "whole", let ref = o.ref, let i = s.items.firstIndex(where: { $0.ref == ref }) {
                s.items[i].whole = true
            } else if o.op == "swap_track", let ref = o.ref, let track = word {
                let secs = Set(ref.split(separator: ",").map(String.init))
                for i in p.music.indices where secs.contains(p.music[i].section) {
                    let old = p.music[i].trackId
                    // the song you had goes last: "another song" walks through the ones you haven't heard, then back
                    p.music[i].alternatives = p.music[i].alternatives.filter { $0 != track && $0 != old }
                        + (old.map { $0 != track ? [$0] : [] } ?? [])
                    p.music[i].trackId = track
                    if p.music[i].mode == "none" { p.music[i].mode = "bed" }
                    p.music[i].why = "your pick"
                }
            } else if o.op == "music_gain", let ref = o.ref, let v = number {
                let secs = Set(ref.split(separator: ",").map(String.init))
                for i in p.music.indices where secs.contains(p.music[i].section) {
                    p.music[i].gainDb = max(-12.0, min(6.0, p.music[i].gainDb + v))
                }
            } else if o.op == "captions", let v = word {
                dd.knobs.captions = v
            } else if o.op == "hook", let id = word, let idx = dd.hooks.firstIndex(where: { $0.id == id }) {
                let h = dd.hooks[idx]
                if isReel(s) {
                    if let first = h.refs.first {
                        swapCover(&s, pa, first)
                        dd.hooks = Array(dd.hooks[idx...] + dd.hooks[..<idx])
                    }
                } else if let new = h.refs.first, !s.items.isEmpty {
                    let oldRef = s.items[0].ref
                    s.items = s.items.enumerated().filter { $0.offset == 0 || $0.element.ref != new }.map(\.element)
                    let sec = s.items[0].section
                    s.items[0] = StoryItem(ref: new, role: "hook", section: sec, note: "hook you picked: \(h.kind)")
                    if oldRef != new, segment(pa, oldRef) != nil, !s.items.contains(where: { $0.ref == oldRef }) {
                        // the old hook line usually carries the video's promise: keep it, right after the new hook
                        s.items.insert(StoryItem(ref: oldRef, role: "setup", section: sec, note: "the old hook line keeps the promise"), at: 1)
                    }
                    dd.hooks = Array(dd.hooks[idx...] + dd.hooks[..<idx])  // rotate: "another hook" walks through every option
                    if let th = h.textHook {
                        for i in p.effects.indices where p.effects[i].type == "text" && p.effects[i].style == "hook" { p.effects[i].text = th }
                    }
                }
            }
        }
        return (s, p, dd)
    }

    /// A spoken line by its id (`pa.segment`), if the shoot has one.
    static func segment(_ pa: ProjectAnalysis, _ ref: String) -> Segment? {
        for a in pa.assets {
            if let seg = pa.clips[a.id]?.transcript?.segments.first(where: { $0.id == ref }) { return seg }
        }
        return nil
    }

    /// `mark_choices`: what was turned down stays listed (it can be turned back on), what was taken is marked yours.
    public static func mark(_ tl: inout Timeline, base: Timeline, ops: [Op]) {
        let rejected = Set(ops.filter { $0.op == "reject" }.map(\.key)), accepted = Set(ops.filter { $0.op == "accept" }.map(\.key))
        let live = Set(tl.suggestions.compactMap(\.key))
        var n = tl.suggestions.count
        for s in base.suggestions {
            guard let k = s.key, rejected.contains(k), !live.contains(k) || k.hasPrefix("seg:") || k.hasPrefix("shot:") || k.hasPrefix("whole:") else {
                continue
            }
            n += 1
            var c = s
            c.id = "sg\(n)"
            c.status = "rejected"
            c.source = "user"
            tl.suggestions.append(c)
        }
        for i in tl.suggestions.indices {
            let k = tl.suggestions[i].key ?? ""
            if accepted.contains(k) && tl.suggestions[i].status == "applied" { tl.suggestions[i].source = "user" }
            if (k.hasPrefix("seg:") || k.hasPrefix("shot:")) && rejected.contains(k) && tl.suggestions[i].status != "rejected" {
                tl.suggestions[i].status = "rejected"
            }
        }
    }

    /// The reel again after the creator's choices (what recompile does on the desktop).
    public static func recompile(_ ops: [Op], pa: ProjectAnalysis, direction d: Direction, story: StoryPlan, polish: PolishPlan,
                                 base: Timeline, brief: CreatorBrief = .empty) throws -> (timeline: Timeline, story: StoryPlan, direction: Direction) {
        let made = apply(ops, story: story, polish: polish, direction: d, pa: pa, brief: brief)
        var tl = try Compiler.compile(pa, direction: made.direction, story: made.story, polish: made.polish, brief: brief)
        mark(&tl, base: base, ops: ops)
        return (tl, made.story, made.direction)
    }
}
