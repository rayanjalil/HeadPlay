import Foundation

/// A short capture of raw sensor readings, for tuning the recognizer against real movement.
public struct MotionRecording: Equatable, Sendable {
    /// Two minutes at the 25 Hz headphones typically deliver.
    public static let maxSamples = 3000
    static let header = "timestamp,rate_x,rate_y,rate_z,gravity_x,gravity_y,gravity_z,side"

    public private(set) var samples: [MotionSample] = []

    public init() {}

    public var isFull: Bool { samples.count >= Self.maxSamples }

    public mutating func append(_ sample: MotionSample) {
        if !isFull { samples.append(sample) }
    }

    public var csv: String {
        ([Self.header] + samples.map { s in
            let n = [s.timestamp, s.rotationRate.x, s.rotationRate.y, s.rotationRate.z,
                     s.gravity.x, s.gravity.y, s.gravity.z]
            return n.map { "\($0)" }.joined(separator: ",") + "," + s.side.rawValue
        }).joined(separator: "\n")
    }

    public init?(csv: String) {
        let lines = csv.split(whereSeparator: \.isNewline)
        guard lines.first.map(String.init) == Self.header else { return nil }
        for line in lines.dropFirst() {
            let f = line.split(separator: ",").map(String.init)
            let n = f.prefix(7).compactMap(Double.init)
            guard f.count == 8, n.count == 7, let side = MotionSample.Side(rawValue: f[7]) else { return nil }
            append(MotionSample(
                timestamp: n[0], rotationRate: Vector3(n[1], n[2], n[3]),
                gravity: Vector3(n[4], n[5], n[6]), side: side))
        }
    }
}
