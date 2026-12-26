import Foundation

/// Guides the user through holding still, nodding and optionally shaking, and measures each.
public struct CalibrationSession: Sendable {
    public enum Phase: Equatable, Sendable { case still, nods, shakes, finished }

    public enum Failure: Error, Equatable, Sendable {
        /// Some nods started downward and some upward.
        case mixedDirections
        /// Sizes varied too much to learn from.
        case inconsistent

        public var explanation: String {
            switch self {
            case .mixedDirections: "Some nods went down first and others went up first. Start every nod by dipping your chin."
            case .inconsistent: "The nods were very different sizes. Repeat the same movement each time."
            }
        }
    }

    public static let nodTarget = 5
    public static let shakeTarget = 3
    static let stillDuration: TimeInterval = 2.5
    static let stillRate = 10.0
    static let quietBefore: TimeInterval = 0.25

    public private(set) var phase = Phase.still
    /// 0...1 while holding still.
    public private(set) var stillProgress = 0.0
    public var nodCount: Int { nods.count }
    public var shakeCount: Int { shakes.count }

    private struct Observation: Sendable { var angle, peak, duration: Double; var direction: Int }

    private var pipeline = MotionPipeline()
    private var pitch = StrokeDetector()
    private var yaw = StrokeDetector()
    private var stillSince: TimeInterval?
    private var restingVibration = 0.0
    private var firstPitch: Stroke?
    private var lastPitchEnd = -Double.infinity
    private var yawRun: [Stroke] = []
    private var lastYawEnd = -Double.infinity
    private var nods: [Observation] = []
    private var shakes: [Observation] = []

    public init() {}

    public mutating func ingest(_ sample: MotionSample) {
        guard let out = pipeline.process(sample) else { return }
        if out.restarted {
            pitch.reset(); yaw.reset()
            stillSince = nil; firstPitch = nil; yawRun = []
            lastPitchEnd = -.infinity; lastYawEnd = -.infinity
        }
        let m = out.motion
        switch phase {
        case .still: trackStillness(m, vibration: out.vibration)
        case .nods: trackNod(m, dt: out.dt)
        case .shakes: trackShake(m, dt: out.dt)
        case .finished: break
        }
    }

    /// Shake calibration is optional; skipping leaves the gesture off.
    public mutating func skipShakes() {
        guard phase == .shakes else { return }
        shakes = []
        phase = .finished
    }

    public func result(now: Date = Date()) -> Result<CalibrationProfile, Failure>? {
        guard phase == .finished else { return nil }
        let down = nods.filter { $0.direction < 0 }.count
        let majority = max(down, nods.count - down)
        guard Double(majority) >= Double(nods.count) * 0.8 else { return .failure(.mixedDirections) }
        let direction = down == majority ? -1 : 1
        let kept = nods.filter { $0.direction == direction }

        let angle = median(kept.map(\.angle))
        // Spread relative to size, using the median so one odd nod does not spoil the set.
        let spread = median(kept.map { abs($0.angle - angle) }) / angle
        guard spread < 0.45 else { return .failure(.inconsistent) }

        return .success(CalibrationProfile(
            nodAngle: angle,
            nodPeakRate: median(kept.map(\.peak)),
            nodDuration: median(kept.map(\.duration)),
            nodDirection: direction,
            shakeAngle: shakes.isEmpty ? nil : median(shakes.map(\.angle)),
            shakePeakRate: shakes.isEmpty ? nil : median(shakes.map(\.peak)),
            restingVibration: restingVibration,
            quality: spread < 0.2 && majority == nods.count ? .good : .fair,
            createdAt: now))
    }

    private mutating func trackStillness(_ m: HeadMotion, vibration: Double) {
        let rate = max(abs(m.pitchRate), abs(m.yawRate), abs(m.rollRate))
        guard rate < Self.stillRate else {
            stillSince = nil
            stillProgress = 0
            return
        }
        let since = stillSince ?? m.timestamp
        stillSince = since
        stillProgress = min((m.timestamp - since) / Self.stillDuration, 1)
        if stillProgress >= 1 {
            restingVibration = vibration
            phase = .nods
        }
    }

    private mutating func trackNod(_ m: HeadMotion, dt: TimeInterval) {
        guard let stroke = pitch.add(
            rate: m.pitchRate, offAxisRate: hypot(m.yawRate, m.rollRate), time: m.timestamp, dt: dt, enter: 15),
            stroke.angle >= GestureRecognizer.minStrokeAngle
        else { return }
        defer { lastPitchEnd = stroke.end }

        if let out = firstPitch {
            firstPitch = nil
            let travelled = out.angle + stroke.angle
            let purity = travelled / (travelled + out.offAxisAngle + stroke.offAxisAngle)
            if out.direction != stroke.direction, stroke.start - out.end <= 0.3,
               out.angle >= 6, out.angle <= GestureRecognizer.maxNodAngle,
               (0.45...2.2).contains(stroke.angle / out.angle), purity >= 0.55 {
                nods.append(Observation(
                    angle: out.angle, peak: max(out.peakRate, stroke.peakRate),
                    duration: stroke.end - out.start, direction: out.direction))
                if nods.count == Self.nodTarget { phase = .shakes }
                return
            }
        }
        // A nod begins from a settled head, so the tail of the last one is never paired.
        if stroke.start - lastPitchEnd >= Self.quietBefore { firstPitch = stroke }
    }

    private mutating func trackShake(_ m: HeadMotion, dt: TimeInterval) {
        let finished = yaw.add(
            rate: m.yawRate, offAxisRate: hypot(m.pitchRate, m.rollRate), time: m.timestamp, dt: dt, enter: 15)
        if let stroke = finished, stroke.angle >= GestureRecognizer.minStrokeAngle {
            if let last = yawRun.last {
                if last.direction == stroke.direction || stroke.start - last.end > 0.3 { yawRun = [] }
            }
            yawRun.append(stroke)
            lastYawEnd = stroke.end
        }
        // Count once the head settles so a long shake is one observation.
        guard !yaw.isMoving, m.timestamp - lastYawEnd > 0.35, !yawRun.isEmpty else { return }
        defer { yawRun = [] }
        guard yawRun.count >= 3 else { return }
        let inner = yawRun.dropFirst().dropLast()
        shakes.append(Observation(
            angle: median(inner.map(\.angle)), peak: yawRun.map(\.peakRate).max() ?? 0,
            duration: yawRun[yawRun.count - 1].end - yawRun[0].start, direction: yawRun[0].direction))
        if shakes.count == Self.shakeTarget { phase = .finished }
    }
}

func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let s = values.sorted()
    let mid = s.count / 2
    return s.count.isMultiple(of: 2) ? (s[mid - 1] + s[mid]) / 2 : s[mid]
}
