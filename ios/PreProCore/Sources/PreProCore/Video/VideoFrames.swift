import AVFoundation
import CoreVideo
import Foundation

public enum VideoFramesError: Error, CustomStringConvertible {
    case unreadable(String)

    public var description: String {
        switch self {
        case .unreadable(let why): return "couldn't read the video: \(why)"
        }
    }
}

/// A clip's frames as the desktop's analysis sees them (media/proxy.py `iter_frames`: ffmpeg's `fps=4,scale=320:-2:flags=area`
/// to RGB). The phone reads the decoder's own Y and CbCr planes, which are the same as ffmpeg's (H.264 and HEVC decode
/// bit-exactly), never a colour-managed picture; takes for each quarter second the frame ffmpeg's fps filter takes (the
/// last before the slot's middle); shrinks it by area; and converts it with BT.601 limited range as swscale does it,
/// chroma shared by two pixels across and none averaged down. Pixels land within a level or two of the desktop's.
public enum VideoFrames {
    public struct Clip: Sendable {
        public var frames: [VideoAnalysis.Frame]
        public var duration: Double
        public var fps: Double
        /// The picture's size as shown (rotation applied).
        public var width: Int
        public var height: Int
    }

    /// Reads a clip and runs the desktop's analysis on it: shots, moves, flags, peaks, best windows, keyframe hashes.
    public static func analyse(_ url: URL, assetId: String,
                               faces: ((PhotoPixels, Double) -> [FaceBox])? = nil) async throws -> VideoAnalysis.Result {
        let source = try await Source(url)
        let clip = try source.frames()
        return VideoAnalysis.analyse(assetId: assetId, frames: clip.frames, duration: clip.duration, faces: faces,
                                     frameAt: { t in try? source.frame(at: t, width: 480) })
    }

    /// The analysis frames: 4 a second, 320 px wide.
    public static func read(_ url: URL, fps: Double = VideoAnalysis.fps, width: Int = VideoAnalysis.width) async throws -> Clip {
        try await Source(url).frames(fps: fps, width: width)
    }

    /// An opened clip: its video track and how it is shown.
    final class Source: @unchecked Sendable {
        let asset: AVURLAsset
        let track: AVAssetTrack
        let duration: Double
        let fps: Double
        let rotation: Int                                       // quarter turns clockwise to show it upright
        let stored: (w: Int, h: Int)
        let scale: Int32                                        // the track's ticks a second (ffmpeg's time base)
        /// The clip says nothing of its colours (no YCbCr matrix tag). ffmpeg keeps such a clip's brightness as it is;
        /// Apple's decoder guesses BT.601 for standard definition, which shifts the brightness of saturated colours.
        let untagged: Bool

        init(_ url: URL) async throws {
            asset = AVURLAsset(url: url)
            do {
                guard let t = try await asset.loadTracks(withMediaType: .video).first else {
                    throw VideoFramesError.unreadable("\(url.lastPathComponent) has no picture")
                }
                track = t
                let (size, transform, rate, ticks) = try await t.load(.naturalSize, .preferredTransform, .nominalFrameRate, .naturalTimeScale)
                scale = ticks
                let formats = try await t.load(.formatDescriptions)
                untagged = formats.first.map { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) == nil } ?? true
                duration = try await asset.load(.duration).seconds
                fps = Double(rate)
                stored = (Int(size.width.rounded()), Int(size.height.rounded()))
                let angle = atan2(Double(transform.b), Double(transform.a)) * 180 / .pi
                rotation = ((Int((angle / 90).rounded()) % 4) + 4) % 4
            } catch let e as VideoFramesError {
                throw e
            } catch {
                throw VideoFramesError.unreadable(error.localizedDescription)
            }
        }

        var shown: (w: Int, h: Int) { rotation % 2 == 1 ? (stored.h, stored.w) : stored }

