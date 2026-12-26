import Foundation

public struct RecognizedGesture: Equatable, Sendable {
    public var gesture: HeadGesture
    /// 0...1
    public var confidence: Double
    /// Sensor time at which the gesture was confirmed.
    public var timestamp: TimeInterval
    /// Sensor times at which the movement itself began and ended.
    public var startedAt: TimeInterval
    public var endedAt: TimeInterval
}

public enum RejectionReason: String, Equatable, Sendable, Codable {
    case tooSmall, tooSlow, tooLarge, unevenReturn, offAxis, wrongTiming
    case partOfOtherMovement, lowConfidence, repetitive, disabled

    public var explanation: String {
        switch self {
        case .tooSmall: "Movement too small"
        case .tooSlow: "Movement too gentle"
        case .tooLarge: "Movement too large"
        case .unevenReturn: "Head did not return to where it started"
        case .offAxis: "Head turned or tilted at the same time"
        case .wrongTiming: "Too quick or too drawn out"
        case .partOfOtherMovement: "Part of a longer movement"
        case .lowConfidence: "Not confident enough"
        case .repetitive: "Repeated bobbing"
        case .disabled: "Gesture is turned off"
        }
    }
}

public enum RecognizerEvent: Equatable, Sendable {
    case recognized(RecognizedGesture)
    case rejected(HeadGesture, RejectionReason, confidence: Double)
}

/// Turns head motion into gestures.
///
/// A nod is a *shape*, not a threshold crossing: one stroke, an immediate return of similar
/// size, mostly about the ear-to-ear axis, starting from a settled head and followed by
/// stillness. Each property is scored and the scores are combined into a confidence.
///
/// Confirmation waits for a short settling window after the movement. That is what separates
/// one nod from two, and a deliberate nod from bobbing along to the music.
public struct GestureRecognizer: Sendable {
    // Stroke detection
    static let enterRate = 15.0
    static let minStrokeAngle = 3.0
    // Shape
    static let maxReversalGap = 0.22
    static let maxNodAngle = 55.0
    static let nodDuration = 0.18...1.3
    static let shakeDuration = 0.35...2.0
    static let minPurity = 0.6
    // Confirmation
    static let doubleNodWindow = 0.55
    static let settleWindow = 0.35
    static let rearmQuiet = 0.25
    static let repetitiveQuiet = 1.0

    public var settings: GestureSettings { didSet { retune() } }
    public var profile: CalibrationProfile? { didSet { retune() } }
    public private(set) var tuning: RecognizerTuning

    private struct Nod {
        var start: TimeInterval
        var end: TimeInterval
        var confidence: Double
    }

    private var pitch = StrokeDetector()
    private var yaw = StrokeDetector()
    private var pitchStrokes: [Stroke] = []
    private var yawStrokes: [Stroke] = []
    private var pending: [Nod] = []
    private var lastMovement: TimeInterval = -.infinity
    private var cooldownEnds: TimeInterval = -.infinity
    /// While set, nothing is recognized until the head has been still for this long.
    private var requiredQuiet: TimeInterval?

    public init(settings: GestureSettings = GestureSettings(), profile: CalibrationProfile? = nil) {
        self.settings = settings
        self.profile = profile
        tuning = RecognizerTuning(sensitivity: settings.sensitivity, profile: profile)
    }

    private mutating func retune() {
        tuning = RecognizerTuning(sensitivity: settings.sensitivity, profile: profile)
    }

    /// Forgets movement in progress. Cooldown survives, so a dropout cannot cause a double skip.
    public mutating func reset() {
        pitch.reset(); yaw.reset()
        pitchStrokes = []; yawStrokes = []; pending = []
        lastMovement = -.infinity
    }

    public mutating func process(_ input: MotionPipeline.Output) -> [RecognizerEvent] {
        let m = input.motion
        if input.restarted {
            reset()
            // A sensor clock that went backwards would otherwise leave cooldown stuck in the future.
            if cooldownEnds - m.timestamp > GestureSettings.cooldownRange.upperBound { cooldownEnds = -.infinity }
        }

        let enter = Self.enterRate + 2 * input.vibration
        let pitchStroke = pitch.add(
            rate: m.pitchRate, offAxisRate: hypot(m.yawRate, m.rollRate),
            time: m.timestamp, dt: input.dt, enter: enter)
        let yawStroke = yaw.add(
            rate: m.yawRate, offAxisRate: hypot(m.pitchRate, m.rollRate),
            time: m.timestamp, dt: input.dt, enter: enter)
        if pitch.isMoving || yaw.isMoving { lastMovement = m.timestamp }

        if let quiet = requiredQuiet {
            guard m.timestamp - lastMovement >= quiet, m.timestamp >= cooldownEnds else { return [] }
            requiredQuiet = nil
            pitchStrokes = []; yawStrokes = []
        }

        var events: [RecognizerEvent] = []
        if let stroke = pitchStroke, stroke.angle >= Self.minStrokeAngle {
            pitchStrokes.append(stroke)
            if pitchStrokes.count > 6 { pitchStrokes.removeFirst() }
            events += evaluateNod(vibration: input.vibration)
        }
        if let stroke = yawStroke, stroke.angle >= Self.minStrokeAngle {
            yawStrokes.append(stroke)
            if yawStrokes.count > 6 { yawStrokes.removeFirst() }
            events += evaluateShake(vibration: input.vibration, now: m.timestamp)
        }
        events += confirmPendingNods(now: m.timestamp)
        return events
    }

