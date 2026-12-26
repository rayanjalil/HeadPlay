import Foundation

public struct NowPlaying: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var isPlaying: Bool
    /// The Spotify device producing sound, when known.
    public var deviceName: String?

    public init(title: String, artist: String, isPlaying: Bool, deviceName: String? = nil) {
        self.title = title
        self.artist = artist
        self.isPlaying = isPlaying
        self.deviceName = deviceName
    }
}

public enum PlaybackError: Error, Equatable, Sendable {
    case notConfigured
    case notSignedIn
    /// Spotify no longer accepts the saved sign-in.
    case authorizationExpired
    case premiumRequired
    /// Spotify refused this command for the current item, for example a skip limit or an ad.
    case notAllowed(String)
    case noActiveDevice
    case rateLimited(retryAfter: TimeInterval)
    case offline
    case notConnected
    case cancelled
    case server(status: Int)
    case unexpected(String)

    public var message: String {
        switch self {
        case .notConfigured: "This build has no Spotify client ID. Add one to Config/Local.xcconfig and rebuild."
        case .notSignedIn: "Connect Spotify to control playback."
        case .authorizationExpired: "Your Spotify sign-in expired. Connect again."
        case .premiumRequired: "Spotify only lets Premium accounts be controlled by other apps."
        case .notAllowed(let detail): "Spotify refused that: \(detail)"
        case .noActiveDevice: "Nothing is playing. Start a song in Spotify, then try again."
        case .rateLimited(let s): "Spotify asked for a pause. Try again in \(Int(s.rounded(.up))) seconds."
        case .offline: "No internet connection. Skipping with the phone locked needs one."
        case .notConnected: "Not connected to the Spotify app."
        case .cancelled: "Sign-in was cancelled."
        case .server(let status): "Spotify returned an error (\(status)). Try again shortly."
        case .unexpected(let detail): detail
        }
    }
}

/// One way of controlling Spotify.
@MainActor
public protocol PlaybackTransport: AnyObject {
    var name: String { get }
    var isReady: Bool { get }
    func perform(_ action: PlaybackAction) async throws
    func nowPlaying() async throws -> NowPlaying?
}

/// Sends each command over the first transport that is ready.
@MainActor
public final class PlaybackCoordinator {
    private let transports: [any PlaybackTransport]
    private var isBusy = false

    public init(transports: [any PlaybackTransport]) { self.transports = transports }

    public var active: (any PlaybackTransport)? { transports.first(where: \.isReady) }

    /// Returns the transport used, or nil when a command was already in flight.
    ///
    /// Falls back only on `.notConnected`, which guarantees nothing was sent. Retrying after
    /// any other failure could skip two tracks.
    @discardableResult
    public func perform(_ action: PlaybackAction) async throws -> String? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        for transport in transports where transport.isReady {
            do {
                try await transport.perform(action)
                return transport.name
            } catch PlaybackError.notConnected {
                continue
            }
        }
        throw PlaybackError.notSignedIn
    }

    public func nowPlaying() async throws -> NowPlaying? {
        guard let active else { throw PlaybackError.notSignedIn }
        return try await active.nowPlaying()
    }
}
