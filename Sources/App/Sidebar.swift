import SwiftUI

struct SidebarView: View {
    @Environment(Store.self) private var store
    @FocusState private var focus: Field?
    enum Field { case search, list }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            HStack {
                Spacer()
                IconButton(icon: "sidebar.left", help: "Hide Sidebar") { withAnimation(.snappy(duration: 0.18)) { store.sidebar = false } }
            }
            .padding(.trailing, 10)
            .frame(height: barHeight)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.muted)
                TextField("Search", text: $store.query)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .search)
                    .onSubmit { store.submitSearch() }
                    .onKeyPress(.escape) { store.query = ""; focus = .list; return .handled }
                    .onKeyPress(.downArrow) { store.step(1); return .handled }
                    .onKeyPress(.upArrow) { store.step(-1); return .handled }
                if !store.query.isEmpty {
                    Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(Color.muted).accessibilityLabel("Clear Search")
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(Color.field, in: .rect(cornerRadius: 7))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if store.query.isEmpty { list } else { results }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .onChange(of: store.selection) { _, s in proxy.scrollTo(s) }
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focus, equals: .list)
            .onKeyPress(.downArrow) { store.step(1); return .handled }
            .onKeyPress(.upArrow) { store.step(-1); return .handled }
            .onDeleteCommand { if store.query.isEmpty, case .symbol(let s) = store.selection { store.remove(s) } }

            StatusLine()
        }
        .background(Color.side)
        .onAppear { focus = .list }
        .onChange(of: store.searchFocus) { focus = .search }
    }

    @ViewBuilder private var list: some View {
        PortfolioRow().id(Selection.portfolio)
        ForEach(store.watchlist, id: \.self) { s in
            WatchRow(symbol: s)
                .id(Selection.symbol(s))
                .draggable(s)
                .dropDestination(for: String.self) { dropped, _ in
                    guard let d = dropped.first, store.watching(d) else { return false }
                    withAnimation(.snappy(duration: 0.2)) { store.move(d, onto: s) }
                    return true
                }
                .contextMenu {
                    Button("Copy Symbol") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
                    Divider()
                    Button("Remove from Watchlist") { store.remove(s) }
                }
        }
    }

    @ViewBuilder private var results: some View {
        ForEach(store.hits) { h in
            Row(selected: store.selection == .symbol(h.symbol)) {
                store.selection = .symbol(h.symbol)
            } content: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(h.symbol).font(.system(size: 13, weight: .semibold))
                    Text([h.name, h.exchDisp].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11.5)).foregroundStyle(Color.muted)
                }
                .lineLimit(1)
                Spacer(minLength: 34)
            }
            .overlay(alignment: .trailing) {
                IconButton(icon: store.watching(h.symbol) ? "checkmark" : "plus",
                           help: store.watching(h.symbol) ? "Remove from Watchlist" : "Add to Watchlist") { store.toggle(h.symbol) }
                    .padding(.trailing, 6)
            }
            .id(Selection.symbol(h.symbol))
        }
        if store.hits.isEmpty, !store.searched.isEmpty {
            Text("No matches for “\(store.searched)”").font(.system(size: 12)).foregroundStyle(Color.muted).padding(.top, 24)
        }
    }

}

struct Row<Content: View>: View {
    var selected: Bool
    var action: () -> Void
    @ViewBuilder var content: Content
    @State private var over = false
    var body: some View {
        HStack(spacing: 8) { content }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(selected ? Color.chosen : over ? .hover : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
            .onHover { over = $0 }
            .onTapGesture(perform: action)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
    }
}

struct PortfolioRow: View {
    @Environment(Store.self) private var store
    var body: some View {
        Row(selected: store.selection == .portfolio) { store.selection = .portfolio } content: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Portfolio").font(.system(size: 13, weight: .semibold))
                Text(store.portfolio != nil ? "Robinhood" : "Connect Robinhood").font(.system(size: 11.5)).foregroundStyle(Color.muted)
            }
            Spacer()
            if store.portfolio != nil {
                let s = store.summary
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.total(s.total)).font(.system(size: 13, weight: .medium))
                    Text(Format.percent(s.dayPercent)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.trend(s.day))
                }
                .monospacedDigit()
            }
        }
    }
}

