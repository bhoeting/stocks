import CryptoKit
import Foundation
import Network

enum OAuthError: LocalizedError, Equatable {
    case listener, denied(String), state, timeout, server(String), notConnected
    var errorDescription: String? {
        switch self {
        case .listener: "Couldn't listen for Robinhood's reply on this Mac."
        case .denied(let m): "Robinhood didn't connect: \(m)"
        case .state: "The sign-in reply didn't match this request, so it was ignored. Try again."
        case .timeout: "Sign-in timed out. Try again."
        case .server(let m): "Robinhood sign-in failed: \(m)"
        case .notConnected: "Robinhood isn't connected."
        }
    }
}

/// Signs in to Robinhood in the browser: OAuth 2.1 with PKCE, and a reply to a port on this Mac.
/// The app never sees the password.
actor RobinhoodAuth {
    static let resource = "https://agent.robinhood.com/mcp/trading"
    static let issuer = "https://agent.robinhood.com/mcp/trading"
    static let register = URL(string: "https://agent.robinhood.com/oauth/trading/register")!
    static let authorize = "https://robinhood.com/oauth"
    static let tokenURL = URL(string: "https://api.robinhood.com/oauth2/token/")!

    struct Grant: Codable, Equatable, Sendable {
        var clientID: String
        var access: String
        var refresh: String?
        var expires: Date
    }

    private let keychain = Keychain(service: "app.stocks.robinhood")
    private var grant: Grant?
    private var loaded = false
    private var refreshing: Task<Grant, Error>?

    var connected: Bool { load() != nil }

    private func load() -> Grant? {
        if !loaded {
            loaded = true
            grant = keychain.read().flatMap { try? JSONDecoder().decode(Grant.self, from: $0) }
        }
        return grant
    }

    private func save(_ g: Grant) throws {
        grant = g
        loaded = true
        try keychain.write(JSONEncoder().encode(g))
    }

    func disconnect() {
        refreshing?.cancel()
        refreshing = nil
        grant = nil
        loaded = true
        keychain.delete()
    }

    func connect(open: @Sendable (URL) async -> Void) async throws {
        let callback = LoopbackCallback()
        let port = try await callback.start()
        defer { callback.stop() }
        let redirect = "http://localhost:\(port)/callback"
        let client = try await registerClient(redirect)
        let verifier = Self.random(48), state = Self.random(24)
        await open(Self.authorizeURL(client: client, redirect: redirect, verifier: verifier, state: state))
        let reply = try await callback.wait(seconds: 300)
        let code = try Self.code(from: reply, state: state)
        try Task.checkCancellation()
        try save(try await token(["grant_type": "authorization_code", "code": code, "redirect_uri": redirect,
                                  "client_id": client, "code_verifier": verifier, "resource": Self.resource],
                                 client: client, oldRefresh: nil))
    }

    /// A usable token, refreshed when it is about to expire or is the one the server just refused.
    func accessToken(rejected: String?) async throws -> String {
        guard let g = load() else { throw OAuthError.notConnected }
        if g.access != rejected, g.expires > Date().addingTimeInterval(60) { return g.access }
        if let refreshing { return try await refreshing.value.access }
        guard let refresh = g.refresh else { throw MCPError.unauthorized }
        // One at a time: a refresh token may work only once.
        let task = Task { try await self.token(["grant_type": "refresh_token", "refresh_token": refresh,
                                                "client_id": g.clientID, "resource": Self.resource],
                                               client: g.clientID, oldRefresh: refresh) }
        refreshing = task
        defer { if refreshing == task { refreshing = nil } }
        do {
            let new = try await task.value
            // Disconnected while this was on its way.
            guard grant != nil else { throw OAuthError.notConnected }
            try save(new)
            return new.access
        } catch OAuthError.server {
            throw MCPError.unauthorized
        }
    }

    private func registerClient(_ redirect: String) async throws -> String {
        var r = URLRequest(url: Self.register)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(JSON.object([
            "client_name": .string("Stocks for Mac"),
            "redirect_uris": .array([.string(redirect)]),
            "grant_types": .array([.string("authorization_code"), .string("refresh_token")]),
            "response_types": .array([.string("code")]),
            "token_endpoint_auth_method": .string("none"),
            "scope": .string("internal"),
        ]))
        let json = try await Self.fetch(r)
        guard let id = json["client_id"]?.string else { throw OAuthError.server("no client id") }
        return id
    }

    private func token(_ form: [String: String], client: String, oldRefresh: String?) async throws -> Grant {
        var r = URLRequest(url: Self.tokenURL)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(Self.form(form).utf8)
        let json = try await Self.fetch(r)
        guard let access = json["access_token"]?.string else { throw OAuthError.server("no access token") }
        return Grant(clientID: client, access: access, refresh: json["refresh_token"]?.string ?? oldRefresh,
                     expires: Date().addingTimeInterval(json["expires_in"]?.double ?? 3600))
    }

    private static func fetch(_ r: URLRequest) async throws -> JSON {
        let (data, response) = try await URLSession.shared.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSON.parse(data)
        if (200..<300).contains(code), let json { return json }
        // Only a refusal means the grant is bad. Anything else may pass.
        guard (400..<500).contains(code), code != 429 else { throw MCPError.http(code) }
        throw OAuthError.server(json?.first(["error_description", "error", "detail"], \.string) ?? "error \(code)")
    }

    // MARK: Pure parts

    static func random(_ bytes: Int) -> String {
        var g = SystemRandomNumberGenerator()
        return base64url(Data((0..<bytes).map { _ in UInt8.random(in: .min ... .max, using: &g) }))
    }
    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func challenge(_ verifier: String) -> String { base64url(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    static func form(_ fields: [String: String]) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe)!)" }.joined(separator: "&")
    }

    static func authorizeURL(client: String, redirect: String, verifier: String, state: String) -> URL {
        URL(string: authorize + "?" + form([
            "response_type": "code", "client_id": client, "redirect_uri": redirect, "scope": "internal", "state": state,
            "code_challenge": challenge(verifier), "code_challenge_method": "S256", "resource": resource,
        ]))!
    }

    static func code(from query: [String: String], state: String) throws -> String {
        guard query["state"] == state else { throw OAuthError.state }
        if let iss = query["iss"], iss != issuer { throw OAuthError.state }
        if let e = query["error"] { throw OAuthError.denied(query["error_description"] ?? e) }
        guard let code = query["code"], !code.isEmpty else { throw OAuthError.denied("no code") }
        return code
    }
}

