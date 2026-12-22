import SwiftUI

/// Leest het d-attribuut van een SVG-pad, zodat pictogrammen precies het ontwerp volgen.
public enum SvgPath {
    public static func parse(_ d: String) -> Path {
        var p = Path()
        let s = Array(d.utf8)
        var i = 0
        var cur = CGPoint.zero, start = CGPoint.zero, lastCtl: CGPoint? = nil
        var cmd: UInt8 = 0

        func skip() { while i < s.count, s[i] == 32 || s[i] == 44 || s[i] == 10 || s[i] == 9 || s[i] == 13 { i += 1 } }
        func hasNumber() -> Bool {
            skip()
            guard i < s.count else { return false }
            let c = s[i]
            return (c >= 48 && c <= 57) || c == 45 || c == 43 || c == 46
        }
        func num() -> CGFloat {
            skip()
            let b = i
            if i < s.count, s[i] == 45 || s[i] == 43 { i += 1 }
            var dot = false
            while i < s.count {
                let c = s[i]
                if c >= 48 && c <= 57 { i += 1 }
                else if c == 46 && !dot { dot = true; i += 1 }
                else if (c == 101 || c == 69), i + 1 < s.count, (s[i+1] >= 48 && s[i+1] <= 57) || s[i+1] == 45 { i += 2 }
                else { break }
            }
            return CGFloat(Double(String(decoding: s[b..<i], as: UTF8.self)) ?? 0)
        }
        func flag() -> Bool { skip(); let v = i < s.count && s[i] == 49; i += 1; return v }

        while true {
            skip()
            guard i < s.count else { break }
            let c = s[i]
            if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) { cmd = c; i += 1 }
            else if cmd == 0 || !hasNumber() { break }
            let rel = cmd >= 97
            let o = rel ? cur : .zero
            switch cmd | 32 {
            case 109: // m
                let pt = CGPoint(x: o.x + num(), y: o.y + num())
                p.move(to: pt); cur = pt; start = pt; lastCtl = nil
                cmd = rel ? 108 : 76
            case 108:
                cur = CGPoint(x: o.x + num(), y: o.y + num()); p.addLine(to: cur); lastCtl = nil
            case 104:
                cur = CGPoint(x: o.x + num(), y: cur.y); p.addLine(to: cur); lastCtl = nil
            case 118:
                cur = CGPoint(x: cur.x, y: o.y + num()); p.addLine(to: cur); lastCtl = nil
            case 99:
                let a = CGPoint(x: o.x + num(), y: o.y + num()), b = CGPoint(x: o.x + num(), y: o.y + num())
                cur = CGPoint(x: o.x + num(), y: o.y + num())
                p.addCurve(to: cur, control1: a, control2: b); lastCtl = b
            case 115:
                let a = lastCtl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let b = CGPoint(x: o.x + num(), y: o.y + num())
                cur = CGPoint(x: o.x + num(), y: o.y + num())
                p.addCurve(to: cur, control1: a, control2: b); lastCtl = b
            case 113:
                let a = CGPoint(x: o.x + num(), y: o.y + num())
                cur = CGPoint(x: o.x + num(), y: o.y + num())
                p.addQuadCurve(to: cur, control: a); lastCtl = a
            case 116:
                let a = lastCtl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                cur = CGPoint(x: o.x + num(), y: o.y + num())
                p.addQuadCurve(to: cur, control: a); lastCtl = a
            case 97:
                let rx = num(), ry = num(), rot = num()
                let large = flag(), sweep = flag()
                let end = CGPoint(x: o.x + num(), y: o.y + num())
                arc(&p, from: cur, to: end, rx: rx, ry: ry, rotation: rot, large: large, sweep: sweep)
                cur = end; lastCtl = nil
            case 122:
                p.closeSubpath(); cur = start; lastCtl = nil
            default:
                return p
            }
        }
        return p
    }

    private static func arc(_ p: inout Path, from p0: CGPoint, to p1: CGPoint, rx rx0: CGFloat, ry ry0: CGFloat,
                            rotation: CGFloat, large: Bool, sweep: Bool) {
        var rx = abs(rx0), ry = abs(ry0)
        if rx == 0 || ry == 0 || p0 == p1 { p.addLine(to: p1); return }
        let phi = rotation * .pi / 180, cosP = cos(phi), sinP = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosP * dx + sinP * dy, y1 = -sinP * dx + cosP * dy
        let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let n = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let dn = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var k = sqrt(max(0, n / dn)); if large == sweep { k = -k }
        let cxp = k * rx * y1 / ry, cyp = -k * ry * x1 / rx
        let cx = cosP * cxp - sinP * cyp + (p0.x + p1.x) / 2, cy = sinP * cxp + cosP * cyp + (p0.y + p1.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let t1 = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var dt = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep && dt > 0 { dt -= 2 * .pi } else if sweep && dt < 0 { dt += 2 * .pi }
        let parts = max(1, Int(ceil(abs(dt) / (.pi / 2) - 1e-9)))
        let step = dt / CGFloat(parts), t = 4 / 3 * tan(step / 4)
        func pt(_ a: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cos(a) * cosP - ry * sin(a) * sinP, y: cy + rx * cos(a) * sinP + ry * sin(a) * cosP)
        }
        func der(_ a: CGFloat) -> CGPoint {
            CGPoint(x: -rx * sin(a) * cosP - ry * cos(a) * sinP, y: -rx * sin(a) * sinP + ry * cos(a) * cosP)
        }
        var a = t1
        for _ in 0..<parts {
            let b = a + step, s = pt(a), e = pt(b), ds = der(a), de = der(b)
            p.addCurve(to: e, control1: CGPoint(x: s.x + t * ds.x, y: s.y + t * ds.y),
                       control2: CGPoint(x: e.x - t * de.x, y: e.y - t * de.y))
            a = b
        }
    }
}

