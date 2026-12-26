import Foundation

/// Controls Spotify over its Web API. Unlike App Remote this does not need a live link to the
/// Spotify app, so it is what works while the phone is locked.
@MainActor
public final class SpotifyWebTransport: PlaybackTransport {
    static let base = "https://api.spotify.com/v1/me/player"

    public let name = "Spotify Web API"
    /// Maintained by the owner of the session as sign-in state changes.
    public var isReady = false

    private let session: SpotifySession
    private let http: any HTTPTransport

    public init(session: SpotifySession, http: any HTTPTransport = URLSessionTransport()) {
        self.session = session
        self.http = http
    }

    public func perform(_ action: PlaybackAction) async throws {
        switch action {
        case .next: _ = try await send("POST", "/next")
        case .previous: _ = try await send("POST", "/previous")
        case .playPause:
            let playing = try await nowPlaying()?.isPlaying ?? false
            _ = try await send("PUT", playing ? "/pause" : "/play")
        }
    }

    public func nowPlaying() async throws -> NowPlaying? {
        let (data, status) = try await send("GET", "?additional_types=track,episode")
        // 204: signed in, but nothing is active on any device.
        guard status == 200, !data.isEmpty else { return nil }
        guard let state = try? JSONDecoder().decode(PlayerState.self, from: data) else {
            throw PlaybackError.unexpected("Spotify sent an unreadable reply.")
        }
        guard let item = state.item else { return nil }
        let artist = item.artists?.map(\.name).joined(separator: ", ") ?? item.show?.name ?? ""
        return NowPlaying(title: item.name, artist: artist, isPlaying: state.is_playing, deviceName: state.device?.name)
    }

    private struct PlayerState: Decodable {
        struct Named: Decodable { var name: String }
        struct Item: Decodable { var name: String; var artists: [Named]?; var show: Named? }
        var is_playing: Bool
        var item: Item?
        var device: Named?
    }

    private func send(_ method: String, _ path: String) async throws -> (Data, Int) {
        let (data, response) = try await attempt(method, path, token: session.accessToken())
        guard response.statusCode == 401 else { return try check(data, response) }
        // 401 means the command was not carried out, so one retry with a new token is safe.
        let retry = try await attempt(method, path, token: session.accessToken(forceRefresh: true))
        if retry.1.statusCode == 401 { throw PlaybackError.authorizationExpired }
        return try check(retry.0, retry.1)
    }

    private func attempt(_ method: String, _ path: String, token: String) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: URL(string: Self.base + path)!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if method != "GET" { request.httpBody = Data() }
        return try await http.send(request)
    }

    private func check(_ data: Data, _ response: HTTPURLResponse) throws -> (Data, Int) {
        let status = response.statusCode
        if (200..<300).contains(status) { return (data, status) }
        struct Failure: Decodable {
            struct Detail: Decodable { var message: String?; var reason: String? }
            var error: Detail
        }
        let detail = (try? JSONDecoder().decode(Failure.self, from: data))?.error
        switch status {
        case 403 where detail?.reason == "PREMIUM_REQUIRED": throw PlaybackError.premiumRequired
        case 403: throw PlaybackError.notAllowed(detail?.message ?? "not available right now")
        case 404: throw PlaybackError.noActiveDevice
        case 429:
            let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 5
            throw PlaybackError.rateLimited(retryAfter: wait)
        default: throw PlaybackError.server(status: status)
        }
    }
}
