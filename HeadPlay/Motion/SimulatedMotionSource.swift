#if DEBUG
import Foundation
import HeadPlayCore
import HeadPlaySimulation

/// Plays a scripted head in debug builds launched with `-simulateMotion YES`, for working on
/// the interface in the simulator. Compiled out of release builds, and every screen that
/// shows its output labels it as simulated.
@MainActor
final class SimulatedMotionSource: MotionSource {
    let isSimulated = true
    let isAvailable = true
    let details = "simulated"
    let permission = SensorStatusEvaluator.Permission.granted
    private(set) var isDeviceConnected = false
    var onEvent: ((MotionSourceEvent) -> Void)?
    private var playback: Task<Void, Never>?

    func start() {
        guard playback == nil else { return }
        isDeviceConnected = true
        defer { onEvent?(.connected) }
        playback = Task { [weak self] in
            var clock = 1000.0
            while !Task.isCancelled {
                let script: [HeadSimulator.Movement] = [
                    .still(3), .nod(), .still(2), .nod(), .still(2), .look(yaw: 40), .still(1.5), .nod(), .still(2), .shake(), .still(1.5),
                ]
                let samples = HeadSimulator().samples(script, startingAt: clock)
                clock += script.reduce(0) { $0 + $1.duration }
                for sample in samples {
                    try? await Task.sleep(for: .milliseconds(40))
                    guard !Task.isCancelled else { return }
                    self?.onEvent?(.sample(sample))
                }
            }
        }
    }

    func stop() {
        playback?.cancel()
        playback = nil
        isDeviceConnected = false
    }
}
#endif
