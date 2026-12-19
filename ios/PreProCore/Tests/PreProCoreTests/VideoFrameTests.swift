import XCTest
@testable import PreProCore

/// The phone frames each video clip of the cut timelines exactly where the desktop's render does
/// (Golden/render/video_windows.json, from `crop_window`): push-ins about their subject, reframing that follows it,
/// still crops — the same window at the start, through the middle and on the last frame.
final class VideoFrameTests: XCTestCase {
    struct Golden: Decodable {
        struct Case: Decodable {
            struct At: Decodable {
                let t: Double
                let window: [Double]
            }
            let timeline: String
            let id: String
            let sw: Int
            let sh: Int
            let W: Int
            let H: Int
            let windows: [At]
        }
        let cases: [Case]
    }

    func testEachClipIsFramedWhereTheDesktopFramesIt() throws {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let g = try JSONDecoder().decode(Golden.self, from: Data(contentsOf: dir.appendingPathComponent("render/video_windows.json")))
        XCTAssertGreaterThan(g.cases.count, 10)
        var timelines: [String: Timeline] = [:]
        var moving = 0
        for c in g.cases {
            if timelines[c.timeline] == nil {
                timelines[c.timeline] = try JSONDecoder().decode(Timeline.self,
                                                                from: Data(contentsOf: dir.appendingPathComponent("\(c.timeline)/timeline.json")))
            }
            let it = try XCTUnwrap(timelines[c.timeline]?.items.first { $0.id == c.id }, "\(c.timeline) \(c.id)")
            if (it.transform?.keys.count ?? 0) >= 2 { moving += 1 }
            for at in c.windows {
                let w = VideoFrame.window(it, sw: c.sw, sh: c.sh, W: c.W, H: c.H, t: at.t)
                let got = [w.x, w.y, w.w, w.h]
                for (a, b) in zip(got, at.window) {
                    XCTAssertEqual(a, b, accuracy: 1e-9, "\(c.timeline) \(c.id) at \(at.t): \(got) vs \(at.window)")
                }
            }
        }
        XCTAssertGreaterThan(moving, 3, "push-ins and reframes are in the cases, not only still crops")
    }
}
