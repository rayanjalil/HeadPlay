import Foundation
import HeadPlayCore
import Observation

/// Runs the sensor, feeds the recognizer and publishes what the interface needs.
@MainActor @Observable
final class MotionEngine {
    /// Reasons to keep the sensor on. It stops when nobody needs it, to save the earbuds' battery.
    enum Demand: Hashable { case gestures, screen }

    struct TracePoint: Equatable {
        var time: TimeInterval
        var pitch: Double
        var yawRate: Double
    }

    struct Recognition: Equatable {
        var gesture: HeadGesture
        var confidence: Double
        var date: Date
        var span: ClosedRange<TimeInterval>
    }

    nonisolated static let traceSeconds: TimeInterval = 6
    /// Core Motion can go silent if it is started again right after being stopped.
    private static let restartPause: Duration = .seconds(1)
    private static let retryInterval: TimeInterval = 12

    private(set) var status = SensorStatus.idle
    private(set) var trace: [TracePoint] = []
    private(set) var motion: HeadMotion?
    private(set) var vibration = 0.0
    private(set) var side = MotionSample.Side.unknown
    private(set) var samplesPerSecond = 0.0
    private(set) var droppedSamples = 0
    private(set) var lastRecognition: Recognition?
    private(set) var lastRejection: (gesture: HeadGesture, reason: RejectionReason, date: Date)?
    /// Non-nil while calibrating. Gestures do not control music during calibration.
    private(set) var calibration: CalibrationSession?
    private(set) var recording: MotionRecording?

    var isSimulated: Bool { source.isSimulated }
    var isListening: Bool { !demands.isEmpty }
    var sensorDetails: String { source.details }

    @ObservationIgnored var onGesture: ((HeadGesture) -> Void)?
    @ObservationIgnored var onSample: (() -> Void)?
    @ObservationIgnored var onLog: ((String, Bool) -> Void)?
    /// Interface updates stop in the background; recognition does not.
    @ObservationIgnored var publishesReadings = true

    @ObservationIgnored private let source: any MotionSource
    @ObservationIgnored private let route: AudioRouteMonitor
    @ObservationIgnored private var pipeline = MotionPipeline()
    @ObservationIgnored private var recognizer: GestureRecognizer
    @ObservationIgnored private var listeningSince: Date?
    @ObservationIgnored private var lastSampleAt: Date?
    @ObservationIgnored private var startedWithPermission = false
    @ObservationIgnored private var lastStart = Date.distantPast
    @ObservationIgnored private var pendingStart: Task<Void, Never>?
    @ObservationIgnored private var rateWindow: (start: Date, count: Int)?
    @ObservationIgnored private var statusTimer: Timer?
    private var demands: Set<Demand> = []

    init(source: any MotionSource, route: AudioRouteMonitor, settings: GestureSettings, profile: CalibrationProfile?) {
        self.source = source
        self.route = route
        recognizer = GestureRecognizer(settings: settings, profile: profile)
        source.onEvent = { [weak self] in self?.handle($0) }
        refreshStatus()
    }

    // MARK: Control

    func setDemand(_ demand: Demand, _ needed: Bool) {
        let wasListening = isListening
        if needed { demands.insert(demand) } else { demands.remove(demand) }
        guard isListening != wasListening else { return }
        if isListening { startListening() } else { stopListening() }
    }

    func configure(settings: GestureSettings, profile: CalibrationProfile?) {
        recognizer.settings = settings
        recognizer.profile = profile
    }

    /// Restarts the evaluation of new headphones, or retries after a stall.
    func restart() {
        guard isListening else { return }
        listeningSince = Date()
        lastSampleAt = nil
        cycleSource()
        refreshStatus()
    }

    private func cycleSource() {
        source.stop()
        lastStart = Date()
        pendingStart?.cancel()
        pendingStart = Task { [weak self] in
            try? await Task.sleep(for: Self.restartPause)
            guard !Task.isCancelled, let self, isListening else { return }
            startSource()
        }
    }

    private func startSource() {
        startedWithPermission = source.permission == .granted
        lastStart = Date()
        source.start()
    }

    func beginCalibration() {
        recognizer.reset()
        calibration = CalibrationSession()
    }

    func skipShakeCalibration() { calibration?.skipShakes() }

    func endCalibration() {
        calibration = nil
        recognizer.reset()
    }

    func startRecording() { recording = MotionRecording() }

    func finishRecording() -> MotionRecording? {
        defer { recording = nil }
        return recording
    }

    // MARK: Listening

    private func startListening() {
        listeningSince = Date()
        lastSampleAt = nil
        startSource()
        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        refreshStatus()
    }

