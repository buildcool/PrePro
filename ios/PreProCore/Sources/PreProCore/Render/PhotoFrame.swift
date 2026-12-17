import CoreGraphics
import Foundation

/// How a photo is framed on screen, frame by frame — the desktop's export/render.py (`photo_plan`, `photo_window`,
/// `fit_canvas`, `photo_frames`): a frame-shaped window moved along the item's keys with sub-pixel precision (a slow
/// push-in glides instead of stepping a pixel at a time), or for `fit` the whole photo as a print on a soft wash of its
/// own colours. The numbers are the desktop's to the digit (Golden/render/frames.json); the pixels are drawn with Core
/// Graphics, close to OpenCV's (checked as block means).
public enum PhotoFrame {
    /// The frame-shaped window at zoom 1 on a photo, and the shrink applied once before the frames are drawn (an area
    /// filter: no shimmer on fine detail). `width`×`height` is the photo as drawn from, after the shrink.
    public struct Plan: Equatable, Sendable {
        public var pre: Double
        public var width: Int
        public var height: Int
        public var cw: Double
        public var ch: Double
    }

    /// The part of the (shrunk) photo on screen: its top-left corner and size, in the photo's pixels.
    public struct Window: Equatable, Sendable {
        public var x0: Double
        public var y0: Double
        public var vw: Double
        public var vh: Double
    }

    /// Python's round() to a whole number: halves go to the even neighbour.
    static func pyInt(_ x: Double) -> Int { Int(x.rounded(.toNearestOrEven)) }

    /// `photo_plan` and the shrink, for a `sw`×`sh` photo in a `W`×`H` frame.
    public static func plan(width sw: Int, height sh: Int, W: Int, H: Int, transform tf: Transform) -> Plan {
        let ar = Double(W) / Double(H)
        let cw: Double, ch: Double
        if Double(sw) / Double(sh) > ar {
            cw = Double(sh) * ar
            ch = Double(sh)
        } else {
            cw = Double(sw)
            ch = Double(sw) / ar
        }
        let zooms = tf.keys.isEmpty ? [tf.zoom] : tf.keys.map(\.zoom)
        let zmin = max(1.0, zooms.min() ?? 1.0)
        let pre = min(1.0, 1.25 * Double(W) / (cw / zmin))
        guard pre < 0.999 else { return Plan(pre: pre, width: sw, height: sh, cw: cw, ch: ch) }
        return Plan(pre: pre, width: max(2, pyInt(Double(sw) * pre)), height: max(2, pyInt(Double(sh) * pre)), cw: cw * pre, ch: ch * pre)
    }

    /// `photo_window`: the window at item time `t` — moved along the keys, kept inside the photo.
    public static func window(_ p: Plan, transform tf: Transform, at t: Double) -> Window {
        let at = tf.at(t)
        let z = max(1.0, at.zoom)
        let vw = p.cw / z, vh = p.ch / z
        let sw = Double(p.width), sh = Double(p.height)
        return Window(x0: min(max(at.cx * sw - vw / 2, 0.0), sw - vw), y0: min(max(at.cy * sh - vh / 2, 0.0), sh - vh), vw: vw, vh: vh)
    }

