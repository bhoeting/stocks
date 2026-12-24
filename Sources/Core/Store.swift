import AppKit
import Observation

enum Selection: Hashable { case portfolio, symbol(String) }
enum ChartStyle: String { case line, candles }
enum PillMode: String { case percent, change, marketCap }

@MainActor @Observable
final class Store {
    enum Link: Equatable { case unknown, off, connecting, on }
    struct SeriesKey: Hashable { var symbol: String; var range: ChartRange }

    static let starters = ["^GSPC", "^IXIC", "AAPL", "NVDA", "MSFT", "GOOGL", "AMZN", "TSLA", "BTC-USD"]

    let demo: Bool
    private(set) var watchlist: [String] { didSet { defaults.set(watchlist, forKey: "watchlist") } }
    var selection: Selection { didSet { if case .symbol(let s) = selection { defaults.set(s, forKey: "symbol") } else { defaults.set("", forKey: "symbol") } } }
    var range: ChartRange { didSet { defaults.set(range.rawValue, forKey: "range") } }
    var style: ChartStyle { didSet { defaults.set(style.rawValue, forKey: "style") } }
    var pill: PillMode { didSet { defaults.set(pill.rawValue, forKey: "pill") } }
    var sidebar = true
    var searchFocus = 0

    private(set) var quotes: [String: Quote] = [:]
    private(set) var sparks: [String: Spark] = [:]
    private(set) var series: [SeriesKey: Series] = [:]
    private(set) var seriesError: [SeriesKey: String] = [:]
    private(set) var updated: Date?
    private(set) var marketError: String?

    var query = "" { didSet { if query != oldValue { search() } } }
    private(set) var hits: [SearchHit] = []
    private(set) var searched = ""

    private(set) var link: Link = .unknown
    private(set) var portfolio: Portfolio?
    private(set) var linkError: String?
    /// Field names from a response that couldn't be read, with no values.
    private(set) var diagnostic: String?
    var account: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let yahoo = Yahoo()
    @ObservationIgnored private let auth = RobinhoodAuth()
    @ObservationIgnored private lazy var robinhood: Robinhood = newRobinhood()
    @ObservationIgnored private var searching: Task<Void, Never>?
    @ObservationIgnored private var connecting: Task<Void, Never>?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var openWhenFound = false
    @ObservationIgnored private var lastSparks = Date.distantPast
    @ObservationIgnored private var lastPortfolio = Date.distantPast

    init(demo: Bool) {
        self.demo = demo
        defaults = demo ? UserDefaults(suiteName: "app.stocks.demo")! : .standard
        watchlist = defaults.stringArray(forKey: "watchlist") ?? Self.starters
        range = defaults.string(forKey: "range").flatMap(ChartRange.init) ?? .day
        style = defaults.string(forKey: "style").flatMap(ChartStyle.init) ?? .line
        pill = defaults.string(forKey: "pill").flatMap(PillMode.init) ?? .percent
        let last = defaults.string(forKey: "symbol") ?? "AAPL"
        selection = last.isEmpty ? .portfolio : .symbol(last)
    }

    // MARK: Refreshing

