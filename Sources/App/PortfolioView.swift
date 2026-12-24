import SwiftUI

struct PortfolioView: View {
    @Environment(Store.self) private var store
    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            TopBar {
                Text("Portfolio").font(.system(size: 15, weight: .semibold))
                if store.demo { Text("Sample data").font(.system(size: 13)).foregroundStyle(Color.muted) }
            } tools: {
                if let p = store.portfolio {
                    if p.accounts.count > 1 {
                        Picker("Account", selection: $store.account) {
                            Text("All accounts").tag(String?.none)
                            ForEach(p.accounts) { a in Text("\(a.label) \(a.masked)").tag(Optional(a.id)) }
                        }
                        .labelsHidden().fixedSize()
                    }
                    Menu {
                        Button("Refresh") { Task { await store.refresh(force: true) } }
                        Divider()
                        Button("Disconnect Robinhood") { store.disconnect() }.disabled(store.demo)
                    } label: { Image(systemName: "ellipsis.circle").font(.system(size: 14, weight: .medium)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(Color.muted)
                    .accessibilityLabel("More")
                }
            }
            if store.portfolio != nil {
                ScrollView { VStack(alignment: .leading, spacing: 22) { ErrorLine(); header; HoldingsTable(); note }.padding(20) }
            } else {
                ConnectView()
            }
        }
    }

    private var header: some View {
        let s = store.summary
        return VStack(alignment: .leading, spacing: 5) {
            Text(Format.total(s.total)).font(.system(size: 34, weight: .semibold)).monospacedDigit()
            HStack(spacing: 6) {
                Text("\(Format.signedTotal(s.day)) (\(Format.percent(s.dayPercent)))").foregroundStyle(Color.trend(s.day)).fontWeight(.medium)
                Text("Today").foregroundStyle(Color.muted)
                Text("·").foregroundStyle(Color.muted)
                Text("\(Format.signedTotal(s.profit)) (\(Format.percent(s.profitPercent)))").foregroundStyle(Color.trend(s.profit)).fontWeight(.medium)
                Text("Open positions").foregroundStyle(Color.muted)
                if let b = s.buyingPower {
                    Text("·").foregroundStyle(Color.muted)
                    Text(Format.total(b)).fontWeight(.medium)
                    Text("Buying power").foregroundStyle(Color.muted)
                }
            }
            .font(.system(size: 13)).monospacedDigit().lineLimit(1)
        }
    }

    @ViewBuilder private var note: some View {
        let unread = store.portfolio?.unread ?? 0
        Text("Stocks, ETFs and crypto. Options aren't listed or counted in profit and loss yet."
             + (unread > 0 ? " \(unread) \(unread == 1 ? "entry" : "entries") from Robinhood couldn't be read." : ""))
            .font(.system(size: 11.5)).foregroundStyle(Color.muted)
    }
}

struct ErrorLine: View {
    @Environment(Store.self) private var store
    var body: some View {
        if let e = store.linkError {
            HStack(spacing: 10) {
                Text(e).foregroundStyle(Color.down)
                if let d = store.diagnostic {
                    Button("Copy Field Names") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(d, forType: .string) }
                        .help("Copies the response's field names, without any values")
                }
            }
            .font(.system(size: 12.5))
        }
    }
}

