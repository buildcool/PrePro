import Foundation

/// ✓/✕ on each decision — the desktop's src/prepro/revise.py for the phone's reels: `apply_ops` for the keys their
/// decisions carry (a left-out photo or moment back in, another cover, no loop, still photos, no words, no stamps, no
/// music, an optional line taken), the reel compiled again, then `mark_choices` (what was turned down stays listed, so
/// it can be turned back on). Checked against the desktop's answer to every decision of the test reels
/// (Golden/photos/revise.json, Golden/day_in_life/revise.json, Golden/text_reel/revise.json).
public enum Revise {
    public struct Op: Codable, Equatable, Hashable, Sendable {
        public var op: String                      // reject | accept
        public var key: String

        public init(_ op: String, _ key: String) {
            self.op = op
            self.key = key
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
    public static func apply(_ ops: [Op], story: StoryPlan, polish: PolishPlan, direction d: Direction, pa: ProjectAnalysis)
        -> (story: StoryPlan, polish: PolishPlan, direction: Direction) {
        var s = story, p = polish, dd = d
        for o in ops {
            let key = o.key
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
                } else if key.hasPrefix("loop:") {
                    let ref = String(key.dropFirst(5))
                    s.items = s.items.filter { !($0.ref == ref && $0.role == "loop") }
                } else if key.hasPrefix("music:") {
                    let sections = Set(key.dropFirst(6).split(separator: ",").map(String.init))
                    for i in p.music.indices where sections.contains(p.music[i].section) {
                        p.music[i].mode = "none"
                        p.music[i].trackId = nil
                    }
                }
            } else if o.op == "accept" && key.hasPrefix("fx:") {
                for i in p.effects.indices where fxMatch(p.effects[i], key) { p.effects[i].confidence = max(p.effects[i].confidence, 0.9) }
            }
        }
        return (s, p, dd)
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
        let made = apply(ops, story: story, polish: polish, direction: d, pa: pa)
        var tl = try Compiler.compile(pa, direction: made.direction, story: made.story, polish: made.polish, brief: brief)
        mark(&tl, base: base, ops: ops)
        return (tl, made.story, made.direction)
    }
}
