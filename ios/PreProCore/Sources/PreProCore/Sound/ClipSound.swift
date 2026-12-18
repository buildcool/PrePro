import Accelerate
import AVFoundation
import Foundation

/// A clip's own sound as the desktop hears it (analyze/asr.py energy_vad, invert; analyze/sound.py audio_report):
/// 16 kHz mono samples, where someone speaks, and the sound report (loudness, peak, noise floor, voice clarity,
/// clipping, mains hum, wind, the issues in words).
///
/// The desktop finds speech with the Silero model when it has it; the phone has no model runtime, so it finds speech
/// the way the desktop does without one: frames 15 dB above the quiet ones.
public enum ClipSound {
    public static let rate = 16000

    // MARK: reading

    /// The sound track of a video (or a sound file), 16 kHz mono, as the desktop's `ffmpeg -ac 1 -ar 16000` wav reads
    /// back: channels averaged, resampled, then stored as 16-bit and read as float (k / 32768). Empty when there is no
    /// sound track.
    public static func read(_ url: URL, maxSeconds: Double = 3600) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? AudioDecoderError.unreadable("the sound track") }
        var mono: [Float] = []
        var native = 0.0
        while let buffer = output.copyNextSampleBuffer() {
            guard let fmt = CMSampleBufferGetFormatDescription(buffer),
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee,
                  let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            native = asbd.mSampleRate
            let channels = max(1, Int(asbd.mChannelsPerFrame))
            let length = CMBlockBufferGetDataLength(block)             // copied out: a block buffer need not be contiguous
            let count = length / MemoryLayout<Float>.size
            var f = [Float](repeating: 0, count: count)
            let status = f.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 4, destination: $0.baseAddress!) }
            guard status == kCMBlockBufferNoErr else { continue }
            var i = 0
            while i + channels <= count {
                var s: Float = 0
                for c in 0..<channels { s += f[i + c] }
                mono.append(channels == 1 ? s : s / Float(channels))
                i += channels
            }
            if Double(mono.count) >= maxSeconds * native { break }
        }
        reader.cancelReading()
        guard !mono.isEmpty, native > 0 else { return [] }
        let y = abs(native - Double(rate)) < 0.5 ? mono : try AudioDecoder.resample(mono, from: native, to: Double(rate))
        return y.map { x in
            let q = (Double(x) * 32768).rounded(.toNearestOrEven)
            return Float(min(32767, max(-32768, q)) / 32768)
        }
    }

    // MARK: speech

    /// energy_vad: 20 ms frames more than 15 dB above the quietest tenth (and above −50 dBFS), runs of at least
    /// 0.12 s, gaps under 0.25 s closed.
    public static func speech(_ y: [Float], hop: Double = 0.02) -> [Interval] {
        let n = Int(hop * Double(rate))
        guard y.count >= n else { return [] }
        let frames = y.count / n
        var db = [Float](repeating: 0, count: frames)
        for f in 0..<frames {
            let sq = y[(f * n)..<((f + 1) * n)].map { $0 * $0 }
            db[f] = 20 * log10f((DSP.pairwiseSum(sq[...]) / Float(n)).squareRoot() + Float(1e-9))
        }
        let floor = DSP.percentile(db, 10)
        let thr = max(floor + 15, -50)
        var out: [Interval] = []
        var start: Int? = nil
        for (i, v) in db.enumerated() {
            let on = v > thr
            if on && start == nil {
                start = i
            } else if !on, let s = start {
                if Double(i - s) * hop >= 0.12 { out.append(Interval(t0: Double(s) * hop, t1: Double(i) * hop)) }
                start = nil
            }
        }
        if let s = start { out.append(Interval(t0: Double(s) * hop, t1: Double(frames) * hop)) }
        var merged: [Interval] = []
        for iv in out {
            if let last = merged.last, iv.t0 - last.t1 < 0.25 {
                merged[merged.count - 1].t1 = iv.t1
            } else {
                merged.append(iv)
            }
        }
        return merged
    }

    /// invert: the gaps between the intervals (at least `minLen` long) from 0 to `total`.
    public static func invert(_ intervals: [Interval], total: Double, minLen: Double = 0) -> [Interval] {
        var out: [Interval] = []
        var t = 0.0
        for iv in intervals.enumerated().sorted(by: { $0.element.t0 != $1.element.t0 ? $0.element.t0 < $1.element.t0 : $0.offset < $1.offset }).map(\.element) {
            if iv.t0 - t >= minLen && iv.t0 > t { out.append(Interval(t0: t, t1: iv.t0)) }
            t = max(t, iv.t1)
        }
        if total - t >= minLen && total > t { out.append(Interval(t0: t, t1: total)) }
        return out
    }

    // MARK: the report

    static func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-9)) }

    /// audio_report: loudness, peak, noise floor, voice clarity, clipping, hum and wind, and the issues in words.
    public static func report(_ y: [Float], speech: [Interval], music: Bool = false) -> AudioReport {
        let sr = rate
        var rep = AudioReport(lufs: nil, peakDb: nil, noiseFloorDb: nil, snrDb: nil, clippingRatio: 0, humHz: nil,
                              wind: 0, echo: 0, speechRatio: 0, issues: [])
        if y.count < sr / 10 { return rep }
        if Double(y.count) / Double(sr) >= 0.5, let l = Loudness.integrated([y], rate: Double(sr)), l.isFinite {
            rep.lufs = Py.round(l, 2)
        }
        var peak: Float = 0
        var clipped = 0
        for v in y {
            peak = max(peak, abs(v))
            if abs(v) > 0.985 { clipped += 1 }
        }
        rep.peakDb = Py.round(db(Double(peak)), 2)
        rep.clippingRatio = Py.round(Double(clipped) / Double(y.count), 5)
        let hop = Int(0.05 * Double(sr))
        let nf = y.count / hop
        var rms = [Float](repeating: 0, count: nf)
        for f in 0..<nf {
            let sq = y[(f * hop)..<((f + 1) * hop)].map { $0 * $0 }
            rms[f] = (DSP.pairwiseSum(sq[...]) / Float(hop)).squareRoot() + Float(1e-9)
        }
        var inSpeech = [Bool](repeating: false, count: nf)
        for i in 0..<nf {
            let t = Double(i) * 0.05
            for iv in speech where t >= iv.t0 && t < iv.t1 { inSpeech[i] = true }
        }
        let total = Double(y.count) / Double(sr)
        var said = 0.0
        for iv in speech { said += iv.dur }
        rep.speechRatio = Py.round(said / max(total, 1e-6), 3)
        let quietCount = inSpeech.filter { !$0 }.count
        let quiet = quietCount > 10 ? zip(rms, inSpeech).filter { !$0.1 }.map(\.0) : rms
        let floorDb = Py.round(db(Double(DSP.percentile(quiet, 20))), 2)
        rep.noiseFloorDb = floorDb
        let voiced = zip(rms, inSpeech).filter { $0.1 }.map(\.0)
        if voiced.count > 5 { rep.snrDb = Py.round(db(Double(DSP.median(voiced))) - floorDb, 2) }
        // hum: narrow peaks at 50/60 Hz (and harmonics) where nobody speaks; wind: how much of it is below 150 Hz
        var seg: [Float]
        if quietCount > 20 {
            seg = []
            seg.reserveCapacity(y.count)
            for (i, v) in y.enumerated() where !(i < nf * hop && inSpeech[i / hop]) { seg.append(v) }
        } else {
            seg = y
        }
        if seg.count > sr && !music {
            let m = min(seg.count, sr * 10)
            var x = [Double](repeating: 0, count: m)
            for i in 0..<m {
                let w = 0.5 + 0.5 * cos(Double.pi * Double(1 - m + 2 * i) / Double(m - 1))      // np.hanning
                x[i] = Double(seg[i]) * w
            }
            let spec = Spectrum.rfftMagnitude(x)
            let step = 1.0 / (Double(m) * (1.0 / Double(sr)))                              // np.fft.rfftfreq
            let freqs = (0..<spec.count).map { Double($0) * step }
            for base in [50.0, 60.0] {
                var bandMax = -Double.infinity
                var neigh: [Double] = []
                for (k, f) in freqs.enumerated() {
                    let inBand = f > base - 2 && f < base + 2
                    if inBand { bandMax = max(bandMax, spec[k]) } else if f > base - 15 && f < base + 15 { neigh.append(spec[k]) }
                }
                if bandMax > -Double.infinity && !neigh.isEmpty && bandMax > 8 * Py.median(neigh)
                    && db(bandMax / Double(seg.count)) > -80 {
                    rep.humHz = base
                }
            }
            let low = PhotoMeasures.pairwiseSum(zip(freqs, spec).filter { $0.0 > 20 && $0.0 < 150 }.map(\.1))
            let all = PhotoMeasures.pairwiseSum(zip(freqs, spec).filter { $0.0 > 20 }.map(\.1)) + 1e-9
            rep.wind = Py.round(low / all, 3)
        }
        var issues: [String] = []
        if floorDb > -42 && rep.speechRatio > 0.2 { issues.append("noisy background (\(Py.fixed(floorDb, 0)) dBFS floor)") }
        if let snr = rep.snrDb, snr < 15, rep.speechRatio > 0.2 { issues.append("voice not clear (SNR \(Py.fixed(snr, 0)) dB)") }
        if rep.clippingRatio > 0.001 { issues.append("clipping (\(Py.fixed(rep.clippingRatio * 100, 2))% samples)") }
        if let hum = rep.humHz { issues.append("\(Py.fixed(hum, 0)) Hz hum") }
        if rep.wind > 0.55 && rep.speechRatio > 0.2 { issues.append("possible wind/rumble") }
        rep.issues = issues
        return rep
    }
}

