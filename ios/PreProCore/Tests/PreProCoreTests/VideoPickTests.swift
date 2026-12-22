import CoreVideo
import XCTest
@testable import PreProCore

/// Which frame of a clip each reel frame shows, as the desktop's ffmpeg really cuts it (Golden/render/video_pick.json):
/// numbered test clips at 30, 60, 29.97, 24 and 25 fps and a variable-rate one, cut from several points at normal,
/// slow and fast speeds. The phone must pick the same frames — in the arithmetic, and from the clip itself as its
/// decoder reads it.
final class VideoPickTests: XCTestCase {
    struct Golden: Decodable {
        let fps: Double
        let clips: [Clip]

        struct Clip: Decodable {
            let name: String
            let file: String
            let scale: Int64
            let ticks: [Int64]
            let cases: [Case]
        }

        struct Case: Decodable {
            let src_in: Double
            let speed: Double
            let n: Int
            let frames: [Int]
            let ticks: [Int64]
        }
    }

    static var dir: URL {
        get throws { try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil)).appendingPathComponent("render") }
    }

    func testTheSameFramesAsFfmpegInTheArithmetic() throws {
        let g = try RenderParityTests.golden(Golden.self, "video_pick.json")
        XCTAssertEqual(g.clips.count, 6)
        for c in g.clips {
            for k in c.cases {
                let got = VideoFrame.pick(scale: c.scale, ticks: c.ticks, srcIn: k.src_in, speed: k.speed, count: k.n, fps: g.fps)
                XCTAssertEqual(got.map(\.index), k.frames, "\(c.name) from \(k.src_in) at \(k.speed)×")
                XCTAssertEqual(got.map(\.time), k.ticks, "\(c.name) from \(k.src_in) at \(k.speed)×: piece times")
            }
        }
    }

    /// A numbered clip's frame says its number: brightness 16 + 2·(N mod 100), blue (Cb 170, not 90) from 100 on.
    static func number(_ buffer: CVPixelBuffer) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        func mean(_ plane: Int, step: Int) -> Double {
            guard let p = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            let w = min(CVPixelBufferGetWidthOfPlane(buffer, plane), 64 / (plane + 1)), h = min(CVPixelBufferGetHeightOfPlane(buffer, plane), 64 / (plane + 1))
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
            var total = 0.0
            for y in 0..<h { for x in 0..<w { total += Double(p[y * stride + x * step]) } }
            return total / Double(w * h)
        }
        let y = mean(0, step: 1), u = mean(1, step: 2)
        return Int(((y - 16) / 2).rounded()) + (u > 130 ? 100 : 0)
    }

    func testTheSameFramesAsFfmpegFromTheClip() async throws {
        let g = try RenderParityTests.golden(Golden.self, "video_pick.json")
        for c in g.clips {
            let src = try await VideoFrames.Source(try Self.dir.appendingPathComponent(c.file))
            XCTAssertEqual(Int64(src.scale), c.scale, "\(c.name): ticks a second")
            for k in c.cases {
                let stream = VideoStream(src, srcIn: k.src_in, speed: k.speed, count: k.n, fps: g.fps,
                                         format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
                var shown: [Int] = [], times: [Double] = []
                for j in 0..<k.n {
                    let f = try XCTUnwrap(try stream.frame(j), "\(c.name) from \(k.src_in): frame \(j)")
                    shown.append(Self.number(f.buffer))
                    times.append(f.time)
                }
                XCTAssertEqual(shown, k.frames, "\(c.name) from \(k.src_in) at \(k.speed)×")
                for (t, want) in zip(times, k.ticks) {
                    XCTAssertEqual(t, Double(want) / Double(c.scale), accuracy: 1e-9, "\(c.name) from \(k.src_in) at \(k.speed)×: piece time")
                }
                // scrubbing back starts the clip again and lands on the same frame
                let again = try XCTUnwrap(try stream.frame(k.n / 2))
                XCTAssertEqual(Self.number(again.buffer), k.frames[k.n / 2], "\(c.name) from \(k.src_in): back to the middle")
            }
        }
    }
}
