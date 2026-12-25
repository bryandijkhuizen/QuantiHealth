import SwiftUI

/// Fill patterns, so stacked series differ by more than colour.
enum BarPattern {
    case solid, diagonal, dots, horizontal, vertical

    /// Fills a bar. A partial bar (a week or month that is not complete) is lighter, with a dashed outline.
    static func fill(_ context: inout GraphicsContext, _ path: Path, color: Color, pattern: BarPattern, partial: Bool) {
        let alpha = partial ? 0.38 : 1.0
        context.fill(path, with: .color(color.opacity(alpha)))
        if pattern != .solid {
            var inner = context
            inner.clip(to: path)
            let box = path.boundingRect
            switch pattern {
            case .diagonal:
                var lines = Path()
                var x = box.minX - box.height
                while x < box.maxX { lines.move(to: CGPoint(x: x, y: box.maxY)); lines.addLine(to: CGPoint(x: x + box.height, y: box.minY)); x += 6 }
                inner.stroke(lines, with: .color(QV.card.opacity(0.55 * alpha)), lineWidth: 2)
            case .dots:
                var dots = Path()
                var y = box.minY + 3
                while y < box.maxY + 3 {
                    var x = box.minX + 3
                    while x < box.maxX + 3 { dots.addEllipse(in: CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)); x += 6 }
                    y += 6
                }
                inner.fill(dots, with: .color(QV.card.opacity(0.7 * alpha)))
            case .horizontal:
                var lines = Path()
                var y = box.minY + 0.8
                while y < box.maxY { lines.move(to: CGPoint(x: box.minX, y: y)); lines.addLine(to: CGPoint(x: box.maxX, y: y)); y += 5 }
                inner.stroke(lines, with: .color(QV.card.opacity(0.6 * alpha)), lineWidth: 1.6)
            case .vertical:
                var lines = Path()
                var x = box.minX + 0.8
                while x < box.maxX { lines.move(to: CGPoint(x: x, y: box.minY)); lines.addLine(to: CGPoint(x: x, y: box.maxY)); x += 5 }
                inner.stroke(lines, with: .color(QV.card.opacity(0.6 * alpha)), lineWidth: 1.6)
            case .solid: break
            }
        }
        if partial { context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
    }
}

struct BarSeries {
    var name: String
    var color: Color
    var pattern: BarPattern = .solid
    var value: (Bucket) -> Double
}

/// Bars per week or month, stacked when there is more than one series.
/// One y-axis, straight edges, and an incomplete week or month drawn lighter with a dashed outline.
struct BarsChart: View {
    var buckets: [Bucket]
    var series: [BarSeries]
    var height: CGFloat = 220
    var leftInset: CGFloat = 40
    var unit: BucketUnit
    var maxBarWidth: CGFloat = 36
    /// First line of the tooltip, from the bar's total.
    var title: (Double) -> String
    /// A series value in the tooltip.
    var detail: (Double) -> String
    /// Label above the highest bar.
    var topLabel: (Double) -> String
    /// "run", "session": counted in the tooltip when there is one series.
    var word: String

    @State private var hover: Int?

    private static let top: CGFloat = 22, bottom: CGFloat = 24

    /// A round step for about `count` grid lines up to `maxValue`.
    static func niceStep(_ maxValue: Double, _ count: Double) -> Double {
        let r = maxValue / count, k = pow(10, (log10(r)).rounded(.down)), q = r / k
        return (q <= 1 ? 1 : q <= 2 ? 2 : q <= 2.5 && k >= 1 ? 2.5 : q <= 5 ? 5 : 10) * k
    }

    private func totals() -> [Double] { buckets.map { b in series.reduce(0) { $0 + $1.value(b) } } }

