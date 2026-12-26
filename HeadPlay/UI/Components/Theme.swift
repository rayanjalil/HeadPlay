import SwiftUI

extension ShapeStyle where Self == Color {
    /// Reserved for live signal and recognized gestures, so that green always means "working".
    static var signal: Color { Color(red: 0.18, green: 0.94, blue: 0.50) }
    static var caution: Color { Color(red: 1.0, green: 0.72, blue: 0.30) }
    static var charcoal: Color { Color(red: 0.090, green: 0.098, blue: 0.102) }
    static var graphite: Color { Color(red: 0.165, green: 0.180, blue: 0.188) }
    static var quiet: Color { Color(red: 0.62, green: 0.655, blue: 0.64) }
}

extension Font {
    static let headline1 = Font.system(.largeTitle, weight: .semibold).width(.expanded)
    static let headline2 = Font.system(.title2, weight: .semibold).width(.expanded)
    static let heading = Font.system(.headline, weight: .semibold)
    static let reading = Font.system(.title3, weight: .medium).monospacedDigit()
}

enum Tone {
    case good, caution, off

    var color: Color {
        switch self {
        case .good: .signal
        case .caution: .caution
        case .off: .quiet
        }
    }
}

struct FilledButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.heading)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(isEnabled ? Color.signal : .quiet, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.heading)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(.graphite, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension View {
    /// Common treatment for list-based screens.
    func screenList(_ title: String) -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(.black)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }

    /// Keeps the sensor running while this screen is visible.
    func usesMotion(_ engine: MotionEngine) -> some View {
        onAppear { engine.setDemand(.screen, true) }
            .onDisappear { engine.setDemand(.screen, false) }
    }
}

struct StatusRow: View {
    var title: String
    var value: String
    var tone: Tone

    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(tone.color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .foregroundStyle(tone == .caution ? .caution : .quiet)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

struct Note: View {
    var text: String
    var tone = Tone.off

    init(_ text: String, tone: Tone = .off) {
        self.text = text
        self.tone = tone
    }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(tone == .caution ? .caution : .quiet)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shown wherever scripted motion could be mistaken for a sensor.
struct SimulationNotice: View {
    var body: some View {
        Text("Simulated motion, not headphones")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.caution, in: .capsule)
    }
}
