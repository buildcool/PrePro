import Foundation

/// What the desktop sees in a video clip (analyze/visual.py `analyse_video`), computed the same way from the same
/// frames: 4 a second at 320 px wide. Shots (cuts), each shot's camera move and shake, whips at either end, quality
/// flags (dark, overexposed, shaky, pocket, blurry), motion, action peaks, the subject's path, the best windows to use
/// and the middle frame's perceptual hash. OpenCV's and numpy's arithmetic is reproduced where it decides a value.
public enum VideoAnalysis {
    public static let fps = 4.0
    public static let width = 320

    /// One analysis frame: its slot time (k / 4 s), when its source frame really was, and the picture (320 px wide RGB).
    public struct Frame: Sendable {
        public var t: Double
        public var source: Double
        public var rgb: PhotoPixels

        public init(t: Double, source: Double, rgb: PhotoPixels) {
            self.t = t
            self.source = source
            self.rgb = rgb
        }
    }

    /// Per-frame measurements (FrameStats).
    public struct Stats: Sendable {
        public var t: Double
        public var sharp = 0.0, bright = 0.0, contrast = 0.0, sat = 0.0
        public var rgb: [Double] = [0, 0, 0]
        public var hist: [Float] = []
        public var dx = 0.0, dy = 0.0, div = 0.0, mag = 0.0, local = 0.0, diff = 0.0, change = 0.0
        public var dt = 1 / VideoAnalysis.fps
        public var shift = (x: 0, y: 0)     // the whole picture's move since the previous frame, in 2-px blocks
        public var cx: Double? = nil, cy: Double? = nil
        public var faces: [FaceBox] = []
    }

    public struct Result: Sendable {
        public var shots: [Shot]
        public var stats: [Stats]
        public var staticRatio: Double
        public var medianSharpness: Double
    }

