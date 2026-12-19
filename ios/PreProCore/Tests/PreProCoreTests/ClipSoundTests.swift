import AVFoundation
import XCTest
@testable import PreProCore

/// A clip's own sound, heard as the desktop hears it: the speech found and the sound report, first on the desktop's own
/// 16 kHz samples (the same numbers), then on the phone's reading of the clip (the same verdicts).
final class ClipSoundTests: XCTestCase {
    struct Golden: Decodable {
        struct Span: Decodable { let t0: Double, t1: Double }
        struct Report: Decodable {
            let lufs: Double?, peak_db: Double?, noise_floor_db: Double?, snr_db: Double?
            let clipping_ratio: Double, hum_hz: Double?, wind: Double, speech_ratio: Double
            let issues: [String]
        }
        struct Clip: Decodable {
            let name: String, file: String, samples: Int
            let speech: [Span], silences: [Span]
            let report: Report
        }
        let rate: Int
        let clips: [Clip]
    }

    static var dir: URL {
        get throws { try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil)).appendingPathComponent("sounds") }
    }

    static func golden() throws -> Golden {
        try JSONDecoder().decode(Golden.self, from: Data(contentsOf: dir.appendingPathComponent("sounds.json")))
    }

    /// The desktop's 16-bit wav, read as soundfile reads it (k / 32768).
    static func desktopSamples(_ name: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: try dir.appendingPathComponent("\(name).16k.wav"))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    func near(_ a: Double?, _ b: Double?, _ tol: Double, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let a, let b else {
            XCTAssertEqual(a == nil, b == nil, "\(what): \(String(describing: a)) vs \(String(describing: b))", file: file, line: line)
            return
        }
        XCTAssertLessThanOrEqual(abs(a - b), tol, "\(what): \(a) vs \(b)", file: file, line: line)
    }

    func testSpeechAndTheReportOnTheDesktopsSamples() throws {
        let g = try Self.golden()
        XCTAssertEqual(g.rate, ClipSound.rate)
        var notes: [String] = []
        for clip in g.clips {
            let y = try Self.desktopSamples(clip.name)
            XCTAssertEqual(y.count, clip.samples, "\(clip.name): samples")
            let speech = ClipSound.speech(y)
            XCTAssertEqual(speech.map { [$0.t0, $0.t1] }, clip.speech.map { [$0.t0, $0.t1] }, "\(clip.name): speech")
            let silences = ClipSound.invert(speech, total: Double(y.count) / Double(ClipSound.rate), minLen: 0.3)
            XCTAssertEqual(silences.map { [$0.t0, $0.t1] }, clip.silences.map { [$0.t0, $0.t1] }, "\(clip.name): silences")
            let r = ClipSound.report(y, speech: speech)
            let w = clip.report
            near(r.lufs, w.lufs, 0.011, "\(clip.name) loudness")
            near(r.peakDb, w.peak_db, 1e-9, "\(clip.name) peak")
            near(r.noiseFloorDb, w.noise_floor_db, 1e-9, "\(clip.name) noise floor")
            near(r.snrDb, w.snr_db, 1e-9, "\(clip.name) voice clarity")
            XCTAssertEqual(r.clippingRatio, w.clipping_ratio, "\(clip.name) clipping")
            XCTAssertEqual(r.humHz, w.hum_hz, "\(clip.name) hum")
            near(r.wind, w.wind, 0.0011, "\(clip.name) wind")
            XCTAssertEqual(r.speechRatio, w.speech_ratio, "\(clip.name) speech share")
            XCTAssertEqual(r.issues, w.issues, "\(clip.name) issues")
            notes.append("\(clip.name) lufs \(r.lufs.map { String($0) } ?? "-")/\(w.lufs.map { String($0) } ?? "-") wind \(r.wind)/\(w.wind)")
        }
        print("SOUND on the desktop's samples: " + notes.joined(separator: "; "))
    }

    func testThePhoneHearsTheClipsAsTheDesktopDoes() async throws {
        let g = try Self.golden()
        var notes: [String] = []
        for clip in g.clips {
            let mine = try await ClipSound.read(try Self.dir.appendingPathComponent(clip.file))
            let theirs = try Self.desktopSamples(clip.name)
            XCTAssertLessThanOrEqual(abs(mine.count - theirs.count), 400, "\(clip.name): \(mine.count) samples vs \(theirs.count)")
            var err = 0.0
            for (a, b) in zip(mine, theirs) { err += Double(abs(a - b)) }
            err /= Double(max(1, min(mine.count, theirs.count)))
            let speech = ClipSound.speech(mine)
            XCTAssertEqual(speech.count, clip.speech.count, "\(clip.name): speech spans")
            for (a, b) in zip(speech, clip.speech) {
                near(a.t0, b.t0, 0.041, "\(clip.name) speech start")
                near(a.t1, b.t1, 0.041, "\(clip.name) speech end")
            }
            let r = ClipSound.report(mine, speech: speech)
            let w = clip.report
            near(r.lufs, w.lufs, 0.3, "\(clip.name) loudness")
            near(r.peakDb, w.peak_db, 1.0, "\(clip.name) peak")
            near(r.noiseFloorDb, w.noise_floor_db, 1.5, "\(clip.name) noise floor")
            near(r.snrDb, w.snr_db, 1.5, "\(clip.name) voice clarity")
            near(r.clippingRatio, w.clipping_ratio, 0.003, "\(clip.name) clipping")
            XCTAssertEqual(r.humHz, w.hum_hz, "\(clip.name) hum")
            near(r.wind, w.wind, 0.03, "\(clip.name) wind")
            near(r.speechRatio, w.speech_ratio, 0.03, "\(clip.name) speech share")
            XCTAssertEqual(r.issues.map { $0.components(separatedBy: " (").first ?? $0 },
                           w.issues.map { $0.components(separatedBy: " (").first ?? $0 }, "\(clip.name) issues")
            notes.append("\(clip.name) mean \(String(format: "%.5f", err)) lufs \(r.lufs.map { String($0) } ?? "-")/\(w.lufs.map { String($0) } ?? "-")")
        }
        print("SOUND clips read on the phone: " + notes.joined(separator: "; "))
    }

    /// Bluestein's FFT against a plain DFT, on a length that is no power of two.
    func testAnyLengthSpectrum() {
        let n = 1000
        var x = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let a: Double = sin(Double(i) * 0.37)
            let b: Double = cos(Double(i * i % 97) * 0.11)
            x[i] = a + 0.5 * b
        }
        let fast = Spectrum.rfftMagnitude(x)
        XCTAssertEqual(fast.count, n / 2 + 1)
        for k in stride(from: 0, through: n / 2, by: 37) {
            var re = 0.0, im = 0.0
            for (i, v) in x.enumerated() {
                let a: Double = -2.0 * Double.pi * Double(k * i % n) / Double(n)
                re += v * cos(a)
                im += v * sin(a)
            }
            let slow: Double = (re * re + im * im).squareRoot()
            XCTAssertEqual(fast[k], slow, accuracy: 1e-9 * Double(n), "bin \(k)")
        }
    }
}
