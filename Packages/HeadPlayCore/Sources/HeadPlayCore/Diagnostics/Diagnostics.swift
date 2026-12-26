import Foundation

public struct LogEntry: Equatable, Sendable, Identifiable {
    public enum Category: String, Sendable { case motion, gesture, spotify, app, ride }
    public var id: Int
    public var date: Date
    public var category: Category
    public var message: String
    public var isError: Bool
}

/// A bounded in-memory log. Nothing leaves the phone unless the user shares it.
public struct DiagnosticsLog: Sendable {
    public private(set) var entries: [LogEntry] = []
    private let capacity: Int
    private var nextID = 0

    public init(capacity: Int = 200) { self.capacity = capacity }

    public mutating func add(_ category: LogEntry.Category, _ message: String, isError: Bool = false, at date: Date = Date()) {
        entries.append(LogEntry(id: nextID, date: date, category: category, message: message, isError: isError))
        nextID += 1
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
    }

    public var text: String {
        entries.map { "\($0.date.formatted(.iso8601)) [\($0.category.rawValue)]\($0.isError ? " ERROR" : "") \($0.message)" }
            .joined(separator: "\n")
    }
}

/// What really happened while the app was off screen, measured rather than assumed.
public struct BackgroundReport: Equatable, Codable, Sendable {
    public var startedAt: Date
    public var duration: TimeInterval
    public var samples: Int
    /// Longest stretch with no motion reading.
    public var longestGap: TimeInterval
    public var gestures: Int
    public var commandsSucceeded: Int
    public var commandsFailed: Int
    public var rideWasActive: Bool
    public var screenLocked: Bool

    public enum Verdict: Equatable, Sendable { case tooShort, continuous, patchy, stopped }

    public var verdict: Verdict {
        if duration < 30 { return .tooShort }
        if samples == 0 || longestGap > duration * 0.5 { return .stopped }
        return longestGap <= 3 ? .continuous : .patchy
    }
}

public struct BackgroundMonitor: Sendable {
    private var current: BackgroundReport?
    private var lastSample: Date?

    public init() {}

    public var isActive: Bool { current != nil }

    public mutating func enterBackground(at now: Date, rideActive: Bool) {
        guard current == nil else { return }
        current = BackgroundReport(
            startedAt: now, duration: 0, samples: 0, longestGap: 0, gestures: 0,
            commandsSucceeded: 0, commandsFailed: 0, rideWasActive: rideActive, screenLocked: false)
        lastSample = now
    }

    public mutating func recordSample(at now: Date) {
        guard current != nil else { return }
        current?.samples += 1
        closeGap(at: now)
        lastSample = now
    }

    public mutating func recordGesture() { current?.gestures += 1 }
    public mutating func recordCommand(succeeded: Bool) {
        if succeeded { current?.commandsSucceeded += 1 } else { current?.commandsFailed += 1 }
    }
    public mutating func recordLock() { current?.screenLocked = true }

    public mutating func enterForeground(at now: Date) -> BackgroundReport? {
        closeGap(at: now)
        defer { current = nil; lastSample = nil }
        guard var report = current else { return nil }
        report.duration = now.timeIntervalSince(report.startedAt)
        return report
    }

    private mutating func closeGap(at now: Date) {
        guard let last = lastSample, let report = current else { return }
        current?.longestGap = max(report.longestGap, now.timeIntervalSince(last))
    }
}
