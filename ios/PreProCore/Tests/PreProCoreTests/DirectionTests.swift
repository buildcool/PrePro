import XCTest
@testable import PreProCore

/// From a shoot of photos the phone proposes the desktop's cut: a photo reel of the same length, the same cover (and
/// the same two other covers), the same name, reason and outline.
final class DirectionTests: XCTestCase {
    func testPhotoShootsGetTheDesktopsDirection() throws {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        for name in ["photo_reel", "photo_single"] {
            func load<T: Decodable>(_ t: T.Type, _ f: String) throws -> T {
                try JSONDecoder().decode(T.self, from: Data(contentsOf: dir.appendingPathComponent(name).appendingPathComponent(f)))
            }
            let pa = try load(ProjectAnalysis.self, "analysis.json")
            let want = try load(Direction.self, "direction.json")
            let ds = try RulesBrain(pa, brief: try load(CreatorBrief.self, "brief.json")).directions()
            let d = try XCTUnwrap(ds.first, name)
            XCTAssertEqual(d.knobs.targetLength, want.knobs.targetLength, "\(name): length")
            XCTAssertEqual(d.hooks, want.hooks, "\(name): the covers")
            XCTAssertEqual(d.name, want.name, name)
            XCTAssertEqual(d, want, name)
        }
    }

    func testTheTestDaysDirectionIsTheDesktops() throws {
        let (g, pa) = try PhotoShootTests.shoot()
        let d = try XCTUnwrap(try RulesBrain(pa, brief: g.brief).directions().first)
        XCTAssertEqual(d.hooks.map(\.refs), g.direction.hooks.map(\.refs), "the cover, then two other covers")
        XCTAssertEqual(d, g.direction)
    }

    /// A shoot of videos gets the desktop's cuts that the phone can make, in the desktop's order and with its ids (a day
    /// in my life; your words on video), and the formats it can't cut yet are left for the PC, not guessed.
    func testVideoShootsGetTheDesktopsDirections() throws {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        for name in ["photo_reel", "photo_single", "day_in_life", "text_reel"] {
            func load<T: Decodable>(_ t: T.Type, _ f: String) throws -> T {
                try JSONDecoder().decode(T.self, from: Data(contentsOf: dir.appendingPathComponent(name).appendingPathComponent(f)))
            }
            let pa = try load(ProjectAnalysis.self, "analysis.json")
            let all = try load([Direction].self, "directions.json")
            let want = all.filter { RulesBrain.onPhone.contains($0.playbook) }
            let got = try RulesBrain(pa, brief: try load(CreatorBrief.self, "brief.json")).directions()
            XCTAssertEqual(got.map(\.id), want.map(\.id), "\(name): the cuts offered")
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.knobs.targetLength, w.knobs.targetLength, "\(name) \(w.playbook): length")
                XCTAssertEqual(g.hooks, w.hooks, "\(name) \(w.playbook): how it opens")
                XCTAssertEqual(g.outline, w.outline, "\(name) \(w.playbook): outline")
                XCTAssertEqual(g.coverageGaps, w.coverageGaps, "\(name) \(w.playbook): what's missing")
                XCTAssertEqual(g, w, "\(name) \(w.playbook)")
            }
        }
    }

    func testFormatsThePhoneCantCutAreNotGuessed() throws {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        var pa = try JSONDecoder().decode(ProjectAnalysis.self, from: Data(contentsOf: dir.appendingPathComponent("day_in_life/analysis.json")))
        pa.genres = pa.genres.filter { !RulesBrain.onPhone.contains($0.playbook) }
        XCTAssertThrowsError(try RulesBrain(pa).directions(), "a travel film or a hype reel isn't cut on the phone yet")
    }
}