/// Eén onderdeel van een SVG-tekening.
public struct SvgEl {
    var path: Path
    var stroke: Tok? = nil
    var fill: Tok? = nil
    var width: CGFloat = 2
    var cap: CGLineCap = .butt
    var join: CGLineJoin = .miter
    var dash: [CGFloat] = []
    var trim: CGFloat? = nil
    var opacity: Double = 1

    /// `trim` is het deel van het pad dat getekend wordt (0...1), zoals stroke-dasharray met pathLength.
    public static func path(_ d: String, stroke: Tok? = nil, fill: Tok? = nil, width: CGFloat = 2, cap: CGLineCap = .butt,
                            join: CGLineJoin = .miter, dash: [CGFloat] = [], trim: CGFloat? = nil, opacity: Double = 1) -> SvgEl {
        SvgEl(path: SvgPath.parse(d), stroke: stroke, fill: fill, width: width, cap: cap, join: join, dash: dash, trim: trim, opacity: opacity)
    }
    public static func circle(_ cx: CGFloat, _ cy: CGFloat, r: CGFloat, stroke: Tok? = nil, fill: Tok? = nil, width: CGFloat = 2,
                              dash: [CGFloat] = [], opacity: Double = 1) -> SvgEl {
        SvgEl(path: Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)), stroke: stroke, fill: fill, width: width, dash: dash, opacity: opacity)
    }
    public static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, rx: CGFloat = 0, stroke: Tok? = nil, fill: Tok? = nil,
                            width: CGFloat = 2, dash: [CGFloat] = [], opacity: Double = 1) -> SvgEl {
        let r = CGRect(x: x, y: y, width: w, height: h)
        let p = rx > 0 ? Path(roundedRect: r, cornerRadius: min(rx, min(w, h) / 2), style: .circular) : Path(r)
        return SvgEl(path: p, stroke: stroke, fill: fill, width: width, dash: dash, opacity: opacity)
    }
    public static func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, stroke: Tok, width: CGFloat = 2,
                            cap: CGLineCap = .butt, dash: [CGFloat] = [], opacity: Double = 1) -> SvgEl {
        var p = Path(); p.move(to: CGPoint(x: x1, y: y1)); p.addLine(to: CGPoint(x: x2, y: y2))
        return SvgEl(path: p, stroke: stroke, width: width, cap: cap, dash: dash, opacity: opacity)
    }
    public static func polyline(_ points: [CGPoint], stroke: Tok? = nil, fill: Tok? = nil, width: CGFloat = 2, cap: CGLineCap = .butt,
                                join: CGLineJoin = .miter, dash: [CGFloat] = [], opacity: Double = 1) -> SvgEl {
        var p = Path(); p.addLines(points)
        return SvgEl(path: p, stroke: stroke, fill: fill, width: width, cap: cap, join: join, dash: dash, opacity: opacity)
    }
}

/// Een SVG uit het ontwerp: `Svg(318, 154) { ... }`. Zonder viewBox is die gelijk aan de maat.
public struct Svg: View {
    let w: CGFloat, h: CGFloat, box: CGRect, els: [SvgEl]
    @Environment(\.colorScheme) private var scheme

    public init(_ w: CGFloat, _ h: CGFloat, viewBox: CGRect? = nil, _ els: [SvgEl]) {
        self.w = w; self.h = h; self.box = viewBox ?? CGRect(x: 0, y: 0, width: w, height: h); self.els = els
    }

    public var body: some View {
        let sx = w / box.width, sy = h / box.height
        let m = CGAffineTransform(translationX: -box.minX, y: -box.minY).concatenating(CGAffineTransform(scaleX: sx, y: sy))
        ZStack(alignment: .topLeading) {
            ForEach(els.indices, id: \.self) { i in
                let e = els[i]
                let base = e.path.applying(m)
                let p = e.trim.map { base.trimmedPath(from: 0, to: max(0, min(1, $0))) } ?? base
                ZStack {
                    if let f = e.fill { p.fill(style(f)) }
                    if let s = e.stroke {
                        p.stroke(style(s), style: StrokeStyle(lineWidth: e.width * sx, lineCap: e.cap, lineJoin: e.join, dash: e.dash.map { $0 * sx }))
                    }
                }
                .opacity(e.opacity)
            }
        }
        .frame(width: w, height: h)
        .accessibilityHidden(true)
    }

    private func style(_ t: Tok) -> AnyShapeStyle { t.isCurrent ? AnyShapeStyle(.foreground) : AnyShapeStyle(t.color(scheme)) }
}

/// Een lijnpictogram van 24 bij 24 in de kleur van de tekst, zoals in het ontwerp.
public struct Icon: View {
    let d: String, size: CGFloat, width: CGFloat, filled: Bool, extra: [SvgEl], join: CGLineJoin
    public init(_ d: String, size: CGFloat = 22, width: CGFloat = 2, filled: Bool = false, join: CGLineJoin = .round, extra: [SvgEl] = []) {
        self.d = d; self.size = size; self.width = width; self.filled = filled; self.extra = extra; self.join = join
    }
    public var body: some View {
        Svg(size, size, viewBox: CGRect(x: 0, y: 0, width: 24, height: 24),
            [filled ? .path(d, fill: .current) : .path(d, stroke: .current, width: width, cap: .round, join: join)] + extra)
    }
}
