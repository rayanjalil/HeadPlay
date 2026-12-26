import Foundation

/// What this person's gestures look like through this pair of headphones.
public struct CalibrationProfile: Equatable, Codable, Sendable {
    public enum Quality: String, Codable, Sendable { case good, fair }

    public var nodAngle: Double
    public var nodPeakRate: Double
    public var nodDuration: Double
    /// Direction of the first stroke of a nod in sensor terms. Learned, not assumed.
    public var nodDirection: Int
    public var shakeAngle: Double?
    public var shakePeakRate: Double?
    public var restingVibration: Double
    public var quality: Quality
    public var createdAt: Date

    public init(
        nodAngle: Double, nodPeakRate: Double, nodDuration: Double, nodDirection: Int,
        shakeAngle: Double? = nil, shakePeakRate: Double? = nil,
        restingVibration: Double = 0, quality: Quality = .good, createdAt: Date = Date()
    ) {
        self.nodAngle = nodAngle
        self.nodPeakRate = nodPeakRate
        self.nodDuration = nodDuration
        self.nodDirection = nodDirection
        self.shakeAngle = shakeAngle
        self.shakePeakRate = shakePeakRate
        self.restingVibration = restingVibration
        self.quality = quality
        self.createdAt = createdAt
    }
}

/// Thresholds the recognizer works with, derived from sensitivity and calibration.
public struct RecognizerTuning: Equatable, Sendable {
    public var minNodAngle: Double
    public var minNodPeakRate: Double
    public var minShakeAngle: Double
    public var minShakePeakRate: Double
    public var minConfidence: Double
    public var typicalNodDuration: Double?
    /// nil accepts either direction, which is the case until calibration.
    public var nodDirection: Int?

    public init(sensitivity: Double, profile: CalibrationProfile?) {
        let s = min(max(sensitivity, 0), 1)
        func mix(_ strict: Double, _ loose: Double) -> Double { strict + (loose - strict) * s }

        minConfidence = mix(0.72, 0.45)
        if let p = profile {
            minNodAngle = min(max(p.nodAngle * mix(0.75, 0.4), 6), 25)
            minNodPeakRate = min(max(p.nodPeakRate * mix(0.65, 0.3), 25), 150)
        } else {
            minNodAngle = mix(16, 7)
            minNodPeakRate = mix(70, 30)
        }
        if let angle = profile?.shakeAngle, let peak = profile?.shakePeakRate {
            minShakeAngle = min(max(angle * mix(0.75, 0.4), 8), 35)
            minShakePeakRate = min(max(peak * mix(0.65, 0.3), 40), 200)
        } else {
            minShakeAngle = mix(24, 12)
            minShakePeakRate = mix(110, 55)
        }
        typicalNodDuration = profile?.nodDuration
        nodDirection = profile?.nodDirection
    }
}
