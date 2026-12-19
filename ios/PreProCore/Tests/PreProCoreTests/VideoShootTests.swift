import XCTest
@testable import PreProCore

/// A whole shoot of videos on the phone: the day-in-life footage analysed from the files (details, shots, sound,
/// kinds, retakes, days, places, the genre) as the desktop analysed it, and then cut into the same day.
final class VideoShootTests: XCTestCase {
    static var dir: URL {
        get throws { try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil)) }
    }

    static func desktop() throws -> ProjectAnalysis {
        try PreProJSON.decoder().decode(ProjectAnalysis.self, from: Data(contentsOf: dir.appendingPathComponent("dayshoot/seen.json")))
    }

    static func phone() async throws -> ProjectAnalysis {
        let want = try desktop()
        let footage = try dir.appendingPathComponent("dayshoot/footage")
        let names = try FileManager.default.contentsOfDirectory(atPath: footage.path).filter { $0.hasSuffix(".mp4") }
        let videos = names.map { VideoShoot.Video(name: "footage/\($0)", url: footage.appendingPathComponent($0)) }
        let music = want.assets.filter { $0.kind == "music" }.compactMap { a in want.clips[a.id].map { (asset: a, clip: $0) } }
        return try await VideoShoot.analyse(videos: videos, music: music, deviceZone: TimeZone(identifier: "Europe/London")!)
    }

    func near(_ a: Double?, _ b: Double?, _ tol: Double, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let a, let b else {
            XCTAssertEqual(a == nil, b == nil, "\(what): \(String(describing: a)) vs \(String(describing: b))", file: file, line: line)
            return
        }
        XCTAssertLessThanOrEqual(abs(a - b), tol, "\(what): \(a) vs \(b)", file: file, line: line)
    }

    func testTheDayIsAnalysedAsTheDesktopAnalysedIt() async throws {
        let want = try Self.desktop()
        let got = try await Self.phone()
        XCTAssertEqual(got.assets.map(\.id), want.assets.map(\.id), "asset ids")
        XCTAssertEqual(got.assets.map(\.path), want.assets.map(\.path), "asset paths")
        XCTAssertEqual(got.assets.map(\.kind), want.assets.map(\.kind), "kinds")
        // clips whose action peaks the desktop itself cannot settle (±1 grey level of noise changes them): there the
        // phone may pick another of the near-equal moments, which only moves where that moment is trimmed
        let unsteady = try JSONDecoder().decode([String].self,
                                                from: Data(contentsOf: try Self.dir.appendingPathComponent("dayshoot/unsteady_peaks.json")))
        var notes: [String] = []
        for (g, w) in zip(got.assets, want.assets) where w.kind != "music" {
            let at = w.path
            XCTAssertEqual(g.hash, w.hash, "\(at) hash")
            near(g.info.duration, w.info.duration, 0.05, "\(at) duration")
            XCTAssertEqual([g.info.width, g.info.height], [w.info.width, w.info.height], "\(at) size")
            XCTAssertEqual(g.info.fps, w.info.fps, "\(at) fps")
            XCTAssertEqual(g.info.rotation, w.info.rotation, "\(at) rotation")
            XCTAssertEqual(g.info.hasAudio, w.info.hasAudio, "\(at) sound")
            XCTAssertEqual(g.info.creationTime, w.info.creationTime, "\(at) creation time")
            XCTAssertEqual(g.info.tags[Clock.appleCreationDate], w.info.tags[Clock.appleCreationDate], "\(at) local time")
            XCTAssertEqual(g.info.location, w.info.location, "\(at) place")
            let gc = try XCTUnwrap(got.clips[g.id]), wc = try XCTUnwrap(want.clips[w.id])
            XCTAssertEqual(gc.errors, [], "\(at) errors")
            XCTAssertEqual(gc.dayIndex, wc.dayIndex, "\(at) day")
            XCTAssertEqual(gc.orderKey, wc.orderKey, "\(at) order")
            XCTAssertEqual(gc.place, wc.place, "\(at) place name")
            XCTAssertEqual(gc.speech.count, wc.speech.count, "\(at) speech spans")
            near(gc.audio.speechRatio, wc.audio.speechRatio, 0.03, "\(at) speech share")
            XCTAssertEqual(gc.audio.humHz, wc.audio.humHz, "\(at) hum")
            XCTAssertEqual(gc.audio.issues.map { $0.components(separatedBy: " (").first ?? $0 },
                           wc.audio.issues.map { $0.components(separatedBy: " (").first ?? $0 }, "\(at) sound issues")
            XCTAssertEqual(gc.shots.count, wc.shots.count, "\(at) shots")
            for (i, (s, t)) in zip(gc.shots, wc.shots).enumerated() {
                let sat = "\(at) shot \(i)"
                XCTAssertEqual(s.id, t.id, sat)
                XCTAssertEqual(s.cameraMove, t.cameraMove, "\(sat) camera move")
                XCTAssertEqual(s.flags, t.flags, "\(sat) flags")
                XCTAssertEqual([s.whipIn, s.whipOut], [t.whipIn, t.whipOut], "\(sat) whips")
                if unsteady.contains(w.path) {
                    if s.actionPeaks != t.actionPeaks { notes.append("\(sat) unsteady peaks \(s.actionPeaks)/\(t.actionPeaks)") }
                } else {
                    XCTAssertEqual(s.actionPeaks, t.actionPeaks, "\(sat) action peaks")
                }
                XCTAssertEqual(s.dupGroup, t.dupGroup, "\(sat) retake group")
                XCTAssertEqual(s.dupRank, t.dupRank, "\(sat) retake rank")
                near(s.shake, t.shake, 0.1, "\(sat) shake")
                near(s.quality, t.quality, 0.05, "\(sat) quality")
                near(s.motion, t.motion, 0.01 + 0.1 * t.motion, "\(sat) motion")
            }
            notes.append("\((w.path as NSString).lastPathComponent) \(gc.shots.first?.cameraMove ?? "-") speech \(gc.audio.speechRatio)/\(wc.audio.speechRatio)")
        }
        XCTAssertEqual(got.genres.map(\.playbook), want.genres.map(\.playbook), "genres")
        for (g, w) in zip(got.genres, want.genres) {
            near(g.score, w.score, 0.011, "\(w.playbook) score")
            XCTAssertEqual(g.why, w.why, "\(w.playbook) reason")
        }
        for k in ["utc_offset_min", "places", "days", "assets", "context_version"] {
            XCTAssertEqual(got.stats[k], want.stats[k], "stats \(k)")
        }
        near(got.stats["footage_seconds"], want.stats["footage_seconds"], 0.5, "footage seconds")
        print("SOUND day shoot on the phone: " + notes.joined(separator: "; "))
    }

    /// From the files to the cut: the phone's own analysis gives the desktop's day (same moments, order and beats).
    func testThePhonesAnalysisCutsTheSameDay() async throws {
        let pa = try await Self.phone()
        let golden = try Self.dir.appendingPathComponent("day_in_life")
        let brief = try PreProJSON.decoder().decode(CreatorBrief.self, from: Data(contentsOf: golden.appendingPathComponent("brief.json")))
        let d = try PreProJSON.decoder().decode(Direction.self, from: Data(contentsOf: golden.appendingPathComponent("direction.json")))
        let want = try PreProJSON.decoder().decode(StoryPlan.self, from: Data(contentsOf: golden.appendingPathComponent("brain_story.json")))
        let story = try RulesBrain(pa, brief: brief).story(d)
        XCTAssertEqual(story.items.map(\.ref), want.items.map(\.ref), "the moments, in order")
        XCTAssertEqual(story.items.map(\.role), want.items.map(\.role), "roles")
        XCTAssertEqual(story.items.map(\.beats), want.items.map(\.beats), "beats")
    }
}
