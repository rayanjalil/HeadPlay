import Foundation

public struct Vector3: Equatable, Sendable, Codable {
    public var x, y, z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x; self.y = y; self.z = z
    }

    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }

    public func dot(_ o: Vector3) -> Double { x * o.x + y * o.y + z * o.z }
    public func cross(_ o: Vector3) -> Vector3 {
        Vector3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
    }
    public static func - (a: Vector3, b: Vector3) -> Vector3 { Vector3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func + (a: Vector3, b: Vector3) -> Vector3 { Vector3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func * (a: Vector3, k: Double) -> Vector3 { Vector3(a.x * k, a.y * k, a.z * k) }

    public var normalized: Vector3? {
        let l = length
        return l > 1e-6 ? self * (1 / l) : nil
    }
}

/// One reading from the headphones. Axes follow `CMHeadphoneMotionManager`:
/// x points out of the right ear, y points forward, z points up through the crown.
public struct MotionSample: Equatable, Sendable, Codable {
    /// Which earbud produced the reading. iOS can switch sides mid-stream.
    public enum Side: String, Sendable, Codable { case left, right, unknown }

    /// Seconds on the sensor clock. Only differences are meaningful.
    public var timestamp: TimeInterval
    /// Radians per second.
    public var rotationRate: Vector3
    /// Gravity in the head frame, in g.
    public var gravity: Vector3
    public var side: Side

    public init(timestamp: TimeInterval, rotationRate: Vector3, gravity: Vector3, side: Side = .unknown) {
        self.timestamp = timestamp
        self.rotationRate = rotationRate
        self.gravity = gravity
        self.side = side
    }
}

/// Head rotation split into anatomical axes, in degrees and degrees per second.
public struct HeadMotion: Equatable, Sendable {
    public var timestamp: TimeInterval
    public var pitchRate: Double
    public var yawRate: Double
    public var rollRate: Double
    /// Tilt derived from gravity, so it does not drift. Positive looks up.
    public var pitch: Double

    public init(timestamp: TimeInterval, pitchRate: Double, yawRate: Double, rollRate: Double, pitch: Double) {
        self.timestamp = timestamp
        self.pitchRate = pitchRate
        self.yawRate = yawRate
        self.rollRate = rollRate
        self.pitch = pitch
    }
}
