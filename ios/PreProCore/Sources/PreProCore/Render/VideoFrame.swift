import Foundation

/// Where a video clip of the reel is framed — the desktop's export/render.py `crop_window`, the part of the source
/// ffmpeg's crop shows at each moment (tests/unit/test_video_framing.py checks that against real renders). Three cases,
/// as the timeline says: a push-in or pull-out (the window shrinks or grows about its centre), reframing that follows
/// the subject (the window's x through every key), or a still crop. The numbers are the desktop's to the digit
/// (Golden/render/video_windows.json); the phone draws the window with sub-pixel precision.
public enum VideoFrame {
    public struct Window: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var w: Double
        public var h: Double
    }

    /// `_even`: the nearest even whole number, at least 2 (Python's round: halves to the even neighbour).
    static func even(_ x: Double) -> Int { max(2, Int((x / 2).rounded(.toNearestOrEven)) * 2) }

    /// `_zoom_base`: the widest window of a push-in or pull-out (at zoom `zr`), even size and corner.
    static func zoomBase(cw: Double, ch: Double, sw: Int, sh: Int, cx: Double, cy: Double, zr: Double) -> (Int, Int, Int, Int) {
        let cwr = min(even(cw / zr * 0.999), sw - sw % 2), chr = min(even(ch / zr * 0.999), sh - sh % 2)
        return (cwr, chr, Int(Double(sw - cwr) * cx) / 2 * 2, Int(Double(sh - chr) * cy) / 2 * 2)
    }

    /// The part of the source (`sw`×`sh` as displayed) on screen at item time `t`, for an output (or layout panel) of
    /// `W`×`H`.
    public static func window(_ it: Item, sw: Int, sh: Int, W: Int, H: Int, t: Double) -> Window {
        let ar = Double(W) / Double(H)
        let (cw, ch): (Double, Double) = Double(sw) / Double(sh) > ar ? (Double(sh) * ar, Double(sh)) : (Double(sw), Double(sw) / ar)
        let tf = it.transform
        let cx = tf?.cx ?? 0.5, cy = tf?.cy ?? 0.5, z = tf?.zoom ?? 1.0
        if let tf, tf.keys.count >= 2, let k0 = tf.keys.first, let k1 = tf.keys.last {
            let z0 = k0.zoom, z1 = k1.zoom, D = max(k1.t - k0.t, 0.1)
            if abs(z1 - z0) > 1e-3 {
                let zr = max(min(z0, z1), 1.0)
                let (cwr, chr, x0, y0) = zoomBase(cw: cw, ch: ch, sw: sw, sh: sh, cx: cx, cy: cy, zr: zr)
                let k = max(1.0, (z0 + (z1 - z0) * min(max(t, 0.0), D) / D) / zr)
                let w = Double(cwr), h = Double(chr)
                return Window(x: Double(x0) + (w - w / k) * cx, y: Double(y0) + (h - h / k) * cy, w: w / k, h: h / k)
            }
            let cw2 = even(cw / max(z, 1.0) * 0.999), ch2 = even(ch / max(z, 1.0) * 0.999)
            let ks = tf.keys.map { ($0.t, $0.cx * Double(sw) - Double(cw2) / 2) }
            var x = written(ks[ks.count - 1].1, 1)
            for (a, b) in zip(ks, ks.dropFirst()) where t < written(b.0, 3) {
                x = written(a.1, 1) + written(b.1 - a.1, 1) * (t - written(a.0, 3)) / written(max(b.0 - a.0, 1e-3), 3)
                break
            }
            x = max(0, min(Double(sw - cw2), x))
            let y = Int(min(max(cy * Double(sh) - Double(ch2) / 2, 0), Double(sh - ch2)))
            let (xi, yi) = corner(x, Double(y), sw: sw, sh: sh, w: cw2, h: ch2)
            return Window(x: Double(xi), y: Double(yi), w: Double(cw2), h: Double(ch2))
        }
        let cw2 = even(cw / max(z, 1.0) * 0.999), ch2 = even(ch / max(z, 1.0) * 0.999)
        let x = Int(min(max(cx * Double(sw) - Double(cw2) / 2, 0), Double(sw - cw2)))
        let y = Int(min(max(cy * Double(sh) - Double(ch2) / 2, 0), Double(sh - ch2)))
        let (xi, yi) = corner(Double(x), Double(y), sw: sw, sh: sh, w: cw2, h: ch2)
        return Window(x: Double(xi), y: Double(yi), w: Double(cw2), h: Double(ch2))
    }

    /// `_crop_corner`: where ffmpeg's crop (without `exact=1`) puts a window asked for at (x, y): the nearest whole
    /// pixel (`lrint`, halves to even), inside the picture, then down to an even pixel (4:2:0 colour is cut on even
    /// pixels only).
    static func corner(_ x: Double, _ y: Double, sw: Int, sh: Int, w: Int, h: Int) -> (Int, Int) {
        let xi = min(max(0, Int(x.rounded(.toNearestOrEven))), sw - w), yi = min(max(0, Int(y.rounded(.toNearestOrEven))), sh - h)
        return (xi & ~1, yi & ~1)
    }

    /// `_as_written`: a number as the filter text writes it ("%.1f"): ffmpeg reads that, not the number.
    static func written(_ v: Double, _ digits: Int) -> Double { Double(Py.fixed(v, digits)) ?? v }
}

