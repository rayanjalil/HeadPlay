import Foundation

/// Rejects readings that would corrupt the filters.
public struct SampleValidator: Sendable {
    public enum Verdict: Equatable, Sendable {
        case accept
        /// The reading is unusable; ignore it.
        case drop(Reason)
        /// The reading is fine but the stream was interrupted, so history must be discarded.
        case restart
    }

    public enum Reason: String, Equatable, Sendable {
        case notFinite, outOfRange, badGravity, outOfOrder
    }

    /// Faster than any head turns; the gyro range is about 2000 deg/s.
    static let maxRotationRate = 35.0
    static let maxGap: TimeInterval = 0.3

    private var last: (time: TimeInterval, side: MotionSample.Side)?

    public init() {}

    public mutating func check(_ s: MotionSample) -> Verdict {
        guard s.timestamp.isFinite, s.rotationRate.isFinite, s.gravity.isFinite else { return .drop(.notFinite) }
        guard s.rotationRate.length <= Self.maxRotationRate else { return .drop(.outOfRange) }
        guard (0.5...1.5).contains(s.gravity.length) else { return .drop(.badGravity) }
        guard let previous = last else {
            last = (s.timestamp, s.side)
            return .restart
        }
        let dt = s.timestamp - previous.time
        // A small step back is a duplicate. A large one means the sensor clock was restarted.
        if dt <= 0, dt > -1 { return .drop(.outOfOrder) }
        last = (s.timestamp, s.side)
        return dt < 0 || dt > Self.maxGap || s.side != previous.side ? .restart : .accept
    }

    public mutating func reset() { last = nil }
}

/// Resolves sensor rotation into pitch, yaw and roll using gravity, so that a tilted
/// earbud or a rider leaning forward does not turn a head shake into a nod.
public enum AxisProjector {
    public static func project(_ s: MotionSample) -> HeadMotion {
        let up = (s.gravity * -1).normalized ?? Vector3(0, 0, 1)
        let ear = Vector3(1, 0, 0)
        let lateral = (ear - up * ear.dot(up)).normalized ?? ear
        let forward = up.cross(lateral)
        let toDegrees = 180 / Double.pi
        return HeadMotion(
            timestamp: s.timestamp,
            pitchRate: s.rotationRate.dot(lateral) * toDegrees,
            yawRate: s.rotationRate.dot(up) * toDegrees,
            rollRate: s.rotationRate.dot(forward) * toDegrees,
            pitch: atan2(-s.gravity.y, -s.gravity.z) * toDegrees
        )
    }
}

/// Two cascaded one-pole low-pass stages. The coefficient is recomputed from the real
/// interval because headphone samples arrive over Bluetooth with uneven spacing.
public struct LowPassFilter: Sendable {
    public let cutoff: Double
    private var stage1: Double?
    private var stage2 = 0.0

    public init(cutoff: Double) { self.cutoff = cutoff }

    public mutating func apply(_ value: Double, dt: TimeInterval) -> Double {
        guard let previous = stage1 else {
            stage1 = value
            stage2 = value
            return value
        }
        let rc = 1 / (2 * Double.pi * cutoff)
        let alpha = dt / (rc + dt)
        let first = previous + alpha * (value - previous)
        stage1 = first
        stage2 += alpha * (first - stage2)
        return stage2
    }

    public mutating func reset() { stage1 = nil; stage2 = 0 }
}

/// Estimates vibration from the third difference of the raw signal. Deliberate head
/// movement is slow relative to the sample rate and nearly cancels out; engine buzz and
/// wind do not.
public struct VibrationEstimator: Sendable {
    private var history: [Double] = []
    private var variance = 0.0
    static let timeConstant = 1.0

    public init() {}

    /// Standard deviation in the units of the input.
    public var level: Double { variance.squareRoot() }

    public mutating func add(_ value: Double, dt: TimeInterval) {
        defer {
            history.append(value)
            if history.count > 3 { history.removeFirst() }
        }
        guard history.count == 3 else { return }
        let d = value - 3 * history[2] + 3 * history[1] - history[0]
        let k = dt / (Self.timeConstant + dt)
        // For white noise the third difference has twenty times the variance.
        variance += k * (d * d / 20 - variance)
    }

    public mutating func reset() { self = VibrationEstimator() }
}

/// The full chain from a raw sample to clean head motion.
public struct MotionPipeline: Sendable {
    public struct Output: Equatable, Sendable {
        public var motion: HeadMotion
        public var dt: TimeInterval
        /// Vibration in degrees per second.
        public var vibration: Double
        /// True when this sample starts a new stream and earlier history is void.
        public var restarted: Bool
    }

    public private(set) var droppedSamples = 0

    private var validator = SampleValidator()
    private var pitch = LowPassFilter(cutoff: 6)
    private var yaw = LowPassFilter(cutoff: 6)
    private var roll = LowPassFilter(cutoff: 6)
    private var pitchVibration = VibrationEstimator()
    private var yawVibration = VibrationEstimator()
    private var lastTime: TimeInterval?

    public init() {}

    public mutating func process(_ sample: MotionSample) -> Output? {
        let restarted: Bool
        switch validator.check(sample) {
        case .drop:
            droppedSamples += 1
            return nil
        case .restart:
            resetFilters()
            restarted = true
        case .accept:
            restarted = false
        }
        let dt = lastTime.map { sample.timestamp - $0 } ?? 0
        lastTime = sample.timestamp

        var motion = AxisProjector.project(sample)
        pitchVibration.add(motion.pitchRate, dt: dt)
        yawVibration.add(motion.yawRate, dt: dt)
        motion.pitchRate = pitch.apply(motion.pitchRate, dt: dt)
        motion.yawRate = yaw.apply(motion.yawRate, dt: dt)
        motion.rollRate = roll.apply(motion.rollRate, dt: dt)
        return Output(
            motion: motion, dt: dt,
            vibration: max(pitchVibration.level, yawVibration.level),
            restarted: restarted
        )
    }

    public mutating func reset() {
        validator.reset()
        resetFilters()
    }

    private mutating func resetFilters() {
        pitch.reset(); yaw.reset(); roll.reset()
        pitchVibration.reset(); yawVibration.reset()
        lastTime = nil
    }
}
