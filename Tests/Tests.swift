import Foundation
import Testing

@main struct Runner { static func main() async { await Testing.__swiftPMEntryPoint() as Never } }

private func json(_ s: String) -> JSON { JSON.parse(s)! }
private func close(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-6 } ?? false }

@Test func formats() {
    #expect(Format.signedTotal(-1234.5) == "−$1,234.50")
    #expect(Format.signedTotal(0.001) == "$0.00")
    #expect(Format.signedTotal(-0.001) == "$0.00")
    #expect(Format.total(-0.001) == "$0.00")
    #expect(Format.percent(0.946) == "+0.95%")
    #expect(Format.percent(.infinity) == "—")
    #expect(Format.compact(5_023_339_642_880) == "5.02T")
    #expect(Format.price(0.1234) == "0.1234")
    #expect(Format.shares(88.214) == "88.214")
}

@Test func chartSkipsHoles() throws {
    let d = Data(#"{"chart":{"result":[{"meta":{"symbol":"X","chartPreviousClose":9,"exchangeTimezoneName":"America/New_York","currentTradingPeriod":{"regular":{"start":100,"end":200}}},"timestamp":[100,110,120],"indicators":{"quote":[{"open":[1,null,3],"high":[2,null,4],"low":[1,null,2],"close":[1.5,null,3.5],"volume":[10,null,null]}]}}]}}"#.utf8)
    let s = try Yahoo.parseSeries(d, range: .day)
    #expect(s.bars.map(\.close) == [1.5, 3.5])
    #expect(s.bars[1].volume == 0)
    #expect(s.baseline == 9)
    #expect(s.session?.upperBound == Date(timeIntervalSince1970: 200))
    #expect(try Yahoo.parseSeries(d, range: .max).baseline == 1.5)
}

@Test func chartFromAnEarlierDayHasNoSession() throws {
    let d = Data(#"{"chart":{"result":[{"meta":{"symbol":"X","currentTradingPeriod":{"regular":{"start":1000,"end":2000}}},"timestamp":[100,110],"indicators":{"quote":[{"close":[1,2]}]}}]}}"#.utf8)
    #expect(try Yahoo.parseSeries(d, range: .day).session == nil)
}

@Test func emptyChartIsAnError() {
    let d = Data(#"{"chart":{"result":[{"meta":{"symbol":"X"},"indicators":{"quote":[{}]}}]}}"#.utf8)
    #expect(throws: YahooError.self) { try Yahoo.parseSeries(d, range: .day) }
}

@Test func chartEndsAtTheQuote() {
    let bar = Bar(time: Date(timeIntervalSince1970: 100), open: 5, high: 6, low: 5, close: 6, volume: 0)
    let s = Series(symbol: "X", bars: [bar], timeZone: .gmt)
    let new = s.ending(at: Quote(symbol: "X", regularMarketPrice: 4, regularMarketTime: 100))
    #expect(new.bars[0].close == 4 && new.bars[0].low == 4 && new.bars[0].high == 6)
    #expect(s.ending(at: Quote(symbol: "X", regularMarketPrice: 4, regularMarketTime: 99)) == s)
}

@Test func layout() {
    let bars = (0..<11).map { Bar(time: Date(timeIntervalSince1970: Double($0)), open: 0, high: 0, low: 0, close: 100 + Double($0), volume: 0) }
    let l = ChartLayout(Series(symbol: "X", bars: bars, session: nil, timeZone: .gmt), rect: CGRect(x: 0, y: 0, width: 100, height: 50), candles: false, showBaseline: false)
    #expect(l.nearest(-5) == 0)
    #expect(l.nearest(34) == 3)
    #expect(l.nearest(36) == 4)
    #expect(l.nearest(999) == 10)
    #expect(l.y(110) < l.y(100))
    #expect(l.ticks(5).count >= 3 && l.ticks(5).allSatisfy { $0 >= l.low && $0 <= l.high })
    let flat = ChartLayout(Series(symbol: "X", bars: [bars[0]], session: nil, timeZone: .gmt), rect: l.rect, candles: false, showBaseline: false)
    #expect(flat.high > flat.low)
}

@Test func holdings() {
    let q = Quote(symbol: "A", regularMarketPrice: 12, regularMarketPreviousClose: 10)
    let h = Holding.all([Position(symbol: "A", quantity: 10, averageCost: 8), Position(symbol: "A", quantity: 10, averageCost: 10)], quotes: ["A": q])[0]
    #expect(h.quantity == 20 && close(h.averageCost, 9) && close(h.profit, 60) && close(h.dayChange, 40))
    // Four bought today at 11 made 1 each, and the other six made 2.
    let new = Holding.all([Position(symbol: "A", quantity: 10, averageCost: 9, boughtToday: 4, boughtTodayCost: 11)], quotes: ["A": q])[0]
    #expect(close(new.dayChange, 16))
    let short = Holding.all([Position(symbol: "A", quantity: -10, averageCost: 15)], quotes: ["A": q])[0]
    #expect(close(short.profit, 30) && close(short.profitPercent, 20) && close(short.dayChange, -20))
}

@Test func summaryNeverGuesses() {
    let priced = Holding(symbol: "A", name: "A", quantity: 1, cost: 5, price: 10, dayChange: 1)
    let missing = Holding(symbol: "B", name: "B", quantity: 1, cost: nil, price: nil)
    #expect(Summary(holdings: [priced, missing], accounts: []).total == nil)
    #expect(Summary(holdings: [priced, missing], accounts: []).profit == nil)
    let s = Summary(holdings: [priced], accounts: [Account(id: "1", label: "", total: 100, buyingPower: 90)])
    #expect(s.total == 100 && s.buyingPower == 90 && close(s.profitPercent, 100))
}

@Test func readsPositions() throws {
    let r = try RobinhoodParser.positions(json(#"{"data":{"results":[{"symbol":"BRK.B","quantity":"2.0000","average_buy_price":"400.10","tax_lots":[{"symbol":"BRK.B","quantity":"2"}]},{"instrument":{"symbol":"AAPL"},"quantity":3,"cost_basis":{"amount":"300"}},{"symbol":"OLD","quantity":"0"},{"odd":1}]}}"#), account: "1", crypto: false)
    #expect(r.positions.map(\.symbol) == ["BRK-B", "AAPL"])
    #expect(close(r.positions[0].averageCost, 400.1) && close(r.positions[1].averageCost, 100))
    #expect(r.unread == 1 && r.positions[0].account == "1")
}

@Test func emptyIsNotUnreadable() throws {
    #expect(try RobinhoodParser.positions(json(#"{"positions":[]}"#), account: nil, crypto: false).positions.isEmpty)
    #expect(throws: RobinhoodError.self) { try RobinhoodParser.positions(json(#"{"positions":[{"tkr":"A","n":5}]}"#), account: nil, crypto: false) }
    #expect(throws: RobinhoodError.self) { try RobinhoodParser.accounts(json("{}")) }
    #expect(throws: RobinhoodError.self) { try RobinhoodParser.balances(json(#"{"x":1}"#)) }
}

@Test func shapeHasNoValues() {
    #expect(json(#"{"acct":"SECRET99","n":"12.5","list":[{"a":7}]}"#).shape == "{acct: string, list: [{a: number}], n: numeric string}")
}

@Test func readsAccounts() throws {
    let a = try RobinhoodParser.accounts(json(#"{"accounts":[{"account_number":"123456789","type":"roth_ira"},{"account_number":"5","state":"closed"}]}"#))
    #expect(a.map(\.label) == ["Roth ira"] && a[0].masked == "••6789")
    let b = try RobinhoodParser.balances(json(#"{"total_value":"1,000.50","buying_power":{"amount":"20"}}"#))
    #expect(b.total == 1000.5 && b.buyingPower == 20)
}

@Test func symbols() {
    #expect(RobinhoodParser.yahoo("BTC", crypto: true) == "BTC-USD")
    #expect(RobinhoodParser.yahoo("BTC-USD", crypto: true) == "BTC-USD")
    #expect(RobinhoodParser.yahoo("BTCUSD", crypto: true) == "BTC-USD")
}

@Test func fillsAccountArgument() {
    let one = MCPClient.Tool(name: "t", parameters: ["account_number": json(#"{"type":"string"}"#)])
    let many = MCPClient.Tool(name: "t", parameters: ["account_numbers": json(#"{"type":"array"}"#)])
    #expect(Robinhood.arguments(one, account: "1") == ["account_number": .string("1")])
    #expect(Robinhood.arguments(many, account: "1") == ["account_numbers": .array([.string("1")])])
    #expect(Robinhood.arguments(.init(name: "t", parameters: [:]), account: "1").isEmpty)
}

@Test func oauthPieces() throws {
    // The example in RFC 7636, appendix B.
    #expect(RobinhoodAuth.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    #expect(try RobinhoodAuth.code(from: ["state": "s", "code": "c"], state: "s") == "c")
    #expect(throws: OAuthError.state) { try RobinhoodAuth.code(from: ["state": "x", "code": "c"], state: "s") }
    #expect(throws: OAuthError.state) { try RobinhoodAuth.code(from: ["state": "s", "code": "c", "iss": "https://evil.test"], state: "s") }
    #expect(throws: OAuthError.denied("no")) { try RobinhoodAuth.code(from: ["state": "s", "error": "access_denied", "error_description": "no"], state: "s") }
    #expect(LoopbackCallback.query("GET /callback?code=a%2Bb&state=s+t HTTP/1.1") == ["code": "a+b", "state": "s t"])
    #expect(LoopbackCallback.query("GET /favicon.ico HTTP/1.1") == nil)
}

@Test func loopbackReceivesReply() async throws {
    let l = LoopbackCallback()
    let port = try await l.start()
    defer { l.stop() }
    _ = try await URLSession.shared.data(from: URL(string: "http://localhost:\(port)/favicon.ico")!)
    let (page, _) = try await URLSession.shared.data(from: URL(string: "http://localhost:\(port)/callback?code=abc&state=xyz")!)
    #expect(String(decoding: page, as: UTF8.self).contains("close this tab"))
    #expect(try await l.wait(seconds: 5) == ["code": "abc", "state": "xyz"])
}

@Test func eventStream() {
    let e = MCPClient.events("event: message\r\ndata: {\"id\":1,\r\ndata: \"result\":{}}\r\n\r\n: ping\n\ndata:{\"id\":2}\n\n")
    #expect(e.count == 2 && e[0]["id"] == .number(1) && e[1]["id"] == .number(2))
}

/// Stands in for Robinhood's server.
final class FakeServer: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var calls: [String] = []
    nonisolated(unsafe) static var bearers: [String] = []
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        let s = request.httpBodyStream!
        s.open()
        var buf = [UInt8](repeating: 0, count: 65536)
        while case let n = s.read(&buf, maxLength: buf.count), n > 0 { body.append(contentsOf: buf[..<n]) }
        let j = try! JSON.parse(body)
        let bearer = request.value(forHTTPHeaderField: "Authorization")!
        Self.bearers.append(bearer)
        if bearer == "Bearer old" { return reply(401, "") }
        let method = j["method"]!.string!, name = j["params"]?["name"]?.string
        Self.calls.append(name ?? method)
        guard let id = j["id"]?.double.map({ Int($0) }) else { return reply(202, "") }
        if method != "initialize", request.value(forHTTPHeaderField: "Mcp-Session-Id") != "s1" { return reply(400, "") }
        let account = j["params"]?["arguments"]?["account_number"]?.string
        let result: String = switch name ?? method {
        case "initialize": #"{"protocolVersion":"2025-06-18"}"#
        case "tools/list": #"{"tools":[{"name":"get_accounts","inputSchema":{}},{"name":"place_equity_order","inputSchema":{}},{"name":"get_portfolio","inputSchema":{"properties":{"account_number":{"type":"string"}}}},{"name":"get_equity_positions","inputSchema":{"properties":{"account_number":{"type":"string"}}}},{"name":"get_crypto_positions","inputSchema":{"properties":{}}}]}"#
        case "get_accounts": #"{"structuredContent":{"accounts":[{"account_number":"A1","type":"individual"},{"account_number":"A2","type":"ira"}]}}"#
        case "get_portfolio": #"{"content":[{"type":"text","text":"{\"total_value\":\"100\",\"buying_power\":\"5\"}"}]}"#
        case "get_equity_positions": #"{"structuredContent":{"positions":[{"symbol":"\#(account == "A1" ? "AAPL" : "VTI")","quantity":"1","average_buy_price":"50"}]}}"#
        default: #"{"isError":true,"content":[{"type":"text","text":"No crypto account"}]}"#
        }
        reply(200, "event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":\(id),\"result\":\(result)}\n\n")
    }
    private func reply(_ code: Int, _ text: String) {
        let h = ["Content-Type": "text/event-stream", "Mcp-Session-Id": "s1"]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: h)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func readsAPortfolioEndToEnd() async throws {
    let c = URLSessionConfiguration.ephemeral
    c.protocolClasses = [FakeServer.self]
    let client = MCPClient(endpoint: URL(string: "https://example.test/mcp")!, session: URLSession(configuration: c)) { $0 == nil ? "old" : "new" }
    let p = try await Robinhood(client: client).portfolio()
    #expect(p.accounts.map(\.total) == [100, 100])
    #expect(p.positions.map(\.symbol) == ["AAPL", "VTI"] && p.positions.map(\.account) == ["A1", "A2"])
    #expect(FakeServer.bearers.prefix(2) == ["Bearer old", "Bearer new"])
    // Orders are refused here, before anything is sent.
    await #expect(throws: MCPError.forbiddenTool("place_equity_order")) { try await client.call("place_equity_order", [:]) }
    #expect(!FakeServer.calls.contains("place_equity_order"))
    #expect(MCPClient.allowed.allSatisfy { $0.hasPrefix("get_") })
}
