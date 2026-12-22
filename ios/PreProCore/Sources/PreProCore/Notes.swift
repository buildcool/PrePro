import Foundation

/// Typed notes on a reel — the desktop's src/prepro/revise.py `interpret`: one note at a point of the reel ("big text:
/// goa forever", "no music", "cut this", "another cover", "change song", "music quieter", "faster", "let it breathe",
/// "slow-mo" …, a little Hinglish too) becomes edits and a one-line reply that says what really happens, or why not.
/// The edits replay through `Revise.apply`, like ✓/✕. Rules only: it works offline, for free; checked against the
/// desktop's answers to every note on the test reels (Golden/<reel>/notes.json).
public enum Notes {
    static let neg = #"\b(no|not|remove|delete|drop|cut|kill|lose|get rid of|without|don'?t|hata|hatao|hata do|nikal|nikalo|mat|band)\b"#
    static let types: [(String, String)] = [
        ("zoom", #"\b(zoom|zooms|punch[\s-]?in)\b"#),
        ("meme", #"\bmemes?\b"#),
        ("sfx", #"\b(sfx|sound effects?|whoosh|swoosh|pop|ding|boom|riser|impact)\b"#),
        ("captions", #"\b(captions?|subtitles?|subs)\b"#),
        ("text", #"\b(text|title|card)\b"#),
        ("transition", #"\b(transitions?|dissolve|whip)\b"#),
        ("speed", #"\b(slow[\s-]?mo|slow motion|speed ramp)\b"#),
        ("music", #"\b(music|song|track|gaana|bgm)\b"#),
        ("broll", #"\b(b[\s-]?roll|overlay|cutaway)\b"#),
        ("bleep", #"\b(bleep|beep)\b"#),
    ]
    static let sfxNames = ["whoosh", "pop", "ding", "boom", "riser", "impact"]
    static let notUnderstood = "I couldn't turn this into an edit. Try: “remove zoom”, “big text: …”, “meme here”, “whoosh”, “faster”, "
        + "“cut this”, “change song”, “music quieter”, “another hook”."

    static func found(_ pattern: String, _ s: String, ignoreCase: Bool = false) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: ignoreCase ? [.caseInsensitive] : []) else { return false }
        return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    static func groups(_ pattern: String, _ s: String) -> [String?]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { k in Range(m.range(at: k), in: s).map { String(s[$0]) } }
    }

    static func all(_ pattern: String, _ s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).map { String(s[$0]) } }
    }

    /// `_at`: what is on these tracks at time t (by start time; a natural-sound clip doesn't count as speech).
    static func at(_ tl: Timeline, _ t: Double, _ tracks: Set<String>, skip: Set<String> = ["natural"]) -> Item? {
        tl.items.stableSorted { $0.recIn < $1.recIn }.first {
            tracks.contains($0.track) && $0.recIn - 1e-3 <= t && t < $0.recOut && !skip.contains($0.role ?? "") && !($0.ref ?? "").isEmpty
        }
    }

    /// `_word_near`: the spoken word nearest t, within 1.2 s.
    static func wordNear(_ tl: Timeline, _ t: Double, within: Double = 1.2) -> String? {
        var best: (String, Double)? = nil
        for (w, v) in tl.meta["word_t"]?.object ?? [:] {
            guard let wt = v.number else { continue }
            if best == nil || abs(wt - t) < abs(best!.1 - t) { best = (w, wt) }
        }
        return best.flatMap { abs($0.1 - t) <= within ? $0.0 : nil }
    }

    /// `_near`: the applied decision of this kind nearest t, within 3 s.
    static func near(_ tl: Timeline, _ type: String, _ t: Double, window: Double = 3.0) -> Suggestion? {
        var best: Suggestion? = nil
        for s in tl.suggestions where s.type == type && !(s.key ?? "").isEmpty && s.status == "applied" {
            guard let st = s.t, abs(st - t) <= window else { continue }
            if best == nil || abs(st - t) < abs(best!.t! - t) { best = s }
        }
        return best
    }

    /// `_music_at`: the music playing at t (the latest that started by then).
    static func musicAt(_ tl: Timeline, _ t: Double) -> Suggestion? {
        var best: Suggestion? = nil
        for s in tl.suggestions where s.type == "music" && s.status == "applied" && !(s.payload["sections"]?.array ?? []).isEmpty {
            guard let st = s.t, st <= t + 0.5 else { continue }
            if best == nil || st > best!.t! { best = s }
        }
        return best
    }

    static func sections(_ s: Suggestion) -> String {
        (s.payload["sections"]?.array ?? []).compactMap(\.string).joined(separator: ",")
    }

    /// f"{int(t // 60)}:{t % 60:04.1f}"
    static func mmss(_ t: Double) -> String {
        String(format: "%d:%04.1f", Int((t / 60).rounded(.down)), t.truncatingRemainder(dividingBy: 60))
    }

    static func nBeats(_ n: Int) -> String { "\(n) beat" + (n == 1 ? "" : "s") }

    static func stripQuotes(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'"))
    }

    /// One note at time t of the reel (its current timeline, story and direction) → edits + a one-line reply.
    /// No edits: not understood, or it can't be done here — the reply says which.
    public static func interpret(_ text: String, at t: Double, timeline tl: Timeline, analysis pa: ProjectAnalysis,
                                 direction d: Direction, story: StoryPlan, rules: [HardRule] = []) -> (ops: [Revise.Op], reply: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = trimmed.lowercased()
        let head = Revise.partition(low, ":").0              // "big text: no regrets" — only the instruction part counts
        let isNeg = found(neg, head)
        let typ = types.first { found($0.1, head) }?.0
        let speech = at(tl, t, ["A1"])
        let pic = at(tl, t, ["V1"], skip: [])
        let segRef = speech?.ref
        let shotRef = pic?.ref.flatMap { $0.contains(".k") ? $0 : nil }
        func op(_ kind: String, ref: String? = nil, cue: EffectCue? = nil, value: JSONValue? = nil) -> Revise.Op {
            Revise.Op(op: kind, ref: ref, cue: cue, value: value, why: text)
        }

        // big / small / plain text with the words after a colon (or quotes)
        if !isNeg, let g = groups(#"^(?:add\s+)?(big|bold|large|huge|bada|badi|small|subtle|chhota|chhoti)?\s*(?:text|title|likho|likh do|caption)\s*[:\-–]\s*(.+)$"#, trimmed) {
            let size = (g[1] ?? "").lowercased()
            let style = ["big", "bold", "large", "huge", "bada", "badi"].contains(size) ? "big" : (size.isEmpty ? "callout" : "small")
            let words = stripQuotes((g[2] ?? "").trimmingCharacters(in: .whitespaces))
            guard let anchor = wordNear(tl, t) ?? segRef ?? pic?.ref else { return ([], "There is nothing to pin text to at this point.") }
            let cue = EffectCue(type: "text", at: anchor, text: Py.prefix(words, 60), style: style, dur: 2.2, why: "your note")
            return ([op("add", cue: cue)], "Added \(style) text “\(Py.prefix(words, 40))” at \(mmss(t)).")
        }

        if isNeg, let typ {
            if typ == "captions" { return ([op("captions", value: .string("off"))], "Captions are off.") }
            if typ == "music" {
                guard let ms = musicAt(tl, t) else { return ([], "There is no music at this point.") }
                let secs = sections(ms)
                return ([Revise.Op("reject", "music:\(secs)").withWhy(text)], "Removed the music from \(secs.replacingOccurrences(of: ",", with: ", ")).")
            }
            if let s = near(tl, typ, t), let key = s.key {
                return ([Revise.Op("reject", key).withWhy(text)], "Removed the \(typ) at \(mmss(s.t ?? t)).")
            }
            return ([], "No \(typ) near \(mmss(t)) to remove.")
        }

        if found(#"\b(cut|remove|delete|drop|skip|hatao|nikalo|kaat|kaato|kato)\b"#, low) && typ == nil {
            let ref = segRef ?? pic?.ref
            if let pic, pic.role == "loop", segRef == nil, let r = pic.ref, tl.suggestions.contains(where: { $0.key == "loop:\(r)" }) {
                return ([Revise.Op("reject", "loop:\(r)").withWhy(text)], "Took out the loop back to the cover — the reel ends on its last photo.")
            }
            if let ref, !ref.hasPrefix("fx:") {
                let seg = Revise.segment(pa, ref)
                let what = seg.map { "“\(Py.prefix($0.text, 50))”" } ?? "this shot"
                if story.items.first?.ref == ref {
                    let word = Revise.isReel(story) ? "cover" : "hook"
                    return ([], "That is the \(word) — pick another \(word) instead of cutting it (say “another \(word)”).")
                }
                let must = rules.contains { $0.kind == "must_include" && $0.target == ref }
                return ([op("drop", ref: ref)], "Cut \(what)." + (must ? " Note: your brief said to keep it." : ""))
            }
            if let ref, ref.hasPrefix("fx:") { return ([Revise.Op("reject", ref).withWhy(text)], "Removed it.") }
            return ([], "Nothing to cut at this point.")
        }

        if found(#"\b(another|different|better|change|other|swap)\b.*\b(hook|cover)\b|\b(hook|cover)\b.*\b(another|different|better|change)\b"#, low) {
            let cur = story.items.first?.ref
            let word = Revise.isReel(story) ? "cover" : "hook"
            if let alt = d.hooks.first(where: { !$0.refs.isEmpty && $0.refs[0] != cur }) {
                let note = rules.contains { $0.kind == "hook" } ? " Note: your brief chose the \(word) — delete this comment to go back." : ""
                return ([op("hook", value: .string(alt.id))], "Switched the \(word) to \(alt.kind.replacingOccurrences(of: "_", with: " "))"
                        + (alt.textHook.map { " (“\($0)”)" } ?? "") + "." + note)
            }
            return ([], "There is no other \(word) option in this footage.")
        }

        if typ == "music" {
            let ms = musicAt(tl, t)
            let secs = ms.map(sections)
            if found(#"\b(change|swap|another|different|other|badlo|dusra|next)\b"#, low) {
                guard let ms else { return ([], "There is no music at this point.") }
                let track = ms.payload["track"]?.string
                var alts = ms.alternatives.filter { $0 != track }
                if alts.isEmpty { alts = pa.assets.filter { $0.kind == "music" && $0.id != track }.map(\.id) }
                guard let pick = alts.first else {
                    return ([], "Your music folder has no other track — add one and say “change song” again.")
                }
                let name = pa.asset(pick)?.name ?? pick
                let note = rules.contains { $0.kind == "use_music" } ? " Note: your brief picked the song here — delete this comment to go back." : ""
                return ([op("swap_track", ref: secs, value: .string(pick))], "Swapped the song to \(name).\(note)")
            }
            let up = found(#"\b(louder|up|more|increase|badhao|tez)\b"#, low)
            let down = found(#"\b(quieter|lower|down|softer|less|decrease|kam|dheere)\b"#, low)
            if ms != nil && (up || down) {
                let v = up ? 3.0 : -3.0
                return ([op("music_gain", ref: secs, value: .number(v))], "Music \(v > 0 ? "+" : "")\(Int(v)) dB here.")
            }
        }

        let onBeat = shotRef.flatMap { r in story.items.first { $0.ref == r && ($0.beats ?? 0) != 0 }?.beats }
        let faster = found(#"\b(faster|too slow|speed (it )?up|tighter|tighten|drags?|dragging|boring|jaldi|tez)\b"#, low)
        let slower = !faster && found(#"\b(slower|too fast|breathe|let it breathe|hold|longer|ruk|ruko)\b"#, low)
        if faster || slower, let shotRef, let onBeat, let pic {
            // a cut on the beat: the shot holds whole beats — say what really happens, and when it can't
            if pic.role == "loop" {
                return ([], "That is the loop back to the cover — it holds one count so the reel replays without a seam. Say “cut this” to take it out.")
            }
            if faster && onBeat == 1 { return ([], "This shot already holds a single beat — say “cut this” to drop it.") }
            let n = Revise.beatsAfter(onBeat, faster ? 0.6 : 1.5)
            let est = (pic.recOut - pic.recIn) * Double(n) / Double(onBeat)
            if let shot = pa.shot(shotRef) {
                if pa.asset(shot.assetId)?.info.isImage ?? false {
                    let line = tl.items.first { $0.kind == "text" && !($0.text ?? "").isEmpty && $0.recIn - 0.05 <= pic.recIn && pic.recIn < $0.recOut }?.text
                    if faster, let line, est < 0.75 + Double(Py.words(line).count) / 3.0 - 1e-3 {
                        return ([], "This photo carries words (“\(Py.prefix(line, 40))”), so it stays until they can be read.")
                    }
                } else if slower && est > shot.t1 - shot.t0 + 0.05 {
                    return ([], "This clip is only \(Py.fixed(shot.t1 - shot.t0, 1)) s long, so it can't hold any longer.")
                }
            }
            return ([op("trim", ref: shotRef, value: .number(faster ? 0.6 : 1.5))], "This shot now holds \(nBeats(n)) instead of \(onBeat), still on the beat.")
        }
        if faster {
            if let shotRef, !(speech != nil && speech?.role != "natural") {
                return ([op("trim", ref: shotRef, value: .number(0.6))], "Shortened this shot by 40 %.")
            }
            return ([], "This is talking — I won't speed up speech. Say “cut this” to drop the line, or comment on a B-roll shot.")
        }
        if slower, let shotRef { return ([op("trim", ref: shotRef, value: .number(1.5))], "Held this shot 50 % longer.") }

        if typ == "speed", let shotRef {
            if let shot = pa.shot(shotRef), pa.asset(shot.assetId)?.info.isImage ?? false {
                return ([], "Slow-mo needs video — this is a photo. Say “let it breathe” to hold it longer.")
            }
            let cue = EffectCue(type: "speed", at: shotRef, value: 0.5, why: "your note: slow-mo")
            return ([op("add", cue: cue)], "Slow-mo on this shot.")
        }

        if typ == "zoom" {
            guard let w = wordNear(tl, t) else { return ([], "Punch-ins work on talking shots — there is no speech here.") }
            return ([op("add", cue: EffectCue(type: "zoom", at: w, value: 1.16, why: "your note: punch-in"))], "Punch-in at \(mmss(t)).")
        }

        if typ == "sfx" {
            let name = sfxNames.first { low.contains($0) } ?? "pop"
            let lib = pa.assets.first { $0.kind == "sfx" && $0.name.lowercased().contains(name) }?.id
            guard let anchor = wordNear(tl, t) else { return ([], "SFX are pinned to words for now — put the note on a spoken word.") }
            let cue = EffectCue(type: "sfx", at: anchor, asset: lib ?? "sfx:\(name)", why: "your note: \(name)")
            return ([op("add", cue: cue)], "Added a \(name) at \(mmss(t)).")
        }

        if typ == "meme" {
            guard let segRef else { return ([], "Memes go right after a line — put the note on a spoken line.") }
            let memes = pa.assets.filter { $0.kind == "meme_image" || $0.kind == "meme_video" }
            let used = Set(tl.items.filter { $0.role == "meme" }.compactMap(\.assetId))
            let words = all("[a-z]{3,}", low)
            let named = memes.first(where: { m in words.contains(where: { m.name.lowercased().contains($0) }) && !used.contains(m.id) })
            let pick = named ?? memes.first(where: { !used.contains($0.id) }) ?? memes.first
            guard let pick else { return ([], "Your folder has no memes yet — add one to a memes/ folder.") }
            let cue = EffectCue(type: "meme", at: segRef, asset: pick.id, why: "your note: meme here")
            return ([op("add", cue: cue)], "Added the meme \(pick.name) after this line.")
        }

        if found(#"\b(keep (the )?(pause|um|uh)s?|natural|don'?t cut (the )?pauses?)\b"#, low), let segRef {
            return ([op("whole", ref: segRef)], "Kept this line exactly as spoken.")
        }

        if Revise.beatCut(story, d) {                       // a reel on the beat: only what works on it
            let word = Revise.isReel(story) ? "cover" : "hook"
            return ([], "I couldn't turn this into an edit. Try: “faster”, “let it breathe”, “cut this”, “big text: …”, "
                    + "“no music”, “music quieter”, “change song”, “another \(word)”.")
        }
        return ([], notUnderstood)
    }
}

extension Revise.Op {
    func withWhy(_ why: String) -> Revise.Op {
        var o = self
        o.why = why
        return o
    }
}