    /// Draws `window` of `image` (the photo as planned: `plan.width`×`plan.height`) over a whole `W`×`H` frame in `ctx`
    /// (Core Graphics' own coordinates, y up). OpenCV's warpAffine samples the photo at x / s + x0 for the destination
    /// pixel whose centre is x (centres on whole numbers); Core Graphics puts centres at +0.5, so the photo's left edge
    /// lands at −x0·s + (1 − s)/2. Edges are not antialiased: a frame edge inside the photo's last pixel takes that pixel,
    /// as OpenCV's border replication does.
    public static func draw(_ image: CGImage, window w: Window, in ctx: CGContext, W: Int, H: Int) {
        let sx = Double(W) / w.vw, sy = Double(H) / w.vh
        let left = -w.x0 * sx + (1 - sx) / 2
        let top = -w.y0 * sy + (1 - sy) / 2
        let width = Double(image.width) * sx, height = Double(image.height) * sy
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: left, y: Double(H) - (top + height), width: width, height: height))
        ctx.restoreGState()
    }

    // MARK: - fit: the whole photo as a print on a wash of its own colours

    /// `fit_canvas`: the photo whole at the output size, a little above the middle, on a soft wash of its own colours
    /// (a 2×4 grid of its average colours, a little desaturated and darker, spread smoothly over the frame) with a soft
    /// shadow under it like a print on a table. The wash and the shadow follow OpenCV's resize and Gaussian blur step for
    /// step; the photo itself is shrunk with an area filter like cv2.INTER_AREA.
    public static func fitCanvas(_ img: PhotoPixels, W: Int, H: Int) -> PhotoPixels {
        let sw = img.width, sh = img.height
        // the wash
        var cells = area(img, to: 2, 4).pixels.map { Float($0) }                    // uint8 means, then float32 (as cv2)
        for k in stride(from: 0, to: cells.count, by: 3) {
            let grey = ((cells[k] + cells[k + 1]) + cells[k + 2]) / 3
            for c in 0..<3 { cells[k + c] = (Float(0.8) * cells[k + c] + Float(0.2) * grey) * Float(0.6) }
        }
        let smallW = max(8, W / 20), smallH = max(8, H / 20)
        var small = linear(cells, 2, 4, to: smallW, smallH)
        small = gaussian(small, smallW, smallH, sigma: Double(smallW) / 6)
        var bg = cubic(small, smallW, smallH, to: W, H)
        // the print and its shadow
        let sFit = min(Double(W) / Double(sw), Double(H) / Double(sh)) * (Double(sw) / Double(sh) > Double(W) / Double(H) ? 0.94 : 1.0)
        let fw = max(2, pyInt(Double(sw) * sFit)), fh = max(2, pyInt(Double(sh) * sFit))
        let top = Int(min(max(Double(H - fh) * 0.45, 0), Double(H - fh)))
        let left = (W - fw) / 2
        let off = max(2, H / 120)
        let sigma = max(2.0, Double(H) / 70)
        // a blurred rectangle is the product of two blurred steps (the Gaussian is separable): no 2-D pass needed
        var stepX = [Float](repeating: 0, count: W), stepY = [Float](repeating: 0, count: H)
        for x in stride(from: left, to: min(W, left + fw), by: 1) { stepX[x] = 1 }
        for y in stride(from: min(H, top + off), to: min(H, top + fh + off), by: 1) { stepY[y] = 1 }
        let shX = blur1(stepX, sigma: sigma), shY = blur1(stepY, sigma: sigma)
        for y in 0..<H {
            for x in 0..<W {
                let k = Float(1) - Float(0.55) * (shY[y] * shX[x])
                let i = (y * W + x) * 3
                bg[i] *= k
                bg[i + 1] *= k
                bg[i + 2] *= k
            }
        }
        let photo = area(img, to: fw, fh)
        for y in 0..<fh {
            for x in 0..<fw {
                let d = ((top + y) * W + left + x) * 3, s = (y * fw + x) * 3
                bg[d] = Float(photo.pixels[s])
                bg[d + 1] = Float(photo.pixels[s + 1])
                bg[d + 2] = Float(photo.pixels[s + 2])
            }
        }
        // clip, then cut to whole numbers (numpy's astype truncates)
        return PhotoPixels(width: W, height: H, pixels: bg.map { UInt8(min(max($0, 0), 255)) })
    }

    /// cv2.resize(…, INTER_AREA) of an 8-bit RGB picture to w×h when shrinking: each output pixel is the mean of the
    /// pixels it covers, partly covered ones weighted by how much (rounded to the nearest, halves to even). Growing
    /// falls back to the nearest pixel's colour, which only a tiny photo ever needs here.
    static func area(_ img: PhotoPixels, to w: Int, _ h: Int) -> PhotoPixels {
        let sw = img.width, sh = img.height
        func table(_ n: Int, _ dn: Int) -> [[(Int, Double)]] {
            let scale = Double(n) / Double(dn)
            if scale < 1 {
                return (0..<dn).map { (d: Int) -> [(Int, Double)] in [(min(n - 1, Int(Double(d) * scale)), 1.0)] }
            }
            return (0..<dn).map { (d: Int) -> [(Int, Double)] in
                let f1 = Double(d) * scale, f2 = f1 + scale
                let s1 = Int(f1.rounded(.up)), s2 = Int(f2.rounded(.down))
                let cell = min(scale, Double(n) - f1)
                var tab: [(Int, Double)] = []
                if Double(s1) - f1 > 1e-3 { tab.append((s1 - 1, (Double(s1) - f1) / cell)) }
                for s in stride(from: s1, to: min(s2, n), by: 1) { tab.append((s, 1.0 / cell)) }
                if f2 - Double(s2) > 1e-3 && s2 < n { tab.append((s2, min(min(f2 - Double(s2), 1.0), cell) / cell)) }
                return tab
            }
        }
        let tx = table(sw, w), ty = table(sh, h)
        var out = [UInt8](repeating: 0, count: w * h * 3)
        img.pixels.withUnsafeBufferPointer { src in
            var row = [Double](repeating: 0, count: w * 3)
            for y in 0..<h {
                for i in 0..<row.count { row[i] = 0 }
                for (sy, wy) in ty[y] {
                    let base = sy * sw * 3
                    for x in 0..<w {
                        var r = 0.0, g = 0.0, b = 0.0
                        for (sx, wx) in tx[x] {
                            let p = base + sx * 3
                            r += Double(src[p]) * wx
                            g += Double(src[p + 1]) * wx
                            b += Double(src[p + 2]) * wx
                        }
                        row[x * 3] += r * wy
                        row[x * 3 + 1] += g * wy
                        row[x * 3 + 2] += b * wy
                    }
                }
                for i in 0..<row.count { out[y * w * 3 + i] = UInt8(min(255, max(0, row[i].rounded(.toNearestOrEven)))) }
            }
        }
        return PhotoPixels(width: w, height: h, pixels: out)
    }

    /// cv2.resize(…, INTER_LINEAR) of a float RGB grid (half-pixel centres, edges held).
    static func linear(_ src: [Float], _ sw: Int, _ sh: Int, to w: Int, _ h: Int) -> [Float] {
        func taps(_ n: Int, _ dn: Int) -> [(Int, Int, Float)] {
            let scale = Double(n) / Double(dn)
            return (0..<dn).map { (d: Int) -> (Int, Int, Float) in
                var f = Float((Double(d) + 0.5) * scale - 0.5)
                var s = Int(f.rounded(.down))
                f -= Float(s)
                if s < 0 { f = 0; s = 0 }
                if s >= n - 1 { f = 0; s = n - 1 }
                return (s, min(s + 1, n - 1), f)
            }
        }
        let tx = taps(sw, w), ty = taps(sh, h)
        var rows = [Float](repeating: 0, count: sh * w * 3)              // horizontal pass first
        for y in 0..<sh {
            for (x, t) in tx.enumerated() {
                for c in 0..<3 {
                    rows[(y * w + x) * 3 + c] = src[(y * sw + t.0) * 3 + c] * (1 - t.2) + src[(y * sw + t.1) * 3 + c] * t.2
                }
            }
        }
        var out = [Float](repeating: 0, count: w * h * 3)
        for (y, t) in ty.enumerated() {
            for x in 0..<w {
                for c in 0..<3 {
                    out[(y * w + x) * 3 + c] = rows[(t.0 * w + x) * 3 + c] * (1 - t.2) + rows[(t.1 * w + x) * 3 + c] * t.2
                }
            }
        }
        return out
    }

    /// cv2.resize(…, INTER_CUBIC) of a float RGB grid (A = −0.75, half-pixel centres, edges held).
    static func cubic(_ src: [Float], _ sw: Int, _ sh: Int, to w: Int, _ h: Int) -> [Float] {
        func coeffs(_ x: Float) -> [Float] {
            let a: Float = -0.75
            let c0 = ((a * (x + 1) - 5 * a) * (x + 1) + 8 * a) * (x + 1) - 4 * a
            let c1 = ((a + 2) * x - (a + 3)) * x * x + 1
            let c2 = ((a + 2) * (1 - x) - (a + 3)) * (1 - x) * (1 - x) + 1
            return [c0, c1, c2, 1 - c0 - c1 - c2]
        }
        func taps(_ n: Int, _ dn: Int) -> [([Int], [Float])] {
            let scale = Double(n) / Double(dn)
            return (0..<dn).map { (d: Int) -> ([Int], [Float]) in
                var f = Float((Double(d) + 0.5) * scale - 0.5)
                let s = Int(f.rounded(.down))
                f -= Float(s)
                return ((0..<4).map { min(max(s - 1 + $0, 0), n - 1) }, coeffs(f))
            }
        }
        let tx = taps(sw, w), ty = taps(sh, h)
        var rows = [Float](repeating: 0, count: sh * w * 3)
        for y in 0..<sh {
            for (x, t) in tx.enumerated() {
                for c in 0..<3 {
                    var v: Float = 0
                    for j in 0..<4 { v += src[(y * sw + t.0[j]) * 3 + c] * t.1[j] }
                    rows[(y * w + x) * 3 + c] = v
                }
            }
        }
        var out = [Float](repeating: 0, count: w * h * 3)
        for (y, t) in ty.enumerated() {
            let r0 = t.0[0] * w * 3, r1 = t.0[1] * w * 3, r2 = t.0[2] * w * 3, r3 = t.0[3] * w * 3
            let k0 = t.1[0], k1 = t.1[1], k2 = t.1[2], k3 = t.1[3]
            for i in 0..<(w * 3) {
                out[y * w * 3 + i] = rows[r0 + i] * k0 + rows[r1 + i] * k1 + rows[r2 + i] * k2 + rows[r3 + i] * k3
            }
        }
        return out
    }

    /// OpenCV's Gaussian kernel for `sigma` on float data: 2·round(4σ)+1 taps (at least one), normalised.
    static func kernel(sigma: Double) -> [Float] {
        let n = Int((sigma * 4 * 2 + 1).rounded(.toNearestOrEven)) | 1
        let half = (n - 1) / 2
        let k: [Double] = (0..<n).map { (i: Int) -> Double in exp(-0.5 * Double((i - half) * (i - half)) / (sigma * sigma)) }
        let s = k.reduce(0, +)
        return k.map { Float($0 / s) }
    }

    /// Reflect-101 index (cv2.BORDER_DEFAULT): …c b | a b c … x y z | y x…
    static func reflect(_ i: Int, _ n: Int) -> Int {
        guard n > 1 else { return 0 }
        var j = i
        while j < 0 || j >= n { j = j < 0 ? -j : 2 * n - 2 - j }
        return j
    }

    /// A 1-D Gaussian blur with reflect-101 edges.
    static func blur1(_ x: [Float], sigma: Double) -> [Float] {
        let k = kernel(sigma: sigma), half = k.count / 2, n = x.count
        return (0..<n).map { (i: Int) -> Float in
            var v: Float = 0
            for (j, w) in k.enumerated() { v += x[reflect(i + j - half, n)] * w }
            return v
        }
    }

    /// cv2.GaussianBlur(…, (0, 0), sigma) of a float RGB grid: rows, then columns, reflect-101 edges.
    static func gaussian(_ src: [Float], _ w: Int, _ h: Int, sigma: Double) -> [Float] {
        let k = kernel(sigma: sigma), half = k.count / 2
        var rows = [Float](repeating: 0, count: src.count)
        for y in 0..<h {
            for x in 0..<w {
                for c in 0..<3 {
                    var v: Float = 0
                    for (j, kw) in k.enumerated() { v += src[(y * w + reflect(x + j - half, w)) * 3 + c] * kw }
                    rows[(y * w + x) * 3 + c] = v
                }
            }
        }
        var out = [Float](repeating: 0, count: src.count)
        for y in 0..<h {
            for x in 0..<w {
                for c in 0..<3 {
                    var v: Float = 0
                    for (j, kw) in k.enumerated() { v += rows[(reflect(y + j - half, h) * w + x) * 3 + c] * kw }
                    out[(y * w + x) * 3 + c] = v
                }
            }
        }
        return out
    }
}

// MARK: - pixels ↔ Core Graphics

extension PhotoPixels {
    /// An sRGB CGImage of these RGB pixels (8 bits a channel, no alpha).
    public var cgImage: CGImage? {
        guard channels == 3, let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: width * 3,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// An image's pixels as sRGB RGB (8 bits a channel), its colours converted from whatever space it was in.
    public init?(_ image: CGImage) {
        let w = image.width, h = image.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let made: Bool = rgba.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard made else { return nil }
        var rgb = [UInt8](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) {
            rgb[i * 3] = rgba[i * 4]
            rgb[i * 3 + 1] = rgba[i * 4 + 1]
            rgb[i * 3 + 2] = rgba[i * 4 + 2]
        }
        self.init(width: w, height: h, pixels: rgb)
    }
}
