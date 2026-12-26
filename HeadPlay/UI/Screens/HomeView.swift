import HeadPlayCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                SignalHeader()
                VStack(alignment: .leading, spacing: 32) {
                    NowPlayingView()
                    controls
                    statusRows
                    gestureRows
                }
                .padding(.horizontal, 24)
            }
            .padding(.bottom, 40)
        }
        .background(.black)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { DiagnosticsView() } label: {
                    Label("Diagnostics", systemImage: "waveform.path.ecg")
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: model.engine.lastRecognition)
    }

    private var controls: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 20) {
            Toggle(isOn: $model.isOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Head gestures").font(.heading)
                    Note(model.isOn ? "Nods control Spotify" : "Your music is left alone")
                }
            }
            .accessibilityIdentifier("gesturesToggle")
            RideControl()
        }
    }

    private var statusRows: some View {
        VStack(spacing: 0) {
            RowLink { DeviceSetupView() } label: {
                StatusRow(title: "Headphones", value: model.route.headphoneName ?? "None connected",
                          tone: model.route.headphoneName == nil ? .off : .good)
            }
            RowLink { CalibrationView() } label: {
                StatusRow(title: "Head movement", value: model.engine.status.label, tone: model.engine.status.tone)
            }
            RowLink { SpotifySettingsView() } label: {
                StatusRow(title: "Spotify", value: model.spotify.statusLabel, tone: model.spotify.tone)
            }
        }
    }

    private var gestureRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Gestures").font(.headline2)
            ForEach(HeadGesture.allCases) { gesture in
                let binding = model.settings[gesture]
                RowLink { GestureSettingsView() } label: {
                    HStack {
                        Text(gesture.title)
                        Spacer()
                        Text(binding.isEnabled ? binding.action.title : "Off").foregroundStyle(.quiet)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if model.profile == nil {
                NavigationLink("Calibrate for your own nod") { CalibrationView() }
                    .font(.heading)
                    .padding(.top, 12)
            }
        }
    }
}

/// A plain row that opens another screen, divided by a hairline.
struct RowLink<Destination: View, Label: View>: View {
    @ViewBuilder var destination: () -> Destination
    @ViewBuilder var label: () -> Label

    var body: some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 10) {
                label()
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.quiet)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 54)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(.graphite).frame(height: 1) }
    }
}

/// What HeadPlay is doing right now, with the live trace beneath it. Kept separate so that
/// 25 updates a second redraw only this view.
private struct SignalHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let engine = model.engine
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if engine.isSimulated { SimulationNotice() }
                Text(headline).font(.headline1).minimumScaleFactor(0.7)
                Note(detail, tone: engine.status.tone == .caution && model.isOn ? .caution : .off)
                    .frame(minHeight: 40, alignment: .top)
            }
            .padding(.horizontal, 24)
            HeadTrace(points: engine.trace, recognized: engine.lastRecognition?.span)
                .frame(height: 170)
        }
    }

    private var headline: String {
        guard model.isOn else { return "Gestures are off" }
        switch model.engine.status {
        case .streaming: return model.settings.nod.isEnabled ? "Nod to \(verb)" : "Watching your head"
        case .searching: return "Looking for your headphones"
        case .noHeadphones: return "Put your headphones in"
        case .unsupportedHeadphones: return "These headphones can’t sense nods"
        case .interrupted: return "Lost your head movement"
        case .permissionNeeded, .permissionDenied: return "Motion access needed"
        case .unavailable: return "Not available on this iPhone"
        case .idle: return "Starting"
        }
    }

    private var verb: String {
        switch model.settings.nod.action {
        case .next: "skip"
        case .previous: "go back"
        case .playPause: "pause"
        }
    }

    private var detail: String {
        guard model.isOn else { return "Turn on head gestures to control Spotify with a nod." }
        guard model.engine.status == .streaming else { return model.engine.status.explanation }
        guard let last = model.engine.lastRecognition else { return "Dip your chin and bring it straight back up." }
        return "Last: \(last.gesture.title.lowercased()) at \(last.date.formatted(date: .omitted, time: .standard))"
    }
}

private struct NowPlayingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let spotify = model.spotify
        VStack(alignment: .leading, spacing: 12) {
            if spotify.account == .signedIn {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spotify.nowPlaying?.title ?? "Nothing playing").font(.heading).lineLimit(2)
                        Text(spotify.nowPlaying?.artist ?? "Start a song in Spotify").foregroundStyle(.quiet).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    button("Previous track", "backward.fill", .previous)
                    button(spotify.nowPlaying?.isPlaying == true ? "Pause" : "Play",
                           spotify.nowPlaying?.isPlaying == true ? "pause.fill" : "play.fill", .playPause)
                    button("Next track", "forward.fill", .next)
                }
                if let error = spotify.error { Note(error.message, tone: .caution) }
                if spotify.nowPlaying == nil {
                    Button("Open Spotify") { Task { await spotify.openSpotify() } }.font(.heading)
                }
            } else {
                Note("Connect Spotify so gestures have something to control.")
                NavigationLink("Connect Spotify") { SpotifySettingsView() }.font(.heading)
            }
        }
    }

    private func button(_ title: String, _ symbol: String, _ action: PlaybackAction) -> some View {
        Button { Task { await model.spotify.perform(action) } } label: {
            Image(systemName: symbol).font(.title3).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct RideControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ride = model.ride
        VStack(alignment: .leading, spacing: 14) {
            if let current = ride.current {
                HStack(alignment: .firstTextBaseline, spacing: 28) {
                    figure("Time") { Text(current.startedAt, style: .timer) }
                    figure("Distance") { Text(current.distance.asDistance) }
                    figure("Speed") { Text((current.currentSpeed ?? 0).asSpeed) }
                }
                Note("You can lock your phone. HeadPlay keeps running until you end the ride.")
                Button("End ride") { ride.end() }.buttonStyle(QuietButton())
            } else {
                Button("Start ride") { model.startRide() }.buttonStyle(FilledButton())
                Note("Records distance and speed, and lets HeadPlay keep running with your phone locked in a pocket. Without a ride, iOS pauses it when it leaves the screen.")
            }
            if let problem = ride.problem { Note(problem, tone: .caution) }
            if !ride.history.isEmpty {
                NavigationLink("Past rides") { RideHistoryView() }.font(.heading)
            }
        }
    }

    private func figure(_ title: String, @ViewBuilder value: () -> Text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            value().font(.reading)
            Text(title).font(.footnote).foregroundStyle(.quiet)
        }
        .accessibilityElement(children: .combine)
    }
}

extension AudioRouteMonitor {
    /// The connected headphones, or nil when sound goes to the phone or elsewhere.
    var headphoneName: String? {
        guard let output, output.kind == .bluetooth || output.kind == .wired else { return nil }
        return output.name
    }
}

extension Double {
    var asDistance: String {
        Measurement(value: self, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }
    /// From metres per second to the rider's own units.
    var asSpeed: String {
        Measurement(value: self, unit: UnitSpeed.metersPerSecond)
            .formatted(.measurement(width: .abbreviated, usage: .general, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}
