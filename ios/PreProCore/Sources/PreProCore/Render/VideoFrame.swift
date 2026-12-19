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
            var x = ks[ks.count - 1].1
            for (a, b) in zip(ks, ks.dropFirst()) where t < b.0 {
                x = a.1 + (b.1 - a.1) * (t - a.0) / max(b.0 - a.0, 1e-3)
                break
            }
            let y = Int(min(max(cy * Double(sh) - Double(ch2) / 2, 0), Double(sh - ch2)))
            return Window(x: max(0, min(Double(sw - cw2), x)), y: Double(y), w: Double(cw2), h: Double(ch2))
        }
        let cw2 = even(cw / max(z, 1.0) * 0.999), ch2 = even(ch / max(z, 1.0) * 0.999)
        let x = Int(min(max(cx * Double(sw) - Double(cw2) / 2, 0), Double(sw - cw2)))
        let y = Int(min(max(cy * Double(sh) - Double(ch2) / 2, 0), Double(sh - ch2)))
        return Window(x: Double(x), y: Double(y), w: Double(cw2), h: Double(ch2))
    }
}
