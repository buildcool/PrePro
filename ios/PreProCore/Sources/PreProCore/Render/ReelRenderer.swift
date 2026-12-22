import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum RenderError: Error, CustomStringConvertible {
    case writer(String)
    case cancelled

    public var description: String {
        switch self {
        case .writer(let why): return "the video couldn't be written: \(why)"
        case .cancelled: return "the export was stopped"
        }
    }
}

/// The reel as pictures, frame by frame — what the desktop's export/render.py `render` makes of a timeline: the main
/// track's photos one after another (each `round(rec_out·fps) − round(rec_in·fps)` frames, joined end to end so the cuts
/// stay on the beat), every photo moving along its keys (PhotoFrame), the words over them (TextDraw). The same frames
/// feed the live preview (smaller) and the export.
public final class ReelRenderer: @unchecked Sendable {
    public struct Piece: Sendable {
        public let item: Item
        public let first: Int                  // its first frame in the reel
        public let frames: Int
    }

    public let timeline: Timeline
    public let W: Int
    public let H: Int
    public let fps: Double
    public let pieces: [Piece]
    public let events: [TextDraw.Event]
    public let frameCount: Int
    let photo: (String) -> CGImage?
    let video: (String) -> URL?
    let lock = NSLock()
    var prepared: [(id: String, image: CGImage, plan: PhotoFrame.Plan)] = []
    var sources: [String: VideoFrames.Source] = [:]         // asset id → its opened clip
    var streams: [(id: String, stream: VideoStream)] = []   // the pieces being read (the one on screen, the next)
    let videoLock = NSLock()

    /// `photo(assetId)`: the photo upright, at the working copy's size (ReelRenderer.workingCopy). `video(assetId)`: a
    /// clip's file on this phone; its pieces are drawn once `prepareVideos` has opened them.
    public init(_ tl: Timeline, photo: @escaping (String) -> CGImage?, video: @escaping (String) -> URL? = { _ in nil }) {
        timeline = tl
        W = tl.width
        H = tl.height
        fps = tl.fps
        var t = 0
        var ps: [Piece] = []
        for it in tl.track("V1") where it.kind == "image" || it.kind == "video" {
            let n = max(1, PhotoFrame.pyInt(it.recOut * tl.fps) - PhotoFrame.pyInt(it.recIn * tl.fps))
            ps.append(Piece(item: it, first: t, frames: n))
            t += n
        }
        pieces = ps
        frameCount = t
        let top = tl.meta["layout_top"]?.number ?? 0
        events = tl.items.compactMap { TextDraw.event($0, W: tl.width, H: tl.height, layoutTop: top) }
        self.photo = photo
        self.video = video
    }

    /// Another renderer of the same reel, with its own caches and clip readers, so two jobs (the live frames and a
    /// preview being made in the background) never share a reader's position.
    public func twin() -> ReelRenderer { ReelRenderer(timeline, photo: photo, video: video) }

    /// Opens every clip the reel shows (their rotation, time base); call before drawing video pieces.
    public func prepareVideos() async {
        let ids = Set(pieces.filter { $0.item.kind == "video" }.compactMap(\.item.assetId))
        for id in ids.sorted() {
            videoLock.lock()
            let have = sources[id] != nil
            videoLock.unlock()
            guard !have, let url = video(id), let src = try? await VideoFrames.Source(url) else { continue }
            videoLock.lock()
            sources[id] = src
            videoLock.unlock()
        }
    }

    /// The clip frame on screen at frame `k` of a video piece, upright, with its piece time.
    func clipFrame(_ p: Piece, at k: Int) -> (image: CGImage, time: Double)? {
        videoLock.lock()
        defer { videoLock.unlock() }
        guard let id = p.item.assetId, let src = sources[id] else { return nil }
        let stream: VideoStream
        if let hit = streams.first(where: { $0.id == p.item.id }) {
            stream = hit.stream
        } else {
            stream = VideoStream(src, srcIn: p.item.srcIn, speed: p.item.speed, count: p.frames, fps: fps)
            streams.append((p.item.id, stream))
            if streams.count > 2 { streams.removeFirst() }
        }
        guard let f = try? stream.frame(k - p.first), let img = stream.upright(f.buffer) else { return nil }
        return (img, f.time)
    }

    public var duration: Double { Double(frameCount) / fps }

    public func piece(at k: Int) -> Piece? { pieces.first { k >= $0.first && k < $0.first + $0.frames } }