    private func tip(_ i: Int) -> [String] {
        let b = buckets[i], total = series.reduce(0) { $0 + $1.value(b) }
        var lines = [title(total), b.longLabel + (b.partial ? " (partial)" : "")]
        if series.count > 1 {
            lines += series.filter { $0.value(b) > 0 }.map { "\($0.name): \(detail($0.value(b)))" }
        } else {
            lines.append(Fmt.plural(b.workouts.count, word))
        }
        return lines
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, slot = buckets.isEmpty ? 0 : (w - leftInset) / CGFloat(buckets.count)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in draw(&context, size) }
                if let i = hover, i < buckets.count {
                    ChartTip(lines: tip(i))
                        .fixedSize()
                        .alignmentGuide(.leading) { d in
                            let x = leftInset + slot * (CGFloat(i) + 0.5)
                            return -min(max(0, x - d.width / 2), max(0, w - d.width))
                        }
                        .offset(y: -34)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    let i = slot > 0 ? Int((p.x - leftInset) / slot) : -1
                    hover = p.x >= leftInset && i >= 0 && i < buckets.count ? i : nil
                case .ended: hover = nil
                }
            }
        }
        .frame(height: height)
        .accessibilityRepresentation {
            VStack { ForEach(buckets.indices, id: \.self) { i in Text(tip(i).joined(separator: ", ")) } }
        }
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height, ih = h - Self.top - Self.bottom
        guard w > 60, !buckets.isEmpty else { return }
        let tot = totals(), mx = max(tot.max() ?? 0, 0.001)
        let step = Self.niceStep(mx, 4), topValue = (mx / step).rounded(.up) * step
        func y(_ v: Double) -> CGFloat { Self.top + ih - CGFloat(v / topValue) * ih }
        let slot = (w - leftInset) / CGFloat(buckets.count), bw = min(maxBarWidth, slot * 0.66)
        let axisFont = QVFont.text(12)

        var v = 0.0
        while v <= topValue + 1e-9 {
            var line = Path(); line.move(to: CGPoint(x: leftInset, y: y(v))); line.addLine(to: CGPoint(x: w, y: y(v)))
            context.stroke(line, with: .color(v == 0 ? QV.axis : QV.grid), lineWidth: 1)
            let digits = step.truncatingRemainder(dividingBy: 1) != 0 ? 1 : 0
            context.draw(Text(Fmt.num(v, digits)).font(axisFont).foregroundStyle(QV.muted), at: CGPoint(x: leftInset - 10, y: y(v)), anchor: .trailing)
            v += step
        }

        let every = max(1, Int((CGFloat(unit == .week ? 50 : 46) / slot).rounded(.up)))
        let highest = tot.firstIndex(of: tot.max() ?? 0) ?? 0
        for (i, b) in buckets.enumerated() {
            let x = leftInset + slot * CGFloat(i) + (slot - bw) / 2
            if hover == i {
                context.fill(Path(roundedRect: CGRect(x: leftInset + slot * CGFloat(i), y: Self.top - 10, width: slot, height: ih + 10), cornerRadius: 4), with: .color(QV.grid))
            }
            var base = Self.top + ih
            let active = series.filter { $0.value(b) > 0 }
            for (j, s) in active.enumerated() {
                let full = CGFloat(s.value(b) / topValue) * ih, gap: CGFloat = j > 0 ? 2 : 0
                let barHeight = max(1, full - gap), y0 = base - full
                let r = j == active.count - 1 ? min(4, barHeight, bw / 2) : 0
                let path = Path(UnevenRoundedRectangle(topLeadingRadius: r, topTrailingRadius: r).path(in: CGRect(x: x, y: y0, width: bw, height: barHeight)).cgPath)
                BarPattern.fill(&context, path, color: s.color, pattern: s.pattern, partial: b.partial)
                base = y0
            }
            if i % every == 0, leftInset + slot * (CGFloat(i) + 0.5) < w - 14 {
                context.draw(Text(b.label).font(axisFont).foregroundStyle(QV.muted), at: CGPoint(x: leftInset + slot * (CGFloat(i) + 0.5), y: h - 9), anchor: .center)
            }
            if i == highest, tot[i] > 0 {
                context.draw(Text(topLabel(tot[i])).font(QVFont.text(12, .medium)).foregroundStyle(QV.ink), at: CGPoint(x: x + bw / 2, y: y(tot[i]) - 6), anchor: .bottom)
            }
        }
    }
}

/// The small floating box with the values under the pointer.
struct ChartTip: View {
    var lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                Text(line).font(QVFont.text(13, i == 0 ? .semibold : .regular)).foregroundStyle(QV.ink)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .background(QV.control, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(QV.line))
    }
}

/// Tiny volume bars on a sport card.
struct SparkBars: View {
    var values: [Double]
    var partial: [Bool]
    var color: Color

    var body: some View {
        Canvas { context, size in
            let mx = max(values.max() ?? 0, 0.001), slot = values.isEmpty ? 0 : size.width / CGFloat(values.count)
            var axis = Path(); axis.move(to: CGPoint(x: 0, y: size.height - 0.5)); axis.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
            context.stroke(axis, with: .color(QV.axis), lineWidth: 1)
            for (i, v) in values.enumerated() where v > 0 {
                let barHeight = CGFloat(v / mx) * (size.height - 3)
                let rect = CGRect(x: CGFloat(i) * slot + slot * 0.18, y: size.height - 1 - barHeight, width: slot * 0.64, height: barHeight)
                context.fill(Path(rect), with: .color(color.opacity(partial[i] ? 0.45 : 1)))
            }
        }
        .frame(height: 44)
        .accessibilityHidden(true)
    }
}