    // MARK: Nod

    private mutating func evaluateNod(vibration: Double) -> [RecognizerEvent] {
        guard pitchStrokes.count >= 2 else { return [] }
        let out = pitchStrokes[pitchStrokes.count - 2]
        let back = pitchStrokes[pitchStrokes.count - 1]
        guard out.direction != back.direction, back.start - out.end <= Self.maxReversalGap else { return [] }
        if let expected = tuning.nodDirection, out.direction != expected { return [] }
        // The return of one nod must not double as the start of the next.
        if let previous = pending.last, out.start < previous.end - 0.001 { return [] }

        let confidence = nodConfidence(out, back, vibration: vibration)
        func reject(_ reason: RejectionReason) -> [RecognizerEvent] { [.rejected(.nod, reason, confidence: confidence)] }

        let travelled = out.angle + back.angle
        guard out.angle >= tuning.minNodAngle else {
            // Small sways are constant; reporting each one would bury anything useful.
            return out.angle >= tuning.minNodAngle * 0.6 ? reject(.tooSmall) : []
        }
        guard max(out.angle, back.angle) <= Self.maxNodAngle else { return reject(.tooLarge) }
        guard max(out.peakRate, back.peakRate) >= tuning.minNodPeakRate else { return reject(.tooSlow) }
        guard Self.nodDuration.contains(back.end - out.start) else { return reject(.wrongTiming) }
        guard (0.45...1.9).contains(back.angle / out.angle) else { return reject(.unevenReturn) }
        guard travelled / (travelled + out.offAxisAngle + back.offAxisAngle) >= Self.minPurity else {
            return reject(.offAxis)
        }
        if pitchStrokes.count >= 3 {
            let before = pitchStrokes[pitchStrokes.count - 3]
            let isOwnNod = pending.last.map { abs($0.end - before.end) < 0.001 } ?? false
            if !isOwnNod, out.start - before.end < 0.35, before.angle > out.angle * 0.5 {
                pending = []
                return reject(.partOfOtherMovement)
            }
        }
        guard confidence >= tuning.minConfidence else { return reject(.lowConfidence) }

        pending.append(Nod(start: out.start, end: back.end, confidence: confidence))
        if pending.count > 2 {
            pending = []
            requiredQuiet = Self.repetitiveQuiet
            return reject(.repetitive)
        }
        return []
    }

    private func nodConfidence(_ out: Stroke, _ back: Stroke, vibration: Double) -> Double {
        let duration = back.end - out.start
        let travelled = out.angle + back.angle
        let timing: Double
        if let typical = tuning.typicalNodDuration, typical > 0 {
            timing = 1 - ramp(abs(log(duration / typical)), 0.35, 1.4)
        } else {
            timing = min(ramp(duration, 0.15, 0.3), 1 - ramp(duration, 0.95, 1.6))
        }
        return weightedGeometricMean([
            (0.45 + 0.55 * ramp(out.angle / tuning.minNodAngle, 0.9, 1.6), 2),
            (0.45 + 0.55 * ramp(max(out.peakRate, back.peakRate) / tuning.minNodPeakRate, 0.9, 1.7), 2),
            (1 - ramp(abs(log(back.angle / out.angle)), 0.15, 1), 1.5),
            (ramp(travelled / (travelled + out.offAxisAngle + back.offAxisAngle), 0.45, 0.8), 2),
            (timing, 1),
            (ramp(out.peakRate / max(vibration, 0.5), 2, 8), 1.5),
        ])
    }

