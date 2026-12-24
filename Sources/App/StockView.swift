import SwiftUI

struct StockView: View {
    @Environment(Store.self) private var store
    var symbol: String
    @State private var hover: Int?
    @State private var anchor: Int?

    private var key: Store.SeriesKey { .init(symbol: symbol, range: store.range) }

    private var series: Series? { store.series[key]?.ending(at: store.quotes[symbol]) }

    var body: some View {
        let q = store.quotes[symbol]
        VStack(spacing: 0) {
            TopBar {
                Text(displaySymbol(symbol)).font(.system(size: 15, weight: .semibold))
                if let q, q.name != displaySymbol(symbol) { Text(q.name).font(.system(size: 13)).foregroundStyle(Color.muted).lineLimit(1) }
            } tools: {
                RangePicker()
                IconButton(icon: store.style == .line ? "chart.xyaxis.line" : "chart.bar.xaxis", help: store.style == .line ? "Show Candles" : "Show Line") {
                    store.style = store.style == .line ? .candles : .line
                }
                IconButton(icon: store.watching(symbol) ? "star.fill" : "star", help: store.watching(symbol) ? "Remove from Watchlist" : "Add to Watchlist") { store.toggle(symbol) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PriceHeader(symbol: symbol, series: series, hover: hover, anchor: anchor)
                        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 10)
                    chart.frame(height: 330)
                    VStack(alignment: .leading, spacing: 24) {
                        if let h = store.holding(symbol) { HoldingView(holding: h) }
                        if let q { StatsView(quote: q) }
                    }
                    .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 24)
                }
            }
        }
        .task(id: key) { hover = nil; anchor = nil; await store.open(symbol, store.range) }
    }

    @ViewBuilder private var chart: some View {
        if let s = series {
            ChartView(series: s, range: store.range, style: store.style, hover: $hover, anchor: $anchor)
        } else if let e = store.seriesError[key] {
            Text(e).font(.system(size: 13)).foregroundStyle(Color.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.clear
        }
    }
}

struct RangePicker: View {
    @Environment(Store.self) private var store
    var body: some View {
        HStack(spacing: 1) {
            ForEach(ChartRange.allCases) { r in
                Button { store.range = r } label: {
                    Text(r.rawValue).font(.system(size: 12, weight: .medium)).fixedSize().padding(.horizontal, 7).frame(height: 26)
                }
                .buttonStyle(SoftButton(on: store.range == r))
                .help(r.title)
                .accessibilityAddTraits(store.range == r ? .isSelected : [])
            }
        }
    }
}

struct PriceHeader: View {
    @Environment(Store.self) private var store
    var symbol: String
    var series: Series?
    var hover: Int?
    var anchor: Int?