        func reader(from t: Double = 0) throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
            let reader: AVAssetReader
            do {
                reader = try AVAssetReader(asset: asset)
            } catch {
                throw VideoFramesError.unreadable(error.localizedDescription)
            }
            let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            out.alwaysCopiesSampleData = false
            reader.add(out)
            if t > 0 { reader.timeRange = CMTimeRange(start: CMTime(seconds: t, preferredTimescale: 600000), duration: .positiveInfinity) }
            guard reader.startReading() else {
                throw VideoFramesError.unreadable(reader.error?.localizedDescription ?? "the decoder wouldn't start")
            }
            return (reader, out)
        }

        /// The analysis height for a width, even (iter_frames: int(round(width × h / w / 2) × 2)).
        func height(for width: Int) -> Int {
            let s = shown
            return max(2, Int((Double(width) * Double(s.h) / Double(s.w) / 2).rounded(.toNearestOrEven)) * 2)
        }

        func frames(fps: Double = VideoAnalysis.fps, width: Int = VideoAnalysis.width) throws -> Clip {
            let h = height(for: width)
            var slots = 0
            while Double(slots) / fps < duration { slots += 1 }
            let (reader, out) = try self.reader()
            var frames: [VideoAnalysis.Frame] = []
            var prev: (buffer: CVPixelBuffer, t: Double)? = nil
            var first: Double? = nil
            func emit(_ p: (buffer: CVPixelBuffer, t: Double)) {
                let k = frames.count
                frames.append(VideoAnalysis.Frame(t: Double(k) / fps, source: p.t, rgb: picture(p.buffer, width, h)))
            }
            while frames.count < slots, let sb = out.copyNextSampleBuffer() {
                guard let buffer = CMSampleBufferGetImageBuffer(sb) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sb)
                let start = first ?? pts.seconds
                first = start
                let t = pts.seconds - start
                // ffmpeg's fps filter (round=near): a frame belongs to slot round(t × fps); each slot takes the last of its
                // frames, or repeats the one before when it has none
                while let p = prev, frames.count < slots, t * fps >= Double(frames.count) + 0.5 { emit(p) }
                prev = (buffer, t)
            }
            if reader.status == .failed && frames.isEmpty {
                throw VideoFramesError.unreadable(reader.error?.localizedDescription ?? "decoding failed")
            }
            while let p = prev, frames.count < slots { emit(p) }
            reader.cancelReading()
            return Clip(frames: frames, duration: duration, fps: self.fps, width: width, height: h)
        }

        /// The first frame at or after `t`, `width` wide (the keyframe the desktop grabs with `ffmpeg -ss t`).
        func frame(at t: Double, width: Int) throws -> PhotoPixels? {
            let (reader, out) = try self.reader(from: max(0, t - 1))
            defer { reader.cancelReading() }
            var last: CVPixelBuffer? = nil
            while let sb = out.copyNextSampleBuffer() {
                guard let buffer = CMSampleBufferGetImageBuffer(sb) else { continue }
                last = buffer
                if CMSampleBufferGetPresentationTimeStamp(sb).seconds >= t - 1e-6 { break }
            }
            return last.map { picture($0, width, height(for: width)) }
        }

        /// One decoded picture as the desktop's RGB, `w`×`h` as shown.
        func picture(_ buffer: CVPixelBuffer, _ w: Int, _ h: Int) -> PhotoPixels {
            let (tw, th) = rotation % 2 == 1 ? (h, w) : (w, h)           // the size before turning it upright
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            // the picture as stored, not as coded: H.264 codes in 16-px blocks (360 wide is coded 368) and the decoder may
            // hand back the extra columns, which hold whatever the encoder left there and change from frame to frame
            let W = min(CVPixelBufferGetWidthOfPlane(buffer, 0), stored.w), H = min(CVPixelBufferGetHeightOfPlane(buffer, 0), stored.h)
            let cw = min(CVPixelBufferGetWidthOfPlane(buffer, 1), (stored.w + 1) / 2)
            let ch = min(CVPixelBufferGetHeightOfPlane(buffer, 1), (stored.h + 1) / 2)
            var Y = [Double](repeating: 0, count: W * H), U = [Double](repeating: 0, count: cw * ch), V = U
            if let p = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?.assumingMemoryBound(to: UInt8.self) {
                let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
                for y in 0..<H { for x in 0..<W { Y[y * W + x] = Double(p[y * stride + x]) } }
            }
            if let p = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)?.assumingMemoryBound(to: UInt8.self) {
                let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
                for y in 0..<ch {
                    for x in 0..<cw {
                        U[y * cw + x] = Double(p[y * stride + 2 * x])
                        V[y * cw + x] = Double(p[y * stride + 2 * x + 1])
                    }
                }
            }
            let rgb = VideoFrames.rgb(y: Area.resize(Y, W, H, tw, th), u: Area.resize(U, cw, ch, (tw + 1) / 2, th),
                                      v: Area.resize(V, cw, ch, (tw + 1) / 2, th), width: tw, height: th)
            return rotation == 0 ? rgb : Pillow.upright(rgb, orientation: [1, 6, 3, 8][rotation])
        }
    }

    /// swscale's BT.601 limited-range conversion as it lands (fitted on the desktop's frames: luma and chroma rounded
    /// after shrinking, luma 1.5 levels darker than the textbook formula, chroma shared by two pixels across).
    static func rgb(y: [Double], u: [Double], v: [Double], width w: Int, height h: Int) -> PhotoPixels {
        let cw = (w + 1) / 2
        var px = [UInt8](repeating: 0, count: w * h * 3)
        func clip(_ x: Double) -> UInt8 { UInt8(min(255, max(0, (x + 0.5).rounded(.down)))) }
        for row in 0..<h {
            for x in 0..<w {
                let yy = (y[row * w + x] + 0.5).rounded(.down)
                let uu = (u[row * cw + x / 2] + 0.5).rounded(.down), vv = (v[row * cw + x / 2] + 0.5).rounded(.down)
                let yl = (yy - 16) * 255 / 219 - 1.5
                let cb = (uu - 128) * 255 / 224, cr = (vv - 128) * 255 / 224
                let o = (row * w + x) * 3
                px[o] = clip(yl + 1.402 * cr)
                px[o + 1] = clip(yl - 0.344136 * cb - 0.714136 * cr)
                px[o + 2] = clip(yl + 1.772 * cb)
            }
        }
        return PhotoPixels(width: w, height: h, channels: 3, pixels: px)
    }
}

