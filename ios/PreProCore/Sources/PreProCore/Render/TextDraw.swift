import CoreGraphics
import CoreText
import Foundation

/// Words on the reel as the desktop's export draws them — its subtitle writer (timeline/captions.py `write_ass`) burned
/// in by libass — drawn here with Core Text: the bundled fonts (Resources/fonts, copied from the desktop's assets/fonts
/// before every build), sized as libass sizes them (an ASS font size is the font's Windows ascent + descent, VSFilter's
/// cell height, and lines are one size apart), placed by the same anchors and margins, with the same soft edge, drop
/// shadow and fades. Checked against frames libass drew (Golden/render/text.json).
public enum TextDraw {
    // MARK: - fonts

    struct Face {
        let family: String
        let weight: Int
        let descriptor: CTFontDescriptor
        let cellPerEm: Double                  // (winAscent + winDescent) / unitsPerEm
        let ascent: Double                     // winAscent / (winAscent + winDescent): the baseline within a line
    }

    static let faces: [Face] = {
        guard let dir = Bundle.module.url(forResource: "fonts", withExtension: nil),
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        var out: [Face] = []
        for name in names.sorted() where name.hasSuffix(".ttf") || name.hasSuffix(".otf") {
            let url = dir.appendingPathComponent(name)
            guard let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor], let d = descs.first else { continue }
            let font = CTFontCreateWithFontDescriptor(d, 100, nil)
            let upm = Double(CTFontGetUnitsPerEm(font))
            guard let m = os2(font), m.winAscent + m.winDescent > 0, upm > 0 else { continue }
            out.append(Face(family: CTFontCopyFamilyName(font) as String, weight: m.weight, descriptor: d,
                            cellPerEm: (m.winAscent + m.winDescent) / upm, ascent: m.winAscent / (m.winAscent + m.winDescent)))
        }
        return out
    }()

    /// usWinAscent, usWinDescent and usWeightClass from a font's OS/2 table.
    static func os2(_ font: CTFont) -> (winAscent: Double, winDescent: Double, weight: Int)? {
        guard let table = CTFontCopyTable(font, CTFontTableTag(kCTFontTableOS2), CTFontTableOptions()) else { return nil }
        let data = table as Data
        guard data.count >= 78 else { return nil }
        func u16(_ o: Int) -> Int { Int(data[data.startIndex + o]) << 8 | Int(data[data.startIndex + o + 1]) }
        return (Double(u16(74)), Double(u16(76)), u16(4))
    }

    /// The face libass picks for a family: the one whose weight is nearest what the style asks (700 bold, 400 not).
    static func face(_ family: String, bold: Bool) -> Face? {
        let want = bold ? 700 : 400
        let same = faces.filter { $0.family.caseInsensitiveCompare(family) == .orderedSame }
        return (same.isEmpty ? faces.filter { $0.family == "Montserrat" } : same)
            .min { abs($0.weight - want) < abs($1.weight - want) }
    }

    // MARK: - what a text item looks like (write_ass)

    /// An ASS colour "&HAABBGGRR" as RGBA (ASS alpha 0 = opaque).
    static func color(_ ass: String) -> (r: Double, g: Double, b: Double, a: Double) {
        let hex = ass.replacingOccurrences(of: "&H", with: "").replacingOccurrences(of: "&", with: "")
        let v = UInt32(hex, radix: 16) ?? 0
        return (Double(v & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double((v >> 16) & 0xFF) / 255, Double(255 - (v >> 24) & 0xFF) / 255)
    }

    /// One text item as the subtitle writer sets it out.
    public struct Event: Sendable {
        public var lines: [String]
        public var family: String
        public var bold: Bool
        public var fs: Double                  // the event's font size (\fs, or the style's)
        public var primary: String
        public var outlineColor: String
        public var backColor: String
        public var outline: Double             // border width, px
        public var shadow: Double              // shadow depth, px
        public var blur: Double                // \blur
        public var fadeIn: Double              // ms
        public var fadeOut: Double
        public var popIn: Bool                 // \fscx92\fscy92\t(0,140,\fscx100\fscy100)
        public var align: Int                  // numpad alignment
        public var pos: (x: Double, y: Double)?
        public var marginL: Double
        public var marginR: Double
        public var marginV: Double
        public var start: Double               // s, at the subtitle file's centiseconds
        public var end: Double
    }

    /// The ASS time of a timeline time: centiseconds, as `_ts` writes them.
    static func centis(_ t: Double) -> Double {
        let t = max(0.0, t)
        let h = (t / 3600).rounded(.down), m = (t.truncatingRemainder(dividingBy: 3600) / 60).rounded(.down)
        let s = Double(String(format: "%05.2f", t.truncatingRemainder(dividingBy: 60))) ?? 0
        return h * 3600 + m * 60 + s
    }

    /// `write_ass` for one text item of a W×H timeline (no captions on screen: the photo formats have none).
    public static func event(_ it: Item, W: Int, H: Int, layoutTop: Double = 0) -> Event? {
        guard it.kind == "text", let raw = it.text, !raw.isEmpty else { return nil }
        let vertical = H > W
        let safe = TextLayout.safe(vertical: vertical)
        let top = max(safe.top, layoutTop + 0.02), bottom = safe.bottom, side = safe.side
        let name = TextLayout.metrics.styles[it.style ?? ""] != nil ? it.style! : "title"
        guard let st = TextLayout.metrics.styles[name] else { return nil }
        let Wd = Double(W), Hd = Double(H)
        let styleFs = (Hd * st.size * (vertical ? 1.0 : 0.9)).rounded(.towardZero)
        var outline = max(2, (styleFs / 14).rounded(.down)), shadow = max(1, (outline / 2).rounded(.down))
        var back = "&H80000000"
        if name == "photo" || name == "stamp" {
            outline = max(1, (styleFs / 40).rounded(.down))
            shadow = max(2, (styleFs / 16).rounded(.down))
            back = "&H70000000"
        }
        var align = ["hook", "title", "card"].contains(name) ? 8 : 2
        var marginV = ["hook", "title", "card"].contains(name) ? (Hd * top).rounded(.towardZero) : (Hd * bottom).rounded(.towardZero)
        if name == "card" {
            align = 7
            marginV = (Hd * top).rounded(.towardZero)
        }
        let marginL = (Wd * side).rounded(.towardZero)
        let shown = (st.upper ? raw.uppercased() : raw).replacingOccurrences(of: "{", with: "(").replacingOccurrences(of: "}", with: ")")
        var ev = Event(lines: shown.components(separatedBy: "\n"), family: st.font, bold: st.bold == -1, fs: styleFs, primary: st.primary,
                       outlineColor: st.outline, backColor: back, outline: outline, shadow: shadow, blur: 0, fadeIn: 120, fadeOut: 160,
                       popIn: true, align: align, pos: nil, marginL: marginL, marginR: marginL, marginV: marginV,
                       start: centis(it.recIn), end: centis(it.recOut))
        let cx = Double(W / 2)
        if name == "stamp" {                                  // a time stamp: small, top centre (low when a face is up there)
            let low = it.position == "lower"
            ev.fadeIn = 90
            ev.fadeOut = 120
            ev.popIn = false
            ev.blur = 1
            ev.align = low ? 2 : 8
            ev.pos = (x: cx, y: low ? (Hd * (1 - bottom)).rounded(.towardZero) : (Hd * (top + 0.012)).rounded(.towardZero))
            return ev
        }
        if name == "photo" {                                  // words on a photo: balanced lines, a gentle fade, a soft shadow
            let sc = it.textScale ?? 1.0
            ev.lines = TextLayout.textBlock(raw, style: name, width: W, height: H, scale: sc).lines
                .map { $0.replacingOccurrences(of: "{", with: "(").replacingOccurrences(of: "}", with: ")") }
            if sc < 0.999 { ev.fs = (Hd * st.size * (vertical ? 1.0 : 0.9) * sc).rounded(.towardZero) }
            ev.fadeIn = 180
            ev.fadeOut = 180
            ev.popIn = false
            ev.blur = 2
        }
        if let ty = it.textY {                                // placed in the free space beside a face
            ev.align = 5
            ev.pos = (x: cx, y: (Hd * ty).rounded(.towardZero))
        } else if it.position == "center" {                  // in the middle, where the eye already is
            ev.align = 5
            ev.pos = (x: cx, y: (Hd * 0.46).rounded(.towardZero))
        } else if it.position == "upper" {
            ev.align = 8
            ev.pos = (x: cx, y: (Hd * (top + 0.04)).rounded(.towardZero))
        } else if name == "cta" {
            ev.fadeIn = 150
            ev.fadeOut = 200
            ev.popIn = false
            ev.align = 2
            ev.pos = (x: cx, y: (Hd * (1 - bottom) - Hd * 0.02).rounded(.towardZero))
        }
        return ev
    }

    // MARK: - drawing

    /// libass's fade at `now` ms into an event of `dur` ms: its alpha (0 opaque … 255 clear), as a whole number.
    static func fadeAlpha(now: Double, dur: Double, fadeIn: Double, fadeOut: Double) -> Int {
        let t3 = dur - fadeOut
        if now < 0 { return 255 }
        if now < fadeIn { return Int(255 * (1 - now / fadeIn)) }
        if now < t3 { return 0 }
        if now < dur { return Int(255 * ((now - t3) / max(dur - t3, 1e-9))) }
        return 255
    }

    /// The whole milliseconds a frame shows, as ffmpeg's subtitle filter hands them to libass.
    public static func frameMillis(_ k: Int, fps: Double) -> Double { (Double(k) * 1000 / fps + 1e-6).rounded(.down) }

    /// Draws `ev` as it is at frame `k` into `ctx`, whose user space is the W×H frame (y up, as Core Graphics has it);
    /// `scale` = device pixels per frame pixel (a preview draws smaller), for the shadow's offset and blur.
    public static func draw(_ ev: Event, frame k: Int, fps: Double, in ctx: CGContext, W: Int, H: Int, scale: Double = 1) {
        let now = frameMillis(k, fps: fps), start = (ev.start * 1000).rounded(), end = (ev.end * 1000).rounded()
        guard now >= start && now < end else { return }
        let fade = fadeAlpha(now: now - start, dur: end - start, fadeIn: ev.fadeIn, fadeOut: ev.fadeOut)
        guard fade < 255 else { return }
        guard let face = face(ev.family, bold: ev.bold) else { return }
        let em = ev.fs / face.cellPerEm
        let font = CTFontCreateWithFontDescriptor(face.descriptor, em, nil)
        let fakeBold = ev.bold && face.weight < 550                // libass emboldens a regular face asked to be bold
        let asc = ev.fs * face.ascent
        // lines as Core Text sets them (kerning on, as libass shapes them)
        var lines = ev.lines
        let room = Double(W) - ev.marginL - ev.marginR
        func width(_ s: String) -> Double {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            return CTLineGetTypographicBounds(line, nil, nil, nil)
        }
        if lines.count == 1, width(lines[0]) > room {          // WrapStyle 0: libass breaks a line too wide for the frame
            lines = TextLayout.balanceLines(lines[0], cap: room, measure: width)
        }
        let blockH = Double(lines.count) * ev.fs
        let ax = ev.pos?.x ?? (ev.align % 3 == 1 ? ev.marginL : ev.align % 3 == 0 ? Double(W) - ev.marginR : (ev.marginL + Double(W) - ev.marginR) / 2)
        let ay = ev.pos?.y ?? (ev.align >= 7 ? ev.marginV : ev.align <= 3 ? Double(H) - ev.marginV : Double(H) / 2)
        let blockTop = ev.align >= 7 ? ay : ev.align <= 3 ? ay - blockH : ay - blockH / 2
        // glyph outlines, placed (y down: frame pixels from the top)
        let path = CGMutablePath()
        for (i, s) in lines.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)
            let left = ev.align % 3 == 1 ? ax : ev.align % 3 == 0 ? ax - w : ax - w / 2
            let baseline = blockTop + Double(i) * ev.fs + asc
            for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
                let n = CTRunGetGlyphCount(run)
                guard n > 0 else { continue }
                let attrs = CTRunGetAttributes(run) as NSDictionary
                let runFont = attrs[kCTFontAttributeName as String].map { $0 as! CTFont } ?? font
                var glyphs = [CGGlyph](repeating: 0, count: n), points = [CGPoint](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: n), &points)
                for g in 0..<n {
                    guard let gp = CTFontCreatePathForGlyph(runFont, glyphs[g], nil) else { continue }
                    // glyph space is y up; the frame here is y down, Core Graphics' user space y up again
                    let t = CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: left + points[g].x, ty: Double(H) - (baseline - points[g].y))
                    path.addPath(gp, transform: t)
                }
            }
        }
        // the pop-in of titles: 92 % → 100 % over the first 140 ms, about the anchor
        var shape: CGPath = path
        if ev.popIn {
            let s = 0.92 + 0.08 * min(1, max(0, (now - start) / 140))
            if s < 0.9999 {
                let c = CGPoint(x: ax, y: Double(H) - ay)
                var t = CGAffineTransform(translationX: c.x, y: c.y).scaledBy(x: s, y: s).translatedBy(x: -c.x, y: -c.y)
                shape = path.copy(using: &t) ?? path
            }
        }
        let fill = color(ev.primary), edge = color(ev.outlineColor), back = color(ev.backColor)
        let blur = 2 * 0.849 * ev.blur * scale                  // libass \blur b ≈ a Gaussian of σ 0.85·b; a Core Graphics blur is 2σ
        let far = Double(W) * 4                                 // shapes drawn far off the frame cast their shadows onto it
        ctx.saveGState()
        ctx.setAlpha(CGFloat(Double(255 - fade) / 255))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setShouldAntialias(true)
        ctx.setLineJoin(.round)
        func ghost(_ dx: Double, _ dy: Double, _ c: (r: Double, g: Double, b: Double, a: Double), stroke: Double, filled: Bool) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: (far + dx) * scale, height: -dy * scale), blur: CGFloat(blur),
                          color: CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a))
            ctx.translateBy(x: -far, y: 0)
            ctx.addPath(shape)
            ctx.setLineWidth(CGFloat(stroke))
            ctx.setStrokeColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.drawPath(using: filled ? .fillStroke : .stroke)
            ctx.restoreGState()
        }
        if ev.shadow > 0 && back.a > 0 { ghost(ev.shadow, ev.shadow, back, stroke: 2 * ev.outline, filled: true) }   // the shadow
        if ev.outline > 0 && edge.a > 0 { ghost(0, 0, edge, stroke: 2 * ev.outline, filled: false) }                   // the edge
        ctx.addPath(shape)                                                                                               // the letters
        ctx.setFillColor(CGColor(srgbRed: fill.r, green: fill.g, blue: fill.b, alpha: fill.a))
        if fakeBold {
            ctx.setLineWidth(CGFloat(em / 64))
            ctx.setStrokeColor(CGColor(srgbRed: fill.r, green: fill.g, blue: fill.b, alpha: fill.a))
            ctx.drawPath(using: .fillStroke)
        } else {
            ctx.fillPath()
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}