    private mutating func confirmPendingNods(now: TimeInterval) -> [RecognizerEvent] {
        guard let last = pending.last else { return [] }
        let window = settings.doubleNod.isEnabled ? Self.doubleNodWindow : Self.settleWindow
        // Let a movement that started inside the window finish before deciding.
        let trailing = pitchStrokes.last.flatMap { $0.start >= last.end - 0.001 ? $0.end : nil }
        // Between the two strokes of a second nod the head is momentarily motionless.
        if !pitch.isMoving, let trailing, now - trailing <= Self.maxReversalGap { return [] }
        let stillMoving = pitch.currentStart.map {
            $0 - last.end <= window || $0 - (trailing ?? -.infinity) <= Self.maxReversalGap
        } ?? false
        guard now - last.end >= window, !stillMoving || now - last.end > window + 1 else { return [] }

        let nods = pending
        pending = []
        // More nodding followed that did not itself qualify, so this is bobbing or looking
        // around rather than a command. Missing a nod is cheaper than an unwanted skip.
        let carriedOn = pitchStrokes.contains { $0.start >= last.end - 0.001 && $0.angle >= tuning.minNodAngle * 0.6 }
        if stillMoving || carriedOn {
            requiredQuiet = Self.repetitiveQuiet
            return [.rejected(.nod, .repetitive, confidence: last.confidence)]
        }
        let isDouble = nods.count == 2 && settings.doubleNod.isEnabled
        // With double nod off, two quick nods still mean one skip, not two and not none.
        let gesture: HeadGesture = isDouble ? .doubleNod : .nod
        let confidence = nods.map(\.confidence).reduce(0, +) / Double(nods.count)
        return finish(gesture, confidence: confidence, movement: nods[0].start...last.end, now: now)
    }

    // MARK: Shake

    private mutating func evaluateShake(vibration: Double, now: TimeInterval) -> [RecognizerEvent] {
        guard settings.shake.isEnabled, yawStrokes.count >= 3 else { return [] }
        let strokes = Array(yawStrokes.suffix(3))
        // A shoulder check is out, hold, back: only two strokes. Requiring a third,
        // with no pause between them, is what keeps traffic checks from counting.
        for (a, b) in zip(strokes, strokes.dropFirst()) {
            guard a.direction != b.direction, b.start - a.end <= Self.maxReversalGap else { return [] }
        }
        let duration = strokes[2].end - strokes[0].start
        let smallest = strokes.map(\.angle).min() ?? 0
        let peak = strokes.map(\.peakRate).max() ?? 0
        let travelled = strokes.reduce(0) { $0 + $1.angle }
        let purity = travelled / (travelled + strokes.reduce(0) { $0 + $1.offAxisAngle })
        // End strokes start or finish at centre, so they cover about half the middle one.
        let size = strokes[1].angle

        let confidence = weightedGeometricMean([
            (0.45 + 0.55 * ramp(size / tuning.minShakeAngle, 0.9, 1.6), 2),
            (0.45 + 0.55 * ramp(peak / tuning.minShakePeakRate, 0.9, 1.7), 2),
            (ramp(smallest / size, 0.15, 0.4), 1.5),
            (ramp(purity, 0.45, 0.8), 2),
            (min(ramp(duration, 0.25, 0.5), 1 - ramp(duration, 1.5, 2.4)), 1),
            (ramp(peak / max(vibration, 0.5), 2, 8), 1.5),
        ])
        func reject(_ reason: RejectionReason) -> [RecognizerEvent] { [.rejected(.shake, reason, confidence: confidence)] }

        guard size >= tuning.minShakeAngle else {
            return size >= tuning.minShakeAngle * 0.6 ? reject(.tooSmall) : []
        }
        guard peak >= tuning.minShakePeakRate else { return reject(.tooSlow) }
        guard Self.shakeDuration.contains(duration) else { return reject(.wrongTiming) }
        guard purity >= Self.minPurity else { return reject(.offAxis) }
        guard confidence >= tuning.minConfidence else { return reject(.lowConfidence) }
        pending = []
        return finish(.shake, confidence: confidence, movement: strokes[0].start...strokes[2].end, now: now)
    }

    // MARK: Confirmation

    private mutating func finish(
        _ gesture: HeadGesture, confidence: Double, movement: ClosedRange<TimeInterval>, now: TimeInterval
    ) -> [RecognizerEvent] {
        pitchStrokes = []; yawStrokes = []
        guard settings[gesture].isEnabled else { return [.rejected(gesture, .disabled, confidence: confidence)] }
        cooldownEnds = now + settings.cooldown
        requiredQuiet = Self.rearmQuiet
        return [.recognized(RecognizedGesture(
            gesture: gesture, confidence: confidence, timestamp: now,
            startedAt: movement.lowerBound, endedAt: movement.upperBound))]
    }
}

/// 0 at or below `low`, 1 at or above `high`, smooth in between.
func ramp(_ x: Double, _ low: Double, _ high: Double) -> Double {
    let t = min(max((x - low) / (high - low), 0), 1)
    return t * t * (3 - 2 * t)
}

/// One failed property drags the whole score down, which an arithmetic mean would hide.
func weightedGeometricMean(_ parts: [(value: Double, weight: Double)]) -> Double {
    let total = parts.reduce(0) { $0 + $1.weight }
    return exp(parts.reduce(0) { $0 + $1.weight * log(max($1.value, 1e-6)) } / total)
}
