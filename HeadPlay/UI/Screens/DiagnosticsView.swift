import HeadPlayCore
import SwiftUI
import UniformTypeIdentifiers

struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @State private var export: MotionExport?

    var body: some View {
        List {
            SensorSection()
            recognitionSection
            backgroundSection
            recordingSection
            logSection
        }
        .screenList("Diagnostics")
        .usesMotion(model.engine)
        .toolbar {
            ShareLink(item: report) { Label("Share report", systemImage: "square.and.arrow.up") }
        }
    }

    private var recognitionSection: some View {
        Section("Recognition") {
            if let last = model.engine.lastRecognition {
                LabeledContent("Last gesture", value: "\(last.gesture.title), \(Int(last.confidence * 100))%")
                LabeledContent("At", value: last.date.formatted(date: .omitted, time: .standard))
            } else {
                LabeledContent("Last gesture", value: "None yet")
            }
            if let ignored = model.engine.lastRejection {
                LabeledContent("Last ignored", value: ignored.reason.explanation)
            }
            LabeledContent("Calibrated", value: model.profile == nil ? "No" : "Yes")
        }
        .listRowBackground(Color.charcoal)
    }

    private var backgroundSection: some View {
        Section {
            LabeledContent("Ride running", value: model.ride.isRiding ? "Yes" : "No")
            if let r = model.lastBackgroundReport {
                Text(verdict(r)).font(.heading)
                LabeledContent("Off screen for", value: "\(Int(r.duration)) s")
                LabeledContent("Readings received", value: "\(r.samples)")
                LabeledContent("Longest gap", value: "\(r.longestGap.formatted(.number.precision(.fractionLength(1)))) s")
                LabeledContent("Gestures", value: "\(r.gestures)")
                LabeledContent("Commands", value: "\(r.commandsSucceeded) worked, \(r.commandsFailed) failed")
                LabeledContent("During a ride", value: r.rideWasActive ? "Yes" : "No")
                LabeledContent("Phone was locked", value: r.screenLocked ? "Yes" : "Not detected")
            } else {
                Text("No measurements yet")
            }
        } header: {
            Text("With the screen off")
        } footer: {
            Text("To test: start a ride, lock your phone for at least a minute, nod a few times, then come back here. Open HeadPlay from the Home Screen first; running it from Xcode hides suspension.")
        }
        .listRowBackground(Color.charcoal)
    }

    private var recordingSection: some View {
        Section {
            if let recording = model.engine.recording {
                LabeledContent("Readings", value: "\(recording.samples.count)")
                Button(recording.isFull ? "Finish (full)" : "Stop recording") {
                    export = model.engine.finishRecording().map(MotionExport.init)
                }
            } else {
                Button("Record head movement") { export = nil; model.engine.startRecording() }
                    .disabled(model.engine.status != .streaming)
                if let export {
                    ShareLink(item: export, preview: SharePreview("Head movement recording")) {
                        Text("Share \(export.recording.samples.count) readings")
                    }
                }
            }
        } header: {
            Text("Recording")
        } footer: {
            Text("Saves up to two minutes of raw readings as a CSV file you can replay in the tests. It goes nowhere unless you share it.")
        }
        .listRowBackground(Color.charcoal)
    }

    private var logSection: some View {
        Section("Events") {
            ForEach(model.log.entries.reversed()) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.message).foregroundStyle(entry.isError ? .caution : .white)
                    Text(entry.date.formatted(date: .omitted, time: .standard)).font(.footnote).foregroundStyle(.quiet)
                }
                .font(.subheadline)
            }
        }
        .listRowBackground(Color.charcoal)
    }

    private func verdict(_ r: BackgroundReport) -> String {
        switch r.verdict {
        case .tooShort: "Too short to judge"
        case .continuous: "Head movement kept arriving"
        case .patchy: "Head movement arrived with gaps"
        case .stopped: "Head movement stopped"
        }
    }

    private var report: String {
        let e = model.engine
        let background = model.lastBackgroundReport.map {
            "\(verdict($0)): \(Int($0.duration)) s, \($0.samples) readings, longest gap \($0.longestGap) s, ride \($0.rideWasActive), locked \($0.screenLocked)"
        } ?? "not measured"
        return """
        HeadPlay diagnostics
        iOS \(UIDevice.current.systemVersion)
        Sensor: \(e.status)\(e.isSimulated ? " (SIMULATED)" : ""), \(Int(e.samplesPerSecond)) Hz
        Sensor detail: \(e.sensorDetails)
        Audio: \(model.route.output?.name ?? "none")
        Spotify: \(model.spotify.statusLabel)
        Background: \(background)

        \(model.log.text)
        """
    }
}

/// Split out because it redraws with every reading.
private struct SensorSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let e = model.engine
        Section {
            StatusRow(title: "Head movement", value: e.status.label, tone: e.status.tone)
            LiveReadings()
            LabeledContent("Readings per second", value: e.samplesPerSecond.formatted(.number.precision(.fractionLength(0))))
            LabeledContent("Vibration", value: "\(e.vibration.formatted(.number.precision(.fractionLength(1))))°/s")
            LabeledContent("Audio output", value: model.route.output?.name ?? "None")
            Note("Sensor: \(e.sensorDetails)")
            LabeledContent("Bad readings dropped", value: "\(e.droppedSamples)")
        } header: {
            if e.isSimulated { SimulationNotice() } else { Text("Sensor") }
        }
        .listRowBackground(Color.charcoal)
    }
}

struct MotionExport: Transferable {
    var recording: MotionRecording

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.recording.csv.utf8) }
            .suggestedFileName("headplay-motion.csv")
    }
}
