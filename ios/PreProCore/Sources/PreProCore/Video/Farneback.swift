import Foundation

/// OpenCV's dense optical flow, `cv2.calcOpticalFlowFarneback(prev, next, flow, 0.5, 3, 15, 3, 5, 1.2, flags)`, as the
/// desktop's video analysis calls it, computed the way OpenCV computes it: float where OpenCV uses float, double where
/// it uses double, the same borders and the same pyramid. (Checked against cv2 to 1e-4 px through a plain re-implementation,
/// scripts/reference/farneback.py; the parity tests then check the phone against the desktop's numbers.)
enum Farneback {
    static let pyrScale = 0.5, levels = 3, winSize = 15, iterations = 3, polyN = 5, polySigma = 1.2

    /// The flow from `a` to `b` (8-bit grey, `w`×`h`): 2 floats (dx, dy) a pixel, row-major. `initial`: a constant
    /// starting flow (OPTFLOW_USE_INITIAL_FLOW), else none.
    static func flow(_ a: [UInt8], _ b: [UInt8], width W0: Int, height H0: Int, initial: (Float, Float)? = nil) -> [Float] {
        var scale = 1.0
        var top = 0
        while top < levels {
            scale *= pyrScale
            if Double(W0) * scale < 32 || Double(H0) * scale < 32 { break }
            top += 1
        }
        let fa = a.map { Float($0) }, fb = b.map { Float($0) }
        var prev: [Float]? = nil
        var prevW = 0, prevH = 0
        for k in stride(from: top, through: 0, by: -1) {
            var s = 1.0
            for _ in 0..<k { s *= pyrScale }
            let sigma = (1.0 / s - 1) * 0.5
            let W = Int((Double(W0) * s).rounded(.toNearestOrEven)), H = Int((Double(H0) * s).rounded(.toNearestOrEven))
            var flow: [Float]
            if let p = prev {
                flow = resizeLinear(p, prevW, prevH, 2, W, H)
                let up = Float(1.0 / pyrScale)
                for i in flow.indices { flow[i] *= up }
            } else {
                flow = [Float](repeating: 0, count: W * H * 2)
                if let start = initial {
                    let fx = start.0 * Float(s), fy = start.1 * Float(s)
                    for i in 0..<(W * H) {
                        flow[2 * i] = fx
                        flow[2 * i + 1] = fy
                    }
                }
            }
            var R: [[Float]] = []
            for img in [fa, fb] {
                var f = gauss(img, W0, H0, sigma)
                if W != W0 || H != H0 { f = resizeLinear(f, W0, H0, 1, W, H) }
                R.append(polyExp(f, W, H))
            }
            var M = updateMatrices(R[0], R[1], flow, W, H)
            for i in 0..<iterations {
                updateFlowBlur(R[0], R[1], &flow, &M, W, H, update: i < iterations - 1)
            }
            prev = flow
            prevW = W
            prevH = H
        }
        return prev ?? []
    }

    // MARK: smoothing and resizing

    /// The blur before each pyramid level, as OpenCV's Farneback does it: cv2.GaussianBlur with a kernel of
    /// `cvRound(5σ) | 1` taps (at least 3), border reflect-101. A landscape frame stops at the 3-tap levels; a portrait
    /// one (160×284) goes a level deeper, where σ = 1.5 takes 9 taps — 3 there put the whole flow of vertical video out.
    static func gauss(_ img: [Float], _ W: Int, _ H: Int, _ sigma: Double) -> [Float] {
        let size = sigma <= 0 ? 3 : max(Int((sigma * 5).rounded(.toNearestOrEven)) | 1, 3)
        if size == 3 { return gauss3(img, W, H, sigma) }
        let n = size / 2
        let e = (-n...n).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let sum = e.reduce(0, +)
        let k = e.map { Float($0 / sum) }
        func refl(_ i: Int, _ m: Int) -> Int { m == 1 ? 0 : (i < 0 ? -i : (i >= m ? 2 * m - 2 - i : i)) }
        // rows: the taps in order (OpenCV's row filter); columns: the centre, then each pair (its symmetric column filter)
        var tmp = [Float](repeating: 0, count: W * H)
        for y in 0..<H {
            let r = y * W
            for x in 0..<W {
                var acc: Float = 0
                for j in 0..<size { acc = acc + img[r + refl(x - n + j, W)] * k[j] }
                tmp[r + x] = acc
            }
        }
        var out = [Float](repeating: 0, count: W * H)
        for y in 0..<H {
            for x in 0..<W {
                var acc = tmp[y * W + x] * k[n]
                for j in 1...n { acc = acc + (tmp[refl(y - j, H) * W + x] + tmp[refl(y + j, H) * W + x]) * k[n + j] }
                out[y * W + x] = acc
            }
        }
        return out
    }

