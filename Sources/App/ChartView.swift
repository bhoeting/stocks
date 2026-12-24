import SwiftUI

/// The price chart. Point to read a price, drag to measure between two.
struct ChartView: View {
    var series: Series
    var range: ChartRange
    var style: ChartStyle
    @Binding var hover: Int?
    @Binding var anchor: Int?

    private let right: CGFloat = 64, bottom: CGFloat = 24

    private var last: Double { series.bars.last?.close ?? 0 }
    private var color: Color { .trend(last - (series.baseline ?? last)) }

    var body: some View {
        GeometryReader { geo in
            let candles = style == .candles
            let rect = CGRect(x: candles ? 24 : 20, y: 6, width: max(1, geo.size.width - 20 - right - (candles ? 8 : 0)), height: max(1, geo.size.height - bottom - 6))
            let layout = ChartLayout(series, rect: rect, candles: candles, showBaseline: range == .day)
            ZStack {
                Canvas { g, size in draw(&g, size, layout) }
                Canvas { g, _ in drawHover(&g, layout) }
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): if anchor == nil { hover = p.x <= rect.maxX + 12 ? layout.nearest(p.x) : nil }
                case .ended: if anchor == nil { hover = nil }
                }
            }
            .gesture(DragGesture(minimumDistance: 3)
                .onChanged { v in
                    if anchor == nil { anchor = layout.nearest(v.startLocation.x) }
                    hover = layout.nearest(v.location.x)
                }
                .onEnded { _ in anchor = nil; hover = nil })
        }
        .accessibilityElement()
        .accessibilityLabel("Price chart, \(range.title)")
        .accessibilityValue("\(Format.price(series.bars.first?.close)) to \(Format.price(last))")
    }

    private func draw(_ g: inout GraphicsContext, _ size: CGSize, _ l: ChartLayout) {
        let r = l.rect
        for t in l.ticks(5) {
            let y = l.y(t)
            g.stroke(line(20, y, r.maxX, y), with: .color(.hairline), lineWidth: 1)
            g.draw(Text(Format.price(t)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.muted), at: .init(x: r.maxX + 10, y: y), anchor: .leading)
        }
        for (x, label) in timeLabels(l) {
            g.draw(Text(label).font(.system(size: 11)).foregroundStyle(Color.muted), at: .init(x: x, y: r.maxY + 14))
        }
        if range == .day, let b = series.baseline {
            g.stroke(line(20, l.y(b), r.maxX, l.y(b)), with: .color(.muted.opacity(0.6)), style: .init(lineWidth: 1, dash: [2, 3]))
        }
        if style == .candles { drawCandles(&g, l) } else { drawLine(&g, l) }
    }

    private func drawLine(_ g: inout GraphicsContext, _ l: ChartLayout) {
        let path = path(l, 0, series.bars.count - 1)
        var fill = path
        fill.addLine(to: .init(x: l.x(series.bars.count - 1), y: l.rect.maxY))
        fill.addLine(to: .init(x: l.x(0), y: l.rect.maxY))
        fill.closeSubpath()
        g.fill(fill, with: .linearGradient(Gradient(colors: [color.opacity(0.16), color.opacity(0)]),
                                           startPoint: .init(x: 0, y: l.rect.minY), endPoint: .init(x: 0, y: l.rect.maxY)))
        g.stroke(path, with: .color(color), style: .init(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
        if series.session != nil {
            g.fill(dot(l, series.bars.count - 1, 3), with: .color(color))
        }
    }

    private func drawCandles(_ g: inout GraphicsContext, _ l: ChartLayout) {
        let n = series.bars.count
        let gap = n > 1 ? (l.x(n - 1) - l.x(0)) / CGFloat(n - 1) : 12
        let w = max(1, min(12, gap * 0.68))
        let most = series.bars.map(\.volume).max() ?? 0
        for (i, b) in series.bars.enumerated() {
            let x = l.x(i), c: Color = b.close >= b.open ? .up : .down
            if most > 0 {
                let h = l.rect.height * 0.16 * b.volume / most
                g.fill(Path(CGRect(x: x - w / 2, y: l.rect.maxY - h, width: w, height: h)), with: .color(c.opacity(0.22)))
            }
            g.stroke(line(x, l.y(b.high), x, l.y(b.low)), with: .color(c), lineWidth: 1)
            let top = l.y(max(b.open, b.close)), h = max(1, l.y(min(b.open, b.close)) - top)
            g.fill(Path(roundedRect: CGRect(x: x - w / 2, y: top, width: w, height: h), cornerRadius: w > 4 ? 1 : 0), with: .color(c))
        }
    }

    private func drawHover(_ g: inout GraphicsContext, _ l: ChartLayout) {
        guard let i = hover, series.bars.indices.contains(i) else { return }
        if let a = anchor, a != i, series.bars.indices.contains(a) {
            let lo = min(a, i), hi = max(a, i)
            let c = Color.trend(series.bars[hi].close - series.bars[lo].close)
            g.fill(Path(CGRect(x: l.x(lo), y: l.rect.minY, width: l.x(hi) - l.x(lo), height: l.rect.height)), with: .color(c.opacity(0.1)))
            mark(&g, l, a)
        }
        mark(&g, l, i)
    }

    private func mark(_ g: inout GraphicsContext, _ l: ChartLayout, _ i: Int) {
        let x = l.x(i)
        g.stroke(line(x, l.rect.minY, x, l.rect.maxY), with: .color(.muted.opacity(0.5)), lineWidth: 1)
        g.fill(dot(l, i, 5.5), with: .color(.bg))
        g.fill(dot(l, i, 4), with: .color(style == .candles ? .ink : color))
    }

    private func dot(_ l: ChartLayout, _ i: Int, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: l.x(i) - r, y: l.y(series.bars[i].close) - r, width: r * 2, height: r * 2))
    }
    private func line(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) -> Path {
        Path { $0.move(to: .init(x: x, y: y)); $0.addLine(to: .init(x: x2, y: y2)) }
    }
    private func path(_ l: ChartLayout, _ from: Int, _ to: Int) -> Path {
        Path { p in
            for i in from...max(from, to) {
                let pt = CGPoint(x: l.x(i), y: l.y(series.bars[i].close))
                if i == from { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
    }

    private func timeLabels(_ l: ChartLayout) -> [(CGFloat, String)] {
        let f = Date.FormatStyle(timeZone: series.timeZone)
        if let s = series.session {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = series.timeZone
            let length = s.upperBound.timeIntervalSince(s.lowerBound)
            let step = length > 12 * 3600 ? 4 : length > 5 * 3600 ? 2 : 1
            var out: [(CGFloat, String)] = []
            var t = cal.nextDate(after: s.lowerBound, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? s.upperBound
            while t < s.upperBound {
                let x = l.rect.minX + l.rect.width * t.timeIntervalSince(s.lowerBound) / length
                if cal.component(.hour, from: t) % step == 0, x - l.rect.minX > 24, l.rect.maxX - x > 24 { out.append((x, t.formatted(f.hour()))) }
                t += 3600
            }
            return out
        }
        let style = switch range {
        case .day: f.hour().minute()
        case .week, .month, .quarter: f.month(.abbreviated).day()
        case .ytd, .year: f.month(.abbreviated)
        case .five, .max: f.year()
        }
        // Label the first bar of each new day, month or year, thinned to what fits.
        var starts: [(CGFloat, String)] = [], previous: String?
        for (i, b) in series.bars.enumerated() {
            let s = b.time.formatted(style)
            if previous != nil, s != previous { starts.append((l.x(i), s)) }
            previous = s
        }
        let every = max(1, Int((Double(starts.count) * 76 / l.rect.width).rounded(.up)))
        return starts.enumerated().filter { $0.offset % every == 0 && $0.element.0 - l.rect.minX > 18 && l.rect.maxX - $0.element.0 > 12 }.map(\.element)
    }
}
