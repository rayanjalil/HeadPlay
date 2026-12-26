import CryptoKit
import Foundation

public struct SpotifyConfiguration: Equatable, Sendable {
    public var clientID: String
    public var redirectURI: String

    public static let scopes = ["app-remote-control", "user-read-playback-state", "user-modify-playback-state"]

    /// nil when the ID is missing, a placeholder, or an unexpanded build setting.
    public init?(clientID: String?, redirectURI: String) {
        let id = clientID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard id.count == 32, id.allSatisfy(\.isHexDigit) else { return nil }
        self.clientID = id
        self.redirectURI = redirectURI
    }
}

/// Proof Key for Code Exchange, which lets an app sign in without holding a client secret.
public struct PKCE: Equatable, Sendable {
    public let verifier: String

    public init() {
        var generator = SystemRandomNumberGenerator()
        verifier = Data((0..<48).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URL
    }

    public init(verifier: String) { self.verifier = verifier }

    public var challenge: String { Data(SHA256.hash(data: Data(verifier.utf8))).base64URL }
}

extension Data {
    var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public struct SpotifyTokens: Equatable, Codable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }
}

public protocol TokenStore: Sendable {
    func load() throws -> SpotifyTokens?
    func save(_ tokens: SpotifyTokens?) throws
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init() {
        let c = URLSessionConfiguration.ephemeral
        // A skip that lands much later than the nod is worse than one that fails.
        c.timeoutIntervalForRequest = 6
        c.waitsForConnectivity = false
        session = URLSession(configuration: c)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw PlaybackError.unexpected("Spotify sent an unreadable reply.") }
            return (data, http)
        } catch is URLError {
            throw PlaybackError.offline
        }
    }
}

/// Owns the Spotify sign-in: authorization, storage and refresh.
public actor SpotifySession {
    public struct AuthorizationRequest: Sendable {
        public let url: URL
        public let state: String
        public let pkce: PKCE
    }

    static let tokenURL = URL(string: "https://accounts.spotify.com/api/token")!

    public nonisolated let configuration: SpotifyConfiguration
    private let store: any TokenStore
    private let http: any HTTPTransport
    private let now: @Sendable () -> Date
    private var refreshing: Task<SpotifyTokens, any Error>?

    public init(
        configuration: SpotifyConfiguration, store: any TokenStore,
        http: any HTTPTransport = URLSessionTransport(), now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.configuration = configuration
        self.store = store
        self.http = http
        self.now = now
    }

    public nonisolated func makeAuthorizationRequest() -> AuthorizationRequest {
        let pkce = PKCE(), state = PKCE().verifier
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [
            .init(name: "client_id", value: configuration.clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: configuration.redirectURI),
            .init(name: "scope", value: SpotifyConfiguration.scopes.joined(separator: " ")),
            .init(name: "state", value: state),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: pkce.challenge),
        ]
        return AuthorizationRequest(url: c.url!, state: state, pkce: pkce)
    }

    public func completeAuthorization(_ request: AuthorizationRequest, callback: URL) async throws {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == request.state else {
            throw PlaybackError.unexpected("The sign-in reply did not match this request. Try connecting again.")
        }
        if let error = value("error") {
            throw error == "access_denied" ? PlaybackError.cancelled : .unexpected("Spotify sign-in failed: \(error)")
        }
        guard let code = value("code") else { throw PlaybackError.unexpected("Spotify sent no sign-in code.") }
        let tokens = try await requestTokens([
            "grant_type": "authorization_code", "code": code,
            "redirect_uri": configuration.redirectURI, "client_id": configuration.clientID,
            "code_verifier": request.pkce.verifier,
        ], previousRefreshToken: nil)
        try store.save(tokens)
    }

    public func isSignedIn() -> Bool { ((try? store.load()) ?? nil) != nil }

    public func signOut() throws {
        refreshing?.cancel()
        refreshing = nil
        try store.save(nil)
    }

    /// A token good for at least another minute. Concurrent callers share one refresh,
    /// because Spotify may invalidate a refresh token after its first use.
    public func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard let tokens = try store.load() else { throw PlaybackError.notSignedIn }
        if !forceRefresh, tokens.expiresAt.timeIntervalSince(now()) > 60 { return tokens.accessToken }
        if let refreshing { return try await refreshing.value.accessToken }

        let task = Task { try await refresh(tokens) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value.accessToken
    }

    private func refresh(_ tokens: SpotifyTokens) async throws -> SpotifyTokens {
        do {
            let fresh = try await requestTokens([
                "grant_type": "refresh_token", "refresh_token": tokens.refreshToken,
                "client_id": configuration.clientID,
            ], previousRefreshToken: tokens.refreshToken)
            // Signing out while the request was in flight must stay signed out.
            try Task.checkCancellation()
            try store.save(fresh)
            return fresh
        } catch PlaybackError.authorizationExpired {
            try? store.save(nil)
            throw PlaybackError.authorizationExpired
        }
    }

    private func requestTokens(_ form: [String: String], previousRefreshToken: String?) async throws -> SpotifyTokens {
        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.encode(form).utf8)
        let (data, response) = try await http.send(request)

        guard response.statusCode == 200 else {
            struct Failure: Decodable { var error: String }
            switch (try? JSONDecoder().decode(Failure.self, from: data))?.error {
            case "invalid_grant": throw PlaybackError.authorizationExpired
            case "invalid_client": throw PlaybackError.unexpected("Spotify does not recognise this app's client ID.")
            default: throw PlaybackError.server(status: response.statusCode)
            }
        }
        struct Reply: Decodable { var access_token: String; var expires_in: Double; var refresh_token: String? }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              let refreshToken = reply.refresh_token ?? previousRefreshToken
        else { throw PlaybackError.unexpected("Spotify sent an unreadable reply.") }
        return SpotifyTokens(accessToken: reply.access_token, refreshToken: refreshToken,
                             expiresAt: now().addingTimeInterval(reply.expires_in))
    }

    static func encode(_ form: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return form.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }
}
