import CoreGraphics
import ImageIO
import XCTest
@testable import PreProCore

/// The phone sees in a video what the desktop sees (Golden/videos, written by scripts/export_parity.py from the desktop's
/// analyse_video): on the desktop's own frames every measurement to the digit and every decision the same; on the test
/// clips, decoded by the phone itself, the same shots, camera moves, flags, whips, action peaks and best windows.
final class VideoAnalysisTests: XCTestCase {
    struct FramesGolden: Decodable {
        struct Frame: Decodable {
            let t: Double, source: Double, sharp: Double, bright: Double, contrast: Double, sat: Double
            let rgb: [Double], hist: [Double]
            let dx: Double, dy: Double, div: Double, mag: Double, local: Double, diff: Double, change: Double, dt: Double
            let shift: [Int]
            let cx: Double?, cy: Double?
        }

        struct Clip: Decodable {
            let name: String
            let duration: Double
            let fps: Double
            let height: Int
            let frames: [Frame]
            let shots: [Shot]
        }

        let clips: [Clip]
    }

    struct SeenGolden: Decodable {
        struct Clip: Decodable {
            let name: String
            let file: String
            let duration: Double
            let fps: Double
            let width: Int
            let height: Int
            let frames: Int?
            let shots: [SeenShot]
        }

        let clips: [Clip]
    }

    /// The fields seen.json keeps of a shot.
    struct SeenShot: Decodable {
        let t0: Double, t1: Double
        let camera_move: String
        let shake: Double
        let flags: [String]
        let action_peaks: [Double]
        let track: [[Double]]
        let motion: Double, sharpness: Double, brightness: Double, contrast: Double, saturation: Double, quality: Double
        let best: [Window]
        let phash: String?
        let whip_in: Bool, whip_out: Bool
    }