// MARK: - which frame of the clip is on screen

extension VideoFrame {
    /// `n` / `d` to the nearest whole number, halves away from zero (ffmpeg's AV_ROUND_NEAR_INF).
    static func halfAway(_ n: Int64, _ d: Int64) -> Int64 { n >= 0 ? (2 * n + d) / (2 * d) : -halfAway(-n, d) }

    /// A frame rate as ffmpeg holds it: the simplest fraction (denominator at most 1001) for the number.
    static func rational(_ fps: Double) -> (Int64, Int64) {
        for d in 1...1001 {
            let n = (fps * Double(d)).rounded()
            if abs(n / Double(d) - fps) < 1e-9 { return (Int64(n), Int64(d)) }
        }
        return (Int64((fps * 1001).rounded()), 1001)
    }

    /// How the desktop's `_segment` turns a clip's frames into a piece's frames (`-ss src_in`, then
    /// `setpts=(PTS-STARTPTS)/speed`, then `fps`), frame by frame: the export/parity script's `pick_frames`, checked against
    /// real ffmpeg cuts (Golden/render/video_pick.json). Times are in the clip's ticks (`scale` a second).
    public struct Picker: Sendable {
        public let scale: Int64
        let start: Int64
        let speed: Double
        let rate: (Int64, Int64)

        public init(scale: Int64, srcIn: Double, speed: Double, fps: Double) {
            self.scale = scale
            let ms = Int64((max(0, srcIn) * 1000).rounded())            // ffmpeg is given -ss with three decimals
            start = VideoFrame.halfAway(ms * scale, 1000)
            self.speed = speed
            rate = VideoFrame.rational(fps)
        }

        /// Frames shown before `-ss` (to the tick) are dropped.
        public func keeps(_ ticks: Int64) -> Bool { ticks >= start }

        /// A kept frame's time in the piece, in ticks, given the first kept frame's: slowed or sped up and cut to whole
        /// ticks, as setpts does.
        public func time(_ ticks: Int64, first: Int64) -> Int64 {
            let rel = ticks - first
            return abs(speed - 1) > 1e-3 ? Int64(Double(rel) / speed) : rel
        }

        /// The output frame a piece time falls on (the fps filter's rounding).
        public func slot(_ time: Int64) -> Int64 { VideoFrame.halfAway(time * rate.0, scale * rate.1) }
    }

    /// For each of a piece's `n` frames, the clip frame shown (its index in `ticks`, presentation times in ticks) and its
    /// piece time in ticks — the time ffmpeg's crop sees, so the framing moves with the clip, not the reel.
    public static func pick(scale: Int64, ticks: [Int64], srcIn: Double, speed: Double, count n: Int, fps: Double) -> [(index: Int, time: Int64)] {
        let p = Picker(scale: scale, srcIn: srcIn, speed: speed, fps: fps)
        let kept = ticks.indices.sorted { ticks[$0] < ticks[$1] }.filter { p.keeps(ticks[$0]) }
        guard let first = kept.first.map({ ticks[$0] }) else { return [] }
        let times = kept.map { p.time(ticks[$0], first: first) }
        let slots = times.map { p.slot($0) }
        var out: [(index: Int, time: Int64)] = [], k = 0
        for j in 0..<n {
            while k + 1 < kept.count && slots[k + 1] <= Int64(j) { k += 1 }
            out.append((kept[k], times[k]))
        }
        return out
    }
}
