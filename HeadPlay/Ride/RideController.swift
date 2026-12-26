import CoreLocation
import Foundation
import HeadPlayCore
import Observation

/// Records a ride the user starts and ends. Because the ride needs live location, iOS keeps
/// HeadPlay running with the phone locked for exactly as long as the ride lasts, showing its
/// location indicator throughout. Without a ride, iOS suspends the app when it leaves the screen.
@MainActor @Observable
final class RideController: NSObject {
    private(set) var current: RideRecorder?
    private(set) var history: [RideSummary] = []
    private(set) var problem: String?

    var isRiding: Bool { current != nil }

    @ObservationIgnored var onLog: ((String, Bool) -> Void)?
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var wantsRide = false
    private static let historyKey = "rideHistory"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        super.init()
        if let data = defaults.data(forKey: Self.historyKey),
           let saved = try? JSONDecoder().decode([RideSummary].self, from: data) { history = saved }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .otherNavigation
        // Waiting at a light must not end the session.
        manager.pausesLocationUpdatesAutomatically = false
    }

    /// Must be called while the app is on screen; iOS does not let rides start in the background.
    func start() {
        guard !isRiding else { return }
        problem = nil
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: begin()
        case .notDetermined:
            wantsRide = true
            manager.requestWhenInUseAuthorization()
        default: problem = "Rides need location access. Allow it in Settings, under HeadPlay, Location."
        }
    }

    func end() {
        guard let ride = current else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        current = nil
        let summary = ride.finish(at: Date())
        history.insert(summary, at: 0)
        history = Array(history.prefix(50))
        save()
        onLog?("Ride ended after \(Int(summary.duration)) s", false)
    }

    func delete(_ summary: RideSummary) {
        history.removeAll { $0.id == summary.id }
        save()
    }

    func countGesture() { current?.gestures += 1 }

    private func begin() {
        current = RideRecorder(startedAt: Date())
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        onLog?("Ride started", false)
    }

    private func save() { defaults.set(try? JSONEncoder().encode(history), forKey: Self.historyKey) }

    private func authorizationChanged() {
        let status = manager.authorizationStatus
        let allowed = status == .authorizedWhenInUse || status == .authorizedAlways
        if wantsRide, status != .notDetermined {
            wantsRide = false
            start()
        } else if isRiding, !allowed {
            end()
            problem = "The ride ended because location access was turned off."
        }
    }

    private func received(_ fixes: [LocationFix]) {
        let next = manager.accuracyAuthorization == .reducedAccuracy
            ? "Precise Location is off, so distance and speed cannot be measured. Turn it on in Settings, under HeadPlay, Location." : nil
        if next != problem { problem = next }
        fixes.forEach { current?.add($0) }
    }

    private func failed(_ message: String) {
        problem = message
        onLog?("Location: \(message)", true)
    }
}

extension RideController: CLLocationManagerDelegate {
    // Core Location calls back on the thread that created the manager, which is the main one.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { authorizationChanged() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.map {
            LocationFix(date: $0.timestamp, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                        accuracy: $0.horizontalAccuracy, speed: $0.speed)
        }
        MainActor.assumeIsolated { received(fixes) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // "Unknown" only means no fix yet; Core Location keeps trying.
        guard (error as? CLError)?.code != .locationUnknown else { return }
        let message = error.localizedDescription
        MainActor.assumeIsolated { failed(message) }
    }
}
