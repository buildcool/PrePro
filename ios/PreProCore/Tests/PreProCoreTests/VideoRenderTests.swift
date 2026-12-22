import XCTest
@testable import PreProCore

/// Video pieces drawn on the phone as the desktop draws them (Golden/render/video_render.json): real clips cut with
/// the desktop's ffmpeg at 270×480 — a push-in, a pull-out on 60 fps footage, a landscape pan reframed into the tall
/// frame, a still crop off-centre, half speed, a clip stored on its side. Compared as brightness (BT.709, as the
/// phone's export encodes it) in 10×10 blocks: colours pass through both renders as YUV, so the picture's brightness
/// is what must agree — the right frame, framed the same, scaled as smoothly.
final class VideoRenderTests: XCTestCase {
    struct Golden: Decodable {
        let width: Int
        let height: Int
        let fps: Double
        let block: Int
        let cases: [Case]

        struct Case: Decodable {
            let name: String
            let file: String
            let item: Item
            let n: Int
            let frames: [String: String]
        }
    }

    func testVideoFramesLookAsOnTheDesktop() async throws {
        let g = try RenderParityTests.golden(Golden.self, "video_render.json")
        let root = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        XCTAssertEqual(g.cases.count, 6)
        var report: [String] = []
        for c in g.cases {
            let tl = try PreProJSON.decoder().decode(Timeline.self, from: JSONSerialization.data(withJSONObject: [
                "id": "t", "name": c.name, "direction_id": "d", "playbook": "p", "fps": g.fps, "width": g.width, "height": g.height,
            ] as [String: Any]))
            var timeline = tl
            timeline.items = [c.item]
            let url = root.appendingPathComponent(c.file)
            let r = ReelRenderer(timeline, photo: { _ in nil }, video: { _ in url })
            XCTAssertEqual(r.frameCount, c.n, c.name)
            await r.prepareVideos()
            for key in c.frames.keys.sorted(by: { Int($0)! < Int($1)! }) {
                let j = try XCTUnwrap(Int(key))
                let img = try XCTUnwrap(r.image(frame: j), "\(c.name) frame \(j)")
                let mine = Self.lumaBlocks(img, g.block)
                let want = [UInt8](try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(c.frames[key]))))
                XCTAssertEqual(mine.count, want.count, c.name)
                let diffs = zip(mine, want).map { abs(Int($0) - Int($1)) }
                let mean = Double(diffs.reduce(0, +)) / Double(max(1, diffs.count)), top = diffs.max() ?? 0
                report.append("\(c.name)@\(j): mean \(String(format: "%.2f", mean)) max \(top)")
                XCTAssertLessThan(mean, 2.5, "\(c.name) frame \(j): the frame doesn't look like the desktop's")
                XCTAssertLessThanOrEqual(top, 24, "\(c.name) frame \(j): a part of the frame is off")
            }
        }
        print("VIDEO FRAMES " + report.joined(separator: "; "))
    }

    /// An image's brightness as the export encodes it (BT.709, video range), in block means, rows top first.
    static func lumaBlocks(_ image: CGImage, _ b: Int) -> [UInt8] {
        let w = image.width, h = image.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        rgba.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let bw = w / b, bh = h / b
        var sums = [Double](repeating: 0, count: bw * bh)
        for y in 0..<(bh * b) {
            for x in 0..<(bw * b) {
                let i = (y * w + x) * 4
                let luma = 16 + (0.2126 * Double(rgba[i]) + 0.7152 * Double(rgba[i + 1]) + 0.0722 * Double(rgba[i + 2])) * 219 / 255
                sums[(y / b) * bw + x / b] += luma
            }
        }
        return sums.map { UInt8(min(255, max(0, ($0 / Double(b * b)).rounded()))) }
    }
}
