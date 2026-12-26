import HeadPlayCore
import SwiftUI

struct DeviceSetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        let engine = model.engine
        List {
            Section {
                StatusRow(title: "Audio", value: audio, tone: model.route.headphoneName == nil ? .off : .good)
                StatusRow(title: "Head movement", value: engine.status.label, tone: engine.status.tone)
                if engine.status == .streaming, engine.side != .unknown {
                    LabeledContent("Measured in", value: engine.side == .left ? "Left ear" : "Right ear")
                }
                Note(engine.status.explanation, tone: engine.status.tone == .caution ? .caution : .off)
                if engine.status == .permissionDenied {
                    Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                } else {
                    Button("Check again") { model.route.refresh(); engine.restart() }
                }
            } header: {
                if engine.isSimulated { SimulationNotice() }
            } footer: {
                Text("These are separate on purpose. Any Bluetooth headphones can play music, but only some can tell your iPhone how your head moves.")
            }
            .listRowBackground(Color.charcoal)

            Section("Connect your headphones") {
                step(1, "Open Settings on your iPhone, then Bluetooth.")
                step(2, "Choose your headphones and wait for Connected.")
                step(3, "Put them in your ears. They pause head movement when they are out.")
                step(4, "Put your helmet on and check that Head movement still says Receiving.")
            }
            .listRowBackground(Color.charcoal)

            Section("Known to report head movement") {
                Text("AirPods Pro, AirPods Max, AirPods 3 and later, Beats Fit Pro and other models with head-tracked Spatial Audio.")
                Note("HeadPlay does not go by this list. It listens and tells you what it receives.")
            }
            .listRowBackground(Color.charcoal)
        }
        .screenList("Headphones")
        .usesMotion(engine)
    }

    private var audio: String {
        guard let output = model.route.output else { return "None" }
        return output.kind == .builtIn ? "iPhone speaker" : output.name
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.heading).foregroundStyle(.quiet).accessibilityHidden(true)
            Text(text)
        }
    }
}
