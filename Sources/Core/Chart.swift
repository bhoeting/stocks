import CoreGraphics
import Foundation

/// Where a series goes in a rectangle.
struct ChartLayout {
    var series: Series
    var rect: CGRect
    var low: Double
    var high: Double

    init(_ series: Series, rect: CGRect, candles: Bool, showBaseline: Bool) {
        self.series = series
        self.rect = rect
        var lo = series.bars.map { candles ? $0.low : $0.close }.min() ?? 0
        var hi = series.bars.map { candles ? $0.high : $0.close }.max() ?? 1
        if showBaseline, let b = series.baseline { lo = min(lo, b); hi = max(hi, b) }
        let pad = hi > lo ? (hi - lo) * 0.06 : max(abs(hi) * 0.01, 0.01)
        low = lo - pad
        high = hi + pad
    }

    /// A day is drawn to scale, so an unfinished one leaves room. Longer ranges skip the hours
    /// the market is closed.
    func x(_ i: Int) -> CGFloat {
        if let s = series.session {
            let t = series.bars[i].time.timeIntervalSince(s.lowerBound) / s.upperBound.timeIntervalSince(s.lowerBound)
            return rect.minX + rect.width * min(1, max(0, t))
        }
        guard series.bars.count > 1 else { return rect.midX }
        return rect.minX + rect.width * CGFloat(i) / CGFloat(series.bars.count - 1)
    }
    func y(_ v: Double) -> CGFloat { rect.maxY - rect.height * CGFloat((v - low) / (high - low)) }

    func nearest(_ px: CGFloat) -> Int {
        var lo = 0, hi = series.bars.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if x(mid) < px { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 && px - x(lo - 1) < x(lo) - px ? lo - 1 : lo
    }

    /// Round prices, about `count` of them.
    func ticks(_ count: Int) -> [Double] {
        let raw = (high - low) / Double(max(count, 1))
        guard raw > 0, raw.isFinite else { return [] }
        let unit = pow(10, floor(log10(raw)))
        let step = unit * ([1, 2, 2.5, 5, 10].first { $0 * unit >= raw } ?? 10)
        return stride(from: ceil(low / step) * step, through: high, by: step).map { $0 }
    }
}
