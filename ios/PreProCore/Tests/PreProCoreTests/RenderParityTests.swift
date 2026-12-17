import AVFoundation
import CoreGraphics
import XCTest
@testable import PreProCore

/// The phone's export looks and sounds like the desktop's (Golden/render, written by scripts/export_parity.py from the
/// desktop's own renderer): every photo framed to the digit, frames that look the same, the words where libass puts
/// them, the same mix at the same loudness — and the test reel comes out as a whole .mp4.
final class RenderParityTests: XCTestCase {
    struct Frames: Decodable {
        struct Piece: Decodable {
            let id: String
            let asset_id: String
            let picture: PictureSynth.Spec
            let item: Item
            let fit: Bool
            let nframes: Int
            let size: [Int]
            let pre: Double
            let shrunk: [Int]
            let cw: Double
            let ch: Double
            let windows: [[Double]]
            let thumbs: [String: String]
        }

        let width: Int
        let height: Int
        let fps: Double
        let thumb: Int
        let items: [Piece]
    }

    struct Texts: Decodable {
        struct Shot: Decodable {
            let frame: Int
            let box: [Int]?
            let ink: Double
        }

        struct Case: Decodable {
            let text: String
            let style: String
            let position: String?
            let text_y: Double?
            let text_scale: Double?
            let rec_in: Double
            let duration: Double
            let lines: [String]
            let full: Shot
            let fade: Shot
        }

        let width: Int
        let height: Int
        let fps: Double
        let cases: [Case]
    }

    struct Mix: Decodable {
        struct Song: Decodable {
            let bpm: Double
            let minor: Bool
            let seed: UInt64
            let sections: [[JSONValue]]
            let sr: Double
        }

        let song: Song
        let rate: Double
        let duration: Double
        let samples: Int
        let lufs_in: Double
        let gain_db: Double
        let lufs: Double
        let true_peak: Double
        let rms_db: [Double]
    }

    static func golden<T: Decodable>(_ type: T.Type, _ file: String) throws -> T {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        return try PreProJSON.decoder().decode(T.self, from: Data(contentsOf: dir.appendingPathComponent("render").appendingPathComponent(file)))
    }

    /// An empty RGBA canvas (sRGB, y up as Core Graphics draws) and a way to read its pixels back, top row first.
    final class Canvas {
        let w: Int
        let h: Int
        let ctx: CGContext

        init(_ w: Int, _ h: Int, grey: Double = 0) {
            self.w = w
            self.h = h
            ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(srgbRed: grey, green: grey, blue: grey, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }

        /// RGB bytes, rows from the top.
        var rgb: [UInt8] {
            let p = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
            var out = [UInt8](repeating: 0, count: w * h * 3)
            for i in 0..<(w * h) {
                out[i * 3] = p[i * 4]
                out[i * 3 + 1] = p[i * 4 + 1]
                out[i * 3 + 2] = p[i * 4 + 2]
            }
            return out
        }
    }

    /// Block means (b×b) of RGB bytes, rounded like numpy's rint: what the golden frames hold.
    static func blocks(_ rgb: [UInt8], _ w: Int, _ h: Int, _ b: Int) -> [UInt8] {
        let bw = w / b, bh = h / b
        var sums = [Double](repeating: 0, count: bw * bh * 3)
        for y in 0..<(bh * b) {
            for x in 0..<(bw * b) {
                for c in 0..<3 { sums[((y / b) * bw + x / b) * 3 + c] += Double(rgb[(y * w + x) * 3 + c]) }
            }
        }
        return sums.map { UInt8(($0 / Double(b * b)).rounded(.toNearestOrEven)) }
    }

