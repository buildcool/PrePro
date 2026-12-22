import AVFoundation
import CoreImage
import CoreVideo
import Foundation

/// One video piece of the reel, frame by frame, as the desktop's `_segment` cuts it: the clip is read once, in order,
/// from just before `src_in`, and each of the piece's frames shows the clip frame ffmpeg would show (VideoFrame.Picker),
/// with the piece time ffmpeg's crop sees. Asking for an earlier frame than the last starts the clip again (the preview
/// scrubbing back); past the clip's end the last frame holds.
public final class VideoStream: @unchecked Sendable {
    public struct Frame {
        public let buffer: CVPixelBuffer
        public let time: Double                 // piece time of this clip frame, in seconds
    }

    let source: VideoFrames.Source
    let picker: VideoFrame.Picker
    let srcIn: Double
    let count: Int
    let format: OSType
    var reader: AVAssetReader?
    var output: AVAssetReaderTrackOutput?
    var first: Int64?
    var current: (buffer: CVPixelBuffer, time: Int64)?
    var ahead: (buffer: CVPixelBuffer, time: Int64)?
    var ended = false
    var position = -1

    /// `format`: the decoder's own 4:2:0, for drawing (turned into colour by `upright`, with the clip's matrix) and for
    /// the tests that read a frame's brightness from it.
    init(_ source: VideoFrames.Source, srcIn: Double, speed: Double, count: Int, fps: Double,
         format: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
        self.source = source
        picker = VideoFrame.Picker(scale: Int64(source.scale), srcIn: srcIn, speed: speed, fps: fps)
        self.srcIn = srcIn
        self.count = count
        self.format = format
    }

    deinit { reader?.cancelReading() }

    func restart() throws {
        reader?.cancelReading()
        let r: AVAssetReader
        do {
            r = try AVAssetReader(asset: source.asset)
        } catch {
            throw VideoFramesError.unreadable(error.localizedDescription)
        }
        let out = AVAssetReaderTrackOutput(track: source.track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: format])
        out.alwaysCopiesSampleData = false
        r.add(out)
        // from a little before src_in: the reader starts on the frame shown then, and frames before it are dropped here
        let from = max(0, srcIn - 0.5)
        if from > 0 { r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600000), duration: .positiveInfinity) }
        guard r.startReading() else { throw VideoFramesError.unreadable(r.error?.localizedDescription ?? "the decoder wouldn't start") }
        reader = r
        output = out
        first = nil
        current = nil
        ahead = nil
        ended = false
        position = -1
    }

    /// The next clip frame at or after `-ss`, with its time in the clip's ticks.
    func read() -> (buffer: CVPixelBuffer, ticks: Int64)? {
        guard !ended, let out = output else { return nil }
        while let sb = out.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sb) else { continue }
            let ticks = CMTimeConvertScale(CMSampleBufferGetPresentationTimeStamp(sb), timescale: picker.scale.int32, method: .roundHalfAwayFromZero).value
            if first == nil && !picker.keeps(ticks) { continue }
            return (buffer, ticks)
        }
        ended = true
        return nil
    }

    /// Frame `j` of the piece (0-based).
    public func frame(_ j: Int) throws -> Frame? {
        if reader == nil || j < position { try restart() }
        if current == nil {
            guard let f = read() else { return nil }
            first = f.ticks
            current = (f.buffer, 0)
        }
        while true {
            if ahead == nil, let f = read() { ahead = (f.buffer, picker.time(f.ticks, first: first ?? f.ticks)) }
            guard let a = ahead, picker.slot(a.time) <= Int64(j) else { break }
            current = a
            ahead = nil
        }
        position = j
        guard let c = current else { return nil }
        return Frame(buffer: c.buffer, time: Double(c.time) / Double(picker.scale))
    }

    // MARK: - the frame upright, for drawing

    static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])

    /// A frame turned upright (the clip's rotation), as an sRGB image: the clip's colours as they are, so the reel keeps
    /// its look. A clip with no colour tag is read as BT.709, the matrix the export writes: its brightness then comes
    /// through unchanged, as ffmpeg (which crops and scales the YUV itself) keeps it.
    func upright(_ buffer: CVPixelBuffer) -> CGImage? {
        if source.untagged, CVPixelBufferGetPlaneCount(buffer) > 0 {
            CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        }
        var ci = CIImage(cvPixelBuffer: buffer)
        if source.rotation != 0, let o = CGImagePropertyOrientation(rawValue: [1, 6, 3, 8][source.rotation]) { ci = ci.oriented(o) }
        let e = ci.extent
        return Self.context.createCGImage(ci, from: e, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}

private extension Int64 {
    var int32: Int32 { Int32(clamping: self) }
}

extension VideoFrame {
    /// Draws `window` of a clip frame (upright, its shown size) over a whole `W`×`H` frame in `ctx` (Core Graphics' own
    /// coordinates, y up): the window's edges on the frame's edges, as ffmpeg's crop then scale puts them.
    public static func draw(_ image: CGImage, window w: Window, in ctx: CGContext, W: Int, H: Int) {
        let sx = Double(W) / w.w, sy = Double(H) / w.h
        let width = Double(image.width) * sx, height = Double(image.height) * sy
        let left = -w.x * sx, top = -w.y * sy
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: left, y: Double(H) - (top + height), width: width, height: height))
        ctx.restoreGState()
    }
}
