import XCTest
@testable import PreProCore

/// Typed notes on the phone answer as the desktop does (Golden/<reel>/notes.json, from the desktop's revise.interpret,
/// apply_ops, compile and mark_choices): each note at the cover, a photo or moment in the middle and the last one, on
/// a photo reel, a day in my life and your words on video — the same reply, the same edits, the same reel after them.
final class NotesParityTests: XCTestCase {
    struct Case: Decodable {
        let text: String
        let t: Double
        let reply: String
        let ops: [Revise.Op]
        let story: StoryPlan
        let polish: PolishPlan
        let direction: Direction
        let timeline: Timeline
    }

    struct File: Decodable {
        let cases: [Case]
    }

    func close(_ a: Double?, _ b: Double?, _ what: String, tol: Double = 0.0011) {
        switch (a, b) {
        case (nil, nil): return
        case let (x?, y?): XCTAssertEqual(x, y, accuracy: tol, what)
        default: XCTFail("\(what): \(String(describing: a)) vs \(String(describing: b))")
        }
    }

    func testEveryNoteOnEveryReelAnswersAsOnTheDesktop() throws {
        let load = CompilerParityTests()
        for name in ["photos", "day_in_life", "text_reel"] {
            var pa: ProjectAnalysis, brief: CreatorBrief, d: Direction, story: StoryPlan, polish: PolishPlan, base: Timeline
            if name == "photos" {
                let (g, _) = try PhotoShootTests.shoot()
                (pa, brief, d, story, polish, base) = (g.analysis, g.brief, g.direction, g.story, g.polish, g.timeline)
            } else {
                pa = try load.golden(ProjectAnalysis.self, name, "analysis.json")
                brief = try load.golden(CreatorBrief.self, name, "brief.json")
                d = try load.golden(Direction.self, name, "direction.json")
                story = try load.golden(StoryPlan.self, name, "story.json")
                polish = try load.golden(PolishPlan.self, name, "polish.json")
                base = try load.golden(Timeline.self, name, "timeline.json")
            }
            pa.root = ""                                       // nothing is read from disk: the desktop's analysis as is
            let file = try load.golden(File.self, name, "notes.json")
            XCTAssertEqual(file.cases.count, 66, name)
            for c in file.cases {
                let what = "\(name) “\(c.text)” at \(c.t)"
                let got = Notes.interpret(c.text, at: c.t, timeline: base, analysis: pa, direction: d, story: story, rules: brief.rules)
                XCTAssertEqual(got.reply, c.reply, "\(what): reply")
                XCTAssertEqual(got.ops, c.ops, "\(what): edits")
                let made = Revise.apply(c.ops, story: story, polish: polish, direction: d, pa: pa, brief: brief)
                XCTAssertEqual(made.story, c.story, "\(what): story")
                XCTAssertEqual(made.polish, c.polish, "\(what): polish")
                XCTAssertEqual(made.direction, c.direction, "\(what): direction")
                let tl = try Revise.recompile(c.ops, pa: pa, direction: d, story: story, polish: polish, base: base, brief: brief).timeline
                close(tl.duration, c.timeline.duration, "\(what): duration", tol: 0.002)
                XCTAssertEqual(tl.items.map(\.id), c.timeline.items.map(\.id), "\(what): items")
                for (a, b) in zip(tl.items, c.timeline.items) {
                    close(a.recIn, b.recIn, "\(what) \(b.id) rec_in")
                    close(a.srcIn, b.srcIn, "\(what) \(b.id) src_in")
                    close(a.speed, b.speed, "\(what) \(b.id) speed")
                    XCTAssertEqual(a.text ?? "", b.text ?? "", "\(what) \(b.id) text")
                    XCTAssertEqual(a.assetId ?? "", b.assetId ?? "", "\(what) \(b.id) asset")
                }
                XCTAssertEqual(tl.suggestions.map { [$0.key ?? "", $0.status, $0.type] },
                               c.timeline.suggestions.map { [$0.key ?? "", $0.status, $0.type] }, "\(what): decisions")
            }
        }
    }

    /// Notes stack: a second "change song" walks on to the next song; a note then ✓/✕ replay together.
    func testNotesAndChoicesReplayTogether() throws {
        let (g, _) = try PhotoShootTests.shoot()
        var pa = g.analysis
        pa.root = ""
        let n1 = Notes.interpret("music quieter", at: 0.3, timeline: g.timeline, analysis: pa, direction: g.direction, story: g.story)
        XCTAssertEqual(n1.ops.first?.op, "music_gain")
        let ops = n1.ops + [Revise.Op("reject", "photomotion")]
        let tl = try Revise.recompile(ops, pa: pa, direction: g.direction, story: g.story, polish: g.polish, base: g.timeline, brief: g.brief).timeline
        XCTAssertTrue(tl.suggestions.contains { $0.key == "photomotion" && $0.status == "rejected" })
        let level = tl.items.first { $0.role == "music" }?.envelope.first?.last
        let before = g.timeline.items.first { $0.role == "music" }?.envelope.first?.last
        XCTAssertEqual((level ?? 0) - (before ?? 0), -3.0, accuracy: 1e-6, "the music is 3 dB quieter")
    }
}