    var body: some View {
        let q = store.quotes[symbol]
        let r = reading(q)
        VStack(alignment: .leading, spacing: 5) {
            Text(Format.money(r.price, isIndex(q) ? "" : q?.currency)).font(.system(size: 34, weight: .semibold)).monospacedDigit()
            HStack(spacing: 6) {
                if r.change != nil {
                    Text("\(Format.change(r.change, like: r.price)) (\(Format.percent(r.percent)))").foregroundStyle(Color.trend(r.change)).fontWeight(.medium)
                }
                Text(r.label).foregroundStyle(Color.muted)
                if hover == nil, let e = q?.extended {
                    Text("·").foregroundStyle(Color.muted)
                    Text(Format.price(e.price))
                    Text(Format.percent(e.percent)).foregroundStyle(Color.trend(e.change)).fontWeight(.medium)
                    Text(e.label).foregroundStyle(Color.muted)
                }
            }
            .font(.system(size: 13)).monospacedDigit().lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func isIndex(_ q: Quote?) -> Bool { q?.quoteType == "INDEX" }

    private func reading(_ q: Quote?) -> (price: Double?, change: Double?, percent: Double?, label: String) {
        func make(_ p: Double?, _ base: Double?, _ label: String) -> (Double?, Double?, Double?, String) {
            guard let p, let base, base != 0 else { return (p, nil, nil, label) }
            return (p, p - base, (p - base) / base * 100, label)
        }
        if let series, let hover, let b = series.bars[safe: hover] {
            if let anchor, anchor != hover, let a = series.bars[safe: anchor] {
                let (from, to) = anchor < hover ? (a, b) : (b, a)
                return make(to.close, from.close, "\(when(from.time)) – \(when(to.time))")
            }
            return make(b.close, series.baseline, when(b.time))
        }
        if store.range == .day { return make(q?.price, q?.regularMarketPreviousClose, "Today") }
        return make(q?.price ?? series?.bars.last?.close, series?.baseline, store.range.title)
    }

    private func when(_ d: Date) -> String {
        var f = Date.FormatStyle(timeZone: series?.timeZone ?? .current)
        switch store.range {
        case .day: f = f.hour().minute()
        case .week, .month: f = f.month(.abbreviated).day().hour().minute()
        case .max: f = f.month(.abbreviated).year()
        default: f = f.month(.abbreviated).day().year()
        }
        return d.formatted(f)
    }
}

struct Stat: Identifiable {
    var name: String, value: String, color: Color = .ink
    var id: String { name }
}

struct StatGrid: View {
    var stats: [Stat]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 28)], spacing: 0) {
            ForEach(stats) { s in
                HStack {
                    Text(s.name).foregroundStyle(Color.muted)
                    Spacer()
                    Text(s.value).fontWeight(.medium).monospacedDigit().foregroundStyle(s.color)
                }
                .font(.system(size: 13)).lineLimit(1).frame(height: 32)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct StatsView: View {
    var quote: Quote
    var body: some View { StatGrid(stats: stats) }

    /// Only what Yahoo has: an index has no market cap, and crypto has no earnings.
    private var stats: [Stat] {
        let q = quote
        var out: [Stat] = []
        func add(_ name: String, _ v: Double?, _ f: (Double?) -> String) { if v != nil { out.append(Stat(name: name, value: f(v))) } }
        add("Open", q.regularMarketOpen, Format.price)
        add("High", q.regularMarketDayHigh, Format.price)
        add("Low", q.regularMarketDayLow, Format.price)
        add("Previous close", q.regularMarketPreviousClose, Format.price)
        add("52-week high", q.fiftyTwoWeekHigh, Format.price)
        add("52-week low", q.fiftyTwoWeekLow, Format.price)
        add("Volume", q.regularMarketVolume, Format.compact)
        add("Average volume", q.averageDailyVolume3Month, Format.compact)
        add("Market cap", q.marketCap, Format.compact)
        add("P/E ratio", q.trailingPE, Format.price)
        add("EPS", q.epsTrailingTwelveMonths, Format.price)
        add("Dividend yield", q.dividendYield.flatMap { $0 > 0 ? $0 : nil }) { Format.percent($0, signed: false) }
        if let e = q.earningsTimestampStart, e > Date().timeIntervalSince1970 {
            out.append(Stat(name: "Next earnings", value: Date(timeIntervalSince1970: e).formatted(.dateTime.month(.abbreviated).day())))
        }
        return out
    }
}

struct HoldingView: View {
    var holding: Holding
    var body: some View {
        let h = holding
        VStack(alignment: .leading, spacing: 6) {
            Text("Your position").font(.system(size: 13, weight: .semibold))
            StatGrid(stats: [
                Stat(name: "Shares", value: Format.shares(h.quantity)),
                Stat(name: "Value", value: Format.total(h.value)),
                Stat(name: "Average cost", value: Format.money(h.averageCost)),
                Stat(name: "Today", value: Format.signedTotal(h.dayChange), color: .trend(h.dayChange)),
                Stat(name: "Total return", value: Format.signedTotal(h.profit), color: .trend(h.profit)),
                Stat(name: "Return", value: Format.percent(h.profitPercent), color: .trend(h.profit)),
            ])
        }
    }
}
