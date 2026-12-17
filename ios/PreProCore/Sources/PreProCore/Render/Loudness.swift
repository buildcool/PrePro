import Foundation

/// How loud a mix is, and how it is brought to the platforms' level without clipping — the desktop's
/// export/render.py (`mix_audio`'s loudness loop, `_limit`, `_true_peak`) with what it stands on ported as it runs:
/// pyloudnorm's BS.1770-4 integrated loudness (K-weighting biquads, 400 ms blocks, the −70 LUFS and −10 LU gates),
/// scipy's lfilter, resample_poly's 4× Kaiser FIR, and ndimage's max/min filters.
public enum Loudness {
    struct Biquad {
        let b: [Double]
        let a: [Double]
    }

    /// pyloudnorm's K-weighting at `rate`: a 4 dB high shelf at 1.5 kHz, then a 38 Hz high pass (RBJ cookbook biquads).
    static func kWeighting(rate: Double) -> [Biquad] {
        let A = pow(10.0, 4.0 / 40.0)
        var w0 = 2.0 * Double.pi * (1500.0 / rate)
        var alpha = sin(w0) / (2.0 * (1.0 / 2.0.squareRoot()))
        let sa = A.squareRoot()
        let b0 = A * ((A + 1) + (A - 1) * cos(w0) + 2 * sa * alpha)
        let b1 = -2 * A * ((A - 1) + (A + 1) * cos(w0))
        let b2 = A * ((A + 1) + (A - 1) * cos(w0) - 2 * sa * alpha)
        let a0 = (A + 1) - (A - 1) * cos(w0) + 2 * sa * alpha
        let a1 = 2 * ((A - 1) - (A + 1) * cos(w0))
        let a2 = (A + 1) - (A - 1) * cos(w0) - 2 * sa * alpha
        let shelf = Biquad(b: [b0 / a0, b1 / a0, b2 / a0], a: [1, a1 / a0, a2 / a0])
        w0 = 2.0 * Double.pi * (38.0 / rate)
        alpha = sin(w0) / (2.0 * 0.5)
        let h0 = 1 + alpha
        let pass = Biquad(b: [(1 + cos(w0)) / 2 / h0, -(1 + cos(w0)) / h0, (1 + cos(w0)) / 2 / h0], a: [1, -2 * cos(w0) / h0, (1 - alpha) / h0])
        return [shelf, pass]
    }

    /// scipy.signal.lfilter for a biquad (direct form II transposed, starting at rest).
    static func lfilter(_ f: Biquad, _ x: [Double]) -> [Double] {
        var y = [Double](repeating: 0, count: x.count)
        var z1 = 0.0, z2 = 0.0
        let b0 = f.b[0], b1 = f.b[1], b2 = f.b[2], a1 = f.a[1], a2 = f.a[2]
        for i in 0..<x.count {
            let v = x[i]
            let out = b0 * v + z1
            z1 = b1 * v - a1 * out + z2
            z2 = b2 * v - a2 * out
            y[i] = out
        }
        return y
    }

