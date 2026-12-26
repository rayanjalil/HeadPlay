import Foundation
import Testing
@testable import HeadPlayCore

private let clientID = String(repeating: "a1", count: 16)
private let config = SpotifyConfiguration(clientID: clientID, redirectURI: "headplay://spotify-callback")!
private let now = Date(timeIntervalSince1970: 2_000_000)
private func tokens(expiresIn: TimeInterval = 3600) -> SpotifyTokens {
    SpotifyTokens(accessToken: "old", refreshToken: "r1", expiresAt: now.addingTimeInterval(expiresIn))
}
private let freshTokens = #"{"access_token":"new","token_type":"Bearer","expires_in":3600,"refresh_token":"r2"}"#
private func session(_ store: MemoryStore, _ http: StubHTTP) -> SpotifySession {
    SpotifySession(configuration: config, store: store, http: http, now: { now })
}

@Suite struct SpotifyAuthTests {
    @Test func configurationRejectsPlaceholders() {
        for bad in [nil, "", "YOUR_CLIENT_ID", "$(SPOTIFY_CLIENT_ID)"] {
            #expect(SpotifyConfiguration(clientID: bad, redirectURI: "x://y") == nil)
        }
    }

    /// Verifier and challenge from RFC 7636, appendix B.
    @Test func pkceMatchesTheStandard() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect((43...128).contains(PKCE().verifier.count))
        #expect(PKCE() != PKCE())
    }

    @Test func completesSignIn() async throws {
        let store = MemoryStore()
        let http = StubHTTP { _, _ in (200, freshTokens, [:]) }
        let s = session(store, http)
        let request = s.makeAuthorizationRequest()
        #expect(request.url.absoluteString.contains("code_challenge_method=S256"))
        #expect(!request.url.absoluteString.contains(request.pkce.verifier))
        try await s.completeAuthorization(request, callback: URL(string: "headplay://spotify-callback?code=abc&state=\(request.state)")!)
        #expect(store.load()?.refreshToken == "r2")
        let body = String(decoding: http.requests[0].httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("redirect_uri=headplay%3A%2F%2Fspotify-callback"))
        #expect(!body.contains("secret"))
    }

    @Test func rejectsForgedAndDeniedCallbacks() async {
        let http = StubHTTP { _, _ in (200, freshTokens, [:]) }
        let s = session(MemoryStore(), http)
        let request = s.makeAuthorizationRequest()
        await #expect(throws: PlaybackError.self) {
            try await s.completeAuthorization(request, callback: URL(string: "headplay://spotify-callback?code=abc&state=wrong")!)
        }
        await #expect(throws: PlaybackError.cancelled) {
            try await s.completeAuthorization(request, callback: URL(string: "headplay://spotify-callback?error=access_denied&state=\(request.state)")!)
        }
        #expect(http.requests.isEmpty)
    }

    @Test func validTokenNeedsNoNetwork() async throws {
        let http = StubHTTP { _, _ in (500, "", [:]) }
        #expect(try await session(MemoryStore(tokens()), http).accessToken() == "old")
        #expect(http.requests.isEmpty)
    }

    @Test func concurrentCallersShareOneRefresh() async throws {
        let store = MemoryStore(tokens(expiresIn: 10))
        let http = StubHTTP(delay: .milliseconds(30)) { _, _ in (200, freshTokens, [:]) }
        let s = session(store, http)
        try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await s.accessToken() } }
            for try await token in group { #expect(token == "new") }
        }
        #expect(http.requests.count == 1)
        #expect(store.load()?.refreshToken == "r2")
    }

    @Test func keepsOldRefreshTokenWhenNoneIsReturned() async throws {
        let store = MemoryStore(tokens(expiresIn: 0))
        let http = StubHTTP { _, _ in (200, #"{"access_token":"new","expires_in":3600}"#, [:]) }
        _ = try await session(store, http).accessToken()
        #expect(store.load()?.refreshToken == "r1")
    }

    @Test func revokedSignInIsCleared() async {
        let store = MemoryStore(tokens(expiresIn: 0))
        let http = StubHTTP { _, _ in (400, #"{"error":"invalid_grant"}"#, [:]) }
        await #expect(throws: PlaybackError.authorizationExpired) { try await session(store, http).accessToken() }
        #expect(store.load() == nil)
    }

    @Test func outageDoesNotSignTheUserOut() async {
        let store = MemoryStore(tokens(expiresIn: 0))
        let http = StubHTTP { _, _ in (503, "", [:]) }
        await #expect(throws: PlaybackError.server(status: 503)) { try await session(store, http).accessToken() }
        #expect(store.load() != nil)
    }
}

@MainActor @Suite struct SpotifyWebTests {
    private func transport(_ http: StubHTTP, _ store: MemoryStore = MemoryStore(tokens())) -> SpotifyWebTransport {
        SpotifyWebTransport(session: session(store, http), http: http)
    }

    @Test func sendsSkips() async throws {
        let http = StubHTTP { _, _ in (204, "", [:]) }
        try await transport(http).perform(.next)
        try await transport(http).perform(.previous)
        #expect(http.summary == ["POST /v1/me/player/next", "POST /v1/me/player/previous"])
        #expect(http.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer old")
    }

    @Test(arguments: [(true, "PUT /v1/me/player/pause"), (false, "PUT /v1/me/player/play")])
    func playPauseDependsOnState(playing: Bool, expected: String) async throws {
        let http = StubHTTP { r, _ in
            r.httpMethod == "GET"
                ? (200, #"{"is_playing":\#(playing),"item":{"name":"Song","artists":[{"name":"A"},{"name":"B"}]},"device":{"name":"iPhone"}}"#, [:])
                : (204, "", [:])
        }
        try await transport(http).perform(.playPause)
        #expect(http.summary.last == expected)
    }

    @Test func readsPlaybackIncludingPodcastsAndNothing() async throws {
        let replies = [
            (200, #"{"is_playing":true,"item":{"name":"Song","artists":[{"name":"A"},{"name":"B"}]},"device":{"name":"iPhone"}}"#),
            (200, #"{"is_playing":false,"item":{"name":"Ep 1","show":{"name":"Pod"}}}"#),
            (204, ""),
            (200, #"{"is_playing":true,"item":null}"#),
        ]
        let http = StubHTTP { _, i in (replies[i].0, replies[i].1, [:]) }
        let t = transport(http)
        #expect(try await t.nowPlaying() == NowPlaying(title: "Song", artist: "A, B", isPlaying: true, deviceName: "iPhone"))
        #expect(try await t.nowPlaying() == NowPlaying(title: "Ep 1", artist: "Pod", isPlaying: false))
        #expect(try await t.nowPlaying() == nil)
        #expect(try await t.nowPlaying() == nil)
    }

    @Test func refreshesOnceAfterRejection() async throws {
        let http = StubHTTP { r, _ in
            if r.url!.host() == "accounts.spotify.com" { return (200, freshTokens, [:]) }
            return r.value(forHTTPHeaderField: "Authorization") == "Bearer new" ? (204, "", [:]) : (401, "", [:])
        }
        try await transport(http).perform(.next)
        #expect(http.summary == ["POST /v1/me/player/next", "POST /api/token", "POST /v1/me/player/next"])
    }

    @Test func persistentRejectionStops() async {
        let http = StubHTTP { r, _ in r.url!.host() == "accounts.spotify.com" ? (200, freshTokens, [:]) : (401, "", [:]) }
        await #expect(throws: PlaybackError.authorizationExpired) { try await transport(http).perform(.next) }
        #expect(http.requests.count == 3)
    }

    @Test func mapsErrors() async {
        let cases: [(Int, String, [String: String], PlaybackError)] = [
            (403, #"{"error":{"status":403,"message":"x","reason":"PREMIUM_REQUIRED"}}"#, [:], .premiumRequired),
            (403, #"{"error":{"status":403,"message":"Restriction violated"}}"#, [:], .notAllowed("Restriction violated")),
            (404, "", [:], .noActiveDevice),
            (429, "", ["Retry-After": "7"], .rateLimited(retryAfter: 7)),
            (502, "<html>", [:], .server(status: 502)),
        ]
        for (status, body, headers, expected) in cases {
            let http = StubHTTP { _, _ in (status, body, headers) }
            await #expect(throws: expected) { try await transport(http).perform(.next) }
            #expect(http.requests.count == 1, "a failed skip must not be repeated")
        }
    }
}

@MainActor @Suite struct CoordinatorTests {
    final class Fake: PlaybackTransport {
        let name: String
        var isReady: Bool
        var error: PlaybackError?
        var actions: [PlaybackAction] = []
        init(_ name: String, ready: Bool = true, error: PlaybackError? = nil) {
            self.name = name; isReady = ready; self.error = error
        }
        func perform(_ action: PlaybackAction) async throws {
            actions.append(action)
            await Task.yield()
            if let error { throw error }
        }
        func nowPlaying() async throws -> NowPlaying? { nil }
    }

    @Test func prefersTheFirstReadyTransport() async throws {
        let remote = Fake("remote", ready: false), web = Fake("web")
        let c = PlaybackCoordinator(transports: [remote, web])
        #expect(try await c.perform(.next) == "web")
        remote.isReady = true
        #expect(try await c.perform(.next) == "remote")
    }

    @Test func fallsBackOnlyWhenNothingWasSent() async throws {
        let web = Fake("web")
        let gone = PlaybackCoordinator(transports: [Fake("remote", error: .notConnected), web])
        #expect(try await gone.perform(.next) == "web")
        let failed = PlaybackCoordinator(transports: [Fake("remote", error: .offline), web])
        await #expect(throws: PlaybackError.offline) { try await failed.perform(.next) }
        #expect(web.actions.count == 1)
    }

    @Test func ignoresCommandsWhileOneIsInFlight() async throws {
        let web = Fake("web")
        let c = PlaybackCoordinator(transports: [web])
        async let a = c.perform(.next)
        async let b = c.perform(.next)
        let used = try await [a, b].compactMap { $0 }
        #expect(used == ["web"])
        #expect(web.actions.count == 1)
    }

    @Test func reportsWhenNothingIsConnected() async {
        await #expect(throws: PlaybackError.notSignedIn) { try await PlaybackCoordinator(transports: []).perform(.next) }
    }
}