    func run() async {
        guard !started else { return }
        started = true
        if demo {
            link = .on
            portfolio = Demo.portfolio
        } else {
            link = await auth.connected ? .on : .off
        }
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(interval))
        }
    }

    private var interval: Double {
        if marketError != nil { return 30 }
        if !NSApp.isActive { return 60 }
        return quotes.values.contains { $0.marketState == "REGULAR" } ? 10 : 30
    }

    func refresh(force: Bool = false) async {
        if link == .on, !demo, force || Date().timeIntervalSince(lastPortfolio) > 60 { await refreshPortfolio() }
        async let q: Void = refreshQuotes()
        async let s: Void = refreshSparks(force: force)
        async let c: Void = refreshOpenChart(force: force)
        _ = await (q, s, c)
    }

    private var symbols: [String] {
        var all = watchlist + (portfolio?.positions.map(\.symbol) ?? [])
        if case .symbol(let s) = selection { all.append(s) }
        return Array(Set(all)).sorted()
    }

    private func refreshQuotes() async {
        do {
            for q in try await yahoo.quotes(symbols) { quotes[q.symbol] = q }
            updated = Date()
            marketError = nil
        } catch is CancellationError {
        } catch {
            marketError = error.localizedDescription
        }
    }

    private func refreshSparks(force: Bool) async {
        guard force || Date().timeIntervalSince(lastSparks) > 60 else { return }
        guard let new = try? await yahoo.sparks(symbols) else { return }
        lastSparks = Date()
        sparks.merge(new) { $1 }
        // The richer quotes need a crumb, which Yahoo may stop giving. These still have a price.
        for (s, v) in new where quotes[s] == nil || marketError != nil { quotes[s] = v.quote }
    }

    private func refreshOpenChart(force: Bool) async {
        guard case .symbol(let s) = selection, force || range == .day else { return }
        await loadSeries(s, range, force: true)
    }

    /// Everything a newly opened symbol needs.
    func open(_ symbol: String, _ range: ChartRange) async {
        async let c: Void = loadSeries(symbol, range, force: range == .day)
        if quotes[symbol] == nil, let q = try? await yahoo.quotes([symbol]) { for q in q { quotes[q.symbol] = q } }
        await c
    }

    private func loadSeries(_ symbol: String, _ range: ChartRange, force: Bool) async {
        let key = SeriesKey(symbol: symbol, range: range)
        if !force, series[key] != nil { return }
        do {
            series[key] = try await yahoo.series(symbol, range)
            seriesError[key] = nil
        } catch {
            // Moving on to another symbol cancels this one, which is no fault worth showing.
            if !Task.isCancelled { seriesError[key] = error.localizedDescription }
        }
    }

    // MARK: Watchlist

    func watching(_ s: String) -> Bool { watchlist.contains(s) }
    func toggle(_ s: String) {
        if watching(s) { remove(s) } else { watchlist.append(s); lastSparks = .distantPast; Task { await refresh() } }
    }
    func remove(_ s: String) {
        guard let i = watchlist.firstIndex(of: s) else { return }
        watchlist.remove(at: i)
        if selection == .symbol(s) { selection = watchlist.isEmpty ? .portfolio : .symbol(watchlist[min(i, watchlist.count - 1)]) }
    }
    /// Puts `s` where `target` is.
    func move(_ s: String, onto target: String) {
        guard s != target, let from = watchlist.firstIndex(of: s), let to = watchlist.firstIndex(of: target) else { return }
        var w = watchlist
        w.remove(at: from)
        w.insert(s, at: to)
        watchlist = w
    }
    func step(_ by: Int) {
        let rows: [Selection] = query.isEmpty ? [.portfolio] + watchlist.map(Selection.symbol) : hits.map { .symbol($0.symbol) }
        guard !rows.isEmpty else { return }
        guard let i = rows.firstIndex(of: selection) else { selection = rows[0]; return }
        selection = rows[max(0, min(rows.count - 1, i + by))]
    }

    /// Return opens the chosen match, or else the first. Pressed before the matches are in, it waits for them.
    func submitSearch() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        guard searched == text else { openWhenFound = true; return }
        openWhenFound = false
        if case .symbol(let s) = selection, hits.contains(where: { $0.symbol == s }) {} else if let h = hits.first {
            selection = .symbol(h.symbol)
        } else { return }
        query = ""
    }

    private func search() {
        searching?.cancel()
        openWhenFound = false
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { hits = []; searched = ""; return }
        searching = Task {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let found = try? await yahoo.search(text)
            guard !Task.isCancelled else { return }
            hits = found ?? []
            searched = text
            if openWhenFound { submitSearch() }
        }
    }

    // MARK: Robinhood

    private func newRobinhood() -> Robinhood {
        let auth = auth
        return Robinhood(client: MCPClient(endpoint: URL(string: RobinhoodAuth.resource)!) { try await auth.accessToken(rejected: $0) })
    }

    func connect() {
        guard link != .connecting, !demo else { return }
        link = .connecting
        linkError = nil
        connecting = Task {
            do {
                try await auth.connect { url in _ = await MainActor.run { NSWorkspace.shared.open(url) } }
                robinhood = newRobinhood()
                link = .on
                NSApp.activate()
                await refresh(force: true)
            } catch {
                link = await auth.connected ? .on : .off
                if !(error is CancellationError) { linkError = error.localizedDescription }
            }
        }
    }

    func cancelConnect() { connecting?.cancel() }

    func disconnect() {
        guard !demo else { return }
        link = .off
        portfolio = nil
        account = nil
        linkError = nil
        diagnostic = nil
        lastPortfolio = .distantPast
        Task { await auth.disconnect() }
    }

    private func refreshPortfolio() async {
        lastPortfolio = Date()
        do {
            let new = try await robinhood.portfolio()
            guard link == .on else { return }
            portfolio = new
            linkError = nil
            diagnostic = nil
            if let account, !new.accounts.contains(where: { $0.id == account }) { self.account = nil }
        } catch {
            guard link == .on, !(error is CancellationError) else { return }
            linkError = error.localizedDescription
            if case RobinhoodError.unreadable(let tool, let shape) = error { diagnostic = "\(tool): \(shape)" }
            if error as? MCPError == .unauthorized {
                await auth.disconnect()
                link = .off
                portfolio = nil
            }
        }
    }

    var accounts: [Account] { (portfolio?.accounts ?? []).filter { account == nil || $0.id == account } }
    var holdings: [Holding] {
        Holding.all((portfolio?.positions ?? []).filter { account == nil || $0.account == account }, quotes: quotes)
    }
    var summary: Summary { Summary(holdings: holdings, accounts: accounts) }
    func holding(_ symbol: String) -> Holding? { holdings.first { $0.symbol == symbol } }
}

/// Made-up holdings at real prices, for trying the app with `--demo`.
enum Demo {
    static let portfolio = Portfolio(
        accounts: [Account(id: "DEMO0001", label: "Individual"), Account(id: "DEMO0002", label: "Roth IRA")],
        positions: [
            Position(symbol: "AAPL", quantity: 42, averageCost: 218.4, account: "DEMO0001"),
            Position(symbol: "NVDA", quantity: 120, averageCost: 131.72, account: "DEMO0001"),
            Position(symbol: "TSLA", quantity: 15.5, averageCost: 455.1, account: "DEMO0001"),
            Position(symbol: "BTC-USD", quantity: 0.0825, averageCost: 61250, account: "DEMO0001"),
            Position(symbol: "VTI", quantity: 88.214, averageCost: 262.05, account: "DEMO0002"),
            Position(symbol: "AAPL", quantity: 10, averageCost: 190, account: "DEMO0002"),
        ], updated: Date())
}