    /// cv2.GaussianBlur(img, (3, 3), sigma) on float32, border reflect-101 (sigma ≤ 0: OpenCV's fixed 1-2-1 kernel).
    static func gauss3(_ img: [Float], _ W: Int, _ H: Int, _ sigma: Double) -> [Float] {
        var k: [Float]
        if sigma <= 0 {
            k = [0.25, 0.5, 0.25]
        } else {
            let e = [-1.0, 0, 1].map { exp(-($0 * $0) / (2 * sigma * sigma)) }
            let sum = e.reduce(0, +)
            k = e.map { Float($0 / sum) }
        }
        func refl(_ i: Int, _ n: Int) -> Int { n == 1 ? 0 : (i < 0 ? -i : (i >= n ? 2 * n - 2 - i : i)) }
        var tmp = [Float](repeating: 0, count: W * H)
        for y in 0..<H {
            let r = y * W
            for x in 0..<W {
                tmp[r + x] = (img[r + refl(x - 1, W)] * k[0] + img[r + x] * k[1]) + img[r + refl(x + 1, W)] * k[2]
            }
        }
        var out = [Float](repeating: 0, count: W * H)
        for y in 0..<H {
            let up = refl(y - 1, H) * W, mid = y * W, down = refl(y + 1, H) * W
            for x in 0..<W {
                out[mid + x] = (tmp[up + x] * k[0] + tmp[mid + x] * k[1]) + tmp[down + x] * k[2]
            }
        }
        return out
    }

    /// cv2.resize(..., INTER_LINEAR) of a float32 image with `c` channels: half-pixel centres, clamped at the edges.
    static func resizeLinear(_ src: [Float], _ W: Int, _ H: Int, _ c: Int, _ W2: Int, _ H2: Int) -> [Float] {
        func taps(_ nOut: Int, _ nIn: Int) -> [(Int, Int, Float, Float)] {
            let s = Double(nIn) / Double(nOut)
            return (0..<nOut).map { d in
                let f = (Double(d) + 0.5) * s - 0.5
                var i = Int(f.rounded(.down)), t = f - Double(i)
                if i < 0 { i = 0; t = 0 }
                if i >= nIn - 1 { i = nIn - 1; t = 0 }
                return (i, min(i + 1, nIn - 1), Float(1 - t), Float(t))
            }
        }
        let tx = taps(W2, W), ty = taps(H2, H)
        var out = [Float](repeating: 0, count: W2 * H2 * c)
        var r0 = [Float](repeating: 0, count: W2 * c), r1 = r0
        for (y, (y0, y1, wy0, wy1)) in ty.enumerated() {
            for (x, (x0, x1, wx0, wx1)) in tx.enumerated() {
                for ch in 0..<c {
                    r0[x * c + ch] = src[(y0 * W + x0) * c + ch] * wx0 + src[(y0 * W + x1) * c + ch] * wx1
                    r1[x * c + ch] = src[(y1 * W + x0) * c + ch] * wx0 + src[(y1 * W + x1) * c + ch] * wx1
                }
            }
            for i in 0..<(W2 * c) { out[y * W2 * c + i] = r0[i] * wy0 + r1[i] * wy1 }
        }
        return out
    }

    // MARK: polynomial expansion

    struct Gaussian {
        var g: [Float], xg: [Float], xxg: [Float]          // index n + x for x in −n…n
        var ig11: Double, ig03: Double, ig33: Double, ig55: Double
    }