    static var dir: URL {
        get throws { try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil)).appendingPathComponent("videos") }
    }

    static func framesGolden() throws -> FramesGolden {
        try PreProJSON.decoder().decode(FramesGolden.self, from: Data(contentsOf: dir.appendingPathComponent("frames.json")))
    }

    static func seenGolden() throws -> SeenGolden {
        try JSONDecoder().decode(SeenGolden.self, from: Data(contentsOf: dir.appendingPathComponent("seen.json")))
    }

    /// A PNG's stored RGB values, as Pillow reads them (drawn into its own colour space: no conversion).
    static func png(_ url: URL) throws -> PhotoPixels {
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        let w = cg.width, h = cg.height
        var rgbx = [UInt8](repeating: 0, count: w * h * 4)
        let space = cg.colorSpace?.model == .rgb ? cg.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        rgbx.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.interpolationQuality = .none
            ctx.setBlendMode(.copy)
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var px = [UInt8](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) { px[3 * i] = rgbx[4 * i]; px[3 * i + 1] = rgbx[4 * i + 1]; px[3 * i + 2] = rgbx[4 * i + 2] }
        return PhotoPixels(width: w, height: h, channels: 3, pixels: px)
    }

    /// A clip's desktop frames, cut from its stored strip.
    static func desktopFrames(_ clip: FramesGolden.Clip) throws -> [VideoAnalysis.Frame] {
        let strip = try png(dir.appendingPathComponent("frames").appendingPathComponent("\(clip.name).png"))
        let w = strip.width, h = clip.height
        return clip.frames.enumerated().map { i, f in
            let bytes = Array(strip.pixels[(i * h * w * 3)..<((i + 1) * h * w * 3)])
            return VideoAnalysis.Frame(t: f.t, source: f.source, rgb: PhotoPixels(width: w, height: h, channels: 3, pixels: bytes))
        }
    }

    func near(_ a: Double, _ b: Double, _ tol: Double, _ what: @autoclosure () -> String) {
        XCTAssertLessThanOrEqual(abs(a - b), tol, "\(what()): phone \(a), desktop \(b)")
    }

    /// Every frame's measurements on the desktop's own frames: the picture ones to the digit, the motion ones (OpenCV's
    /// optical flow, ported) within a hair.
    func testEachFrameIsMeasuredAsTheDesktopMeasuresIt() throws {
        var worst: [String: Double] = [:]
        func note(_ k: String, _ d: Double) { worst[k] = max(worst[k] ?? 0, d) }
        for clip in try Self.framesGolden().clips {
            let frames = try Self.desktopFrames(clip)
            var prev: [UInt8]? = nil
            var last = (x: 0, y: 0)
            for (i, f) in frames.enumerated() {
                var s = VideoAnalysis.measure(f.t, f.rgb)
                let want = clip.frames[i]
                let at = "\(clip.name) frame \(i)"
                near(s.sharp, want.sharp, 1e-6 * max(1, want.sharp), "\(at) sharpness")
                near(s.bright, want.bright, 1e-12, "\(at) brightness")
                near(s.contrast, want.contrast, 1e-12, "\(at) contrast")
                near(s.sat, want.sat, 1e-12, "\(at) saturation")
                for c in 0..<3 { near(s.rgb[c], want.rgb[c], 1e-12, "\(at) colour \(c)") }
                XCTAssertEqual(s.hist.count, want.hist.count, at)
                for (a, b) in zip(s.hist, want.hist) { near(Double(a), b, 1e-6, "\(at) histogram") }
                let grey = VideoAnalysis.grey(f.rgb)
                if let p = prev {
                    VideoAnalysis.flow(p, grey, width: f.rgb.width, height: f.rgb.height, into: &s, dt: want.dt, last: last)
                    XCTAssertEqual([s.shift.x, s.shift.y], want.shift, "\(at) picture shift")
                    last = s.shift
                    for (k, a, b) in [("dx", s.dx, want.dx), ("dy", s.dy, want.dy), ("div", s.div, want.div), ("mag", s.mag, want.mag),
                                      ("local", s.local, want.local), ("diff", s.diff, want.diff), ("change", s.change, want.change)] {
                        note(k, abs(a - b))
                        near(a, b, 2e-3 + 1e-3 * abs(b), "\(at) \(k)")
                    }
                    XCTAssertEqual(s.cx == nil, want.cx == nil, "\(at) subject found")
                    if let a = s.cx, let b = want.cx { near(a, b, 1e-3, "\(at) subject x") }
                }
                prev = grey
            }
        }
        print("VIDEO per-frame worst differences on the desktop's frames: "
              + worst.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.1e", $0.value))" }.joined(separator: ", "))
    }

    /// The whole analysis on the desktop's frames decides every shot as the desktop did.
    func testEachShotIsDecidedAsTheDesktopDecidesIt() throws {
        for clip in try Self.framesGolden().clips {
            let r = VideoAnalysis.analyse(assetId: "C01", frames: try Self.desktopFrames(clip), duration: clip.duration)
            XCTAssertEqual(r.shots.count, clip.shots.count, "\(clip.name): shots")
            for (g, w) in zip(r.shots, clip.shots) {
                let at = "\(clip.name) \(w.id)"
                XCTAssertEqual(g.id, w.id, at)
                XCTAssertEqual([g.t0, g.t1], [w.t0, w.t1], "\(at) span")
                XCTAssertEqual(g.cameraMove, w.cameraMove, "\(at) camera move")
                XCTAssertEqual(g.flags, w.flags, "\(at) flags")
                XCTAssertEqual([g.whipIn, g.whipOut], [w.whipIn, w.whipOut], "\(at) whips")
                XCTAssertEqual(g.actionPeaks, w.actionPeaks, "\(at) action peaks")
                XCTAssertEqual(g.best, w.best, "\(at) best windows")
                XCTAssertEqual(g.track, w.track, "\(at) subject path")
                XCTAssertEqual(g.keyframes, w.keyframes, "\(at) keyframes")
                near(g.shake, w.shake, 0.002, "\(at) shake")
                near(g.motion, w.motion, 0.0002, "\(at) motion")
                near(g.sharpness, w.sharpness, 0.01, "\(at) sharpness")
                XCTAssertEqual([g.brightness, g.contrast, g.saturation, g.quality, g.faceRatio, g.staticRatio],
                               [w.brightness, w.contrast, w.saturation, w.quality, w.faceRatio, w.staticRatio], at)
                for c in 0..<3 { near(g.color?[c] ?? -1, w.color?[c] ?? -2, 1e-12, "\(at) colour") }
            }
        }
    }

    /// The test clips, decoded by the phone: pixels within a level or two of the desktop's, and the same decisions.
    func testThePhoneSeesTheTestClipsAsTheDesktopDoes() async throws {
        let golden = try Self.seenGolden()
        let frames = try Self.framesGolden()
        var pixelNotes: [String] = []
        for clip in frames.clips {
            let mine = try await VideoFrames.read(Self.dir.appendingPathComponent("\(clip.name).mp4"))
            let theirs = try Self.desktopFrames(clip)
            XCTAssertEqual(mine.frames.count, theirs.count, "\(clip.name): frames")
            XCTAssertEqual(mine.frames.map(\.t), theirs.map(\.t), "\(clip.name): frame times")
            for (a, b) in zip(mine.frames, theirs) { near(a.source, b.source, 1e-6, "\(clip.name) source time") }
            var sum = 0, worst = 0, n = 0
            for (a, b) in zip(mine.frames, theirs) where a.rgb.pixels.count == b.rgb.pixels.count {
                for (x, y) in zip(a.rgb.pixels, b.rgb.pixels) {
                    let d = abs(Int(x) - Int(y))
                    sum += d
                    worst = max(worst, d)
                    n += 1
                }
            }
            let mean = Double(sum) / Double(max(1, n))
            pixelNotes.append("\(clip.name) mean \(String(format: "%.2f", mean)) max \(worst)")
            XCTAssertLessThan(mean, 1.0, "\(clip.name): the phone's frames drift from the desktop's")
        }
        print("VIDEO decoded pixels vs the desktop's frames: " + pixelNotes.joined(separator: "; "))
        var notes: [String] = []
        for clip in golden.clips {
            let url = try Self.dir.appendingPathComponent(clip.file)
            let r = try await VideoFrames.analyse(url, assetId: "C01")
            XCTAssertEqual(r.shots.count, clip.shots.count, "\(clip.name): shots")
            for (i, (g, w)) in zip(r.shots, clip.shots).enumerated() {
                let at = "\(clip.name) shot \(i)"
                XCTAssertEqual([g.t0, g.t1], [w.t0, w.t1], "\(at) span")
                XCTAssertEqual(g.cameraMove, w.camera_move, "\(at) camera move")
                XCTAssertEqual(g.flags, w.flags, "\(at) flags")
                XCTAssertEqual([g.whipIn, g.whipOut], [w.whip_in, w.whip_out], "\(at) whips")
                XCTAssertEqual(g.actionPeaks, w.action_peaks, "\(at) action peaks")
                XCTAssertEqual(g.best.map { [$0.t0, $0.t1] }, w.best.map { [$0.t0, $0.t1] }, "\(at) best windows")
                near(g.brightness, w.brightness, 0.01, "\(at) brightness")
                near(g.contrast, w.contrast, 0.01, "\(at) contrast")
                near(g.saturation, w.saturation, 0.01, "\(at) saturation")
                near(g.shake, w.shake, 0.1, "\(at) shake")
                near(g.quality, w.quality, 0.05, "\(at) quality")
                near(g.sharpness, w.sharpness, 0.05 * w.sharpness, "\(at) sharpness")
                near(g.motion, w.motion, 0.01 + 0.1 * w.motion, "\(at) motion")
                var bits = -1
                if let a = g.phash, let b = w.phash { bits = PhotoMeasures.distance(a, b) }
                XCTAssertTrue((0...10).contains(bits), "\(at) keyframe hash: \(bits) bits apart")
                notes.append("\(clip.name) \(g.cameraMove)\(g.flags.isEmpty ? "" : " " + g.flags.joined(separator: ","))"
                             + " sharp \(g.sharpness)/\(w.sharpness) hash±\(bits)")
            }
        }
        print("VIDEO clips decoded on the phone: " + notes.joined(separator: "; "))
    }
}