struct ConnectView: View {
    @Environment(Store.self) private var store
    var body: some View {
        VStack(spacing: 14) {
            switch store.link {
            case .unknown:
                EmptyView()
            case .on:
                if store.linkError == nil { ProgressView().controlSize(.small); Text("Loading your positions…").foregroundStyle(Color.muted) } else {
                    ErrorLine()
                    HStack {
                        Button("Try Again") { Task { await store.refresh(force: true) } }
                        Button("Disconnect") { store.disconnect() }
                    }
                }
            case .connecting:
                ProgressView().controlSize(.small)
                Text("Finish signing in to Robinhood in your browser.").foregroundStyle(Color.muted)
                Button("Cancel") { store.cancelConnect() }
            case .off:
                Text("See your positions here").font(.system(size: 17, weight: .semibold))
                Text("Sign in on Robinhood's site. Stocks never sees your password and only reads your accounts. It can't trade.")
                    .foregroundStyle(Color.muted).multilineTextAlignment(.center).frame(maxWidth: 360)
                Button("Connect Robinhood") { store.connect() }.controlSize(.large).keyboardShortcut(.defaultAction)
                ErrorLine()
                Text("Robinhood may ask you to open a separate account for agents during sign-in.")
                    .font(.system(size: 11.5)).foregroundStyle(Color.muted)
            }
        }
        .font(.system(size: 13))
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct HoldingsTable: View {
    @Environment(Store.self) private var store
    enum Column: String, CaseIterable { case symbol = "Symbol", shares = "Shares", price = "Price", today = "Today", cost = "Avg cost", value = "Value", profit = "Return" }
    @State private var sort: Column = .value
    @State private var ascending = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ForEach(Column.allCases, id: \.self) { c in
                    Button {
                        if sort == c { ascending.toggle() } else { sort = c; ascending = c == .symbol }
                    } label: {
                        HStack(spacing: 3) {
                            Text(c.rawValue)
                            if sort == c { Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold)) }
                        }
                        .frame(maxWidth: .infinity, alignment: c == .symbol ? .leading : .trailing)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.muted)
            .padding(.horizontal, 8).frame(height: 28)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.edge).frame(height: 1) }
            ForEach(sorted) { HoldingRow(h: $0) }
            if store.holdings.isEmpty { Text("No open positions").foregroundStyle(Color.muted).font(.system(size: 13)).padding(.top, 28) }
        }
        .padding(.horizontal, -8)
    }

    private var sorted: [Holding] {
        func key(_ h: Holding) -> Double {
            let v: Double? = switch sort {
            case .symbol: nil
            case .shares: h.quantity
            case .price: h.price
            case .today: h.dayChange
            case .cost: h.averageCost
            case .value: h.value
            case .profit: h.profit
            }
            return v ?? -.infinity
        }
        let up = store.holdings.sorted { a, b in
            sort != .symbol && key(a) != key(b) ? key(a) < key(b) : a.symbol < b.symbol
        }
        return ascending ? up : up.reversed()
    }
}

struct HoldingRow: View {
    @Environment(Store.self) private var store
    var h: Holding
    @State private var over = false
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(displaySymbol(h.symbol)).fontWeight(.semibold)
                Text(h.name).font(.system(size: 11.5)).foregroundStyle(Color.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            cell(Format.shares(h.quantity))
            cell(Format.money(h.price))
            pair(Format.signedTotal(h.dayChange), Format.percent(h.dayPercent), h.dayChange)
            cell(Format.money(h.averageCost))
            cell(Format.total(h.value))
            pair(Format.signedTotal(h.profit), Format.percent(h.profitPercent), h.profit)
        }
        .font(.system(size: 13)).monospacedDigit().lineLimit(1)
        .padding(.horizontal, 8).frame(height: 48)
        .background(over ? Color.hover : .clear, in: .rect(cornerRadius: 6))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 1) }
        .contentShape(.rect)
        .onHover { over = $0 }
        .onTapGesture { store.selection = .symbol(h.symbol) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { store.selection = .symbol(h.symbol) }
    }
    private func cell(_ s: String) -> some View { Text(s).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .trailing) }
    private func pair(_ a: String, _ b: String, _ v: Double?) -> some View {
        VStack(alignment: .trailing, spacing: 2) { Text(a).fontWeight(.medium).minimumScaleFactor(0.8); Text(b).font(.system(size: 11.5)) }
            .foregroundStyle(Color.trend(v)).frame(maxWidth: .infinity, alignment: .trailing)
    }
}
