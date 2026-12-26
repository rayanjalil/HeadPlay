import Foundation
import HeadPlaySimulation
import Testing
@testable import HeadPlayCore

@Suite struct DeliberateGestures {
    @Test(arguments: [nil, calibrated])
    func singleNod(profile: CalibrationProfile?) {
        #expect(run([.still(1), .nod(), .still(2)], profile: profile).recognized == [.nod])
    }

    @Test(arguments: [0.4, 0.5, 0.6, 0.75, 0.9])
    func nodAtDifferentSpeeds(duration: Double) {
        #expect(run([.still(1), .nod(over: duration), .still(2)]).recognized == [.nod])
    }

    @Test func nodAcrossSensorNoise() {
        for seed in 1...40 {
            let r = run([.still(1), .nod(), .still(2)]) { $0.seed = UInt64(seed); $0.noise = 2 }
            #expect(r.recognized == [.nod], "seed \(seed)")
        }
    }

    @Test(arguments: [-35.0, 0, 25])
    func nodFromTiltedPosture(pitch: Double) {
        let r = run([.still(1), .nod(), .still(2)], profile: calibrated) { $0.rest = .init(pitch: pitch, roll: 8) }
        #expect(r.recognized == [.nod])
    }

    @Test func nodWithEngineVibration() {
        let r = run([.still(2), .nod(20), .still(2)]) { $0.vibration = 10 }
        #expect(r.recognized == [.nod])
    }

    @Test(arguments: [0.0, 0.1, 0.25])
    func doubleNod(pause: Double) {
        #expect(run([.still(1), .nod(over: 0.5), .still(pause), .nod(over: 0.5), .still(2)]).recognized == [.doubleNod])
    }

    @Test func twoQuickNodsSkipOnceWhenDoubleNodIsOff() {
        var s = GestureSettings()
        s.doubleNod.isEnabled = false
        #expect(run([.still(1), .nod(over: 0.5), .still(0.1), .nod(over: 0.5), .still(2)], settings: s).recognized == [.nod])
    }

    @Test(arguments: [nil, calibrated])
    func headShake(profile: CalibrationProfile?) {
        #expect(run([.still(1), .shake(), .still(2)], profile: profile).recognized == [.shake])
    }

    @Test func shakeWhileLeaningForwardIsNotANod() {
        let r = run([.still(1), .shake(), .still(2)]) { $0.rest = .init(pitch: -30) }
        #expect(r.recognized == [.shake])
    }

    @Test func confidenceRewardsAClearNod() throws {
        let clear = try #require(run([.still(1), .nod(20), .still(2)]).confidences.first)
        var loose = GestureSettings()
        loose.sensitivity = 0.5
        let sloppy = try #require(run([.still(1), .nod(13, yaw: 5), .still(2)], settings: loose).confidences.first)
        #expect(clear > 0.8)
        #expect(sloppy < clear)
    }
}

@Suite struct OrdinaryMovement {
    static let cases: [(String, [Movement])] = [
        ("still", [.still(20)]),
        ("glance at speedometer", [.still(1), .look(pitch: -25), .still(2)]),
        ("look up at a sign", [.still(1), .look(pitch: 20), .still(2)]),
        ("shoulder check", [.still(1), .look(yaw: 65, move: 0.4, hold: 0.4), .still(2)]),
        ("check left then right", [.still(1), .look(yaw: 50, hold: 0.5), .look(yaw: -50, hold: 0.5), .still(2)]),
        ("walking", [.still(1), .bob(3, hertz: 2, seconds: 20), .still(1)]),
        ("bobbing to music", [.still(1), .bob(14, hertz: 1.6, seconds: 15), .still(1)]),
        ("pothole", [.still(1), .nod(5, over: 0.15), .still(2)]),
        ("tilting to the shoulder", [.still(1), .nod(3, roll: 25), .still(2)]),
        ("diagonal head turn", [.still(1), .nod(14, yaw: 22), .still(2)]),
        ("slow bow", [.still(1), .nod(30, over: 3), .still(2)]),
    ]

    @Test(arguments: 0..<cases.count)
    func doesNotTrigger(index: Int) {
        let (name, script) = Self.cases[index]
        #expect(run(script).recognized.isEmpty, "\(name), uncalibrated")
        #expect(run(script, profile: calibrated).recognized.isEmpty, "\(name), calibrated")
    }

    @Test func calibrationIgnoresAnUpwardFlick() {
        #expect(run([.still(1), .nod(-18), .still(2)], profile: calibrated).recognized.isEmpty)
    }