/// swscale's `area` resampling of a plane. Shrinking, each output cell averages the input it covers, partial pixels by
/// their share. Stretching (a vertical clip's colour rows: 320 to 568), it is linear between the two nearest input
/// pixels, centred and held at the edges: measured on ffmpeg, a box there put sharp colour edges up to 19 levels out.
enum Area {
    static func taps(_ nIn: Int, _ nOut: Int) -> [[(Int, Double)]] {
        if nIn < nOut {
            return (0..<nOut).map { d in
                let x = min(max((Double(d) + 0.5) * Double(nIn) / Double(nOut) - 0.5, 0), Double(nIn - 1))
                let i = min(Int(x), max(nIn - 2, 0)), f = x - Double(i)
                return nIn == 1 ? [(0, 1.0)] : [(i, 1 - f), (i + 1, f)]
            }
        }
        let s = Double(nIn) / Double(nOut)
        return (0..<nOut).map { d in
            let a = Double(d) * s, b = Double(d + 1) * s
            var row: [(Int, Double)] = []
            var i = Int(a.rounded(.down))
            while Double(i) < b - 1e-12 && i < nIn {
                let w = min(b, Double(i + 1)) - max(a, Double(i))
                if w > 1e-12 { row.append((i, w / s)) }
                i += 1
            }
            return row
        }
    }

    static func resize(_ p: [Double], _ W: Int, _ H: Int, _ W2: Int, _ H2: Int) -> [Double] {
        if W == W2 && H == H2 { return p }
        let tx = taps(W, W2), ty = taps(H, H2)
        var rows = [Double](repeating: 0, count: H * W2)
        for y in 0..<H {
            for (d, row) in tx.enumerated() {
                var s = 0.0
                for (i, w) in row { s += p[y * W + i] * w }
                rows[y * W2 + d] = s
            }
        }
        var out = [Double](repeating: 0, count: H2 * W2)
        for (d, row) in ty.enumerated() {
            for x in 0..<W2 {
                var s = 0.0
                for (i, w) in row { s += rows[i * W2 + x] * w }
                out[d * W2 + x] = s
            }
        }
        return out
    }
}
