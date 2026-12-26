import CoreMotion
import Foundation
import HeadPlayCore

/// Where head motion comes from. The app talks to this rather than to Core Motion, so the
/// engine can be exercised without headphones.
@MainActor
protocol MotionSource: AnyObject {
    var isSimulated: Bool { get }
    var isAvailable: Bool { get }
    var permission: SensorStatusEvaluator.Permission { get }
    /// True between the system's connect and disconnect events for motion-capable headphones.
    var isDeviceConnected: Bool { get }
    var onEvent: ((MotionSourceEvent) -> Void)? { get set }
    /// Raw state for the diagnostics report.
    var details: String { get }
    func start()
    func stop()
}

enum MotionSourceEvent {
    case sample(MotionSample)
    case connected
    case disconnected
    case failed(String)
}

/// Real readings from AirPods or other headphones Core Motion supports.
@MainActor
final class HeadphoneMotionSource: NSObject, MotionSource {
    let isSimulated = false
    private(set) var isDeviceConnected = false
    var onEvent: ((MotionSourceEvent) -> Void)?

    private let manager = CMHeadphoneMotionManager()

    override init() {
        super.init()
        manager.delegate = self
    }

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    var permission: SensorStatusEvaluator.Permission {
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .authorized: .granted
        case .notDetermined: .undetermined
        default: .denied
        }
    }

    var details: String {
        "available \(manager.isDeviceMotionAvailable), active \(manager.isDeviceMotionActive), "
            + "permission \(CMHeadphoneMotionManager.authorizationStatus().rawValue), device seen \(isDeviceConnected)"
    }

    /// The first call prompts for Motion & Fitness access.
    func start() {
        guard isAvailable, !manager.isDeviceMotionActive else { return }
        if !manager.isConnectionStatusActive { manager.startConnectionStatusUpdates() }
        // About 25 readings a second, each needing microseconds of work, so the main queue
        // is simpler than hopping between actors and just as timely.
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, error in
            let sample = motion.map(MotionSample.init)
            let failure = error?.localizedDescription
            MainActor.assumeIsolated {
                if let sample { self?.onEvent?(.sample(sample)) }
                if let failure { self?.onEvent?(.failed(failure)) }
            }
        }
    }

    func stop() { manager.stopDeviceMotionUpdates() }

    private func connectionChanged(_ connected: Bool) {
        isDeviceConnected = connected
        onEvent?(connected ? .connected : .disconnected)
    }
}

extension HeadphoneMotionSource: CMHeadphoneMotionManagerDelegate {
    // The delivery queue is undocumented, so hop explicitly.
    nonisolated func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor in connectionChanged(true) }
    }

    nonisolated func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor in connectionChanged(false) }
    }
}

extension MotionSample {
    init(_ m: CMDeviceMotion) {
        let side: Side = switch m.sensorLocation {
        case .headphoneLeft: .left
        case .headphoneRight: .right
        default: .unknown
        }
        self.init(
            timestamp: m.timestamp,
            rotationRate: Vector3(m.rotationRate.x, m.rotationRate.y, m.rotationRate.z),
            gravity: Vector3(m.gravity.x, m.gravity.y, m.gravity.z),
            side: side)
    }
}
