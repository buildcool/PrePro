import XCTest
@testable import PreProCore

/// ✓/✕ on the phone answers every decision of the test reel as the desktop does (Golden/photos/revise.json, from the
/// desktop's revise.apply_ops + compile + mark_choices): the same story, polish and direction after it, and the same
/// reel compiled from them, every decision listed with its status.
final class ReviseParityTests: XCTestCase {
    struct Case: Decodable {
        let op: String
        let key: String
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

    func testEveryDecisionTurnsOutAsOnTheDesktop() throws {
        let (g, _) = try PhotoShootTests.shoot()
        let file = try PhotoAnalysisTests.golden(File.self, "revise.json")
        XCTAssertEqual(file.cases.count, 8)
        var pa = g.analysis
        pa.root = ""                                           // nothing is read from disk: the desktop's analysis as is
        for c in file.cases {
            let what = "\(c.op) \(c.key)"
            let ops = [Revise.Op(c.op, c.key)]
            let made = Revise.apply(ops, story: g.story, polish: g.polish, direction: g.direction, pa: pa)
            XCTAssertEqual(made.story, c.story, "\(what): story")
            XCTAssertEqual(made.polish, c.polish, "\(what): polish")
            XCTAssertEqual(made.direction, c.direction, "\(what): direction")
            let tl = try Revise.recompile(ops, pa: pa, direction: g.direction, story: g.story, polish: g.polish, base: g.timeline, brief: g.brief).timeline
            close(tl.duration, c.timeline.duration, "\(what): duration", tol: 0.002)
            XCTAssertEqual(tl.items.count, c.timeline.items.count, "\(what): items")
            for (a, b) in zip(tl.items, c.timeline.items) {
                let at = "\(what) \(b.id)"
                XCTAssertEqual([a.id, a.track, a.kind, a.assetId ?? "", a.ref ?? "", a.role ?? "", a.text ?? "", a.style ?? "", a.position ?? ""],
                               [b.id, b.track, b.kind, b.assetId ?? "", b.ref ?? "", b.role ?? "", b.text ?? "", b.style ?? "", b.position ?? ""], at)
                close(a.recIn, b.recIn, "\(at) rec_in")
                close(a.duration, b.duration, "\(at) duration")
                close(a.srcIn, b.srcIn, "\(at) src_in")
                close(a.srcOut, b.srcOut, "\(at) src_out")
                close(a.textY, b.textY, "\(at) text_y")
                close(a.textScale, b.textScale, "\(at) text_scale")
                XCTAssertEqual(a.transform?.keys.count ?? 0, b.transform?.keys.count ?? 0, "\(at) moves")
                for (k1, k2) in zip(a.transform?.keys ?? [], b.transform?.keys ?? []) {
                    close(k1.zoom, k2.zoom, "\(at) zoom", tol: 1e-6)
                    close(k1.cx, k2.cx, "\(at) cx", tol: 1e-6)
                }
            }
            XCTAssertEqual(tl.suggestions.map { [$0.key ?? "", $0.status, $0.source, $0.type] },
                           c.timeline.suggestions.map { [$0.key ?? "", $0.status, $0.source, $0.type] }, "\(what): decisions")
            XCTAssertEqual(tl.suggestions.map(\.reason), c.timeline.suggestions.map(\.reason), "\(what): reasons")
        }
    }

    /// The video reels: a left-out moment brought back goes where it happened in the day, on the beat; no stamps, no
    /// words, no music, as on the desktop (Golden/<reel>/revise.json).
    func testEveryDecisionOfTheVideoReelsTurnsOutAsOnTheDesktop() throws {
        let load = CompilerParityTests()
        for name in ["day_in_life", "text_reel"] {
            var pa = try load.golden(ProjectAnalysis.self, name, "analysis.json")
            pa.root = ""
            let brief = try load.golden(CreatorBrief.self, name, "brief.json")
            let d = try load.golden(Direction.self, name, "direction.json")
            let story = try load.golden(StoryPlan.self, name, "story.json")
            let polish = try load.golden(PolishPlan.self, name, "polish.json")
            let base = try load.golden(Timeline.self, name, "timeline.json")
            let file = try load.golden(File.self, name, "revise.json")
            XCTAssertEqual(file.cases.count, 7, name)
            for c in file.cases where c.key != "hook" {          // the hook is picked in its own list, not ✓/✕
                let what = "\(name) \(c.op) \(c.key)"
                let ops = [Revise.Op(c.op, c.key)]
                let made = Revise.apply(ops, story: story, polish: polish, direction: d, pa: pa)
                XCTAssertEqual(made.story, c.story, "\(what): story")
                XCTAssertEqual(made.polish, c.polish, "\(what): polish")
                XCTAssertEqual(made.direction, c.direction, "\(what): direction")
                let tl = try Revise.recompile(ops, pa: pa, direction: d, story: story, polish: polish, base: base, brief: brief).timeline
                close(tl.duration, c.timeline.duration, "\(what): duration", tol: 0.002)
                XCTAssertEqual(tl.items.map(\.id), c.timeline.items.map(\.id), "\(what): items")
                for (a, b) in zip(tl.items, c.timeline.items) {
                    close(a.recIn, b.recIn, "\(what) \(b.id) rec_in")
                    close(a.srcIn, b.srcIn, "\(what) \(b.id) src_in")
                    close(a.srcOut, b.srcOut, "\(what) \(b.id) src_out")
                    XCTAssertEqual(a.text ?? "", b.text ?? "", "\(what) \(b.id) text")
                }
                XCTAssertEqual(tl.suggestions.map { [$0.key ?? "", $0.status, $0.type] },
                               c.timeline.suggestions.map { [$0.key ?? "", $0.status, $0.type] }, "\(what): decisions")
                XCTAssertEqual(tl.suggestions.map(\.reason), c.timeline.suggestions.map(\.reason), "\(what): reasons")
            }
        }
    }

    func testTurningEverythingDownAndBackLeavesTheReelAsItWas() throws {
        let (g, _) = try PhotoShootTests.shoot()
        var pa = g.analysis
        pa.root = ""
        let back = try Revise.recompile([], pa: pa, direction: g.direction, story: g.story, polish: g.polish, base: g.timeline, brief: g.brief).timeline
        XCTAssertEqual(back.items.map(\.id), g.timeline.items.map(\.id))
        XCTAssertEqual(back.suggestions.map { $0.key ?? "" }, g.timeline.suggestions.map { $0.key ?? "" })
    }
}