    /// pyloudnorm's `Meter(rate).integrated_loudness` of a stereo signal (nil when it is silence).
    public static func integrated(_ channels: [[Float]], rate: Double) -> Double? {
        guard let n = channels.first?.count, n > 0 else { return nil }
        let filters = kWeighting(rate: rate)
        let weighted = channels.map { (ch: [Float]) -> [Double] in filters.reduce(ch.map { Double($0) }) { lfilter($1, $0) } }
        let tg = 0.4, step = 0.25
        let T = Double(n) / rate
        let blocks = Int(((T - tg) / (tg * step)).rounded(.toNearestOrEven)) + 1
        guard blocks > 0 else { return nil }
        var z = [[Double]](repeating: [Double](repeating: 0, count: blocks), count: weighted.count)
        for (i, x) in weighted.enumerated() {
            for j in 0..<blocks {
                let l = Int(tg * (Double(j) * step) * rate), u = min(n, Int(tg * (Double(j) * step + 1) * rate))
                var s = 0.0
                if l < u { for k in l..<u { s += x[k] * x[k] } }
                z[i][j] = (1.0 / (tg * rate)) * s
            }
        }
        let gains = [1.0, 1.0, 1.0, 1.41, 1.41]
        func level(_ j: Int) -> Double { -0.691 + 10 * log10((0..<z.count).reduce(0.0) { $0 + gains[$1] * z[$1][j] }) }
        let l = (0..<blocks).map(level)
        func mean(_ js: [Int]) -> [Double] { (0..<z.count).map { i in js.isEmpty ? .nan : js.reduce(0.0) { $0 + z[i][$1] } / Double(js.count) } }
        let above = (0..<blocks).filter { l[$0] >= -70 }
        let rel = -0.691 + 10 * log10((0..<z.count).reduce(0.0) { $0 + gains[$1] * mean(above)[$1] }) - 10
        let gated = (0..<blocks).filter { l[$0] > rel && l[$0] > -70 }
        let avg = mean(gated).map { $0.isNaN ? 0 : $0 }
        let lufs = -0.691 + 10 * log10((0..<z.count).reduce(0.0) { $0 + gains[$1] * avg[$1] })
        return lufs.isFinite ? lufs : nil
    }

    // MARK: - 4× oversampling (scipy.signal.resample_poly(x, 4, 1))

    /// The modified Bessel function I0 (its power series: plenty for a Kaiser β of 5).
    static func besselI0(_ x: Double) -> Double {
        var sum = 1.0, term = 1.0
        for k in 1..<60 {
            term *= (x / 2) / Double(k)
            sum += term * term
            if term * term < 1e-18 * sum { break }
        }
        return sum
    }

