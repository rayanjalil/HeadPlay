import Foundation
import Testing
@testable import HeadPlayCore

@Suite struct SensorStatusTests {
    private func status(
        available: Bool = true, permission: SensorStatusEvaluator.Permission = .granted, listening: Bool = true,
        output: AudioOutput? = AudioOutput(name: "Buds", kind: .bluetooth), motionDevice: Bool = false,
        listeningFor: TimeInterval = 20, sampleAge: TimeInterval? = nil
    ) -> SensorStatus {
        SensorStatusEvaluator.evaluate(.init(
            serviceAvailable: available, permission: permission, isListening: listening, output: output,
            motionDeviceConnected: motionDevice, secondsListening: listeningFor, secondsSinceSample: sampleAge))
    }

    @Test func everyState() {
        let speaker = AudioOutput(name: "iPhone", kind: .builtIn)
        #expect(status(available: false) == .unavailable)
        #expect(status(permission: .undetermined) == .permissionNeeded)
        #expect(status(permission: .denied) == .permissionDenied)
        #expect(status(listening: false) == .idle)
        #expect(status(output: speaker) == .noHeadphones)
        #expect(status(output: nil) == .noHeadphones)
        #expect(status(listeningFor: 2) == .searching)
        #expect(status(sampleAge: 0.1) == .streaming)
        #expect(status(motionDevice: true, sampleAge: 10) == .interrupted)
    }

    @Test func bluetoothAloneIsNotMotionSupport() {
        #expect(status() == .unsupportedHeadphones)
    }

    @Test func identifiedMotionHeadphonesAreNeverCalledUnsupported() {
        #expect(status(motionDevice: true) == .interrupted)
    }

    @Test func disconnectingAfterStreaming() {
        #expect(status(output: AudioOutput(name: "iPhone", kind: .builtIn), sampleAge: 5) == .noHeadphones)
    }
}

@Suite struct BackgroundMonitorTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func report(samplesUntil end: Double, of total: Double) throws -> BackgroundReport {
        var m = BackgroundMonitor()
        m.enterBackground(at: t0, rideActive: true)
        for i in 0..<Int(end * 25) { m.recordSample(at: t0.addingTimeInterval(Double(i) / 25)) }
        let r = m.enterForeground(at: t0.addingTimeInterval(total))
        return try #require(r)
    }

    @Test func verdicts() throws {
        #expect(try report(samplesUntil: 120, of: 120).verdict == .continuous)
        #expect(try report(samplesUntil: 2, of: 120).verdict == .stopped)
        #expect(try report(samplesUntil: 110, of: 120).verdict == .patchy)
        #expect(try report(samplesUntil: 5, of: 5).verdict == .tooShort)
        #expect(try report(samplesUntil: 0, of: 60).verdict == .stopped)
    }

    @Test func countsOnlyWhileInBackground() throws {
        var m = BackgroundMonitor()
        m.recordSample(at: t0)
        m.recordGesture()
        let nothing = m.enterForeground(at: t0)
        #expect(nothing == nil)
        m.enterBackground(at: t0, rideActive: false)
        m.recordGesture()
        m.recordCommand(succeeded: true)
        m.recordCommand(succeeded: false)
        m.recordLock()
        let finished = m.enterForeground(at: t0.addingTimeInterval(60))
        let r = try #require(finished)
        #expect(r.gestures == 1 && r.commandsSucceeded == 1 && r.commandsFailed == 1 && r.screenLocked)
        #expect(!m.isActive)
    }

    @Test func logIsBounded() {
        var log = DiagnosticsLog(capacity: 3)
        for i in 0..<5 { log.add(.app, "\(i)") }
        #expect(log.entries.map(\.message) == ["2", "3", "4"])
        #expect(Set(log.entries.map(\.id)).count == 3)
    }
}

@Suite struct SettingsTests {
    @Test func roundTrip() throws {
        var s = GestureSettings()
        s.sensitivity = 0.8
        s.doubleNod.action = .previous
        #expect(try JSONDecoder().decode(GestureSettings.self, from: JSONEncoder().encode(s)) == s)
    }

    @Test func toleratesMissingUnknownAndOutOfRangeValues() throws {
        let json = #"{"sensitivity": 7, "cooldown": -1, "nod": {"isEnabled": true, "action": "teleport"}}"#
        let s = try JSONDecoder().decode(GestureSettings.self, from: Data(json.utf8))
        #expect(s.sensitivity == 1)
        #expect(s.cooldown == 0.5)
        #expect(s.nod.action == .next)
        #expect(s.doubleNod == GestureSettings().doubleNod)
    }

    @Test func higherSensitivityLowersEveryThreshold() {
        for profile in [nil, calibrated] {
            let strict = RecognizerTuning(sensitivity: 0, profile: profile)
            let loose = RecognizerTuning(sensitivity: 1, profile: profile)
            #expect(loose.minNodAngle < strict.minNodAngle)
            #expect(loose.minNodPeakRate < strict.minNodPeakRate)
            #expect(loose.minShakeAngle < strict.minShakeAngle)
            #expect(loose.minConfidence < strict.minConfidence)
        }
    }
}

@Suite struct RideTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func fix(_ s: Double, metresNorth m: Double, accuracy: Double = 5, speed: Double = 10) -> LocationFix {
        LocationFix(date: t0.addingTimeInterval(s), latitude: 31.5 + m / 111_195, longitude: 74.3, accuracy: accuracy, speed: speed)
    }

    @Test func measuresDistance() {
        var r = RideRecorder(startedAt: t0)
        for i in 0...100 { r.add(fix(Double(i), metresNorth: Double(i) * 10)) }
        #expect(abs(r.distance - 1000) < 5)
        #expect(r.finish(at: t0.addingTimeInterval(100)).duration == 100)
    }

    @Test func ignoresWanderBadFixesAndJumps() {
        var r = RideRecorder(startedAt: t0)
        r.add(fix(-5, metresNorth: 900))
        for i in 0..<60 { r.add(fix(Double(i), metresNorth: Double(i % 3) * 2, speed: 0)) }
        r.add(fix(61, metresNorth: 5000))
        r.add(fix(62, metresNorth: 300, accuracy: 200))
        r.add(fix(63, metresNorth: 300, accuracy: -1, speed: -1))
        #expect(r.distance == 0)
        #expect(r.topSpeed == 0)
    }
}
