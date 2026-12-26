import Foundation

public struct LocationFix: Equatable, Sendable {
    public var date: Date
    public var latitude: Double
    public var longitude: Double
    /// Metres. Negative means invalid.
    public var accuracy: Double
    /// Metres per second. Negative means unknown.
    public var speed: Double

    public init(date: Date, latitude: Double, longitude: Double, accuracy: Double, speed: Double) {
        self.date = date
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.speed = speed
    }

    func distance(to o: LocationFix) -> Double {
        let r = Double.pi / 180
        let dLat = (o.latitude - latitude) * r, dLon = (o.longitude - longitude) * r
        let h = pow(sin(dLat / 2), 2) + cos(latitude * r) * cos(o.latitude * r) * pow(sin(dLon / 2), 2)
        return 2 * 6_371_000 * asin(min(1, h.squareRoot()))
    }
}

/// A finished ride. Totals only; the route itself is never stored.
public struct RideSummary: Equatable, Codable, Sendable, Identifiable {
    public var id: UUID
    public var startedAt: Date
    public var duration: TimeInterval
    public var distance: Double
    public var topSpeed: Double
    public var gestures: Int
}

public struct RideRecorder: Sendable {
    static let maxAccuracy = 50.0
    /// Movement below this is GPS wander while stopped at a light.
    static let minStep = 8.0
    static let maxSpeed = 90.0

    public let startedAt: Date
    public private(set) var distance = 0.0
    public private(set) var topSpeed = 0.0
    public private(set) var currentSpeed: Double?
    public var gestures = 0
    /// Where distance was last counted from.
    private var anchor: LocationFix?
    private var latest: LocationFix?

    public init(startedAt: Date) { self.startedAt = startedAt }

    public mutating func add(_ fix: LocationFix) {
        guard (0...Self.maxAccuracy).contains(fix.accuracy), fix.date >= startedAt else { return }
        // A jump no vehicle could make is a bad fix.
        if let latest {
            let elapsed = fix.date.timeIntervalSince(latest.date)
            guard elapsed > 0, latest.distance(to: fix) / elapsed <= Self.maxSpeed else { return }
        }
        latest = fix
        if (0...Self.maxSpeed).contains(fix.speed) {
            currentSpeed = fix.speed
            topSpeed = max(topSpeed, fix.speed)
        }
        guard let from = anchor else { anchor = fix; return }
        let step = from.distance(to: fix)
        guard step >= Self.minStep else { return }
        distance += step
        anchor = fix
    }

    public func finish(at now: Date) -> RideSummary {
        RideSummary(id: UUID(), startedAt: startedAt, duration: max(0, now.timeIntervalSince(startedAt)),
                    distance: distance, topSpeed: topSpeed, gestures: gestures)
    }
}