    /// resample_poly's filter for 4× up: firwin(81, 0.25, window=("kaiser", 5.0)) × 4.
    static let up4: [Double] = {
        let taps = 81, alpha = 40.0, cutoff = 0.25, beta = 5.0
        var h = (0..<taps).map { i -> Double in
            let m = Double(i) - alpha
            let x = cutoff * m
            return cutoff * (x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x))
        }
        for i in 0..<taps {
            let r = (Double(i) - alpha) / alpha
            h[i] *= besselI0(beta * (1 - r * r).squareRoot()) / besselI0(beta)
        }
        let s = h.reduce(0, +)
        return h.map { $0 / s * 4 }
    }()

    /// Calls `body(m, r, v)` with every oversampled value of `x`: v is resample_poly's output at 4m + r.
    static func oversampled(_ x: [Float], _ body: (Int, Int, Double) -> Void) {
        let n = x.count
        up4.withUnsafeBufferPointer { h in
            x.withUnsafeBufferPointer { p in
                for m in 0..<n {
                    for r in 0..<4 {
                        // taps r, r+4, … ≤ 80 meet the samples m+10, m+9, …; only those inside the signal count
                        let taps = r == 0 ? 21 : 20
                        let q0 = max(0, m + 10 - (n - 1)), q1 = min(taps - 1, m + 10)
                        var v = 0.0
                        if q0 <= q1 {
                            for q in q0...q1 { v += h[r + 4 * q] * Double(p[m + 10 - q]) }
                        }
                        body(m, r, v)
                    }
                }
            }
        }
    }

    /// `_true_peak`: the highest value between the samples too (4× oversampled), linear.
    public static func truePeak(_ channels: [[Float]], rate: Double) -> Double {
        var top = 0.0
        for ch in channels {
            let seg: [Float]
            if Double(ch.count) < rate * 120 {
                seg = ch
            } else {
                let step = max(1, ch.count / Int(rate * 120))
                seg = stride(from: 0, to: ch.count, by: step).map { ch[$0] }
            }
            oversampled(seg) { _, _, v in top = max(top, abs(v)) }
        }
        return top
    }

    /// `_limit`: a look-ahead true-peak limiter — peaks measured between the samples too, the gain dipping over a 2 ms
    /// ramp instead of a step, recovering over 80 ms.
    public static func limit(_ channels: [[Float]], ceiling: Double, rate: Double) -> [[Float]] {
        guard let n = channels.first?.count, n > 0 else { return channels }
        let c = ceiling * 0.97
        var peak = [Double](repeating: 0, count: n)
        for ch in channels {
            for i in 0..<n { peak[i] = max(peak[i], Double(abs(ch[i]))) }
            oversampled(ch) { m, _, v in peak[m] = max(peak[m], abs(v)) }
        }
        guard (peak.max() ?? 0) > c else { return channels }
        let look = Int(0.002 * rate)
        let env = slide(peak, half: look, keep: >)
        let gain = slide(env.map { min(1.0, c / max($0, 1e-9)) }, half: look, keep: <)
        // np.convolve(gain, ones(2·look+1)/(2·look+1), "same"): a centred mean, zeros beyond the ends
        let width = 2 * look + 1
        var prefix = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { prefix[i + 1] = prefix[i] + gain[i] }
        var g = (0..<n).map { i -> Double in (prefix[min(n, i + look + 1)] - prefix[max(0, i - look)]) / Double(width) }
        let rel = exp(-1.0 / (0.08 * rate))
        for i in 1..<max(1, n) where g[i] > g[i - 1] { g[i] = g[i - 1] * rel + g[i] * (1 - rel) }
        return channels.map { ch in (0..<n).map { Float(Double(ch[$0]) * g[$0]) } }
    }

    /// scipy.ndimage maximum/minimum_filter1d (size 2·half+1, centred, "reflect" edges) with a sliding window.
    static func slide(_ x: [Double], half: Int, keep better: (Double, Double) -> Bool) -> [Double] {
        let n = x.count
        func at(_ i: Int) -> Double {                       // reflect: … b a | a b … y z | z y …
            var j = i
            while j < 0 || j >= n { j = j < 0 ? -j - 1 : 2 * n - j - 1 }
            return x[j]
        }
        var out = [Double](repeating: 0, count: n)
        var dq = [Int]()                                    // indices into the padded line, best first
        var head = 0
        for k in -half..<(n + half) {
            let v = at(k)
            while dq.count > head && !better(at(dq[dq.count - 1]), v) { dq.removeLast() }
            dq.append(k)
            let i = k - half                                // the output whose window ends at k
            if i >= 0 {
                while dq[head] < i - half { head += 1 }
                out[i] = at(dq[head])
            }
        }
        return out
    }

    /// What `mix_audio` does after the mix: loudness to `target` LUFS, then the limiter at `truePeak` dBTP; when limiting
    /// took loudness with it, the gain is topped up (at most +3 dB over the first) and the limiter run again, twice at
    /// most.
    public struct Mastered {
        public var channels: [[Float]]
        public var lufsIn: Double?
        public var gain: Double
        public var lufs: Double?
        public var truePeak: Double                  // dBTP
    }

    public static func master(_ raw: [[Float]], rate: Double, target: Double = -14, truePeak: Double = -1) -> Mastered {
        let ceiling = pow(10.0, truePeak / 20)
        let lufsIn = integrated(raw, rate: rate)
        let first = lufsIn.map { pow(10.0, (target - $0) / 20) } ?? 1.0
        var gain = first
        func scaled(_ g: Double) -> [[Float]] { raw.map { ch in ch.map { $0 * Float(g) } } }
        var mix = limit(scaled(gain), ceiling: ceiling, rate: rate)
        var after = integrated(mix, rate: rate)
        for _ in 0..<2 {
            guard let a = after, abs(a - target) > 0.4 else { break }
            gain = min(gain * pow(10.0, (target - a) / 20), first * pow(10.0, 3.0 / 20))
            mix = limit(scaled(gain), ceiling: ceiling, rate: rate)
            after = integrated(mix, rate: rate)
        }
        let tp = 20 * log10(max(1e-9, Loudness.truePeak(mix, rate: rate)))
        return Mastered(channels: mix, lufsIn: lufsIn, gain: gain, lufs: after.map { ($0 * 100).rounded() / 100 }, truePeak: (tp * 100).rounded() / 100)
    }
}