    /// The analysis of a clip's frames. `faces`: a face finder run on every 4th frame (none: no faces);
    /// `frameAt`: the picture at a time, 480 px wide, for the middle keyframe's hash (none: no hash).
    public static func analyse(assetId: String, frames: [Frame], duration: Double,
                               faces: ((PhotoPixels, Double) -> [FaceBox])? = nil,
                               frameAt: ((Double) -> PhotoPixels?)? = nil) -> Result {
        var stats: [Stats] = []
        var prevGrey: [UInt8]? = nil
        var prevSource = 0.0
        var acc: [Bool]? = nil
        for (i, f) in frames.enumerated() {
            var fs = measure(f.t, f.rgb)
            let grey = Self.grey(f.rgb)
            if let pg = prevGrey {
                let dt = f.source - prevSource
                flow(pg, grey, width: f.rgb.width, height: f.rgb.height, into: &fs, dt: dt > 0 ? dt : 1 / fps,
                     last: stats.last?.shift ?? (0, 0))
                var still = [Bool](repeating: false, count: grey.count)
                for j in grey.indices { still[j] = abs(Int(grey[j]) - Int(pg[j])) < 3 }
                if let a = acc { for j in still.indices { still[j] = still[j] && a[j] } }
                acc = still
            }
            if let find = faces, i % Int(fps) == 0 {
                fs.faces = find(f.rgb, f.t).filter { $0.conf >= 0.6 }
            }
            stats.append(fs)
            prevGrey = grey
            prevSource = f.source
        }
        guard !stats.isEmpty else { return Result(shots: [], stats: [], staticRatio: 0, medianSharpness: 0) }
        var staticRatio = 0.0
        if let a = acc, stats.count > 8 { staticRatio = Double(a.filter { $0 }.count) / Double(a.count) }
        let medSharp = Py.median(stats.map(\.sharp))
        let cuts = Self.cuts(stats) + [stats.count]
        var shots: [Shot] = []
        for k in 0..<(cuts.count - 1) {
            let fr = Array(stats[cuts[k]..<cuts[k + 1]])
            let t0 = k == 0 ? 0.0 : fr[0].t
            let t1 = k == cuts.count - 2 ? duration : stats[cuts[k + 1]].t
            if t1 - t0 < 0.3 { continue }
            let (win, wout) = whips(fr)
            let whip = max(2, Int(0.6 * fps))
            let (move, shake) = cameraMove(fr, head: win ? whip : 0, tail: wout ? whip : 0)
            let sharp = Py.median(fr.map(\.sharp))
            let bright = mean(fr.map(\.bright)), contrast = mean(fr.map(\.contrast)), sat = mean(fr.map(\.sat))
            let mag = mean(fr.map(\.mag))
            let faceFrames = fr.filter { !$0.faces.isEmpty }
            var sampled = fr.enumerated().filter { (cuts[k] + $0.offset) % Int(fps) == 0 }.map(\.element)
            if sampled.isEmpty { sampled = fr }
            let faceRatio = Double(sampled.filter { !$0.faces.isEmpty }.count) / Double(max(1, sampled.count))
            let color = (0..<3).map { c in mean(fr.map { $0.rgb[c] }) }
            var flags: [String] = []
            if bright < 0.17 { flags.append("dark") }
            if bright > 0.86 && contrast < 0.12 { flags.append("overexposed") }
            if shake > 0.55 { flags.append("shaky") }
            if (bright < 0.12 && mag > 0.6) || (contrast < 0.04 && mag > 0.5) { flags.append("pocket") }
            func on(_ f: String) -> Double { flags.contains(f) ? 1 : 0 }
            var q = 1.0
            q -= 0.35 * on("dark") + 0.3 * on("overexposed") + 0.35 * min(1.0, shake) + 0.5 * on("pocket")
            shots.append(Shot(
                id: "\(assetId).k\(shots.count)", assetId: assetId, t0: Py.round(t0, 3), t1: Py.round(t1, 3), keyframes: [],
                sharpness: Py.round(sharp, 2), brightness: Py.round(bright, 3), contrast: Py.round(contrast, 3),
                saturation: Py.round(sat, 3), shake: shake, motion: Py.round(mag, 4), cameraMove: move, whipIn: win, whipOut: wout,
                faces: Array(faceFrames.flatMap(\.faces).prefix(24)), faceRatio: Py.round(faceRatio, 3), dupGroup: nil, dupRank: 0,
                quality: Py.round(max(0.0, q), 3), aesthetic: nil, flags: flags, tags: [], desc: nil, shotType: nil, mood: nil,
                best: bestWindows(fr, t0, t1, medSharp), color: color, phash: nil, actionPeaks: peaks(fr, move: move),
                staticRatio: Py.round(staticRatio, 3), hud: 0, track: track(fr), seats: [], mouth: []))
        }
        for i in shots.indices where shots[i].sharpness < 10 {
            shots[i].flags.append("blurry")
            shots[i].quality = Py.round(max(0.0, shots[i].quality - 0.4), 3)
        }
        for i in shots.indices {
            let s = shots[i]
            shots[i].keyframes = [0.15, 0.5, 0.85].map { Py.round(s.t0 + (s.t1 - s.t0) * $0, 3) }
            if let grab = frameAt, let mid = grab(s.t0 + (s.t1 - s.t0) * 0.5) { shots[i].phash = PhotoMeasures.phash(mid) }
        }
        return Result(shots: shots, stats: stats, staticRatio: staticRatio, medianSharpness: medSharp)
    }

    // MARK: per frame

    static func grey(_ img: PhotoPixels) -> [UInt8] {
        let n = img.width * img.height
        var g = [UInt8](repeating: 0, count: n)
        img.pixels.withUnsafeBufferPointer { p in
            for i in 0..<n {                                    // cv2.cvtColor(RGB2GRAY), 8-bit fixed point
                let r = UInt32(p[3 * i]), gg = UInt32(p[3 * i + 1]), b = UInt32(p[3 * i + 2])
                g[i] = UInt8((r * 9798 + gg * 19235 + b * 3735 + 16384) >> 15)
            }
        }
        return g
    }