/// Listens on this Mac only, for the one request the browser makes after sign-in.
final class LoopbackCallback: @unchecked Sendable {
    private let queue = DispatchQueue(label: "oauth.callback")
    private var listener: NWListener?
    // All touched on `queue`.
    private var result: Result<[String: String], Error>?
    private var waiter: CheckedContinuation<[String: String], Error>?
    private var starter: CheckedContinuation<UInt16, Error>?

    func start() async throws -> UInt16 {
        let p = NWParameters.tcp
        p.requiredInterfaceType = .loopback
        let l = try NWListener(using: p)
        return try await withCheckedThrowingContinuation { c in
            queue.async {
                self.listener = l
                self.starter = c
                l.newConnectionHandler = { [weak self] in self?.accept($0) }
                l.stateUpdateHandler = { [weak self] state in
                    guard let self, let s = self.starter else { return }
                    switch state {
                    case .ready: self.starter = nil; s.resume(returning: l.port!.rawValue)
                    case .failed, .cancelled: self.starter = nil; s.resume(throwing: OAuthError.listener)
                    default: break
                    }
                }
                l.start(queue: self.queue)
            }
        }
    }

    func stop() { queue.async { self.listener?.cancel(); self.listener = nil } }

    func wait(seconds: Double) async throws -> [String: String] {
        queue.asyncAfter(deadline: .now() + seconds) { self.finish(.failure(OAuthError.timeout)) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                queue.async {
                    if let r = self.result { c.resume(with: r) } else { self.waiter = c }
                }
            }
        } onCancel: {
            queue.async { self.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ r: Result<[String: String], Error>) {
        guard result == nil else { return }
        result = r
        waiter?.resume(with: r)
        waiter = nil
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ sofar: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, error in
            guard let self else { return c.cancel() }
            let all = sofar + (data ?? Data())
            guard let end = all.range(of: Data("\r\n".utf8)) else {
                if done || error != nil || all.count > 16384 { c.cancel() } else { self.read(c, all) }
                return
            }
            let query = Self.query(String(decoding: all[..<end.lowerBound], as: UTF8.self))
            let body = query == nil ? "Not found" : """
            <!doctype html><meta charset=utf-8><meta name=color-scheme content="light dark"><title>Stocks</title>\
            <body style="font:15px system-ui;display:grid;place-items:center;height:90vh"><p>You can close this tab and go back to Stocks.</p>
            """
            let head = "HTTP/1.1 \(query == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
            c.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in c.cancel() })
            if let query { self.finish(.success(query)) }
        }
    }

    /// The query of `GET /callback?… HTTP/1.1`, or nil for any other request.
    static func query(_ line: String) -> [String: String]? {
        let parts = line.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", let c = URLComponents(string: "http://localhost" + parts[1]), c.path == "/callback" else { return nil }
        return Dictionary((c.percentEncodedQuery ?? "").split(separator: "&").map { pair in
            let kv = pair.split(separator: "=", maxSplits: 1).map { $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "" }
            return (kv.first ?? "", kv.count > 1 ? kv[1] : "")
        }) { a, _ in a }
    }
}
