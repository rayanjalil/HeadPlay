import Foundation
import HeadPlaySimulation
import Testing
@testable import HeadPlayCore

@Suite struct CalibrationTests {
    private func calibrate(nods: [Double], shakes: Int = 3, seed: UInt64 = 1) -> CalibrationSession {
        var simulator = HeadSimulator()
        simulator.seed = seed
        var script: [Movement] = [.still(3.5)]
        for n in nods { script += [.nod(n, over: 0.55), .still(1)] }
        for _ in 0..<shakes { script += [.shake(), .still(1)] }
        var session = CalibrationSession()
        simulator.samples(script).forEach { session.ingest($0) }
        return session
    }

    @Test func learnsTheUsersGestures() throws {
        let p = try #require(calibrate(nods: [18, 17, 19, 18, 20]).result()).get()
        #expect((14...20).contains(p.nodAngle))
        #expect((0.35...0.75).contains(p.nodDuration))
        #expect(p.nodDirection == -1)
        #expect(p.quality == .good)
        #expect(p.shakeAngle != nil)
    }

    @Test func calibratedProfileRecognizesTheSameGesture() throws {
        for size in [11.0, 18, 30] {
            let p = try #require(calibrate(nods: Array(repeating: size, count: 5)).result()).get()
            #expect(run([.still(1), .nod(size, over: 0.55), .still(2)], profile: p).recognized == [.nod], "\(size) degrees")
        }
    }

    @Test func learnsInvertedAxis() throws {
        let p = try #require(calibrate(nods: Array(repeating: -18, count: 5)).result()).get()
        #expect(p.nodDirection == 1)
        #expect(run([.still(1), .nod(-18), .still(2)], profile: p).recognized == [.nod])
    }

    @Test func movingRestartsTheStillPhase() {
        var session = CalibrationSession()
        let samples = HeadSimulator().samples([.still(1.5), .look(yaw: 40), .still(1.5)])
        samples.forEach { session.ingest($0) }
        #expect(session.phase == .still)
        #expect(session.stillProgress < 1)
    }

    @Test func shakesCanBeSkipped() throws {
        var session = calibrate(nods: Array(repeating: 18, count: 5), shakes: 0)
        #expect(session.phase == .shakes)
        #expect(session.result() == nil)
        session.skipShakes()
        let p = try #require(session.result()).get()
        #expect(p.shakeAngle == nil)
    }

    @Test func mixedDirectionsFail() {
        #expect(calibrate(nods: [18, -18, 18, -18, 18]).result() == .failure(.mixedDirections))
    }

    @Test func wildlyDifferentSizesFail() {
        #expect(calibrate(nods: [8, 40, 9, 42, 20]).result() == .failure(.inconsistent))
    }

    @Test func lookingAroundIsNotCountedAsNods() {
        var session = CalibrationSession()
        let script: [Movement] = [.still(3.5), .look(yaw: 50), .still(1), .look(pitch: -25), .still(1)]
        HeadSimulator().samples(script).forEach { session.ingest($0) }
        #expect(session.phase == .nods)
        #expect(session.nodCount == 0)
    }
}