    /// _stats: sharpness (Laplacian variance), brightness, contrast, saturation, mean colour, hue-saturation histogram.
    static func measure(_ t: Double, _ img: PhotoPixels) -> Stats {
        let W = img.width, H = img.height, n = W * H
        let g = grey(img)
        var s = Stats(t: t)
        var lap = [Double](repeating: 0, count: n)                 // cv2.Laplacian(grey, CV_64F), border reflect-101
        if W >= 2 && H >= 2 {
            func at(_ x: Int, _ y: Int) -> Int {
                let xx = x < 0 ? -x : (x >= W ? 2 * W - 2 - x : x)
                let yy = y < 0 ? -y : (y >= H ? 2 * H - 2 - y : y)
                return Int(g[yy * W + xx])
            }
            for y in 0..<H {
                for x in 0..<W { lap[y * W + x] = Double(at(x - 1, y) + at(x + 1, y) + at(x, y - 1) + at(x, y + 1) - 4 * Int(g[y * W + x])) }
            }
        }
        s.sharp = PhotoMeasures.variance(lap, W, 0, W, 0, H)
        var gs = 0
        for v in g { gs += Int(v) }
        let gm = Double(gs) / Double(n)
        s.bright = gm / 255.0
        s.contrast = (PhotoMeasures.pairwiseSum(g.map { (Double($0) - gm) * (Double($0) - gm) }) / Double(n)).squareRoot() / 255.0
        let hsv = hsv8(img)
        var ss = 0
        var hist = [Float](repeating: 0, count: 128)
        for i in 0..<n {
            ss += Int(hsv[3 * i + 1])
            hist[(Int(hsv[3 * i]) * 16 / 180) * 8 + (Int(hsv[3 * i + 1]) >> 5)] += 1
        }
        s.sat = Double(ss) / Double(n) / 255.0
        var norm = 0.0                                             // cv2.normalize(hist, hist): L2
        for h in hist { norm += Double(h) * Double(h) }
        norm = norm.squareRoot()
        if norm > 0 {
            let k = Float(1.0 / norm)
            for i in hist.indices { hist[i] *= k }
        }
        s.hist = hist
        var sums = [0, 0, 0]
        img.pixels.withUnsafeBufferPointer { p in
            for i in 0..<n { sums[0] += Int(p[3 * i]); sums[1] += Int(p[3 * i + 1]); sums[2] += Int(p[3 * i + 2]) }
        }
        s.rgb = sums.map { Double($0) / Double(n) / 255.0 }
        return s
    }

    /// cv2.cvtColor(RGB2HSV) for 8-bit: OpenCV's integer tables (H 0…179, S and V 0…255).
    static let sdiv: [Int] = [0] + (1...255).map { Int((Double(255 << 12) / Double($0)).rounded(.toNearestOrEven)) }
    static let hdiv: [Int] = [0] + (1...255).map { Int((Double(180 << 12) / (6.0 * Double($0))).rounded(.toNearestOrEven)) }

    static func hsv8(_ img: PhotoPixels) -> [UInt8] {
        let n = img.width * img.height
        var out = [UInt8](repeating: 0, count: n * 3)
        img.pixels.withUnsafeBufferPointer { p in
            for i in 0..<n {
                let r = Int(p[3 * i]), g = Int(p[3 * i + 1]), b = Int(p[3 * i + 2])
                let v = max(r, g, b), vmin = min(r, g, b), diff = v - vmin
                let vr = v == r ? -1 : 0, vg = v == g ? -1 : 0
                let s = (diff * sdiv[v] + (1 << 11)) >> 12
                var h = (vr & (g - b)) + (~vr & ((vg & (b - r + 2 * diff)) + (~vg & (r - g + 4 * diff))))
                h = (h * hdiv[diff] + (1 << 11)) >> 12
                if h < 0 { h += 180 }
                out[3 * i] = UInt8(h)
                out[3 * i + 1] = UInt8(s)
                out[3 * i + 2] = UInt8(v)
            }
        }
        return out
    }

