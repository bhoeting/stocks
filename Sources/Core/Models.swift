import Foundation

struct Quote: Decodable, Equatable, Sendable {
    var symbol: String
    var shortName: String?
    var longName: String?
    var quoteType: String?
    var currency: String?
    var fullExchangeName: String?
    var marketState: String?
    var regularMarketPrice: Double?
    var regularMarketPreviousClose: Double?
    var regularMarketOpen: Double?
    var regularMarketDayHigh: Double?
    var regularMarketDayLow: Double?
    var regularMarketVolume: Double?
    var regularMarketTime: Double?
    var averageDailyVolume3Month: Double?
    var marketCap: Double?
    var trailingPE: Double?
    var epsTrailingTwelveMonths: Double?
    var dividendYield: Double?
    var fiftyTwoWeekHigh: Double?
    var fiftyTwoWeekLow: Double?
    var earningsTimestampStart: Double?
    var preMarketPrice: Double?
    var postMarketPrice: Double?

    var price: Double? { regularMarketPrice }
    var name: String { longName ?? shortName ?? symbol }
    var isCrypto: Bool { quoteType == "CRYPTOCURRENCY" }

    var change: Double? {
        guard let p = regularMarketPrice, let c = regularMarketPreviousClose else { return nil }
        return p - c
    }
    var changePercent: Double? {
        guard let d = change, let c = regularMarketPreviousClose, c != 0 else { return nil }
        return d / c * 100
    }

    struct Extended: Equatable { var label: String; var price: Double; var change: Double; var percent: Double }

    /// The price outside regular hours, measured against the last regular price.
    var extended: Extended? {
        guard let base = regularMarketPrice, base != 0, let state = marketState else { return nil }
        let found: (String, Double?)
        switch state {
        case "PRE": found = ("Pre-market", preMarketPrice)
        case "POST", "POSTPOST", "PREPRE", "CLOSED": found = ("After hours", postMarketPrice)
        default: return nil
        }
        guard let p = found.1 else { return nil }
        return Extended(label: found.0, price: p, change: p - base, percent: (p - base) / base * 100)
    }
}

struct Bar: Equatable, Sendable {
    var time: Date
    var open: Double
    var high: Double
    var low: Double
    var close: Double
    var volume: Double
}

struct Series: Equatable, Sendable {
    var symbol: String
    var bars: [Bar]
    /// The close before the first bar, which the range's change is measured from.
    var baseline: Double?
    var session: ClosedRange<Date>?
    var timeZone: TimeZone

    /// The same bars with the last one closing at the quoted price, which is newer than the bar's
    /// own and, once the market closes, the official close.
    func ending(at quote: Quote?) -> Series {
        guard let price = quote?.price, let time = quote?.regularMarketTime, let last = bars.last,
              time >= last.time.timeIntervalSince1970 else { return self }
        var s = self
        s.bars[bars.count - 1].close = price
        s.bars[bars.count - 1].high = max(last.high, price)
        s.bars[bars.count - 1].low = min(last.low, price)
        return s
    }
}

struct Spark: Equatable, Sendable {
    var closes: [Double]
    /// How much of the trading day the closes cover, so an unfinished day draws unfinished.
    var progress: Double
    var quote: Quote
}

struct SearchHit: Decodable, Identifiable, Equatable, Sendable {
    var symbol: String
    var shortname: String?
    var longname: String?
    var exchDisp: String?
    var typeDisp: String?
    var quoteType: String?
    var id: String { symbol }
    var name: String { longname ?? shortname ?? symbol }
}

enum ChartRange: String, CaseIterable, Identifiable, Sendable {
    case day = "1D", week = "1W", month = "1M", quarter = "3M", ytd = "YTD", year = "1Y", five = "5Y", max = "Max"
    var id: String { rawValue }

    var query: (range: String, interval: String) {
        switch self {
        case .day: ("1d", "2m")
        case .week: ("5d", "15m")
        case .month: ("1mo", "1h")
        case .quarter: ("3mo", "1d")
        case .ytd: ("ytd", "1d")
        case .year: ("1y", "1d")
        case .five: ("5y", "1wk")
        case .max: ("max", "1mo")
        }
    }
    var title: String {
        switch self {
        case .day: "Today"
        case .week: "Past week"
        case .month: "Past month"
        case .quarter: "Past 3 months"
        case .ytd: "Year to date"
        case .year: "Past year"
        case .five: "Past 5 years"
        case .max: "All time"
        }
    }
    var intraday: Bool { self == .day || self == .week || self == .month }
}
