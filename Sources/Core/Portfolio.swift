import Foundation

struct Position: Equatable, Sendable {
    /// As Yahoo spells it, which is how prices are looked up.
    var symbol: String
    var quantity: Double
    var averageCost: Double?
    var account: String?
    /// Bought today, so today's change on these counts from what they cost and not from yesterday's close.
    var boughtToday: Double = 0
    var boughtTodayCost: Double?
}

struct Account: Identifiable, Equatable, Sendable {
    var id: String
    var label: String
    var total: Double?
    var buyingPower: Double?
    /// Account numbers never appear whole.
    var masked: String { "••" + id.suffix(4) }
}

struct Portfolio: Equatable, Sendable {
    var accounts: [Account]
    var positions: [Position]
    var unread = 0
    var updated: Date
}

/// One symbol's position, priced.
struct Holding: Identifiable, Equatable, Sendable {
    var symbol: String
    var name: String
    var quantity: Double
    var cost: Double?
    var price: Double?
    var dayChange: Double?
    var dayPercent: Double?
    var id: String { symbol }

    var value: Double? { price.map { $0 * quantity } }
    var averageCost: Double? { cost.flatMap { quantity == 0 ? nil : $0 / quantity } }
    var profit: Double? { if let value, let cost { value - cost } else { nil } }
    var profitPercent: Double? { if let profit, let cost, cost != 0 { profit / abs(cost) * 100 } else { nil } }

    static func all(_ positions: [Position], quotes: [String: Quote]) -> [Holding] {
        Dictionary(grouping: positions, by: \.symbol).map { symbol, parts in
            let q = quotes[symbol]
            let quantity = parts.reduce(0) { $0 + $1.quantity }
            let costs = parts.compactMap { p in p.averageCost.map { $0 * p.quantity } }
            var day: Double?
            if let price = q?.price, let change = q?.change {
                day = parts.reduce(0) { sum, p in
                    guard let paid = p.boughtTodayCost, p.boughtToday > 0 else { return sum + p.quantity * change }
                    let new = min(p.boughtToday, p.quantity)
                    return sum + (p.quantity - new) * change + new * (price - paid)
                }
            }
            return Holding(symbol: symbol, name: q?.name ?? symbol, quantity: quantity,
                           cost: costs.count == parts.count ? costs.reduce(0, +) : nil,
                           price: q?.price, dayChange: day, dayPercent: q?.changePercent)
        }
    }
}

struct Summary: Equatable, Sendable {
    var total: Double?
    var day: Double?
    var dayPercent: Double?
    var profit: Double?
    var profitPercent: Double?
    var buyingPower: Double?

    init(holdings: [Holding], accounts: [Account]) {
        func sum(_ v: [Double?]) -> Double? { v.isEmpty || v.contains(nil) ? nil : v.compactMap { $0 }.reduce(0, +) }
        // Robinhood's own total counts cash and anything not listed here. A total that leaves out a
        // holding would be wrong, so without every part there is none.
        total = sum(accounts.map(\.total)) ?? sum(holdings.map(\.value))
        buyingPower = sum(accounts.map(\.buyingPower))
        day = sum(holdings.map(\.dayChange))
        if let day, let value = sum(holdings.map(\.value)), value - day != 0 { dayPercent = day / abs(value - day) * 100 }
        profit = sum(holdings.map(\.profit))
        if let profit, let cost = sum(holdings.map(\.cost)), cost != 0 { profitPercent = profit / abs(cost) * 100 }
    }
}

enum RobinhoodError: LocalizedError, Equatable {
    case unreadable(tool: String, shape: String)
    var errorDescription: String? {
        switch self {
        case .unreadable(let tool, _): "Robinhood's \(tool) response has a format this app doesn't know."
        }
    }
}

/// Reads Robinhood's responses. Their fields aren't documented, so each is looked for under the
/// names Robinhood uses elsewhere, and a response with none of them is an error, never an empty portfolio.
enum RobinhoodParser {
    private static let accountKeys = ["account_number", "accountNumber", "account_id"]

    static func accounts(_ json: JSON) throws -> [Account] {
        var seen: Set<String> = []
        let found = json.objects.compactMap { o -> Account? in
            guard let id = o.first(accountKeys, \.string), !id.isEmpty, seen.insert(id).inserted else { return nil }
            if o["deactivated"]?.bool == true || ["closed", "deactivated"].contains(o.first(["state", "status"], \.string)?.lowercased()) { return nil }
            let label = o.first(["nickname", "display_name", "account_name", "name", "brokerage_account_type", "account_type", "type"]) { v in
                v.string.flatMap { $0.isEmpty ? nil : $0 }
            }
            return Account(id: id, label: (label ?? "Account").replacingOccurrences(of: "_", with: " ").capitalizedFirst)
        }
        if found.isEmpty, seen.isEmpty { throw RobinhoodError.unreadable(tool: "get_accounts", shape: json.shape) }
        return found
    }

    static func balances(_ json: JSON) throws -> (total: Double?, buyingPower: Double?) {
        let objects = json.objects
        func find(_ keys: [String]) -> Double? {
            for k in keys { for o in objects { if let v = o[k]?.double { return v } } }
            return nil
        }
        let total = find(["total_value", "total_equity", "portfolio_value", "portfolio_equity", "total_account_value", "equity", "market_value"])
        let power = find(["buying_power", "buyingPower", "total_buying_power", "available_buying_power"])
        if total == nil { throw RobinhoodError.unreadable(tool: "get_portfolio", shape: json.shape) }
        return (total, power)
    }