struct WatchRow: View {
    @Environment(Store.self) private var store
    var symbol: String
    var body: some View {
        let q = store.quotes[symbol]
        Row(selected: store.selection == .symbol(symbol)) { store.selection = .symbol(symbol) } content: {
            VStack(alignment: .leading, spacing: 2) {
                Text(displaySymbol(symbol)).font(.system(size: 13, weight: .semibold))
                Text(q.map { $0.name == displaySymbol(symbol) ? "Index" : $0.name } ?? " ").font(.system(size: 11.5)).foregroundStyle(Color.muted)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            if let s = store.sparks[symbol] {
                Sparkline(spark: s, color: .trend(q?.change)).frame(width: 48, height: 20)
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.price(q?.price)).font(.system(size: 13, weight: .medium))
                Text(detail(q)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(store.pill == .marketCap ? Color.muted : .trend(q?.change))
                    .contentShape(.rect)
                    .onTapGesture { store.pill = store.pill == .percent ? .change : store.pill == .change ? .marketCap : .percent }
                    .help("Click to switch between percent, change and market cap")
            }
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: 74, alignment: .trailing)
        }
    }
    private func detail(_ q: Quote?) -> String {
        switch store.pill {
        case .percent: Format.percent(q?.changePercent)
        case .change: Format.change(q?.change, like: q?.price)
        case .marketCap: Format.compact(q?.marketCap)
        }
    }
}

/// `^GSPC` and `BTC-USD` as people say them.
func displaySymbol(_ s: String) -> String {
    let names = ["^GSPC": "S&P 500", "^IXIC": "Nasdaq", "^DJI": "Dow Jones", "^RUT": "Russell 2000", "^VIX": "VIX"]
    return names[s] ?? (s.hasSuffix("-USD") ? String(s.dropLast(4)) : s)
}

struct Sparkline: View {
    var spark: Spark
    var color: Color
    var body: some View {
        Canvas { g, size in
            let v = spark.closes
            guard v.count > 1 else { return }
            let base = spark.quote.regularMarketPreviousClose
            let lo = min(v.min()!, base ?? .infinity), hi = max(v.max()!, base ?? -.infinity)
            let span = hi > lo ? hi - lo : 1
            func y(_ p: Double) -> CGFloat { 1 + (size.height - 2) * CGFloat(1 - (p - lo) / span) }
            if let base {
                g.stroke(Path { $0.move(to: .init(x: 0, y: y(base))); $0.addLine(to: .init(x: size.width, y: y(base))) },
                         with: .color(.muted.opacity(0.4)), style: .init(lineWidth: 0.75, dash: [1.5, 2]))
            }
            let w = size.width * spark.progress
            let line = Path { p in
                for (i, c) in v.enumerated() {
                    let pt = CGPoint(x: w * CGFloat(i) / CGFloat(v.count - 1), y: y(c))
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
            }
            g.stroke(line, with: .color(color), style: .init(lineWidth: 1.25, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

struct StatusLine: View {
    @Environment(Store.self) private var store
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(store.marketError != nil ? Color.down : open ? .up : .muted.opacity(0.6)).frame(width: 6, height: 6)
            Text(text).lineLimit(1)
            Spacer()
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Color.muted)
        .padding(.horizontal, 18)
        .frame(height: 36)
        .help(store.marketError ?? "Prices from Yahoo Finance. Some exchanges are delayed.")
    }
    /// The state of the US market, read from any symbol traded on it. Crypto never closes.
    private var state: String? {
        store.quotes.values.first { !$0.isCrypto && $0.currency == "USD" && $0.marketState != nil }?.marketState
    }
    private var open: Bool { state == "REGULAR" }
    private var text: String {
        if store.marketError != nil { return "Couldn't update prices" }
        guard let t = store.updated else { return "Loading…" }
        let label = switch state { case "REGULAR": "Market open"; case "PRE": "Pre-market"; case "POST": "After hours"; default: "Market closed" }
        return "\(label) · \(t.formatted(date: .omitted, time: .shortened))"
    }
}