    /// The words on a frame: the box of pixels brighter than half, and the ink (Σ luma / 255) — export_parity's `_ink`.
    static func ink(_ rgb: [UInt8], _ w: Int, _ h: Int) -> (box: [Int]?, ink: Double) {
        var x0 = w, y0 = h, x1 = -1, y1 = -1, total = 0.0
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 3
                let luma = 0.299 * Double(rgb[i]) + 0.587 * Double(rgb[i + 1]) + 0.114 * Double(rgb[i + 2])
                total += luma
                if luma > 128 {
                    x0 = min(x0, x)
                    x1 = max(x1, x)
                    y0 = min(y0, y)
                    y1 = max(y1, y)
                }
            }
        }
        return (x1 < 0 ? nil : [x0, y0, x1 + 1, y1 + 1], total / 255)
    }

    // MARK: - framing

    func testPhotosAreFramedAsOnTheDesktop() throws {
        let g = try Self.golden(Frames.self, "frames.json")
        XCTAssertEqual(g.items.count, 10)
        for p in g.items {
            let tf = p.item.transform ?? Transform()
            let (w, h) = p.fit ? (g.width, g.height) : (p.size[0], p.size[1])
            let plan = PhotoFrame.plan(width: w, height: h, W: g.width, H: g.height, transform: tf)
            XCTAssertEqual(plan.pre, p.pre, accuracy: 1e-12, p.id)
            XCTAssertEqual([plan.width, plan.height], p.shrunk, p.id)
            XCTAssertEqual(plan.cw, p.cw, accuracy: 1e-9, p.id)
            XCTAssertEqual(plan.ch, p.ch, accuracy: 1e-9, p.id)
            for row in p.windows {
                let win = PhotoFrame.window(plan, transform: tf, at: row[0] / g.fps)
                XCTAssertEqual(win.x0, row[1], accuracy: 1e-9, "\(p.id) frame \(Int(row[0]))")
                XCTAssertEqual(win.y0, row[2], accuracy: 1e-9, "\(p.id) frame \(Int(row[0]))")
                XCTAssertEqual(win.vw, row[3], accuracy: 1e-9, "\(p.id) frame \(Int(row[0]))")
                XCTAssertEqual(win.vh, row[4], accuracy: 1e-9, "\(p.id) frame \(Int(row[0]))")
            }
        }
    }

    func testFramesLookAsOnTheDesktop() throws {
        let g = try Self.golden(Frames.self, "frames.json")
        var worst: [String] = []
        for p in g.items {
            let tf = p.item.transform ?? Transform()
            let pic = PhotoAnalysisTests.picture(p.picture)
            var img = try XCTUnwrap(PhotoFrame.image(pic))
            if p.fit { img = try XCTUnwrap(PhotoFrame.image(PhotoFrame.fitCanvas(pic, W: g.width, H: g.height))) }
            let plan = PhotoFrame.plan(width: img.width, height: img.height, W: g.width, H: g.height, transform: tf)
            if plan.pre < 0.999 { img = try XCTUnwrap(ReelRenderer.resized(img, plan.width, plan.height)) }
            for (key, b64) in p.thumbs {
                let i = try XCTUnwrap(Int(key))
                let canvas = Canvas(g.width, g.height)
                PhotoFrame.draw(img, window: PhotoFrame.window(plan, transform: tf, at: Double(i) / g.fps), in: canvas.ctx, W: g.width, H: g.height)
                let mine = Self.blocks(canvas.rgb, g.width, g.height, g.thumb)
                let want = [UInt8](try XCTUnwrap(Data(base64Encoded: b64)))
                XCTAssertEqual(mine.count, want.count)
                let diffs = zip(mine, want).map { abs(Int($0) - Int($1)) }
                let mean = Double(diffs.reduce(0, +)) / Double(diffs.count), top = diffs.max() ?? 0
                worst.append("\(p.id)@\(i): mean \(String(format: "%.2f", mean)) max \(top)")
                XCTAssertLessThan(mean, 2.5, "\(p.id) frame \(i): the frame doesn't look like the desktop's")
                XCTAssertLessThanOrEqual(top, 24, "\(p.id) frame \(i): a part of the frame is off")
            }
        }
        print("FRAMES " + worst.joined(separator: "; "))
    }

    // MARK: - words

    func testWordsLandWhereTheDesktopPutsThem() throws {
        let g = try Self.golden(Texts.self, "text.json")
        var report: [String] = []
        for c in g.cases {
            let it = Item(id: "t", track: "T1", kind: "text", recIn: c.rec_in, text: c.text, style: c.style, position: c.position,
                          textY: c.text_y, textScale: c.text_scale, duration: c.duration, role: "text")
            let ev = try XCTUnwrap(TextDraw.event(it, W: g.width, H: g.height))
            if c.style == "photo" { XCTAssertEqual(ev.lines, c.lines, c.text) }
            func shot(_ frame: Int) -> (box: [Int]?, ink: Double) {
                let canvas = Canvas(g.width, g.height)
                TextDraw.draw(ev, frame: frame, fps: g.fps, in: canvas.ctx, W: g.width, H: g.height)
                return Self.ink(canvas.rgb, g.width, g.height)
            }
            let full = shot(c.full.frame), fade = shot(c.fade.frame)
            let box = try XCTUnwrap(full.box, "\(c.text): nothing drawn")
            let want = try XCTUnwrap(c.full.box)
            report.append("\(c.style)/\(c.position ?? "-"): \(box) vs \(want), ink \(Int(full.ink)) vs \(Int(c.full.ink))")
            for k in 0..<4 { XCTAssertEqual(Double(box[k]), Double(want[k]), accuracy: k % 2 == 0 ? 8 : 6, "\(c.text): edge \(k)") }
            XCTAssertEqual(full.ink / c.full.ink, 1, accuracy: 0.12, "\(c.text): the letters' weight")
            XCTAssertEqual(fade.ink / max(full.ink, 1), c.fade.ink / max(c.full.ink, 1), accuracy: 0.06, "\(c.text): the fade")
        }
        print("TEXT " + report.joined(separator: "; "))
    }

    func testTheShadowFallsDownAndRight() throws {
        let it = Item(id: "t", track: "T1", kind: "text", recIn: 0, text: "and it was everything", style: "photo", position: "center", duration: 2)
        let ev = try XCTUnwrap(TextDraw.event(it, W: 1080, H: 1920))
        let canvas = Canvas(1080, 1920, grey: 0.5)
        TextDraw.draw(ev, frame: 30, fps: 30, in: canvas.ctx, W: 1080, H: 1920)
        let px = canvas.rgb
        var white = (x: 0.0, y: 0.0, n: 0.0), dark = (x: 0.0, y: 0.0, n: 0.0)
        for y in 0..<1920 {
            for x in 0..<1080 {
                let v = Int(px[(y * 1080 + x) * 3])
                if v > 220 { white = (white.x + Double(x), white.y + Double(y), white.n + 1) }
                if v < 70 { dark = (dark.x + Double(x), dark.y + Double(y), dark.n + 1) }
            }
        }
        XCTAssertGreaterThan(white.n, 1000)
        XCTAssertGreaterThan(dark.n, 300)
        XCTAssertGreaterThan(dark.x / dark.n, white.x / white.n, "the shadow should fall to the right of the letters")
        XCTAssertGreaterThan(dark.y / dark.n, white.y / white.n, "the shadow should fall below the letters")
    }

    // MARK: - sound

    /// A float32 WAV of these channels (RIFF, IEEE float, interleaved).
    static func wav(_ channels: [[Float]], rate: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prepro-\(UUID().uuidString).wav")
        let ch = channels.count, n = channels[0].count
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(n * ch * 4)
        data.append(contentsOf: Array("RIFF".utf8))
        u32(4 + (8 + 16) + (8 + 4) + (8 + bytes))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        u32(16)
        u16(3)
        u16(UInt16(ch))
        u32(UInt32(rate))
        u32(UInt32(rate) * UInt32(ch) * 4)
        u16(UInt16(ch * 4))
        u16(32)
        data.append(contentsOf: Array("fact".utf8))
        u32(4)
        u32(UInt32(n))
        data.append(contentsOf: Array("data".utf8))
        u32(bytes)
        var inter = [Float](repeating: 0, count: n * ch)
        for i in 0..<n {
            for c in 0..<ch { inter[i * ch + c] = channels[c][i] }
        }
        inter.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
        return url
    }

    /// The golden's song as a creator's file: the portable test song made at 44.1 kHz, stereo.
    static func songFile(_ s: Mix.Song) throws -> URL {
        let sections = s.sections.map { SongSynth.Section($0[0].string ?? "", Int($0[1].number ?? 0), $0[2].number ?? 0) }
        let y = SongSynth.song(bpm: s.bpm, sections: sections, minor: s.minor, seed: s.seed, sampleRate: s.sr).0
        return try wav([y, y], rate: s.sr)
    }

    nonisolated(unsafe) static var mastered: (Timeline, Loudness.Mastered, URL)?

    /// The test reel's sound, mixed and mastered once for the tests that need it.
    static func reelSound() throws -> (Timeline, Loudness.Mastered, URL) {
        if let m = mastered { return m }
        let (shoot, _) = try PhotoShootTests.shoot()
        let g = try golden(Mix.self, "mix.json")
        let song = try songFile(g.song)
        let tl = shoot.timeline
        let m = try AudioMix.render(tl) { $0 == "A01" ? song : nil }
        mastered = (tl, m, song)
        return (tl, m, song)
    }

    func testTheMixSoundsAsOnTheDesktop() throws {
        let g = try Self.golden(Mix.self, "mix.json")
        let (tl, m, _) = try Self.reelSound()
        XCTAssertEqual(tl.duration, g.duration, accuracy: 1e-9)
        XCTAssertEqual(m.channels[0].count, g.samples)
        let lufsIn = try XCTUnwrap(m.lufsIn), lufs = try XCTUnwrap(m.lufs)
        print("MIX in \(lufsIn) (desktop \(g.lufs_in)), gain \(20 * log10(m.gain)) dB (\(g.gain_db)), out \(lufs) (\(g.lufs)), peak \(m.truePeak) (\(g.true_peak))")
        XCTAssertEqual(lufsIn, g.lufs_in, accuracy: 0.3)
        XCTAssertEqual(20 * log10(m.gain), g.gain_db, accuracy: 0.3)
        XCTAssertEqual(lufs, g.lufs, accuracy: 0.3)
        XCTAssertLessThanOrEqual(m.truePeak, -0.7)
        XCTAssertEqual(m.truePeak, g.true_peak, accuracy: 0.4)
        let hop = Int(AudioMix.rate) / 10
        for (k, want) in g.rms_db.enumerated() {
            var s = 0.0
            for c in 0..<2 {
                for i in (k * hop)..<((k + 1) * hop) { s += Double(m.channels[c][i]) * Double(m.channels[c][i]) }
            }
            let db = 20 * log10(max((s / Double(2 * hop)).squareRoot(), 1e-9))
            if want <= -179 {
                XCTAssertLessThan(db, -100, "block \(k) should be silent (the song has ended)")
            } else if want > -60 {
                XCTAssertEqual(db, want, accuracy: 0.6, "block \(k): the fades and the level")
            }
        }
    }

    // MARK: - the whole reel

    func testTheReelExportsAsAnMp4() async throws {
        let (shoot, _) = try PhotoShootTests.shoot()
        let (tl, m, _) = try Self.reelSound()
        var pics: [String: CGImage] = [:]
        for (k, p) in shoot.photos.enumerated() { pics[String(format: "I%02d", k + 1)] = PhotoFrame.image(PhotoAnalysisTests.picture(p.picture)) }
        let r = ReelRenderer(tl) { pics[$0] }
        XCTAssertEqual(r.frameCount, 396)                          // 13.2 s at 30 fps, every cut on its frame
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prepro-reel-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let started = Date()
        try await ReelExport.export(r, sound: m.channels, to: url, scale: 0.5)
        print("EXPORT 396 frames at 540x960 in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
        let asset = AVURLAsset(url: url)
        let seconds = try await asset.load(.duration).seconds
        XCTAssertEqual(seconds, 13.2, accuracy: 0.05)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let v = try XCTUnwrap(videos.first)
        let size = try await v.load(.naturalSize)
        XCTAssertEqual(size.width, 540)
        XCTAssertEqual(size.height, 960)
        let rate = try await v.load(.nominalFrameRate)
        XCTAssertEqual(Double(rate), 30, accuracy: 0.1)
        let audios = try await asset.loadTracks(withMediaType: .audio)
        let a = try XCTUnwrap(audios.first)
        let span = try await a.load(.timeRange)
        XCTAssertEqual(span.duration.seconds, 13.2, accuracy: 0.06)
        // the file holds every frame, and a frame of it is the frame the renderer drew (colours the right way round, the
        // right way up) — read as the file holds it: AVAssetReader turns YUV into RGB by the file's own matrix, with no
        // colour management for a display on top (AVAssetImageGenerator adds one: BT.709 video shown on an sRGB screen)
        let vreader = try AVAssetReader(asset: asset)
        let vout = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        vreader.add(vout)
        XCTAssertTrue(vreader.startReading())
        var count = 0, checked = 0
        while let sb = vout.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            count += 1
            let k = Int((CMSampleBufferGetPresentationTimeStamp(sb).seconds * 30).rounded())
            guard k == 15 || k == 200 else { continue }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
            let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
            var rgb = [UInt8](repeating: 0, count: w * h * 3)
            for y in 0..<h {
                for x in 0..<w {
                    let q = base + y * row + x * 4
                    rgb[(y * w + x) * 3] = q[2]
                    rgb[(y * w + x) * 3 + 1] = q[1]
                    rgb[(y * w + x) * 3 + 2] = q[0]
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            let drawn = try XCTUnwrap(PhotoPixels(cgImage: try XCTUnwrap(r.image(frame: k, scale: 0.5))))
            XCTAssertEqual(w, drawn.width)
            let mine = Self.blocks(rgb, w, h, 20), want = Self.blocks(drawn.pixels, drawn.width, drawn.height, 20)
            let d = zip(mine, want).map { Int($0) - Int($1) }
            let mean = Double(d.map(abs).reduce(0, +)) / Double(d.count)
            let shift = (0..<3).map { c in Double(stride(from: c, to: d.count, by: 3).map { d[$0] }.reduce(0, +)) / Double(d.count / 3) }
            print("EXPORT frame \(k): mean difference \(String(format: "%.2f", mean)), shift R G B \(shift.map { String(format: "%+.1f", $0) })")
            XCTAssertLessThan(mean, 4, "frame \(k) in the file isn't the frame drawn (shift R G B \(shift.map { String(format: "%+.1f", $0) }))")
            checked += 1
        }
        XCTAssertEqual(count, 396, "every frame is in the file")
        XCTAssertEqual(checked, 2)
        // and it sounds as loud as the mix that went in
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: a, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
                                                                       AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
                                                                       AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2])
        reader.add(out)
        XCTAssertTrue(reader.startReading())
        var left: [Float] = [], right: [Float] = []
        while let sb = out.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sb) {
            let n = CMBlockBufferGetDataLength(block) / 4
            var f = [Float](repeating: 0, count: n)
            _ = f.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress!) }
            for i in stride(from: 0, to: n - 1, by: 2) {
                left.append(f[i])
                right.append(f[i + 1])
            }
        }
        let heard = try XCTUnwrap(Loudness.integrated([left, right], rate: 48000))
        let mixed = try XCTUnwrap(m.lufs)
        XCTAssertEqual(heard, mixed, accuracy: 0.8, "the AAC in the file")
    }
}
