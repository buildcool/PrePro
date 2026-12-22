import AVFoundation
import Foundation

/// The reel's sound — the desktop's export/render.py `mix_audio`: every audio item decoded at 48 kHz stereo from its
/// file, faded in and out, at its gain and along its level envelope (dB, straight lines between points), laid at its
/// place on the timeline; then brought to −14 LUFS under a −1 dBTP ceiling (Loudness.master). Checked against the
/// desktop's mix of the same song (Golden/render/mix.json).
public enum AudioMix {
    public static let rate = 48000.0

    /// [start, start + duration) of a sound file as 48 kHz stereo float — what ffmpeg hands the desktop's mix
    /// (`-ss start -t duration -ac 2 -ar 48000`). A mono file plays on both sides, as ffmpeg spreads it (`upmix`).
    public static func decode(_ url: URL, start: Double, duration: Double) throws -> [[Float]] {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            return try decodeTrack(url, start: start, duration: duration)     // a video's sound (.MOV, .mp4)
        }
        let format = file.processingFormat                     // float32, one buffer per channel
        let src = format.sampleRate
        let first = min(file.length, AVAudioFramePosition((max(0, start) * src).rounded(.down)))
        let last = min(file.length, AVAudioFramePosition(((max(0, start) + duration) * src).rounded(.up)) + 1)
        let want = Int((duration * rate).rounded())
        let count = Int(format.channelCount)
        var chans = [[Float]](repeating: [], count: min(2, max(1, count)))
        if last > first, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536) {
            file.framePosition = first
            while file.framePosition < last {            // a read may return less than asked: keep reading
                let ask = AVAudioFrameCount(min(Int64(65536), last - file.framePosition))
                do {
                    try file.read(into: buffer, frameCount: ask)
                } catch {
                    break
                }
                let n = Int(buffer.frameLength)
                guard n > 0, let data = buffer.floatChannelData else { break }
                for c in 0..<chans.count { chans[c].append(contentsOf: UnsafeBufferPointer(start: data[c], count: n)) }
            }
        }
        if abs(src - rate) >= 0.5 {
            chans = try chans.map { try AudioDecoder.resample($0, from: src, to: rate) }
        }
        if chans.count == 1 { chans = Self.upmix(chans[0]) }
        return chans.map { (ch: [Float]) -> [Float] in
            if ch.count >= want { return Array(ch.prefix(want)) }
            return ch + [Float](repeating: 0, count: want - ch.count)
        }
    }

    /// The sound track of a video, [start, start + duration) as 48 kHz stereo float: read whole by AVAssetReader at the
    /// file's own rate, cut to the sample by the buffers' own times, then resampled — as ffmpeg cuts with `-ss` and
    /// then resamples. A clip with no sound gives silence.
    /// Mono to stereo as ffmpeg's resampler does it (`-ac 2`): the centre goes to each side at −3 dB (√½), so a mono
    /// clip under a song sits where it does on the desktop.
    static func upmix(_ mono: [Float]) -> [[Float]] {
        let side = mono.map { $0 * Float(0.5.squareRoot()) }
        return [side, side]
    }

    static func decodeTrack(_ url: URL, start: Double, duration: Double) throws -> [[Float]] {
        let want = Int((duration * rate).rounded())
        let silence = [[Float]](repeating: [Float](repeating: 0, count: want), count: 2)
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first else { return silence }
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw AudioDecoderError.unreadable(error.localizedDescription)
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw AudioDecoderError.unreadable(reader.error?.localizedDescription ?? "the sound track") }
        defer { reader.cancelReading() }
        var native = 0.0, channels = 1
        var chans: [[Float]] = []
        var started = false, pos = 0, from = 0, upto = Int.max      // sample counts from the first buffer's own time
        while let sb = output.copyNextSampleBuffer() {
            guard let fmt = CMSampleBufferGetFormatDescription(sb),
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee,
                  let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            if !started {
                started = true
                native = asbd.mSampleRate
                channels = max(1, Int(asbd.mChannelsPerFrame))
                chans = [[Float]](repeating: [], count: min(2, channels))
                let t0 = Int((CMSampleBufferGetPresentationTimeStamp(sb).seconds * native).rounded())
                from = Int((max(0, start) * native).rounded()) - t0
                upto = from + Int((duration * native).rounded(.up)) + 1
                if from < 0 {                                           // asked for sound from before the track starts
                    for c in 0..<chans.count { chans[c] = [Float](repeating: 0, count: -from) }
                }
            }
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            var f = [Float](repeating: 0, count: count)
            let status = f.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 4, destination: $0.baseAddress!) }
            guard status == kCMBlockBufferNoErr else { continue }
            let frames = count / channels
            for i in 0..<frames where pos + i >= from && pos + i < upto {
                for c in 0..<chans.count { chans[c].append(f[i * channels + c]) }
            }
            pos += frames
            if pos >= upto { break }
        }
        guard native > 0, !chans.isEmpty, !chans[0].isEmpty else { return silence }
        if abs(native - rate) >= 0.5 { chans = try chans.map { try AudioDecoder.resample($0, from: native, to: rate) } }
        if chans.count == 1 { chans = Self.upmix(chans[0]) }
        return chans.map { (ch: [Float]) -> [Float] in
            if ch.count >= want { return Array(ch.prefix(want)) }
            return ch + [Float](repeating: 0, count: want - ch.count)
        }
    }

    /// `_fades`: straight ramps over the first `fadeIn` and the last `fadeOut` seconds.
    static func fade(_ y: inout [Float], fadeIn: Double, fadeOut: Double) {
        let n = y.count
        let a = min(n, Int(fadeIn * rate)), b = min(n, Int(fadeOut * rate))
        if a > 1 { for i in 0..<a { y[i] *= Float(Double(i) / Double(a - 1)) } }
        if b > 1 { for i in 0..<b { y[n - b + i] *= Float(1.0 + Double(i) * (-1.0 / Double(b - 1))) } }
    }

    /// numpy.interp: straight lines between the points, held flat beyond both ends.
    static func interp(_ x: Double, _ xs: [Double], _ ys: [Double]) -> Double {
        guard let x0 = xs.first, let x1 = xs.last else { return 0 }
        if x <= x0 { return ys[0] }
        if x >= x1 { return ys[ys.count - 1] }
        var k = 1
        while k < xs.count - 1 && xs[k] < x { k += 1 }
        let f = (x - xs[k - 1]) / (xs[k] - xs[k - 1])
        return ys[k - 1] + (ys[k] - ys[k - 1]) * f
    }

    /// The timeline's raw mix (before loudness): music on A2, everything else as it comes. `file(assetId)` is where an
    /// asset's sound is on this phone; items with no file (or built-in effects, not on the phone yet) are left out.
    public static func mix(_ tl: Timeline, music: Bool = true, file: (String) -> URL?) throws -> [[Float]] {
        let total = tl.duration + 0.25
        let length = Int(total * rate)
        var out = [[Float]](repeating: [Float](repeating: 0, count: length + Int(rate)), count: 2)
        for it in tl.items where it.kind == "audio" && (music || it.track != "A2") && !it.note.hasPrefix("builtin:") {
            guard let id = it.assetId, let url = file(id) else { continue }
            var y = try decode(url, start: it.srcIn, duration: it.srcOut - it.srcIn)
            guard let n = y.first?.count, n > 0 else { continue }
            for c in 0..<2 { fade(&y[c], fadeIn: it.fadeIn, fadeOut: it.fadeOut) }
            var g = [Float](repeating: Float(pow(10.0, it.gainDb / 20)), count: n)
            if !it.envelope.isEmpty {
                let ex = it.envelope.map { $0[0] }, ey = it.envelope.map { $0[1] }
                for i in 0..<n { g[i] *= Float(pow(10.0, interp(it.recIn + Double(i) / rate, ex, ey) / 20)) }
            }
            let s0 = Int(it.recIn * rate)
            let e = min(out[0].count, s0 + n)
            guard e > s0 else { continue }
            for c in 0..<2 {
                for i in s0..<e { out[c][i] += y[c][i - s0] * g[i - s0] }
            }
        }
        return out.map { Array($0.prefix(length)) }
    }

    /// The finished sound of a timeline: mixed, at −14 LUFS, limited at −1 dBTP.
    public static func render(_ tl: Timeline, music: Bool = true, file: (String) -> URL?) throws -> Loudness.Mastered {
        Loudness.master(try mix(tl, music: music, file: file), rate: rate)
    }
}
