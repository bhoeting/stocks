import Foundation

enum YahooError: LocalizedError {
    case status(Int), noData(String)
    var errorDescription: String? {
        switch self {
        case .status(429): "Yahoo Finance is limiting requests. Trying again shortly."
        case .status(let c): "Yahoo Finance returned an error (\(c))."
        case .noData(let s): "No chart data for \(s)."
        }
    }
}

/// Yahoo Finance's public, unofficial endpoints.
actor Yahoo {
    private let session: URLSession
    private var crumb: String?

    init() {
        // Ephemeral, so the cookie that goes with the crumb lives only as long as the crumb.
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0"]
        c.timeoutIntervalForRequest = 15
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: c)
    }

    func quotes(_ symbols: [String]) async throws -> [Quote] {
        guard !symbols.isEmpty else { return [] }
        var all: [Quote] = []
        for chunk in symbols.chunked(50) { all += try await quoteChunk(chunk, retry: true) }
        return all
    }

    private func quoteChunk(_ symbols: [String], retry: Bool) async throws -> [Quote] {
        let crumb = try await freshCrumb()
        do {
            return try Self.parseQuotes(await get("/v7/finance/quote", ["symbols": symbols.joined(separator: ","), "crumb": crumb]))
        } catch YahooError.status(let code) where (code == 401 || code == 403) && retry {
            self.crumb = nil
            return try await quoteChunk(symbols, retry: false)
        }
    }

    private func freshCrumb() async throws -> String {
        if let crumb { return crumb }
        // Answers 404, but sets the cookie the crumb is tied to.
        _ = try? await session.data(from: URL(string: "https://fc.yahoo.com")!)
        let text = String(decoding: try await get("/v1/test/getcrumb", [:]), as: UTF8.self)
        guard !text.isEmpty, text.count < 40, !text.contains("<") else { throw YahooError.status(401) }
        crumb = text
        return text
    }

    func sparks(_ symbols: [String]) async throws -> [String: Spark] {
        var all: [String: Spark] = [:]
        for chunk in symbols.chunked(20) {
            let data = try await get("/v7/finance/spark", ["symbols": chunk.joined(separator: ","), "range": "1d", "interval": "5m"])
            all.merge(try Self.parseSparks(data)) { $1 }
        }
        return all
    }

    func series(_ symbol: String, _ range: ChartRange) async throws -> Series {
        let path = symbol.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-.="))) ?? symbol
        let data = try await get("/v8/finance/chart/\(path)", ["range": range.query.range, "interval": range.query.interval])
        return try Self.parseSeries(data, range: range)
    }

    func search(_ text: String) async throws -> [SearchHit] {
        struct R: Decodable { var quotes: [Failable<SearchHit>] }
        let data = try await get("/v1/finance/search", ["q": text, "quotesCount": "10", "newsCount": "0"])
        let kinds: Set = ["EQUITY", "ETF", "INDEX", "CRYPTOCURRENCY", "MUTUALFUND", "CURRENCY", "FUTURE"]
        // Every large stock has futures of its own, which only crowd the stock out.
        let futures = text.contains("=")
        return try JSONDecoder().decode(R.self, from: data).quotes.compactMap(\.value).filter { kinds.contains($0.quoteType ?? "") && (futures || $0.quoteType != "FUTURE") }
    }

    private func get(_ path: String, _ query: [String: String]) async throws -> Data {
        var c = URLComponents(string: "https://query1.finance.yahoo.com")!
        c.percentEncodedPath = path
        c.queryItems = query.isEmpty ? nil : query.map { URLQueryItem(name: $0.key, value: $0.value) }
        // A crumb can hold a plus sign, which URLComponents leaves as it is and servers read as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let (data, response) = try await session.data(from: c.url!)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw YahooError.status(code) }
        return data
    }

    // MARK: Parsing

    static func parseQuotes(_ data: Data) throws -> [Quote] {
        struct R: Decodable { struct Q: Decodable { var result: [Failable<Quote>]? }; var quoteResponse: Q }
        return try JSONDecoder().decode(R.self, from: data).quoteResponse.result?.compactMap(\.value) ?? []
    }

    static func parseSparks(_ data: Data) throws -> [String: Spark] {
        struct R: Decodable {
            struct S: Decodable { var result: [Item]? }
            struct Item: Decodable { var symbol: String; var response: [Chart] }
            var spark: S
        }
        var out: [String: Spark] = [:]
        for item in try JSONDecoder().decode(R.self, from: data).spark.result ?? [] {
            guard let chart = item.response.first else { continue }
            let closes = (chart.indicators?.quote?.first?.close ?? []).compactMap { $0 }
            var progress = 1.0
            if let s = chart.meta.currentTradingPeriod?.regular, let first = chart.timestamp?.first, let last = chart.timestamp?.last,
               first >= s.start, s.end > s.start {
                progress = min(1, max(0.02, (last - s.start) / (s.end - s.start)))
            }
            out[item.symbol] = Spark(closes: closes, progress: progress, quote: chart.meta.quote)
        }
        return out
    }

    static func parseSeries(_ data: Data, range: ChartRange) throws -> Series {
        struct R: Decodable { struct C: Decodable { var result: [Chart]? }; var chart: C }
        guard let chart = try JSONDecoder().decode(R.self, from: data).chart.result?.first else { throw YahooError.noData("this symbol") }
        let q = chart.indicators?.quote?.first
        var bars: [Bar] = []
        for (i, t) in (chart.timestamp ?? []).enumerated() {
            // Yahoo leaves holes where nothing traded.
            guard let close = q?.close?[safe: i] ?? nil else { continue }
            bars.append(Bar(time: Date(timeIntervalSince1970: t),
                            open: (q?.open?[safe: i] ?? nil) ?? close, high: (q?.high?[safe: i] ?? nil) ?? close,
                            low: (q?.low?[safe: i] ?? nil) ?? close, close: close,
                            volume: (q?.volume?[safe: i] ?? nil) ?? 0))
        }
        guard !bars.isEmpty else { throw YahooError.noData(chart.meta.symbol) }
        var session: ClosedRange<Date>?
        if range == .day, let s = chart.meta.currentTradingPeriod?.regular, s.end > s.start,
           bars[0].time.timeIntervalSince1970 >= s.start {
            session = Date(timeIntervalSince1970: s.start)...Date(timeIntervalSince1970: s.end)
        }
        // There is no close before the first of all bars.
        let baseline = range == .max ? bars.first?.close : chart.meta.chartPreviousClose ?? bars.first?.close
        return Series(symbol: chart.meta.symbol, bars: bars, baseline: baseline, session: session,
                      timeZone: TimeZone(identifier: chart.meta.exchangeTimezoneName ?? "") ?? .current)
    }

    private struct Chart: Decodable {
        struct Period: Decodable { var start: Double; var end: Double }
        struct Periods: Decodable { var regular: Period? }
        struct Meta: Decodable {
            var symbol: String
            var shortName: String?, longName: String?, instrumentType: String?, currency: String?, fullExchangeName: String?
            var exchangeTimezoneName: String?
            var regularMarketPrice: Double?, regularMarketDayHigh: Double?, regularMarketDayLow: Double?
            var regularMarketVolume: Double?, regularMarketTime: Double?
            var fiftyTwoWeekHigh: Double?, fiftyTwoWeekLow: Double?
            var previousClose: Double?, chartPreviousClose: Double?
            var currentTradingPeriod: Periods?

            var quote: Quote {
                Quote(symbol: symbol, shortName: shortName, longName: longName, quoteType: instrumentType, currency: currency,
                      fullExchangeName: fullExchangeName, regularMarketPrice: regularMarketPrice,
                      regularMarketPreviousClose: previousClose ?? chartPreviousClose,
                      regularMarketDayHigh: regularMarketDayHigh, regularMarketDayLow: regularMarketDayLow,
                      regularMarketVolume: regularMarketVolume, regularMarketTime: regularMarketTime,
                      fiftyTwoWeekHigh: fiftyTwoWeekHigh, fiftyTwoWeekLow: fiftyTwoWeekLow)
            }
        }
        struct Indicators: Decodable {
            struct Q: Decodable { var open, high, low, close, volume: [Double?]? }
            var quote: [Q]?
        }
        var meta: Meta
        var timestamp: [Double]?
        var indicators: Indicators?
    }
}

/// One odd entry in a list shouldn't lose the rest.
struct Failable<T: Decodable & Sendable>: Decodable, Sendable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
    func chunked(_ n: Int) -> [[Element]] { stride(from: 0, to: count, by: n).map { Array(self[$0..<Swift.min($0 + n, count)]) } }
}