    /// FarnebackPrepareGaussian: the weights and the four entries of the inverse moment matrix the expansion needs.
    static let gaussian: Gaussian = {
        let n = polyN, sigma = polySigma
        var g = [Float](repeating: 0, count: 2 * n + 1)
        var s = 0.0
        for x in -n...n {
            g[x + n] = Float(exp(-Double(x * x) / (2 * sigma * sigma)))
            s += Double(g[x + n])
        }
        s = 1.0 / s
        var xg = g, xxg = g
        for x in -n...n {
            g[x + n] = Float(Double(g[x + n]) * s)
            xg[x + n] = Float(Double(x) * Double(g[x + n]))
            xxg[x + n] = Float(Double(x * x) * Double(g[x + n]))
        }
        var G = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 6)
        for y in -n...n {
            for x in -n...n {
                let gy = Double(g[y + n]), gx = Double(g[x + n]), dx = Double(x), dy = Double(y)
                G[0][0] += gy * gx
                G[1][1] += gy * gx * dx * dx
                G[3][3] += gy * gx * dx * dx * dx * dx
                G[5][5] += gy * gx * dx * dx * dy * dy
            }
        }
        G[2][2] = G[1][1]; G[0][3] = G[1][1]; G[0][4] = G[1][1]; G[3][0] = G[1][1]; G[4][0] = G[1][1]
        G[4][4] = G[3][3]
        G[3][4] = G[5][5]; G[4][3] = G[5][5]
        let inv = invert(G)
        return Gaussian(g: g, xg: xg, xxg: xxg, ig11: inv[1][1], ig03: inv[0][3], ig33: inv[3][3], ig55: inv[5][5])
    }()

    /// Gauss–Jordan inverse with partial pivoting (the matrix is small and well conditioned).
    static func invert(_ m: [[Double]]) -> [[Double]] {
        let n = m.count
        var a = m
        var inv = (0..<n).map { i in (0..<n).map { $0 == i ? 1.0 : 0.0 } }
        for col in 0..<n {
            var p = col
            for r in (col + 1)..<n where abs(a[r][col]) > abs(a[p][col]) { p = r }
            a.swapAt(col, p)
            inv.swapAt(col, p)
            let d = a[col][col]
            for j in 0..<n { a[col][j] /= d; inv[col][j] /= d }
            for r in 0..<n where r != col {
                let f = a[r][col]
                if f == 0 { continue }
                for j in 0..<n { a[r][j] -= f * a[col][j]; inv[r][j] -= f * inv[col][j] }
            }
        }
        return inv
    }

    /// FarnebackPolyExp: each pixel's neighbourhood fitted with a quadratic polynomial (5 floats a pixel).
    static func polyExp(_ src: [Float], _ W: Int, _ H: Int) -> [Float] {
        let n = polyN, gs = gaussian
        let g = gs.g, xg = gs.xg, xxg = gs.xxg
        var dst = [Float](repeating: 0, count: W * H * 5)
        var row = [Float](repeating: 0, count: (W + 2 * n) * 3)
        for y in 0..<H {
            let g0 = g[n]
            for x in 0..<W {
                row[(x + n) * 3] = src[y * W + x] * g0
                row[(x + n) * 3 + 1] = 0
                row[(x + n) * 3 + 2] = 0
            }
            for k in 1...n {
                let gk = g[n + k], xgk = xg[n + k], xxgk = xxg[n + k]
                let s0 = max(y - k, 0) * W, s1 = min(y + k, H - 1) * W
                for x in 0..<W {
                    let a = src[s0 + x], b = src[s1 + x]
                    let p = a + b
                    let i = (x + n) * 3
                    row[i] = row[i] + gk * p
                    row[i + 1] = row[i + 1] + xgk * (b - a)
                    row[i + 2] = row[i + 2] + xxgk * p
                }
            }
            for x in 0..<n {                                    // replicate the edge columns
                for c in 0..<3 {
                    row[x * 3 + c] = row[n * 3 + c]
                    row[(W + n + x) * 3 + c] = row[(W + n - 1) * 3 + c]
                }
            }
            for x in 0..<W {
                let c = (x + n) * 3
                let d0 = Double(g[n])
                var b1 = Double(row[c]) * d0, b2 = 0.0, b3 = Double(row[c + 1]) * d0
                var b4 = 0.0, b5 = Double(row[c + 2]) * d0, b6 = 0.0
                for k in 1...n {
                    let p = c + k * 3, m = c - k * 3
                    let tg = Double(row[p] + row[m])
                    let gk = Double(g[n + k]), xgk = Double(xg[n + k]), xxgk = Double(xxg[n + k])
                    b1 += tg * gk
                    b4 += tg * xxgk
                    b2 += Double(row[p] - row[m]) * xgk
                    b3 += Double(row[p + 1] + row[m + 1]) * gk
                    b6 += Double(row[p + 1] - row[m + 1]) * xgk
                    b5 += Double(row[p + 2] + row[m + 2]) * gk
                }
                let o = (y * W + x) * 5
                dst[o + 1] = Float(b2 * gs.ig11)
                dst[o] = Float(b3 * gs.ig11)
                dst[o + 3] = Float(b1 * gs.ig03 + b4 * gs.ig33)
                dst[o + 2] = Float(b1 * gs.ig03 + b5 * gs.ig33)
                dst[o + 4] = Float(b6 * gs.ig55)
            }
        }
        return dst
    }

    // MARK: the flow update

    static let border: [Float] = [0.14, 0.14, 0.4472, 0.4472, 0.4472]

    /// FarnebackUpdateMatrices: the per-pixel system the flow solves, from the expansions at the flow's displaced spot.
    static func updateMatrices(_ R0: [Float], _ R1: [Float], _ flow: [Float], _ W: Int, _ H: Int) -> [Float] {
        var M = [Float](repeating: 0, count: W * H * 5)
        let half: Float = 0.5, quarter: Float = 0.25, one: Float = 1
        for y in 0..<H {
            for x in 0..<W {
                let i = y * W + x
                let dx = flow[2 * i], dy = flow[2 * i + 1]
                var fx = Float(x) + dx, fy = Float(y) + dy
                let x1 = Int(fx.rounded(.down)), y1 = Int(fy.rounded(.down))
                fx -= Float(x1)
                fy -= Float(y1)
                let r0 = i * 5
                var r2: Float, r3: Float, r4: Float, r5: Float, r6: Float
                if x1 >= 0 && x1 < W - 1 && y1 >= 0 && y1 < H - 1 {
                    let a00 = (one - fx) * (one - fy), a01 = fx * (one - fy), a10 = (one - fx) * fy, a11 = fx * fy
                    let p00 = (y1 * W + x1) * 5, p01 = p00 + 5, p10 = p00 + W * 5, p11 = p10 + 5
                    func at(_ c: Int) -> Float { ((a00 * R1[p00 + c] + a01 * R1[p01 + c]) + a10 * R1[p10 + c]) + a11 * R1[p11 + c] }
                    r2 = at(0); r3 = at(1); r4 = at(2); r5 = at(3); r6 = at(4)
                    r4 = (R0[r0 + 2] + r4) * half
                    r5 = (R0[r0 + 3] + r5) * half
                    r6 = (R0[r0 + 4] + r6) * quarter
                } else {
                    r2 = 0; r3 = 0
                    r4 = R0[r0 + 2]
                    r5 = R0[r0 + 3]
                    r6 = R0[r0 + 4] * half
                }
                r2 = (R0[r0] - r2) * half
                r3 = (R0[r0 + 1] - r3) * half
                r2 = (r2 + r4 * dy) + r6 * dx
                r3 = (r3 + r6 * dy) + r5 * dx
                if !(x >= 5 && x < W - 5 && y >= 5 && y < H - 5) {
                    var sc: Float = (x < 5 ? border[x] : one) * (x >= W - 5 ? border[W - x - 1] : one)
                    sc = sc * (y < 5 ? border[y] : one)
                    sc = sc * (y >= H - 5 ? border[H - y - 1] : one)
                    r2 *= sc; r3 *= sc; r4 *= sc; r5 *= sc; r6 *= sc
                }
                M[r0] = r4 * r4 + r6 * r6
                M[r0 + 1] = (r4 + r5) * r6
                M[r0 + 2] = r5 * r5 + r6 * r6
                M[r0 + 3] = r4 * r2 + r6 * r3
                M[r0 + 4] = r6 * r2 + r5 * r3
            }
        }
        return M
    }

    /// FarnebackUpdateFlow_Blur: the flow from the box-averaged systems (winSize × winSize, edges replicated), in double.
    static func updateFlowBlur(_ R0: [Float], _ R1: [Float], _ flow: inout [Float], _ M: inout [Float], _ W: Int, _ H: Int,
                               update: Bool) {
        let m = winSize / 2
        let scale = 1.0 / Double(winSize * winSize)
        let PW = W + 2 * m
        var vs = [Double](repeating: 0, count: H * PW * 5)      // column sums of the replicated rows y−m…y+m
        for y in 0..<H {
            for px in 0..<PW {
                let x = min(max(px - m, 0), W - 1)
                for c in 0..<5 {
                    var acc = 0.0
                    for yy in (y - m)...(y + m) {
                        let ry = min(max(yy, 0), H - 1)
                        acc += Double(M[(ry * W + x) * 5 + c])
                    }
                    vs[(y * PW + px) * 5 + c] = acc
                }
            }
        }
        for y in 0..<H {
            for x in 0..<W {
                var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0, s4 = 0.0
                for px in x..<(x + 2 * m + 1) {
                    let o = (y * PW + px) * 5
                    s0 += vs[o]; s1 += vs[o + 1]; s2 += vs[o + 2]; s3 += vs[o + 3]; s4 += vs[o + 4]
                }
                let g11 = s0 * scale, g12 = s1 * scale, g22 = s2 * scale, h1 = s3 * scale, h2 = s4 * scale
                let idet = 1.0 / (g11 * g22 - g12 * g12 + 1e-3)
                flow[2 * (y * W + x)] = Float((g11 * h2 - g12 * h1) * idet)
                flow[2 * (y * W + x) + 1] = Float((g22 * h1 - g12 * h2) * idet)
            }
        }
        if update { M = updateMatrices(R0, R1, flow, W, H) }
    }
}