/// numpy's FFT for any length (Bluestein's chirp, on Accelerate's power-of-two FFT, in double).
enum Spectrum {
    /// |np.fft.rfft(x)|: n / 2 + 1 magnitudes.
    static func rfftMagnitude(_ x: [Double]) -> [Double] {
        let n = x.count
        guard n > 1 else { return x.map(abs) }
        var m = 1
        while m < 2 * n - 1 { m <<= 1 }
        let log2m = vDSP_Length(Int(log2(Double(m))))
        guard let setup = vDSP_create_fftsetupD(log2m, FFTRadix(kFFTRadix2)) else { return [] }
        defer { vDSP_destroy_fftsetupD(setup) }
        // the chirp w[k] = exp(-iπ k² / n), with k² taken mod 2n so the angle stays exact for long inputs
        var wr = [Double](repeating: 0, count: n), wi = wr
        for k in 0..<n {
            let a = Double.pi * Double((k * k) % (2 * n)) / Double(n)
            wr[k] = cos(a)
            wi[k] = -sin(a)
        }
        var ar = [Double](repeating: 0, count: m), ai = ar, br = ar, bi = ar
        for k in 0..<n {
            ar[k] = x[k] * wr[k]
            ai[k] = x[k] * wi[k]
            br[k] = wr[k]
            bi[k] = -wi[k]
            if k > 0 {
                br[m - k] = wr[k]
                bi[m - k] = -wi[k]
            }
        }
        func fft(_ re: inout [Double], _ im: inout [Double], _ dir: FFTDirection) {
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var s = DSPDoubleSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    vDSP_fft_zipD(setup, &s, 1, log2m, dir)
                }
            }
        }
        fft(&ar, &ai, FFTDirection(FFT_FORWARD))
        fft(&br, &bi, FFTDirection(FFT_FORWARD))
        for k in 0..<m {
            let r = ar[k] * br[k] - ai[k] * bi[k], i = ar[k] * bi[k] + ai[k] * br[k]
            ar[k] = r
            ai[k] = i
        }
        fft(&ar, &ai, FFTDirection(FFT_INVERSE))
        let scale = 1.0 / Double(m)
        return (0...(n / 2)).map { k in
            let cr = ar[k] * scale, ci = ai[k] * scale
            let re = cr * wr[k] - ci * wi[k], im = cr * wi[k] + ci * wr[k]
            return (re * re + im * im).squareRoot()
        }
    }
}
