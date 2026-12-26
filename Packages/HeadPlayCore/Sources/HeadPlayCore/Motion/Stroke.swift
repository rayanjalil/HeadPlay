import Foundation

/// One continuous rotation in a single direction: the "down" of a nod, or the "left" of a shake.
public struct Stroke: Equatable, Sendable {
    public var start: TimeInterval
    public var end: TimeInterval
    /// +1 or -1.
    public var direction: Int
    /// Degrees per second, always positive.
    public var peakRate: Double
    /// Degrees travelled, always positive.
    public var angle: Double
    /// Degrees travelled about the other two axes over the same time.
    public var offAxisAngle: Double

    public var duration: TimeInterval { end - start }
}

/// Splits a rotation-rate signal into strokes, with hysteresis so noise around the
/// threshold cannot chop one movement into several.
public struct StrokeDetector: Sendable {
    private var current: Stroke?

    public init() {}

    public var isMoving: Bool { current != nil }
    public var currentStart: TimeInterval? { current?.start }

    /// Returns a stroke when one finishes.
    public mutating func add(
        rate: Double, offAxisRate: Double, time: TimeInterval, dt: TimeInterval, enter: Double
    ) -> Stroke? {
        let exit = enter * 0.6
        let direction = rate >= 0 ? 1 : -1
        let speed = abs(rate)

        if var stroke = current {
            if stroke.direction == direction, speed >= exit {
                stroke.end = time
                stroke.peakRate = max(stroke.peakRate, speed)
                stroke.angle += speed * dt
                stroke.offAxisAngle += offAxisRate * dt
                current = stroke
                return nil
            }
            current = speed >= enter ? begin(speed, offAxisRate, direction, time, dt) : nil
            return stroke
        }
        if speed >= enter { current = begin(speed, offAxisRate, direction, time, dt) }
        return nil
    }

    public mutating func reset() { current = nil }

    private func begin(
        _ speed: Double, _ offAxis: Double, _ direction: Int, _ time: TimeInterval, _ dt: TimeInterval
    ) -> Stroke {
        Stroke(start: time - dt, end: time, direction: direction, peakRate: speed,
               angle: speed * dt, offAxisAngle: offAxis * dt)
    }
}
