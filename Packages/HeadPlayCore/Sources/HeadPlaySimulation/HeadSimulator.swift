import Foundation
import HeadPlayCore

/// Synthesizes the readings headphones would produce for a scripted head movement.
///
/// Orientation is scripted; rotation rate and gravity are derived from it by differentiating
/// the rotation matrix, so the two agree the way a real sensor's do. It says nothing about
/// how real AirPods behave, only how the algorithm responds to known motion.
public struct HeadSimulator: Sendable {
    public struct Pose: Sendable {
        public var pitch = 0.0, yaw = 0.0, roll = 0.0
        public init(pitch: Double = 0, yaw: Double = 0, roll: Double = 0) {
            self.pitch = pitch; self.yaw = yaw; self.roll = roll
        }
    }

    public struct Movement: Sendable {
        public var duration: TimeInterval
        /// Offset in degrees from the resting pose at time t.
        public var pose: @Sendable (TimeInterval) -> Pose

        public init(duration: TimeInterval, pose: @escaping @Sendable (TimeInterval) -> Pose) {
            self.duration = duration
            self.pose = pose
        }

        public static func still(_ seconds: TimeInterval) -> Movement { Movement(duration: seconds) { _ in Pose() } }

        /// Chin down and back. `yaw` and `roll` add contamination in the same shape.
        public static func nod(_ degrees: Double = 18, over seconds: TimeInterval = 0.6, yaw: Double = 0, roll: Double = 0) -> Movement {
            Movement(duration: seconds) { t in
                let k = (1 - cos(2 * .pi * t / seconds)) / 2
                return Pose(pitch: -degrees * k, yaw: yaw * k, roll: roll * k)
            }
        }

        public static func shake(_ degrees: Double = 20, over seconds: TimeInterval = 1.0, cycles: Double = 1.5) -> Movement {
            Movement(duration: seconds) { t in
                Pose(yaw: degrees * sin(2 * .pi * cycles * t / seconds) * sin(.pi * t / seconds).squareRootOrZero)
            }
        }

        /// Turn to a pose, hold it, and return.
        public static func look(pitch: Double = 0, yaw: Double = 0, move: TimeInterval = 0.5, hold: TimeInterval = 0.8) -> Movement {
            Movement(duration: 2 * move + hold) { t in
                let k = t < move ? smooth(t / move) : t < move + hold ? 1 : 1 - smooth((t - move - hold) / move)
                return Pose(pitch: pitch * k, yaw: yaw * k)
            }
        }

        /// Continuous bobbing, for walking or keeping time with music.
        public static func bob(_ degrees: Double, hertz: Double, seconds: TimeInterval) -> Movement {
            Movement(duration: seconds) { t in
                Pose(pitch: -degrees * (1 - cos(2 * .pi * hertz * t)) / 2)
            }
        }

        private static func smooth(_ x: Double) -> Double {
            let t = min(max(x, 0), 1)
            return t * t * t * (t * (6 * t - 15) + 10)
        }
    }

    public var sampleRate = 25.0
    /// Resting head pose, such as a rider leaning forward.
    public var rest = Pose()
    /// Gyro noise, standard deviation in deg/s.
    public var noise = 0.6
    /// Engine vibration amplitude in deg/s, and its frequency.
    public var vibration = 0.0
    public var vibrationHertz = 47.0
    /// Fraction of the sample interval by which timestamps wander.
    public var jitter = 0.1
    public var seed: UInt64 = 1

    public init() {}

    public func samples(_ script: [Movement], startingAt start: TimeInterval = 1000) -> [MotionSample] {
        var rng = SeededGenerator(seed: seed)
        var result: [MotionSample] = []
        let total = script.reduce(0) { $0 + $1.duration }
        var n = 0
        while true {
            let t = (Double(n) + Double.random(in: -0.5...0.5, using: &rng) * jitter) / sampleRate
            n += 1
            if t >= total { break }
            if t < 0 { continue }
            result.append(sample(script, at: t, start: start, rng: &rng))
        }
        return result
    }

    private func sample(_ script: [Movement], at t: TimeInterval, start: TimeInterval, rng: inout SeededGenerator) -> MotionSample {
        let h = 0.002
        let r0 = Rotation(pose(script, t - h)), r1 = Rotation(pose(script, t + h)), r = Rotation(pose(script, t))
        // Body rate is the skew-symmetric part of Rᵀ·dR/dt.
        let d = { (i: Int, j: Int) in
            (0..<3).reduce(0.0) { $0 + r.m[$1][i] * (r1.m[$1][j] - r0.m[$1][j]) / (2 * h) }
        }
        let rad = Double.pi / 180
        let buzz = vibration * rad * sin(2 * .pi * vibrationHertz * t)
        let rate = Vector3(
            d(2, 1) + buzz + gaussian(&rng) * noise * rad,
            d(0, 2) + buzz * 0.6 + gaussian(&rng) * noise * rad,
            d(1, 0) + buzz * 0.4 + gaussian(&rng) * noise * rad)
        return MotionSample(
            timestamp: start + t, rotationRate: rate,
            gravity: Vector3(-r.m[2][0], -r.m[2][1], -r.m[2][2]), side: .left)
    }

    private func pose(_ script: [Movement], _ t: TimeInterval) -> Pose {
        var elapsed = 0.0
        var offset = Pose()
        for movement in script {
            if t < elapsed + movement.duration {
                offset = movement.pose(max(0, t - elapsed))
                break
            }
            elapsed += movement.duration
        }
        return Pose(pitch: rest.pitch + offset.pitch, yaw: rest.yaw + offset.yaw, roll: rest.roll + offset.roll)
    }

    private func gaussian(_ rng: inout SeededGenerator) -> Double {
        let u = Double.random(in: 1e-9...1, using: &rng), v = Double.random(in: 0...1, using: &rng)
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

/// Head-to-world rotation: yaw about up, then pitch about the ears, then roll about the nose.
private struct Rotation {
    var m: [[Double]]

    init(_ p: HeadSimulator.Pose) {
        let k = Double.pi / 180
        let (sp, cp) = (sin(p.pitch * k), cos(p.pitch * k))
        let (sy, cy) = (sin(p.yaw * k), cos(p.yaw * k))
        let (sr, cr) = (sin(p.roll * k), cos(p.roll * k))
        m = [
            [cy * cr - sy * sp * sr, -sy * cp, cy * sr + sy * sp * cr],
            [sy * cr + cy * sp * sr, cy * cp, sy * sr - cy * sp * cr],
            [-cp * sr, sp, cp * cr],
        ]
    }
}

public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private extension Double {
    var squareRootOrZero: Double { self > 0 ? squareRoot() : 0 }
}
