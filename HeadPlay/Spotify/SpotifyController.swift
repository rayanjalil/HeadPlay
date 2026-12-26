import AuthenticationServices
import Foundation
import HeadPlayCore
import Observation
import UIKit

/// Everything the app knows about Spotify: sign-in, connection and what is playing.
@MainActor @Observable
final class SpotifyController: NSObject {
    enum Account: Equatable { case notConfigured, signedOut, signingIn, signedIn }

    static let redirectURI = "headplay://spotify-callback"

    private(set) var account = Account.notConfigured
    /// The direct link to the Spotify app, used while HeadPlay is on screen.
    private(set) var isAppLinked = false
    private(set) var nowPlaying: NowPlaying?
    private(set) var error: PlaybackError?
    private(set) var isSpotifyInstalled = false

    @ObservationIgnored var onLog: ((String, Bool) -> Void)?

    @ObservationIgnored private let session: SpotifySession?
    @ObservationIgnored private let web: SpotifyWebTransport?
    @ObservationIgnored private let coordinator: PlaybackCoordinator
    @ObservationIgnored private var signIn: ASWebAuthenticationSession?
    @ObservationIgnored private var polling: Task<Void, Never>?
    #if canImport(SpotifyiOS)
    @ObservationIgnored private let remote: AppRemoteTransport?
    #endif

    init(configuration: SpotifyConfiguration?) {
        let session = configuration.map { SpotifySession(configuration: $0, store: KeychainTokenStore()) }
        let web = session.map { SpotifyWebTransport(session: $0) }
        self.session = session
        self.web = web
        #if canImport(SpotifyiOS)
        let remote = configuration.map(AppRemoteTransport.init)
        self.remote = remote
        let transports: [(any PlaybackTransport)?] = [remote, web]
        coordinator = PlaybackCoordinator(transports: transports.compactMap { $0 })
        #else
        coordinator = PlaybackCoordinator(transports: web.map { [$0] } ?? [])
        #endif
        super.init()
        if session != nil { account = .signedOut }
        #if canImport(SpotifyiOS)
        remote?.onPlayerState = { [weak self] in self?.nowPlaying = $0 }
        remote?.onConnectionChange = { [weak self] connected, message in
            self?.isAppLinked = connected
            if connected { self?.error = nil }
            self?.onLog?(connected ? "Linked to the Spotify app" : "Spotify app link closed\(message.map { ": \($0)" } ?? "")", message != nil)
        }
        #endif
    }

    // MARK: Account

    func signInToSpotify() async {
        guard let session, account != .signingIn else { return }
        account = .signingIn
        error = nil
        let request = session.makeAuthorizationRequest()
        do {
            let callback = try await present(request.url)
            try await session.completeAuthorization(request, callback: callback)
            onLog?("Signed in to Spotify", false)
        } catch PlaybackError.cancelled {
            onLog?("Spotify sign-in cancelled", false)
        } catch {
            record(error)
        }
        signIn = nil
        await restoreAccount() // Also leaves .signingIn.
        if account == .signedIn { await becameActive() }
    }

    func signOut() async {
        disconnectApp()
        do { try await session?.signOut() } catch { record(error) }
        nowPlaying = nil
        await restoreAccount()
        onLog?("Signed out of Spotify", false)
    }

    private func restoreAccount() async {
        guard let session else { return }
        let signedIn = await session.isSignedIn()
        account = signedIn ? .signedIn : .signedOut
        web?.isReady = signedIn
    }

    private func present(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            // The system may call back on another queue; the closure must not inherit this actor.
            let completion: @Sendable (URL?, (any Error)?) -> Void = { callback, error in
                guard once.claim() else { return }
                if let callback {
                    continuation.resume(returning: callback)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(throwing: PlaybackError.cancelled)
                } else {
                    continuation.resume(throwing: PlaybackError.unexpected(error?.localizedDescription ?? "Sign-in failed."))
                }
            }
            let flow = ASWebAuthenticationSession(
                url: url, callbackURLScheme: "headplay", completionHandler: completion)
            flow.presentationContextProvider = self
            signIn = flow
            // Whether a failed start also calls the handler is undocumented, so cover both.
            if !flow.start() { completion(nil, nil) }
        }
    }

    // MARK: Connection

    func becameActive() async {
        // The sign-in sheet closing also makes the app active; signing in finishes on its own.
        guard account != .signingIn else { return }
        isSpotifyInstalled = UIApplication.shared.canOpenURL(URL(string: "spotify:")!)
        await restoreAccount()
        guard account == .signedIn else { return }
        await linkApp()
        startPolling()
    }

    /// Spotify asks apps to disconnect in the background. The Web API takes over from there.
    func enteredBackground() {
        polling?.cancel()
        polling = nil
        disconnectApp()
    }

    /// Links to Spotify if it is already awake; never switches apps.
    func linkApp() async {
        #if canImport(SpotifyiOS)
        guard let session, let remote, isSpotifyInstalled else { return }
        do { remote.connect(accessToken: try await session.accessToken()) } catch { record(error) }
        #endif
    }

    /// Switches to Spotify briefly to start playback, then returns.
    func openSpotify() async {
        #if canImport(SpotifyiOS)
        if let remote {
            isSpotifyInstalled = await remote.wakeSpotify()
            return
        }
        #endif
        if let url = URL(string: "spotify:") { _ = await UIApplication.shared.open(url) }
    }

    func handle(_ url: URL) {
        #if canImport(SpotifyiOS)
        do { _ = try remote?.handle(url) } catch { record(error) }
        #endif
    }

    private func disconnectApp() {
        #if canImport(SpotifyiOS)
        remote?.disconnect()
        #endif
        isAppLinked = false
    }

    // MARK: Playback

    /// Returns whether Spotify accepted the command.
    @discardableResult
    func perform(_ action: PlaybackAction) async -> Bool {
        if session == nil {
            record(PlaybackError.notConfigured)
            return false
        }
        do {
            guard let used = try await coordinator.perform(action) else {
                onLog?("\(action.title) skipped: the last command is still running", false)
                return false
            }
            error = nil
            onLog?("\(action.title) sent through \(used)", false)
            Task {
                // Spotify needs a moment before it reports the new track.
                try? await Task.sleep(for: .milliseconds(700))
                await refreshNowPlaying()
            }
            return true
        } catch {
            record(error)
            if case PlaybackError.authorizationExpired = error { await restoreAccount() }
            return false
        }
    }

    func refreshNowPlaying() async {
        guard account == .signedIn else { return }
        do {
            nowPlaying = try await coordinator.nowPlaying()
            error = nil
        } catch is CancellationError {
        } catch {
            record(error)
            if case PlaybackError.authorizationExpired = error { await restoreAccount() }
        }
    }

    private func startPolling() {
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                // The direct link pushes changes, so only ask when it is absent.
                if let self, !isAppLinked { await refreshNowPlaying() }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func record(_ error: any Error) {
        let known = error as? PlaybackError ?? .unexpected(error.localizedDescription)
        if known != self.error { onLog?(known.message, true) }
        self.error = known
    }
}

/// True for the first caller only.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false

    func claim() -> Bool {
        lock.withLock {
            defer { used = true }
            return !used
        }
    }
}

extension SpotifyController: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}
