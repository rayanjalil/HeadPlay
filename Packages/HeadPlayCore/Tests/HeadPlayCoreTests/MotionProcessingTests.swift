import Foundation
import HeadPlaySimulation
import Testing
@testable import HeadPlayCore

@Suite struct MotionProcessingTests {
    private func sample(_ t: Double, rate: Vector3 = .init(0, 0, 0), gravity: Vector3 = .init(0, 0, -1), side: MotionSample.Side = .left) -> MotionSample {
        MotionSample(timestamp: t, rotationRate: rate, gravity: gravity, side: side)
    }

    @Test func validatorVerdicts() {
        func expect(_ a: SampleValidator.Verdict, _ b: SampleValidator.Verdict) { #expect(a == b) }
        var v = SampleValidator()
        expect(v.check(sample(1)), .restart)
        expect(v.check(sample(1.04)), .accept)
        expect(v.check(sample(1.04)), .drop(.outOfOrder))
        expect(v.check(sample(1.08, rate: .init(.infinity, 0, 0))), .drop(.notFinite))
        expect(v.check(sample(1.08, rate: .init(90, 0, 0))), .drop(.outOfRange))
        expect(v.check(sample(1.08, gravity: .init(0, 0, 0))), .drop(.badGravity))
        expect(v.check(sample(1.08, side: .right)), .restart)
        expect(v.check(sample(3, side: .right)), .restart)
        expect(v.check(sample(.nan)), .drop(.notFinite))
    }

    @Test func projectionSeparatesAxesWhateverThePosture() {
        for pitch in [-40.0, 0, 30] {
            let a = pitch * .pi / 180
            let gravity = Vector3(0, -sin(a), -cos(a))
            let turning = AxisProjector.project(sample(0, rate: gravity * -1, gravity: gravity))
            #expect(abs(turning.yawRate - 57.3) < 0.1)
            #expect(abs(turning.pitchRate) < 0.01)
            #expect(abs(turning.pitch - pitch) < 0.01)
            let nodding = AxisProjector.project(sample(0, rate: .init(1, 0, 0), gravity: gravity))
            #expect(abs(nodding.pitchRate - 57.3) < 0.1)
            #expect(abs(nodding.yawRate) < 0.01)
        }
    }

    @Test func lowPassKeepsNodsAndRemovesBuzz() {
        func gain(_ hertz: Double) -> Double {
            var f = LowPassFilter(cutoff: 6)
            let dt = 0.01
            return (0..<1000).map { abs(f.apply(sin(2 * .pi * hertz * Double($0) * dt), dt: dt)) }.suffix(500).max()!
        }
        #expect(gain(1.5) > 0.85)
        #expect(gain(25) < 0.12)
    }

    @Test func vibrationEstimateIgnoresDeliberateMovement() {
        func level(_ script: [Movement], buzz: Double) -> Double {
            var simulator = HeadSimulator()
            simulator.vibration = buzz
            simulator.vibrationHertz = 37 // aliases to 12 Hz; slower aliases look like movement
            var p = MotionPipeline()
            return simulator.samples(script).compactMap { p.process($0)?.vibration }.max() ?? 0
        }
        #expect(level([.still(3)], buzz: 20) > 6)
        #expect(level([.still(1), .nod(), .still(1)], buzz: 0) < 4)
    }

    @Test func pipelineCountsDroppedSamples() {
        var p = MotionPipeline()
        _ = p.process(sample(1))
        let duplicate = p.process(sample(1))
        #expect(duplicate == nil)
        #expect(p.droppedSamples == 1)
    }

    @Test func recordingRoundTripsAndReplays() throws {
        var recording = MotionRecording()
        HeadSimulator().samples([.still(1), .nod(), .still(2)]).forEach { recording.append($0) }
        let copy = try #require(MotionRecording(csv: recording.csv))
        #expect(copy == recording)
        #expect(run(samples: copy.samples).recognized == [.nod])
        #expect(MotionRecording(csv: "nonsense") == nil)
        #expect(MotionRecording(csv: MotionRecording.header + "\n1,2,3") == nil)
    }

    @Test func recordingIsBounded() {
        var recording = MotionRecording()
        for i in 0..<(MotionRecording.maxSamples + 10) { recording.append(sample(Double(i))) }
        #expect(recording.samples.count == MotionRecording.maxSamples)
    }
}
