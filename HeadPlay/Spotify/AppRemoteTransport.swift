import Foundation
import HeadPlayCore
#if canImport(SpotifyiOS)
// The SDK predates Swift concurrency and documents that it must be used from the main thread.
@preconcurrency import SpotifyiOS

/// Direct link to the Spotify app on this iPhone. Fast and works offline, but Spotify asks
/// apps to drop it when they leave the foreground, so it is not used with the phone locked.
@MainActor
final class AppRemoteTransport: NSObject, PlaybackTransport {
    let name = "Spotify app"
    var isReady: Bool { remote.isConnected }
    var onConnectionChange: ((_ connected: Bool, _ error: String?) -> Void)?
    var onPlayerState: ((NowPlaying) -> Void)?

    private let remote: SPTAppRemote
    private var isConnecting = false

    init(configuration: SpotifyConfiguration) {
        remote = SPTAppRemote(
            configuration: SPTConfiguration(
                clientID: configuration.clientID, redirectURL: URL(string: configuration.redirectURI)!),
            logLevel: .error)
        super.init()
        remote.delegate = self
    }

    func connect(accessToken: String) {
        guard !remote.isConnected, !isConnecting else { return }
        isConnecting = true
        remote.connectionParameters.accessToken = accessToken
        remote.connect()
    }

    func disconnect() {
        isConnecting = false
        if remote.isConnected { remote.disconnect() }
    }

    /// Opens Spotify and resumes playback, which is the only way to wake it for a connection.
    func wakeSpotify() async -> Bool {
        await withCheckedContinuation { continuation in
            remote.authorizeAndPlayURI("") { continuation.resume(returning: $0) }
        }
    }

    /// Handles the return trip from `wakeSpotify`. Returns false if the URL is not for us.
    func handle(_ url: URL) throws -> Bool {
        guard let parameters = remote.authorizationParameters(from: url) else { return false }
        if let token = parameters[SPTAppRemoteAccessTokenKey] {
            connect(accessToken: token)
            return true
        }
        if let message = parameters[SPTAppRemoteErrorDescriptionKey] { throw PlaybackError.unexpected(message) }
        return false
    }

    func perform(_ action: PlaybackAction) async throws {
        guard remote.isConnected, let player = remote.playerAPI else { throw PlaybackError.notConnected }
        switch action {
        case .next: try await send { player.skip(toNext: $0) }
        case .previous: try await send { player.skip(toPrevious: $0) }
        case .playPause:
            let playing = try await nowPlaying()?.isPlaying ?? false
            try await send { playing ? player.pause($0) : player.resume($0) }
        }
    }

    func nowPlaying() async throws -> NowPlaying? {
        guard remote.isConnected, let player = remote.playerAPI else { throw PlaybackError.notConnected }
        return try await withCheckedThrowingContinuation { continuation in
            player.getPlayerState { result, error in
                if let error {
                    continuation.resume(throwing: PlaybackError.unexpected(error.localizedDescription))
                } else {
                    continuation.resume(returning: (result as? any SPTAppRemotePlayerState).map(NowPlaying.init))
                }
            }
        }
    }

    private func send(_ command: (@escaping SPTAppRemoteCallback) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            command { _, error in
                if let error {
                    continuation.resume(throwing: PlaybackError.unexpected(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

extension AppRemoteTransport: @preconcurrency SPTAppRemoteDelegate, @preconcurrency SPTAppRemotePlayerStateDelegate {
    func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
        isConnecting = false
        appRemote.playerAPI?.delegate = self
        appRemote.playerAPI?.subscribe(toPlayerState: { _, _ in })
        onConnectionChange?(true, nil)
    }

    func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: (any Error)?) {
        isConnecting = false
        onConnectionChange?(false, error?.localizedDescription ?? "Spotify did not answer.")
    }

    func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: (any Error)?) {
        onConnectionChange?(false, error?.localizedDescription)
    }

    func playerStateDidChange(_ playerState: any SPTAppRemotePlayerState) {
        onPlayerState?(NowPlaying(playerState))
    }
}

private extension NowPlaying {
    init(_ state: any SPTAppRemotePlayerState) {
        self.init(title: state.track.name, artist: state.track.artist.name, isPlaying: !state.isPaused)
    }
}
#endif
