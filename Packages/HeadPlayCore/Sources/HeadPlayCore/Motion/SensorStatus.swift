import Foundation

/// An audio output, as reported by the system's audio route.
public struct AudioOutput: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case bluetooth, wired, builtIn, other }
    public var name: String
    public var kind: Kind

    public init(name: String, kind: Kind) {
        self.name = name
        self.kind = kind
    }
}

/// Whether head motion is reaching the app. Deliberately separate from whether headphones
/// are connected: most Bluetooth headphones play audio but never report motion.
public enum SensorStatus: Equatable, Sendable {
    /// This iPhone or iOS version has no headphone motion service.
    case unavailable
    case permissionNeeded
    case permissionDenied
    case idle
    case noHeadphones
    /// Listening, but too early to conclude anything.
    case searching
    /// Bluetooth audio is connected and has had ample time, yet sends no motion.
    case unsupportedHeadphones
    case streaming
    /// Motion was arriving and then stopped.
    case interrupted
}

public enum SensorStatusEvaluator {
    public enum Permission: Sendable { case undetermined, denied, granted }

    public struct Input: Sendable {
        public var serviceAvailable: Bool
        public var permission: Permission
        public var isListening: Bool
        public var output: AudioOutput?
        /// The motion service itself reported a motion-capable pair.
        public var motionDeviceConnected: Bool
        public var secondsListening: TimeInterval
        public var secondsSinceSample: TimeInterval?

        public init(
            serviceAvailable: Bool, permission: Permission, isListening: Bool, output: AudioOutput?,
            motionDeviceConnected: Bool, secondsListening: TimeInterval, secondsSinceSample: TimeInterval?
        ) {
            self.serviceAvailable = serviceAvailable
            self.permission = permission
            self.isListening = isListening
            self.output = output
            self.motionDeviceConnected = motionDeviceConnected
            self.secondsListening = secondsListening
            self.secondsSinceSample = secondsSinceSample
        }
    }

    static let freshness: TimeInterval = 1.5
    /// How long connected headphones get to send a first reading.
    public static let patience: TimeInterval = 8

    public static func evaluate(_ i: Input) -> SensorStatus {
        guard i.serviceAvailable else { return .unavailable }
        switch i.permission {
        case .denied: return .permissionDenied
        case .undetermined: return .permissionNeeded
        case .granted: break
        }
        guard i.isListening else { return .idle }
        if let age = i.secondsSinceSample, age <= freshness { return .streaming }
        let hasBluetooth = i.output?.kind == .bluetooth
        guard hasBluetooth || i.motionDeviceConnected else { return .noHeadphones }
        // Having once streamed or identified itself proves the hardware is capable.
        if i.secondsSinceSample != nil { return .interrupted }
        if i.secondsListening < patience { return .searching }
        return i.motionDeviceConnected ? .interrupted : .unsupportedHeadphones
    }
}
