import HeadPlayCore
import SwiftUI

struct CalibrationView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if model.engine.isSimulated { SimulationNotice() }
                if let session = model.engine.calibration {
                    CalibrationRun(session: session)
                } else {
                    intro
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .background(.black)
        .navigationTitle("Calibration")
        .navigationBarTitleDisplayMode(.inline)
        .usesMotion(model.engine)
        .onDisappear { model.engine.endCalibration() }
    }

    @ViewBuilder private var intro: some View {
        Text("Teach HeadPlay your nod").font(.headline1)
        Text("Hold still, nod five times, then shake your head three times. It takes about 30 seconds. Wear your helmet if you ride with one.")
            .foregroundStyle(.quiet)
        LiveReadings()
        if let profile = model.profile { result(profile) }
        Button(model.profile == nil ? "Start calibration" : "Calibrate again") { model.engine.beginCalibration() }
            .buttonStyle(FilledButton())
            .disabled(model.engine.status != .streaming)
        if model.engine.status != .streaming { Note(model.engine.status.explanation, tone: .caution) }
        if model.profile != nil {
            Button("Remove calibration", role: .destructive) { model.clearCalibration() }
        }
    }

    private func result(_ p: CalibrationProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your calibration").font(.headline2)
            LabeledContent("Nod", value: "\(Int(p.nodAngle))° in \(p.nodDuration.formatted(.number.precision(.fractionLength(1)))) s")
            LabeledContent("Shake", value: p.shakeAngle.map { "\(Int($0))°" } ?? "Skipped")
            LabeledContent("Consistency", value: p.quality == .good ? "Good" : "Fair")
            LabeledContent("Made", value: p.createdAt.formatted(date: .abbreviated, time: .shortened))
        }
    }
}

private struct CalibrationRun: View {
    @Environment(AppModel.self) private var model
    var session: CalibrationSession

    var body: some View {
        switch session.phase {
        case .still:
            Text("Hold your head still").font(.headline1)
            Note("Look straight ahead, the way you do when riding.")
            ProgressView(value: session.stillProgress).tint(.signal)
            LiveReadings()
        case .nods:
            Text("Nod five times").font(.headline1)
            Note("Dip your chin and bring it straight back up. Pause for a second between nods.")
            GestureFigure(gesture: .nod).frame(maxWidth: 200).frame(maxWidth: .infinity)
            counter(session.nodCount, of: CalibrationSession.nodTarget)
            LiveReadings()
        case .shakes:
            Text("Shake your head three times").font(.headline1)
            Note("Left, right and back, as if saying no. Pause between shakes.")
            GestureFigure(gesture: .shake).frame(maxWidth: 200).frame(maxWidth: .infinity)
            counter(session.shakeCount, of: CalibrationSession.shakeTarget)
            Button("Skip head shake") { model.engine.skipShakeCalibration() }.buttonStyle(QuietButton())
            Note("If you skip, head shake stays off. Nods work either way.")
        case .finished:
            finished
        }
        if session.phase != .finished {
            if model.engine.status != .streaming { Note(model.engine.status.explanation, tone: .caution) }
            Button("Cancel") { model.engine.endCalibration() }.font(.heading)
        }
    }

    @ViewBuilder private var finished: some View {
        switch session.result() {
        case .success(let profile):
            Text("That’s your nod").font(.headline1)
            Text("\(Int(profile.nodAngle))° in \(profile.nodDuration.formatted(.number.precision(.fractionLength(1)))) seconds. "
                + (profile.quality == .good ? "Your nods matched each other well." : "Your nods varied a little. Repeating this could make recognition more reliable."))
                .foregroundStyle(.quiet)
            Button("Save calibration") {
                model.saveCalibration(profile)
                model.engine.endCalibration()
            }
            .buttonStyle(FilledButton())
            Button("Try again") { model.engine.beginCalibration() }.buttonStyle(QuietButton())
        case .failure(let failure):
            Text("Let’s try that again").font(.headline1)
            Text(failure.explanation).foregroundStyle(.quiet)
            Button("Start over") { model.engine.beginCalibration() }.buttonStyle(FilledButton())
        case nil:
            EmptyView()
        }
    }

    private func counter(_ count: Int, of total: Int) -> some View {
        HStack(spacing: 10) {
            ForEach(0..<total, id: \.self) { i in
                Capsule().fill(i < count ? Color.signal : .graphite).frame(height: 8)
            }
        }
        .animation(.snappy, value: count)
        .sensoryFeedback(.impact, trigger: count)
        .accessibilityElement()
        .accessibilityLabel("\(count) of \(total) done")
    }
}

/// Trace and numbers straight from the sensor.
struct LiveReadings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let engine = model.engine
        VStack(alignment: .leading, spacing: 12) {
            HeadTrace(points: engine.trace, recognized: engine.lastRecognition?.span).frame(height: 120)
            HStack(spacing: 28) {
                figure("Tilt", engine.motion.map { "\(Int($0.pitch.rounded()))°" })
                figure("Nod speed", engine.motion.map { "\(Int(abs($0.pitchRate).rounded()))°/s" })
                figure("Turn speed", engine.motion.map { "\(Int(abs($0.yawRate).rounded()))°/s" })
            }
        }
    }

    private func figure(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value ?? "–").font(.reading)
            Text(title).font(.footnote).foregroundStyle(.quiet)
        }
    }
}
