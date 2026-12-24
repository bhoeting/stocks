import Foundation

enum MCPError: LocalizedError, Equatable {
    case unauthorized, http(Int), server(String), badResponse, forbiddenTool(String)
    var errorDescription: String? {
        switch self {
        case .unauthorized: "Robinhood signed this app out. Connect again."
        case .http(let c): "Robinhood returned an error (\(c))."
        case .server(let m): "Robinhood: \(m)"
        case .badResponse: "Robinhood sent a response this app can't read."
        case .forbiddenTool(let t): "\(t) isn't a read-only tool."
        }
    }
}

/// A small Model Context Protocol client over streamable HTTP.
actor MCPClient {
    struct Tool: Equatable, Sendable { var name: String; var parameters: [String: JSON] }

    /// Everything this app may ever call. Robinhood's server can also place orders, so the client
    /// itself refuses any tool that isn't here.
    static let allowed: Set = ["get_accounts", "get_portfolio", "get_equity_positions", "get_crypto_positions"]

    private let endpoint: URL
    private let token: @Sendable (_ rejected: String?) async throws -> String
    private let session: URLSession
    private var sessionID: String?
    private var version: String?
    private var nextID = 0
    private var ready: [String: Tool]?

    /// `token` is given the token the server just refused, if any, so it knows to refresh it.
    init(endpoint: URL, session: URLSession = .shared, token: @escaping @Sendable (String?) async throws -> String) {
        self.endpoint = endpoint
        self.session = session
        self.token = token
    }

    func tools() async throws -> [String: Tool] {
        if let ready { return ready }
        sessionID = nil
        version = nil
        let hello = try await request("initialize", .object([
            "protocolVersion": .string("2025-06-18"),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("Stocks"), "version": .string("0.1.0")]),
        ]))
        version = hello["protocolVersion"]?.string
        try await send(.object(["jsonrpc": .string("2.0"), "method": .string("notifications/initialized")]), id: nil)
        var found: [String: Tool] = [:]
        var cursor: String?
        repeat {
            let page = try await request("tools/list", .object(cursor.map { ["cursor": .string($0)] } ?? [:]))
            for t in page["tools"]?.array ?? [] {
                guard let name = t["name"]?.string, Self.allowed.contains(name) else { continue }
                found[name] = Tool(name: name, parameters: t["inputSchema"]?["properties"]?.object ?? [:])
            }
            let next = page["nextCursor"]?.string
            cursor = next == cursor ? nil : next
        } while cursor != nil
        ready = found
        return found
    }

    func call(_ tool: String, _ arguments: [String: JSON]) async throws -> JSON {
        guard Self.allowed.contains(tool) else { throw MCPError.forbiddenTool(tool) }
        _ = try await tools()
        let params = JSON.object(["name": .string(tool), "arguments": .object(arguments)])
        do {
            return try Self.content(await request("tools/call", params))
        } catch MCPError.http(404) where sessionID != nil {
            // The server forgot the session, so start another.
            ready = nil
            _ = try await tools()
            return try Self.content(await request("tools/call", params))
        }
    }

    static func content(_ result: JSON) throws -> JSON {
        let text = (result["content"]?.array ?? []).compactMap { $0["text"]?.string }.joined(separator: "\n")
        if result["isError"]?.bool == true { throw MCPError.server(String(text.prefix(300))) }
        if let s = result["structuredContent"], s != .null { return s }
        guard let json = JSON.parse(text) else { throw MCPError.badResponse }
        return json
    }

    private func request(_ method: String, _ params: JSON) async throws -> JSON {
        nextID += 1
        let id = nextID
        let reply = try await send(.object(["jsonrpc": .string("2.0"), "id": .number(Double(id)), "method": .string(method), "params": params]), id: id)
        guard let reply else { throw MCPError.badResponse }
        if let e = reply["error"], e != .null { throw MCPError.server(e["message"]?.string ?? "unknown error") }
        guard let result = reply["result"] else { throw MCPError.badResponse }
        return result
    }

    @discardableResult
    private func send(_ body: JSON, id: Int?) async throws -> JSON? {
        var rejected: String?
        for _ in 0..<2 {
            let bearer = try await token(rejected)
            var r = URLRequest(url: endpoint, timeoutInterval: 30)
            r.httpMethod = "POST"
            r.httpBody = try JSONEncoder().encode(body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            r.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            if let sessionID { r.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
            if let version { r.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
            let (data, response) = try await session.data(for: r)
            guard let http = response as? HTTPURLResponse else { throw MCPError.badResponse }
            if http.statusCode == 401 { rejected = bearer; continue }
            guard (200..<300).contains(http.statusCode) else { throw MCPError.http(http.statusCode) }
            if let s = http.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionID = s }
            guard let id else { return nil }
            let sse = http.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true
            let messages = sse ? Self.events(String(decoding: data, as: UTF8.self)) : [try JSON.parse(data)]
            return messages.first { $0["id"]?.double == Double(id) }
        }
        throw MCPError.unauthorized
    }

    /// The JSON messages in a server-sent event stream.
    static func events(_ text: String) -> [JSON] {
        text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n").compactMap { event in
            let data = event.split(separator: "\n").filter { $0.hasPrefix("data:") }.map { line in
                let s = line.dropFirst(5)
                return s.hasPrefix(" ") ? String(s.dropFirst()) : String(s)
            }
            return data.isEmpty ? nil : JSON.parse(data.joined(separator: "\n"))
        }
    }
}