    @Test func vibrationAloneDoesNotTrigger() {
        for hertz in [20.0, 33, 47, 61] {
            let r = run([.still(60)]) { $0.vibration = 25; $0.vibrationHertz = hertz }
            #expect(r.recognized.isEmpty, "\(hertz) Hz")
        }
    }

    /// Thirty minutes of random looking around with holds. The bound is deliberately not zero:
    /// it documents that short glances can resemble a nod, and fails if that gets worse.
    @Test func randomLookingAroundRarelyTriggers() {
        var rng = SeededGenerator(seed: 42)
        var script: [Movement] = []
        var elapsed = 0.0
        while elapsed < 1800 {
            let m = Movement.look(
                pitch: .random(in: -25...15, using: &rng), yaw: .random(in: -70...70, using: &rng),
                move: .random(in: 0.3...1, using: &rng), hold: .random(in: 0.3...3, using: &rng))
            script += [m, .still(1)]
            elapsed += m.duration + 1
        }
        let r = run(script, profile: calibrated)
        #expect(r.recognized.count <= 1, "\(r.recognized.count) false triggers in 30 simulated minutes")
    }
}

@Suite struct Repetition {
    @Test func cooldownSuppressesASecondNod() {
        var s = GestureSettings()
        s.cooldown = 4
        #expect(run([.still(1), .nod(), .still(1.2), .nod(), .still(5)], settings: s).recognized == [.nod])
    }

    @Test func nodsAfterCooldownCountAgain() {
        let script: [Movement] = [.still(1), .nod(), .still(3), .nod(), .still(3), .nod(), .still(3)]
        #expect(run(script).recognized == [.nod, .nod, .nod])
    }

    @Test func threeNodsAreRepetitive() {
        let nod = Movement.nod(over: 0.5)
        let r = run([.still(1), nod, .still(0.1), nod, .still(0.1), nod, .still(2)])
        #expect(r.recognized.isEmpty)
        #expect(r.rejected.contains(.repetitive))
    }

    @Test func bobbingOfAnySpeedAndSizeIsIgnored() {
        for hertz in stride(from: 0.8, through: 2.6, by: 0.2) {
            for size in stride(from: 6.0, through: 30, by: 4) {
                let r = run([.still(1), .bob(size, hertz: hertz, seconds: 12), .still(2)])
                #expect(r.recognized.isEmpty, "\(size) degrees at \(hertz) Hz")
            }
        }
    }

    @Test func cooldownSurvivesADropout() {
        var s = GestureSettings()
        s.cooldown = 5
        let simulator = HeadSimulator()
        let first = simulator.samples([.still(1), .nod(), .still(1)], startingAt: 100)
        let second = simulator.samples([.still(0.5), .nod(), .still(1)], startingAt: 104)
        #expect(run(samples: first + second, settings: s).recognized == [.nod])
    }

    @Test func disabledGesturesDoNothing() {
        var s = GestureSettings()
        s.nod.isEnabled = false
        let nod = run([.still(1), .nod(), .still(2)], settings: s)
        #expect(nod.recognized.isEmpty)
        #expect(nod.rejected == [.disabled])
        #expect(run([.still(1), .shake(), .still(2)], settings: s).recognized.isEmpty)
    }

    @Test func sensitivityChangesWhatCounts() {
        var strict = GestureSettings(), loose = GestureSettings()
        strict.sensitivity = 0
        loose.sensitivity = 1
        let small: [Movement] = [.still(1), .nod(11), .still(2)]
        #expect(run(small, settings: strict).recognized.isEmpty)
        #expect(run(small, settings: loose).recognized == [.nod])
    }
}

@Suite struct StreamFaults {
    @Test func dropoutMidNodIsNotAGesture() {
        let all = HeadSimulator().samples([.still(1), .nod(), .still(2)])
        let holed = all.filter { !(1001.2...1001.65).contains($0.timestamp) }
        #expect(run(samples: holed).recognized.isEmpty)
    }

    @Test func invalidReadingsAreIgnored() {
        var samples = HeadSimulator().samples([.still(1), .nod(), .still(2)])
        for i in stride(from: 5, to: samples.count, by: 9) {
            var bad = samples[i]
            bad.rotationRate.x = i.isMultiple(of: 2) ? .nan : 500
            samples.insert(bad, at: i)
        }
        #expect(run(samples: samples).recognized == [.nod])
    }

    @Test func sensorClockRestartDoesNotBlockGestures() {
        let simulator = HeadSimulator()
        let before = simulator.samples([.still(1), .nod(), .still(1)], startingAt: 90_000)
        let after = simulator.samples([.still(1), .nod(), .still(2)], startingAt: 10)
        #expect(run(samples: before + after).recognized == [.nod, .nod])
    }
}