    /// The photo of a piece as its frames are drawn from: the print on its wash for `fit`, shrunk once when it is much
    /// bigger than the frame needs. The last three are kept (the one on screen, the next, one more). The lock is not held
    /// while a photo is prepared, so drawing never waits on a prefetch.
    func source(_ p: Piece) -> (image: CGImage, plan: PhotoFrame.Plan)? {
        lock.lock()
        if let hit = prepared.first(where: { $0.id == p.item.id }) {
            lock.unlock()
            return (image: hit.image, plan: hit.plan)
        }
        lock.unlock()
        guard let id = p.item.assetId, var img = photo(id) else { return nil }
        let tf = p.item.transform ?? Transform(fit: true)       // a still with no move of its own: whole, on its wash
        if tf.fit, let px = PhotoPixels(cgImage: img), let fitted = PhotoFrame.image(PhotoFrame.fitCanvas(px, W: W, H: H)) { img = fitted }
        let plan = PhotoFrame.plan(width: img.width, height: img.height, W: W, H: H, transform: tf)
        if plan.pre < 0.999, let small = Self.resized(img, plan.width, plan.height) { img = small }
        lock.lock()
        defer { lock.unlock() }
        if let hit = prepared.first(where: { $0.id == p.item.id }) { return (image: hit.image, plan: hit.plan) }
        prepared.append((id: p.item.id, image: img, plan: plan))
        if prepared.count > 3 { prepared.removeFirst() }
        return (image: img, plan: plan)
    }

    /// Gets the photo of the piece at frame `k` ready in the background (the live preview asks a little ahead of a cut).
    public func prefetch(frame k: Int) {
        guard let p = piece(at: k), p.item.kind == "image" else { return }
        lock.lock()
        let have = prepared.contains { $0.id == p.item.id }
        lock.unlock()
        guard !have else { return }
        DispatchQueue.global(qos: .userInitiated).async { _ = self.source(p) }
    }

    /// Frame `k` into `ctx`, whose device pixels are the frame × `scale` (1 for the export, smaller for a preview).
    public func draw(frame k: Int, in ctx: CGContext, scale: Double = 1) {
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        if let p = piece(at: k), p.item.kind == "image", let src = source(p) {
            let tf = p.item.transform ?? Transform(fit: true)
            PhotoFrame.draw(src.image, window: PhotoFrame.window(src.plan, transform: tf, at: Double(k - p.first) / fps), in: ctx, W: W, H: H)
        } else if let p = piece(at: k), p.item.kind == "video", let f = clipFrame(p, at: k) {
            let win = VideoFrame.window(p.item, sw: f.image.width, sh: f.image.height, W: W, H: H, t: f.time)
            VideoFrame.draw(f.image, window: win, in: ctx, W: W, H: H)
        }
        for ev in events { TextDraw.draw(ev, frame: k, fps: fps, in: ctx, W: W, H: H, scale: scale) }
        ctx.restoreGState()
    }