    private func tick() {
        // Listening began behind the permission prompt. Begin again now that it is answered, so
        // headphones get their full time to respond before being called unsupported.
        if source.permission == .granted, !startedWithPermission {
            startedWithPermission = true
            restart()
            return
        }
        refreshStatus()
        // Headphones that should report motion sometimes need another attempt.
        if status == .unsupportedHeadphones || status == .interrupted, publishesReadings,
           Date().timeIntervalSince(lastStart) > Self.retryInterval {
            onLog?("No readings, trying the sensor again (\(source.details))", false)
            cycleSource()
        }
    }

    private func stopListening() {
        pendingStart?.cancel()
        source.stop()
        statusTimer?.invalidate()
        statusTimer = nil
        listeningSince = nil
        lastSampleAt = nil
        pipeline.reset()
        recognizer.reset()
        trace = []
        motion = nil
        samplesPerSecond = 0
        refreshStatus()
    }

    func routeChanged() {
        // New headphones deserve a fresh verdict on whether they report motion.
        listeningSince = isListening ? Date() : nil
        lastSampleAt = nil
        refreshStatus()
    }

    func refreshStatus() {
        let now = Date()
        let next = SensorStatusEvaluator.evaluate(.init(
            serviceAvailable: source.isAvailable, permission: source.permission, isListening: isListening,
            output: route.output, motionDeviceConnected: source.isDeviceConnected,
            secondsListening: listeningSince.map(now.timeIntervalSince) ?? 0,
            secondsSinceSample: lastSampleAt.map(now.timeIntervalSince)))
        if next != .streaming, samplesPerSecond != 0 { samplesPerSecond = 0 }
        guard next != status else { return }
        status = next
        onLog?("Sensor is now \(next)", next == .interrupted || next == .unsupportedHeadphones)
    }

    // MARK: Samples

    private func handle(_ event: MotionSourceEvent) {
        switch event {
        case .sample(let sample): ingest(sample)
        case .connected:
            onLog?("Motion-capable headphones connected", false)
            route.refresh()
            refreshStatus()
        case .disconnected:
            onLog?("Motion-capable headphones disconnected", false)
            pipeline.reset()
            recognizer.reset()
            lastSampleAt = nil
            route.refresh()
            refreshStatus()
        case .failed(let message):
            onLog?("Sensor error: \(message)", true)
            refreshStatus()
        }
    }

    private func ingest(_ sample: MotionSample) {
        guard isListening else { return }
        let now = Date()
        lastSampleAt = now
        if status != .streaming { refreshStatus() }
        onSample?()
        recording?.append(sample)

        guard let output = pipeline.process(sample) else {
            droppedSamples = pipeline.droppedSamples
            return
        }
        if publishesReadings { publish(output, sample: sample, now: now) }

        if calibration != nil {
            calibration?.ingest(sample)
        } else {
            for event in recognizer.process(output) { report(event, now: now) }
        }
    }

    private func publish(_ output: MotionPipeline.Output, sample: MotionSample, now: Date) {
        if output.restarted { trace = [] }
        motion = output.motion
        vibration = output.vibration
        if side != sample.side { side = sample.side }
        trace.append(TracePoint(time: output.motion.timestamp, pitch: output.motion.pitch, yawRate: output.motion.yawRate))
        let cutoff = output.motion.timestamp - Self.traceSeconds
        if let keep = trace.firstIndex(where: { $0.time >= cutoff }), keep > 0 { trace.removeFirst(keep) }

        guard let window = rateWindow, now.timeIntervalSince(window.start) < 3 else {
            rateWindow = (now, 0)
            return
        }
        rateWindow = (window.start, window.count + 1)
        let elapsed = now.timeIntervalSince(window.start)
        if elapsed >= 1 {
            samplesPerSecond = Double(window.count + 1) / elapsed
            rateWindow = (now, 0)
        }
    }

    private func report(_ event: RecognizerEvent, now: Date) {
        switch event {
        case .recognized(let g):
            lastRecognition = Recognition(gesture: g.gesture, confidence: g.confidence, date: now, span: g.startedAt...g.endedAt)
            onLog?("\(g.gesture.title), \(Int(g.confidence * 100))% confidence", false)
            // A screen may be watching with gestures switched off; it must not skip tracks.
            if demands.contains(.gestures) { onGesture?(g.gesture) }
        case .rejected(let gesture, let reason, let confidence):
            lastRejection = (gesture, reason, now)
            onLog?("Ignored \(gesture.title.lowercased()): \(reason.explanation) (\(Int(confidence * 100))%)", false)
        }
    }
}