    static func positions(_ json: JSON, account: String?, crypto: Bool) throws -> (positions: [Position], unread: Int) {
        var out: [Position] = [], unread = 0, sawRow = false
        func walk(_ j: JSON) {
            switch j {
            case .array(let items):
                let rows = items.map { $0.object == nil ? nil : row($0, account, crypto) }
                // A list where something reads as a position is a list of positions.
                if rows.contains(where: { $0 != nil }) {
                    sawRow = true
                    out += rows.compactMap { $0 }
                    unread += rows.count { $0 == nil }
                } else {
                    if items.contains(where: { $0.object != nil }) { unread += 1 }
                    items.forEach(walk)
                }
            case .object(let o):
                o.sorted { $0.key < $1.key }.forEach { walk($0.value) }
            default: break
            }
        }
        walk(json)
        if !sawRow, unread > 0 || json.object == nil && json.array == nil {
            throw RobinhoodError.unreadable(tool: crypto ? "get_crypto_positions" : "get_equity_positions", shape: json.shape)
        }
        return (out.filter { $0.quantity != 0 }, unread)
    }

    private static func row(_ o: JSON, _ account: String?, _ crypto: Bool) -> Position? {
        let nested = ["instrument", "currency", "asset", "security"].compactMap { o[$0] }
        let keys = crypto ? ["symbol", "currency_code", "asset_code", "code"] : ["symbol", "ticker"]
        guard let symbol = ([o] + nested).lazy.compactMap({ $0.first(keys, \.string) }).first, !symbol.isEmpty,
              var quantity = o.first(["quantity", "shares", "total_quantity", "quantity_held"], \.double) else { return nil }
        if o.first(["type", "side", "position_type", "direction"], \.string)?.lowercased() == "short" { quantity = -abs(quantity) }
        var average = o.first(["average_buy_price", "average_cost", "average_price", "avg_cost", "average_cost_basis",
                               "cost_basis_per_share", "clearing_average_cost"], \.double)
        if average == nil, quantity != 0, let total = o.first(["total_cost_basis", "cost_basis", "total_cost"], \.double) {
            average = abs(total / quantity)
        }
        return Position(symbol: yahoo(symbol, crypto: crypto), quantity: quantity, averageCost: average,
                        account: o.first(accountKeys, \.string) ?? account,
                        boughtToday: o["intraday_quantity"]?.double ?? 0,
                        boughtTodayCost: o["intraday_average_buy_price"]?.double)
    }

    static func yahoo(_ symbol: String, crypto: Bool) -> String {
        let s = symbol.uppercased()
        if crypto { return s.hasSuffix("-USD") ? s : (s.hasSuffix("USD") && s.count > 5 ? String(s.dropLast(3)) : s) + "-USD" }
        return s.replacingOccurrences(of: ".", with: "-")
    }
}

/// Reads a portfolio through Robinhood's official server. Nothing here can place an order.
struct Robinhood: Sendable {
    var client: MCPClient

    func portfolio() async throws -> Portfolio {
        let tools = try await client.tools()
        var accounts = try RobinhoodParser.accounts(await client.call("get_accounts", [:]))
        var positions: [Position] = [], unread = 0
        if let tool = tools["get_portfolio"] {
            for i in accounts.indices {
                let b = try RobinhoodParser.balances(await client.call(tool.name, Self.arguments(tool, account: accounts[i].id)))
                accounts[i].total = b.total
                accounts[i].buyingPower = b.buyingPower
            }
        }
        for (name, crypto) in [("get_equity_positions", false), ("get_crypto_positions", true)] {
            guard let tool = tools[name] else {
                if crypto { continue }
                throw MCPError.server("\(name) isn't available")
            }
            // A tool that takes no account answers for all of them at once.
            let each: [String?] = Self.accountParameter(tool) == nil ? [nil] : accounts.map(\.id)
            for account in each {
                var arguments = Self.arguments(tool, account: account)
                var pages = 0
                while true {
                    let json: JSON
                    do { json = try await client.call(name, arguments) }
                    // Not everybody has a crypto account, and crypto isn't kept in the brokerage ones.
                    catch MCPError.server where crypto { break }
                    let r = try RobinhoodParser.positions(json, account: account, crypto: crypto)
                    positions += r.positions
                    unread += r.unread
                    pages += 1
                    guard tool.parameters["cursor"] != nil, pages < 50,
                          let next = json.objects.lazy.compactMap({ $0.first(["next_cursor", "nextCursor", "cursor"], \.string) }).first,
                          !next.isEmpty, .string(next) != arguments["cursor"] else { break }
                    arguments["cursor"] = .string(next)
                }
            }
        }
        return Portfolio(accounts: accounts, positions: Self.unique(positions), unread: unread, updated: Date())
    }

    /// Crypto answers the same for every account when it isn't tied to one.
    static func unique(_ p: [Position]) -> [Position] {
        var seen: [Position] = []
        for x in p {
            if x.symbol.hasSuffix("-USD"), seen.contains(where: { $0.symbol == x.symbol && $0.quantity == x.quantity && $0.averageCost == x.averageCost }) { continue }
            seen.append(x)
        }
        return seen
    }

    static func accountParameter(_ tool: MCPClient.Tool) -> String? {
        for k in ["account_number", "account_numbers", "account_id", "account_ids"] where tool.parameters[k] != nil { return k }
        return tool.parameters.keys.sorted().first { $0.contains("account") && !$0.contains("type") }
    }

    static func arguments(_ tool: MCPClient.Tool, account: String?) -> [String: JSON] {
        guard let account, let key = accountParameter(tool) else { return [:] }
        let list = tool.parameters[key]?["type"]?.string == "array"
        return [key: list ? .array([.string(account)]) : .string(account)]
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