    /// Frame `k` as an image (sRGB), at `scale` × the frame size.
    public func image(frame k: Int, scale: Double = 1) -> CGImage? {
        let w = max(1, Int((Double(W) * scale).rounded())), h = max(1, Int((Double(H) * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(frame: k, in: ctx, scale: Double(w) / Double(W))
        return ctx.makeImage()
    }

    // MARK: - photos on the phone

    /// The desktop's working copy of a photo (analyze/pipeline.py PHOTO_MAX): upright, at most 2560 px on its long side —
    /// decoded straight to that size (no 48 MP original in memory).
    public static func workingCopy(_ url: URL, maxSide: Int = 2560) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxSide, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// Saves an image as a JPEG (quality 0.92, like the desktop's working copies).
    @discardableResult
    public static func writeJPEG(_ image: CGImage, to url: URL, quality: Double = 0.92) -> Bool {
        guard let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dst, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dst)
    }

    /// An image redrawn at w×h with Core Graphics' best filter (an area-like shrink).
    static func resized(_ image: CGImage, _ w: Int, _ h: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

/// The finished reel as an .mp4 — H.264 (BT.709) and AAC 192 kb/s at 48 kHz, like the desktop's export; the sound stops
/// with the picture (`-shortest`).
public enum ReelExport {
    final class Cursor: @unchecked Sendable {
        var next = 0
        var done = false
        var cancelled = false
    }

    public static func export(_ r: ReelRenderer, sound: [[Float]]?, to url: URL, scale: Double = 1, bitrate: Int = 12_000_000,
                              progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        await r.prepareVideos()
        let w = max(2, Int((Double(r.W) * scale).rounded()) / 2 * 2), h = max(2, Int((Double(r.H) * scale).rounded()) / 2 * 2)
        try? FileManager.default.removeItem(at: url)
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        } catch {
            throw RenderError.writer(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = true
        let fps = Int(r.fps.rounded())
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bitrate, AVVideoExpectedSourceFrameRateKey: fps,
                                              AVVideoMaxKeyFrameIntervalKey: fps * 2, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ])
        writer.add(video)
        var audio: AVAssetWriterInput?
        let frames = r.frameCount
        let samples = min(sound?.first?.count ?? 0, Int(Double(frames) / r.fps * AudioMix.rate))
        if let sound, sound.count == 2, samples > 0 {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: AudioMix.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000,
            ])
            a.expectsMediaDataInRealTime = false
            writer.add(a)
            audio = a
        }
        guard writer.startWriting() else { throw RenderError.writer(writer.error?.localizedDescription ?? "it wouldn't start") }
        writer.startSession(atSourceTime: .zero)

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let videoCursor = Cursor(), audioCursor = Cursor()
        let stamp: (Int) -> CMTime = { k in
            abs(r.fps - Double(fps)) < 1e-6 ? CMTime(value: CMTimeValue(k), timescale: CMTimeScale(fps))
                : CMTime(value: CMTimeValue((Double(k) * 30000 / r.fps).rounded()), timescale: 30000)
        }
        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    await ReelExport.feed(video, on: DispatchQueue(label: "prepro.export.video"), cursor: videoCursor) {
                        let k = videoCursor.next
                        guard k < frames, !videoCursor.cancelled, writer.status == .writing, let pool = adaptor.pixelBufferPool else { return false }
                        var buffer: CVPixelBuffer?
                        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let pb = buffer else { return false }
                        CVPixelBufferLockBaseAddress(pb, [])
                        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                                               bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: space,
                                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                            r.draw(frame: k, in: ctx, scale: Double(w) / Double(r.W))
                        }
                        CVPixelBufferUnlockBaseAddress(pb, [])
                        guard adaptor.append(pb, withPresentationTime: stamp(k)) else { return false }
                        videoCursor.next = k + 1
                        progress(Double(k + 1) / Double(max(1, frames)))
                        return true
                    }
                }
                if let audio, let sound {
                    group.addTask {
                        await ReelExport.feed(audio, on: DispatchQueue(label: "prepro.export.audio"), cursor: audioCursor) {
                            let start = audioCursor.next
                            guard start < samples, !videoCursor.cancelled, writer.status == .writing else { return false }
                            let n = min(4096, samples - start)
                            guard let sb = ReelExport.sampleBuffer(sound, from: start, count: n), audio.append(sb) else { return false }
                            audioCursor.next = start + n
                            return true
                        }
                    }
                }
            }
        } onCancel: {
            videoCursor.cancelled = true
        }
        if Task.isCancelled || videoCursor.next < frames {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            if Task.isCancelled { throw RenderError.cancelled }
            throw RenderError.writer(writer.error?.localizedDescription ?? "frame \(videoCursor.next) of \(frames) wouldn't go in")
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw RenderError.writer(writer.error?.localizedDescription ?? "it didn't finish") }
    }

    /// Feeds an input whenever it is ready, until `step` says there is no more; then marks it finished.
    static func feed(_ input: AVAssetWriterInput, on queue: DispatchQueue, cursor: Cursor, _ step: @escaping () -> Bool) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) {
                guard !cursor.done else { return }
                while input.isReadyForMoreMediaData {
                    if !step() {
                        cursor.done = true
                        input.markAsFinished()
                        cont.resume()
                        return
                    }
                }
            }
        }
    }

    /// 32-bit float stereo samples [start, start + count) as an audio sample buffer (interleaved, 48 kHz).
    static func sampleBuffer(_ sound: [[Float]], from start: Int, count n: Int) -> CMSampleBuffer? {
        var asbd = AudioStreamBasicDescription(mSampleRate: AudioMix.rate, mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: AudioFormatFlags(kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked),
                                               mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2,
                                               mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                             magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr, let format else { return nil }
        var interleaved = [Float](repeating: 0, count: n * 2)
        for i in 0..<n {
            interleaved[2 * i] = sound[0][start + i]
            interleaved[2 * i + 1] = sound[1][start + i]
        }
        let bytes = n * 8
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes, blockAllocator: kCFAllocatorDefault,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let copied = interleaved.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        }
        guard copied == noErr else { return nil }
        var sb: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                                                   sampleCount: n, presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: 48000),
                                                                   packetDescriptions: nil, sampleBufferOut: &sb) == noErr else { return nil }
        return sb
    }
}
