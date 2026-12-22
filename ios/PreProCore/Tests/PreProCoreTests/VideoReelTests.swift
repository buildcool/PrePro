import AVFoundation
import XCTest
@testable import PreProCore

/// The day-in-life reel made on the phone from its clips: their own sound mixed as the desktop mixes it
/// (Golden/render/natural_mix.json), and the whole reel exported — every clip's frames and sound — as an .mp4.
final class VideoReelTests: XCTestCase {
    struct NaturalMix: Decodable {
        let rate: Double
        let duration: Double
        let samples: Int
        let lufs_in: Double
        let gain_db: Double
        let lufs: Double
        let true_peak: Double
        let rms_db: [Double]
    }

    static var golden: URL {
        get throws { try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil)) }
    }

    /// The day-in-life timeline, and where each of its clips is (the day shoot's footage: the same files it was cut from).
    static func dayReel() throws -> (Timeline, [String: URL]) {
        let dir = try golden
        let tl = try JSONDecoder().decode(Timeline.self, from: Data(contentsOf: dir.appendingPathComponent("day_in_life/timeline.json")))
        let raw = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("day_in_life/analysis.json"))) as? [String: Any])
        var files: [String: URL] = [:]
        for a in raw["assets"] as? [[String: Any]] ?? [] {
            guard let id = a["id"] as? String, let path = a["path"] as? String, path.hasPrefix("footage/") else { continue }
            files[id] = dir.appendingPathComponent("dayshoot").appendingPathComponent(path)
        }
        return (tl, files)
    }

    func testTheClipsOwnSoundIsMixedAsOnTheDesktop() throws {
        let g = try RenderParityTests.golden(NaturalMix.self, "natural_mix.json")
        let (tl, files) = try Self.dayReel()
        XCTAssertEqual(tl.duration, g.duration, accuracy: 1e-9)
        let m = try AudioMix.render(tl, music: false) { files[$0] }
        XCTAssertEqual(m.channels[0].count, g.samples)
        let lufsIn = try XCTUnwrap(m.lufsIn), lufs = try XCTUnwrap(m.lufs)
        print("NATURAL MIX in \(lufsIn) (desktop \(g.lufs_in)), gain \(20 * log10(m.gain)) dB (\(g.gain_db)), out \(lufs) (\(g.lufs)), peak \(m.truePeak) (\(g.true_peak))")
        XCTAssertEqual(lufsIn, g.lufs_in, accuracy: 0.3)
        XCTAssertEqual(20 * log10(m.gain), g.gain_db, accuracy: 0.3)
        XCTAssertEqual(lufs, g.lufs, accuracy: 0.3)
        XCTAssertLessThanOrEqual(m.truePeak, -0.7)
        let hop = Int(AudioMix.rate) / 10
        var off: [String] = []
        for (k, want) in g.rms_db.enumerated() {
            var s = 0.0
            for c in 0..<2 {
                for i in (k * hop)..<((k + 1) * hop) { s += Double(m.channels[c][i]) * Double(m.channels[c][i]) }
            }
            let db = 20 * log10(max((s / Double(2 * hop)).squareRoot(), 1e-9))
            if want <= -179 {
                if db > -100 { off.append("\(k): \(String(format: "%.1f", db)) where the desktop is silent") }
            } else if want > -50, abs(db - want) > 1.0 {
                off.append("\(k): \(String(format: "%.1f", db)) dB, desktop \(want)")
            }
        }
        XCTAssertLessThanOrEqual(off.count, 3, "the clips' sound isn't where and as loud as on the desktop: " + off.joined(separator: "; "))
    }

    func testTheDayReelExportsWithItsClipsAndTheirSound() async throws {
        let (tl, files) = try Self.dayReel()
        let r = ReelRenderer(tl, photo: { _ in nil }, video: { files[$0] })
        let m = try AudioMix.render(tl, music: false) { files[$0] }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prepro-day-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let started = Date()
        try await ReelExport.export(r, sound: m.channels, to: url, scale: 0.25)
        print("DAY REEL \(r.frameCount) frames at 270x480 in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
        let asset = AVURLAsset(url: url)
        let seconds = try await asset.load(.duration).seconds
        XCTAssertEqual(seconds, tl.duration, accuracy: 0.06)
        // every cut shows its clip: a frame in the middle of each piece is a picture, not the black of a missing clip
        var dark: [String] = []
        for p in r.pieces {
            let img = try XCTUnwrap(r.image(frame: p.first + p.frames / 2, scale: 0.25))
            let blocks = VideoRenderTests.lumaBlocks(img, 10)
            let mean = Double(blocks.reduce(0) { $0 + Int($1) }) / Double(max(1, blocks.count))
            if mean < 16.5 { dark.append("\(p.item.id) (\(String(format: "%.0f", mean)))") }
        }
        XCTAssertTrue(dark.isEmpty, "pieces drawn black: " + dark.joined(separator: ", "))
    }
}
