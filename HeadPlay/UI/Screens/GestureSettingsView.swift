import HeadPlayCore
import SwiftUI

struct GestureSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List {
            ForEach(HeadGesture.allCases) { gesture in
                Section {
                    HStack(spacing: 16) {
                        GestureFigure(gesture: gesture).frame(width: 64)
                        Toggle(gesture.title, isOn: $model.settings[gesture].isEnabled).font(.heading)
                    }
                    if model.settings[gesture].isEnabled {
                        Picker("Action", selection: $model.settings[gesture].action) {
                            ForEach(PlaybackAction.allCases) { Text($0.title).tag($0) }
                        }
                    }
                } footer: {
                    Text(footnote(gesture))
                }
                .listRowBackground(Color.charcoal)
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sensitivity")
                    Slider(value: $model.settings.sensitivity, in: 0...1) { Text("Sensitivity") }
                        minimumValueLabel: { Text("Firm").font(.footnote) }
                        maximumValueLabel: { Text("Slight").font(.footnote) }
                }
                LabeledContent("Smallest nod that counts", value: "\(Int(threshold.rounded()))°")
            } footer: {
                Text("Firm needs a clear nod and ignores more. Slight reacts to small nods but is easier to set off by accident.")
            }
            .listRowBackground(Color.charcoal)

            Section {
                Stepper(value: $model.settings.cooldown, in: GestureSettings.cooldownRange, step: 0.5) {
                    LabeledContent("Pause between gestures", value: "\(model.settings.cooldown.formatted()) s")
                }
            } footer: {
                Text("After a gesture, HeadPlay ignores movement for this long.")
            }
            .listRowBackground(Color.charcoal)

            Section {
                NavigationLink("Calibration") { CalibrationView() }
                Button("Reset gesture settings", role: .destructive) { model.settings = GestureSettings() }
            }
            .listRowBackground(Color.charcoal)
        }
        .screenList("Gestures")
    }

    private var threshold: Double {
        RecognizerTuning(sensitivity: model.settings.sensitivity, profile: model.profile).minNodAngle
    }

    private func footnote(_ gesture: HeadGesture) -> String {
        switch gesture {
        case .nod: "Dip your chin once and bring it straight back up."
        case .doubleNod: "Two nods without a pause. Turning this off makes a single nod respond slightly faster."
        case .shake:
            model.profile?.shakeAngle == nil
                ? "Calibrate a head shake before relying on this. Looking both ways in traffic is similar."
                : "Left, right and back. A single look over the shoulder does not count."
        }
    }
}
