import HeadPlayCore
import SwiftUI

struct SpotifySettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        let spotify = model.spotify
        List {
            Section {
                StatusRow(title: "Account", value: account, tone: spotify.tone)
                if let error = spotify.error { Note(error.message, tone: .caution) }
                SpotifyConnectButton()
            } footer: {
                Text("Sign-in happens on Spotify’s own page. HeadPlay never sees your password, and keeps its access in this iPhone’s keychain. Spotify requires Premium for control by other apps.")
            }
            .listRowBackground(Color.charcoal)

            if spotify.account == .signedIn {
                Section {
                    StatusRow(title: "Spotify app", value: spotify.isAppLinked ? "Linked" : spotify.isSpotifyInstalled ? "Not linked" : "Not installed",
                              tone: spotify.isAppLinked ? .good : spotify.isSpotifyInstalled ? .off : .caution)
                    StatusRow(title: "Online control", value: "Ready", tone: .good)
                    if spotify.isSpotifyInstalled {
                        Button("Reconnect") { Task { await spotify.becameActive() } }
                        Button("Open Spotify and start playing") { Task { await spotify.openSpotify() } }
                    } else {
                        Button("Get Spotify from the App Store") { openURL(URL(string: "https://apps.apple.com/app/id324684580")!) }
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    Text("With HeadPlay on screen, commands go straight to the Spotify app, once Spotify is awake. With your phone locked they go over the internet, so you need mobile data.")
                }
                .listRowBackground(Color.charcoal)

                Section("Playback") {
                    LabeledContent("Track", value: spotify.nowPlaying?.title ?? "Nothing playing")
                    if let device = spotify.nowPlaying?.deviceName { LabeledContent("Playing on", value: device) }
                    ForEach(PlaybackAction.allCases) { action in
                        Button("Test: \(action.title.lowercased())") { Task { await spotify.perform(action) } }
                    }
                }
                .listRowBackground(Color.charcoal)

                Section {
                    Button("Disconnect Spotify", role: .destructive) { Task { await spotify.signOut() } }
                }
                .listRowBackground(Color.charcoal)
            }
        }
        .screenList("Spotify")
    }

    private var account: String {
        switch model.spotify.account {
        case .notConfigured: "Not set up"
        case .signedOut: "Not connected"
        case .signingIn: "Connecting"
        case .signedIn: "Connected"
        }
    }
}

struct SpotifyConnectButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.spotify.account {
        case .notConfigured:
            Note("This build has no Spotify client ID. Follow docs/SPOTIFY_SETUP.md in the project, then build again.", tone: .caution)
        case .signedOut:
            Button("Connect Spotify") { Task { await model.spotify.signInToSpotify() } }
        case .signingIn:
            HStack { ProgressView(); Text("Waiting for Spotify").foregroundStyle(.quiet) }
        case .signedIn:
            EmptyView()
        }
    }
}
