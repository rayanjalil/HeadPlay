import HeadPlayCore
import SwiftUI

struct OnboardingView: View {
    private enum Step: Int, CaseIterable { case welcome, headphones, spotify, ready }

    @Environment(AppModel.self) private var model
    @State private var step = Step.welcome

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { s in
                    Capsule().fill(s.rawValue <= step.rawValue ? Color.white : .graphite).frame(height: 3)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            .padding(.vertical, 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 10) { buttons }.padding(.vertical, 16)
        }
        .padding(.horizontal, 24)
        .background(.black)
        .animation(.smooth(duration: 0.3), value: step)
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome:
            GestureFigure(gesture: .nod).frame(maxWidth: 240)
            Text("Skip songs with a nod").font(.headline1)
            Text("HeadPlay reads head movement from your headphones and turns a deliberate nod into a Spotify command. Your phone stays in your pocket and your hands stay on the bars.")
                .foregroundStyle(.quiet)
        case .headphones:
            Text("Check your headphones").font(.headline1)
            Text("Connect them over Bluetooth and put them in your ears. iOS will ask to allow Motion & Fitness, which is how HeadPlay receives head movement.")
                .foregroundStyle(.quiet)
            StatusRow(title: "Audio", value: model.route.headphoneName ?? "None connected",
                      tone: model.route.headphoneName == nil ? .off : .good)
            StatusRow(title: "Head movement", value: model.engine.status.label, tone: model.engine.status.tone)
            HeadTrace(points: model.engine.trace, recognized: model.engine.lastRecognition?.span).frame(height: 120)
            if model.engine.isListening || model.engine.status == .unavailable {
                Note(model.engine.status.explanation, tone: model.engine.status.tone == .caution ? .caution : .off)
            }
            if model.engine.isSimulated { SimulationNotice() }
        case .spotify:
            Text("Connect Spotify").font(.headline1)
            Text("You sign in on Spotify’s page. Spotify requires a Premium account for control by other apps.")
                .foregroundStyle(.quiet)
            StatusRow(title: "Spotify", value: model.spotify.statusLabel, tone: model.spotify.tone)
            if model.spotify.account == .notConfigured { SpotifyConnectButton() }
            if let error = model.spotify.error { Note(error.message, tone: .caution) }
        case .ready:
            Text("Before you ride").font(.headline1)
            point("Start a ride", "It records distance and speed using your location. While it runs, HeadPlay can keep listening with your phone locked. iOS pauses the app otherwise.")
            point("Calibrate", "Teach HeadPlay your own nod, with your helmet on. It takes 30 seconds.")
            point("Try it standing still", "Learn how it feels before using it on the road. If a nod is missed, leave it. Your eyes belong on the road.")
        }
    }

    @ViewBuilder private var buttons: some View {
        switch step {
        case .welcome:
            Button("Get started") { step = .headphones }.buttonStyle(FilledButton())
        case .headphones:
            if model.engine.isListening {
                Button("Continue") { advance(to: .spotify) }.buttonStyle(FilledButton())
            } else {
                Button("Check head movement") { model.engine.setDemand(.screen, true) }.buttonStyle(FilledButton())
                Button("Skip for now") { advance(to: .spotify) }.buttonStyle(QuietButton())
            }
        case .spotify:
            if model.spotify.account == .signedOut {
                Button("Connect Spotify") { Task { await model.spotify.signInToSpotify() } }.buttonStyle(FilledButton())
                Button("Skip for now") { step = .ready }.buttonStyle(QuietButton())
            } else {
                Button("Continue") { step = .ready }.buttonStyle(FilledButton())
                    .disabled(model.spotify.account == .signingIn)
            }
        case .ready:
            Button("Turn on gestures") {
                model.isOn = true
                model.hasOnboarded = true
            }
            .buttonStyle(FilledButton())
        }
    }

    private func advance(to next: Step) {
        model.engine.setDemand(.screen, false)
        step = next
    }

    private func point(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.heading)
            Text(text).foregroundStyle(.quiet)
        }
    }
}