    /// cv2.resize(grey, (w/2, h/2), INTER_AREA) for an exact halving: each 2×2 block's rounded mean.
    static func halve(_ g: [UInt8], _ W: Int, _ H: Int) -> [UInt8] {
        let w = W / 2, h = H / 2
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let a = Int(g[2 * y * W + 2 * x]) + Int(g[2 * y * W + 2 * x + 1]) + Int(g[(2 * y + 1) * W + 2 * x]) + Int(g[(2 * y + 1) * W + 2 * x + 1])
                out[y * w + x] = UInt8((a + 2) >> 2)
            }
        }
        return out
    }

    // MARK: motion

    static let shiftX = 12, shiftY = 6, shiftClear = 0.9
    static let shiftKeep = 0.003      // a near-tie goes to the shift nearest the last one (a plain wall matches anywhere)

    static func blocks(_ g: [UInt8], _ W: Int, _ H: Int, _ n: Int) -> (v: [Int], w: Int, h: Int) {
        let w = W / n, h = H / n
        var out = [Int](repeating: 0, count: w * h)
        for y in 0..<(h * n) {
            for x in 0..<(w * n) { out[(y / n) * w + x / n] += Int(g[y * W + x]) }
        }
        return (out, w, h)
    }

    static func matchCost(_ A: (v: [Int], w: Int, h: Int), _ B: (v: [Int], w: Int, h: Int), _ sx: Int, _ sy: Int) -> Double {
        let w = A.w, h = A.h
        let x0 = max(0, -sx), x1 = min(w, w - sx), y0 = max(0, -sy), y1 = min(h, h - sy)
        var s = 0
        for y in y0..<y1 {
            for x in x0..<x1 { s += abs(A.v[y * w + x] - B.v[(y + sy) * w + x + sx]) }
        }
        return Double(s) / Double((x1 - x0) * (y1 - y0))
    }

    /// _global_shift: how far the whole picture moved, in px (sub-pixel), with the whole 2-px block shift; nil when no
    /// shift matches clearly better than none. `last`: the previous frame's shift in 2-px blocks, which wins near-ties.
    static func globalShift(_ a: [UInt8], _ b: [UInt8], _ W: Int, _ H: Int,
                            last: (x: Int, y: Int) = (0, 0)) -> (dx: Double, dy: Double, bx: Int, by: Int)? {
        let lx = last.x, ly = last.y
        let A4 = blocks(a, W, H, 4), B4 = blocks(b, W, H, 4)
        let c04 = matchCost(A4, B4, 0, 0)
        let keep4 = shiftKeep * c04
        var best = c04 + keep4 * Double(abs(lx) + abs(ly)), cx = 0, cy = 0
        for sy in -shiftY...shiftY {
            for sx in -shiftX...shiftX {
                let c = matchCost(A4, B4, sx, sy) + keep4 * Double(abs(2 * sx - lx) + abs(2 * sy - ly))
                if c < best { best = c; cx = sx; cy = sy }
            }
        }
        let A2 = blocks(a, W, H, 2), B2 = blocks(b, W, H, 2)
        var costs: [Int: Double] = [:]
        func cost(_ sx: Int, _ sy: Int) -> Double {
            let key = (sy + 1000) * 4096 + sx + 1000
            if let c = costs[key] { return c }
            let c = matchCost(A2, B2, sx, sy)
            costs[key] = c
            return c
        }
        let c0 = cost(0, 0)
        let keep = shiftKeep * c0
        best = c0 + keep * Double(abs(lx) + abs(ly))
        var fx = 0, fy = 0
        for sy in (2 * cy - 2)...(2 * cy + 2) {
            for sx in (2 * cx - 2)...(2 * cx + 2) {
                if abs(sx) > 2 * shiftX || abs(sy) > 2 * shiftY { continue }
                let c = cost(sx, sy) + keep * Double(abs(sx - lx) + abs(sy - ly))
                if c < best { best = c; fx = sx; fy = sy }
            }
        }
        if (fx == 0 && fy == 0) || !(cost(fx, fy) < shiftClear * c0) { return nil }
        best = cost(fx, fy)
        func vertex(_ cm: Double, _ c: Double, _ cp: Double) -> Double {
            let d = cm - 2 * c + cp
            return d > 0 ? 0.5 * (cm - cp) / d : 0.0
        }
        let ox = vertex(cost(fx - 1, fy), best, cost(fx + 1, fy))
        let oy = vertex(cost(fx, fy - 1), best, cost(fx, fy + 1))
        return (2 * (Double(fx) + ox), 2 * (Double(fy) + oy), fx, fy)
    }

    /// _flow: the camera's motion, the subject's motion, zoom, frame change and where the moving subject is.
    static func flow(_ prev: [UInt8], _ cur: [UInt8], width W: Int, height H: Int, into fs: inout Stats, dt: Double,
                     last: (x: Int, y: Int) = (0, 0)) {
        let a = halve(prev, W, H), b = halve(cur, W, H)
        let w = W / 2, h = H / 2, n = w * h
        let shift = globalShift(a, b, w, h, last: last)
        fs.shift = shift.map { ($0.bx, $0.by) } ?? (0, 0)
        let f = Farneback.flow(a, b, width: w, height: h, initial: shift.map { (Float(2 * $0.bx), Float(2 * $0.by)) })
        var fx = [Float](repeating: 0, count: n), fy = fx
        for i in 0..<n { fx[i] = f[2 * i]; fy[i] = f[2 * i + 1] }
        let gx = DSP.median(fx), gy = DSP.median(fy)
        let gdx = Double(gx), gdy = Double(gy)
        let cdx = shift?.dx ?? gdx, cdy = shift?.dy ?? gdy
        var dv = [Double](repeating: 0, count: n)
        var mag = [Float](repeating: 0, count: n), resid = mag
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let rx = Double(x) - Double(w) / 2, ry = Double(y) - Double(h) / 2
                let rn = (rx * rx + ry * ry).squareRoot() + 1e-6
                dv[i] = (Double(fx[i]) * rx + Double(fy[i]) * ry) / rn
                mag[i] = (fx[i] * fx[i] + fy[i] * fy[i]).squareRoot()
                let ex = fx[i] - gx, ey = fy[i] - gy
                resid[i] = (ex * ex + ey * ey).squareRoot()
            }
        }
        let div = PhotoMeasures.pairwiseSum(dv) / Double(n)
        let k = 1.0 / (dt * Double(w))
        fs.dt = dt
        fs.dx = cdx * k
        fs.dy = cdy * k
        fs.div = div * k
        fs.mag = max(Double(DSP.pairwiseSum(mag[...]) / Float(n) * Float(k)), (cdx * cdx + cdy * cdy).squareRoot() * k)
        if let s = shift {      // what slid into view has nothing to match: subject motion only where both frames overlap
            let ox = 2 * s.bx, oy = 2 * s.by
            let x0 = max(0, ox), x1 = w + min(0, ox), y0 = max(0, oy), y1 = h + min(0, oy)
            var kept: [Float] = []
            kept.reserveCapacity(max(0, (x1 - x0) * (y1 - y0)))
            for y in y0..<max(y0, y1) { for x in x0..<max(x0, x1) { kept.append(resid[y * w + x]) } }
            resid = kept
        }
        fs.local = Double(DSP.percentile(resid, 99.5) * Float(k))
        var ad = [Float](repeating: 0, count: n)
        for i in 0..<n { ad[i] = abs(Float(b[i]) - Float(a[i])) / Float(255) }
        fs.diff = Double(DSP.pairwiseSum(ad[...]) / Float(n))
        fs.change = Double(DSP.percentile(ad, 99.5))
        if fs.diff < 0.06 {                                         // steady camera: where the moving subject is
            let thr = Float(max(0.08, Double(DSP.percentile(ad, 99)) * 0.5))
            var sx = 0, sy = 0, cnt = 0
            for y in 0..<h {
                for x in 0..<w where ad[y * w + x] > thr { sx += x; sy += y; cnt += 1 }
            }
            if cnt > 6 {
                fs.cx = Double(sx) / Double(cnt) / Double(w)
                fs.cy = Double(sy) / Double(cnt) / Double(h)
            }
        }
        fs.local = max(fs.local, fs.diff < 0.06 ? fs.change * 2.0 : 0.0)
    }

    // MARK: per shot

    /// numpy's mean of a float64 list (pairwise summation).
    static func mean(_ xs: [Double]) -> Double { PhotoMeasures.pairwiseSum(xs) / Double(xs.count) }

    /// cv2.compareHist(..., HISTCMP_BHATTACHARYYA)
    static func bhattacharyya(_ a: [Float], _ b: [Float]) -> Double {
        var s1 = 0.0, s2 = 0.0, r = 0.0
        for i in a.indices {
            s1 += Double(a[i])
            s2 += Double(b[i])
            r += (Double(a[i]) * Double(b[i])).squareRoot()
        }
        s1 *= s2
        s1 = abs(s1) > Double(Float.ulpOfOne) ? 1.0 / s1.squareRoot() : 1.0
        return max(1.0 - r * s1, 0.0).squareRoot()
    }

    static func cuts(_ st: [Stats], thr: Double = 0.55) -> [Int] {
        var cuts = [0]
        for i in 1..<max(1, st.count) {
            let d = bhattacharyya(st[i - 1].hist, st[i].hist)
            let jump = abs(st[i].bright - st[i - 1].bright)
            if (d > thr || (d > 0.4 && jump > 0.15)) && Double(i - cuts.last!) / fps >= 1.0 && st[i].mag < 0.8 { cuts.append(i) }
        }
        return cuts
    }

    static func jitter(_ dx: [Double], _ dy: [Double]) -> Double {
        guard dx.count > 2 else { return 0 }
        let a = Py.diff(dx), b = Py.diff(dy)
        return (mean(zip(a, b).map { $0 * $0 + $1 * $1 })).squareRoot()
    }

    static func sign(_ v: Double) -> Int { v > 0 ? 1 : (v < 0 ? -1 : 0) }

    /// _camera_move: the move and how much the camera shakes, leaving out whip frames at either end.
    static func cameraMove(_ all: [Stats], head: Int, tail: Int) -> (String, Double) {
        var head = head, tail = tail
        if all.count - head - tail < 4 { head = 0; tail = 0 }
        if all.count < 3 { return ("static", 0.0) }
        let fr = Array(all[head..<(all.count - tail)]).dropFirst()
        let dx = fr.map(\.dx), dy = fr.map(\.dy), dv = fr.map(\.div)
        let nominal = fr.map { $0.dt * fps }
        let j = min(jitter(dx, dy), jitter(zip(dx, nominal).map { $0 * $1 }, zip(dy, nominal).map { $0 * $1 }))
        let shake = min(1.0, j / 0.08)
        let mdx = Py.median(dx), mdy = Py.median(dy), mdv = Py.median(dv)
        func sustained(_ v: [Double], _ s: Double) -> Bool {
            Double(v.filter { sign($0) == sign(s) }.count) / Double(v.count) > 0.7
        }
        var move = "static"
        if abs(mdx) > 0.03 && sustained(dx, mdx) {
            move = mdx < 0 ? "pan_right" : "pan_left"
        } else if abs(mdy) > 0.03 && sustained(dy, mdy) {
            move = mdy > 0 ? "tilt_up" : "tilt_down"
        } else if abs(mdv) > 0.012 && sustained(dv, mdv) {
            move = mdv > 0 ? "push_in" : "pull_out"
        }
        if shake > 0.45 && move == "static" { move = "handheld" }
        return (move, Py.round(shake, 3))
    }

    static func whips(_ fr: [Stats]) -> (Bool, Bool) {
        guard fr.count >= 6 else { return (false, false) }
        let medM = Py.median(fr.map(\.mag)) + 1e-6, medS = Py.median(fr.map(\.sharp)) + 1e-6, medD = Py.median(fr.map(\.diff)) + 1e-6
        let k = max(2, Int(0.6 * fps))
        func burst(_ idx: Range<Int>) -> Bool {
            idx.contains { i in fr[i].sharp < 0.5 * medS && (fr[i].mag > max(3 * medM, 0.3) || fr[i].diff > max(3 * medD, 0.04)) }
        }
        return (burst(0..<k), burst((fr.count - k)..<fr.count))
    }

    static func bestWindows(_ fr: [Stats], _ t0: Double, _ t1: Double, _ medSharp: Double) -> [Window] {
        if t1 - t0 < 1.5 { return [Window(t0: t0, t1: t1, score: 0.5, why: "short shot")] }
        var per: [(Double, Double)] = []
        for f in fr {
            var q = min(1.0, f.sharp / (medSharp + 1e-6)) * 0.4
            q += (1 - abs(f.bright - 0.5) * 2) * 0.2
            q += f.local < 0.8 ? min(1.0, f.local / 0.25) * 0.25 : 0.1
            q += f.faces.isEmpty ? 0.0 : 0.15
            q -= f.mag > 0.8 ? min(0.3, abs(f.mag) * 0.2) : 0.0
            per.append((f.t, q))
        }
        var best: [(Window, Int)] = []
        for wl in [3.0, 4.0] {
            if t1 - t0 < wl { continue }
            for i in per.indices {
                let a = per[i].0, b = a + wl
                if b > t1 { break }
                let vals = per.filter { a <= $0.0 && $0.0 < b }.map(\.1)
                if !vals.isEmpty {
                    best.append((Window(t0: Py.round(a, 2), t1: Py.round(b, 2), score: Py.round(mean(vals), 3),
                                        why: "\(Py.fixed(wl, 0))s steady/interesting"), best.count))
                }
            }
        }
        best.sort { $0.0.score != $1.0.score ? $0.0.score > $1.0.score : $0.1 < $1.1 }    // stable, best first
        var picked: [Window] = []
        for (w, _) in best {
            if picked.allSatisfy({ w.t1 <= $0.t0 || w.t0 >= $0.t1 }) { picked.append(w) }
            if picked.count == 3 { break }
        }
        return picked.isEmpty ? [Window(t0: t0, t1: t1, score: 0.5, why: "whole shot")] : picked
    }

    static let peakChange = 0.03
    static let peakApart = 1.0
    static let peakFlat = 0.02

    /// _smooth: subject motion smoothed 1-2-1 (the first frame has none measured: the second stands in, it stays 0).
    static func smooth(_ loc: [Double]) -> [Double] {
        guard loc.count >= 3 else { return loc }
        let p = [loc[1], loc[1]] + loc[1...] + [loc[loc.count - 1]]
        var out = (0..<loc.count).map { k in (p[k] + 2 * p[k + 1] + p[k + 2]) / 4 }
        out[0] = loc[0]
        return out
    }

    /// _flat_centre: the middle frame of the flat top (within peakFlat of the peak) around frame i, inside lo..<hi.
    static func flatCentre(_ loc: [Double], _ i: Int, _ lo: Int, _ hi: Int) -> Int {
        let floor = (1 - peakFlat) * loc[i]
        var a = i, b = i
        while a - 1 >= lo && loc[a - 1] >= floor { a -= 1 }
        while b + 1 < hi && loc[b + 1] >= floor { b += 1 }
        return (a + b + 1) / 2
    }

    static let apexRise = 0.15, apexSide = 2.0, apexSlack = 0.02

    /// _apex: a jump's top, where the moving subject is highest in an arc (still camera only): (top, arc start, arc end).
    static func apex(_ fr: [Stats], move: String) -> (Double, Double, Double)? {
        guard move == "static" || move == "handheld" else { return nil }
        let pts = fr.compactMap { f -> (Double, Double)? in
            guard let cy = f.cy, f.local > 0.15 else { return nil }
            return (f.t, cy)
        }
        guard pts.count >= 5 else { return nil }
        let t = pts.map(\.0), y = pts.map(\.1)
        var best: (k: Int, y: Double, a: Int, b: Int)?
        for k in 1..<(y.count - 1) {
            guard y[k] <= y[k - 1] && y[k] <= y[k + 1] else { continue }
            var a = k
            while a - 1 >= 0 && y[a - 1] >= y[a] - apexSlack && t[k] - t[a - 1] <= apexSide { a -= 1 }
            var b = k
            while b + 1 < y.count && y[b + 1] >= y[b] - apexSlack && t[b + 1] - t[k] <= apexSide { b += 1 }
            let up = a < k ? y[a..<k].max()! : -1.0
            let down = k < b ? y[(k + 1)...b].max()! : -1.0
            if up - y[k] >= apexRise && down - y[k] >= apexRise && (best == nil || y[k] < best!.y) {
                best = (k, y[k], a, b)
            }
        }
        guard let top = best else { return nil }
        let k = top.k
        let lo = y[k - 1], mid = y[k], hi = y[k + 1]
        let den = lo - 2 * mid + hi
        let off = den > 1e-9 ? 0.5 * (lo - hi) / den : 0.0
        let at = t[k] + off * (t[k + 1] - t[k - 1]) / 2
        var j = 0
        for i in fr.indices where abs(fr[i].t - at) < abs(fr[j].t - at) { j = i }
        return (fr[j].t, t[top.a], t[top.b])
    }

    /// _peaks: moments of strongest subject motion, only real bursts (see the desktop's notes).
    static func peaks(_ fr: [Stats], move: String) -> [Double] {
        guard fr.count >= 5 else { return [] }
        let raw = fr.map(\.local)
        let glob = Py.median(fr.map(\.mag)), med = Py.median(raw)
        let loc = smooth(raw)
        let moving = move != "static" && move != "handheld"
        var out: [(Double, Double)] = []
        for i in 1..<(loc.count - 1) {
            guard loc[i] >= loc[i - 1] && loc[i] >= loc[i + 1] && loc[i] > max(1.4 * med, 0.15) && fr[i].change >= peakChange else { continue }
            let before = Array(loc[max(1, i - 2)..<i]), after = Array(loc[(i + 1)..<min(loc.count, i + 3)])
            if moving && ((!before.isEmpty && loc[i] <= 1.4 * mean(before)) || loc[i] <= 1.4 * mean(after)) { continue }
            out.append((loc[i], fr[flatCentre(loc, i, 1, loc.count)].t))
        }
        if out.isEmpty && move == "static" && med > 0.3 && glob < 0.1 {
            let a = Int(Double(loc.count) * 0.1), b = max(Int(Double(loc.count) * 0.9), a + 1)
            var j = a
            for i in a..<b where loc[i] > loc[j] { j = i }
            out.append((loc[j], fr[flatCentre(loc, j, a, b)].t))
        }
        // the two strongest distinct moments: peaks closer than peakApart are one burst (which frame wins is noise)
        out.sort { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 > $1.1 }
        var picked: [(Double, Double)] = []
        if let top = apex(fr, move: move) {       // a jump: its top is the moment; take-off and landing are part of it
            picked.append((Double.infinity, top.0))
            out = out.filter { !(top.1 <= $0.1 && $0.1 <= top.2) }
        }
        for p in out where picked.allSatisfy({ abs(p.1 - $0.1) >= peakApart }) {
            picked.append(p)
            if picked.count == 2 { break }
        }
        return picked.map { Py.round($0.1, 2) }
    }

    /// _track: the subject's position about twice a second: the biggest face, else the centre of the local motion.
    static func track(_ fr: [Stats]) -> [[Double]] {
        let step = max(1, Int(fps / 2))
        var out: [[Double]] = []
        for f in stride(from: 0, to: fr.count, by: step).map({ fr[$0] }) {
            if let b = f.faces.max(by: { $0.w * $0.h < $1.w * $1.h }) {
                out.append([Py.round(f.t, 2), Py.round(b.x, 3), Py.round(b.y, 3)])
            } else if let cx = f.cx, f.local > 0.12 {
                let cy = f.cy ?? 0.5
                out.append([Py.round(f.t, 2), Py.round(cx, 3), Py.round(cy == 0 ? 0.5 : cy, 3)])
            }
        }
        return out
    }
}
