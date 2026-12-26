import Foundation
import HeadPlayCore
import Observation
import UIKit

/// Connects the parts: a recognized gesture becomes a Spotify command, and each piece is
/// told when the app comes and goes.
@MainActor @Observable
final class AppModel {
    let route: AudioRouteMonitor
    let engine: MotionEngine
    let spotify: SpotifyController
    let ride: RideController

    private(set) var log = DiagnosticsLog()
    private(set) var lastBackgroundReport: BackgroundReport?

    var settings: GestureSettings { didSet { settingsChanged() } }
    private(set) var profile: CalibrationProfile?
    /// The main switch: whether gestures control music.
    var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: Key.isOn)
            engine.setDemand(.gestures, isOn)
            note(.app, isOn ? "Gestures on" : "Gestures off")
        }
    }
    var hasOnboarded: Bool { didSet { defaults.set(hasOnboarded, forKey: Key.hasOnboarded) } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var background = BackgroundMonitor()

    private enum Key {
        static let settings = "gestureSettings", profile = "calibration", isOn = "isOn"
        static let hasOnboarded = "hasOnboarded", report = "backgroundReport"
    }

    init(source: any MotionSource, configuration: SpotifyConfiguration?, defaults: UserDefaults = .standard) {
        func saved<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        let settings = saved(GestureSettings.self, Key.settings) ?? GestureSettings()
        let profile = saved(CalibrationProfile.self, Key.profile)
        self.defaults = defaults
        self.settings = settings
        self.profile = profile
        isOn = defaults.bool(forKey: Key.isOn)
        hasOnboarded = defaults.bool(forKey: Key.hasOnboarded)
        lastBackgroundReport = saved(BackgroundReport.self, Key.report)
        route = AudioRouteMonitor()
        engine = MotionEngine(source: source, route: route, settings: settings, profile: profile)
        spotify = SpotifyController(configuration: configuration)
        ride = RideController(defaults: defaults)
        wire()
    }

    static func live() -> AppModel {
        let id = Bundle.main.object(forInfoDictionaryKey: "SpotifyClientID") as? String
        let configuration = SpotifyConfiguration(clientID: id, redirectURI: SpotifyController.redirectURI)
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "simulateMotion") {
            return AppModel(source: SimulatedMotionSource(), configuration: configuration)
        }
        #endif
        return AppModel(source: HeadphoneMotionSource(), configuration: configuration)
    }

    private func wire() {
        route.onChange = { [weak self] output in
            self?.note(.motion, "Audio output: \(output?.name ?? "none")")
            self?.engine.routeChanged()
        }
        engine.onLog = { [weak self] in self?.note(.motion, $0, isError: $1) }
        engine.onSample = { [weak self] in
            if self?.background.isActive == true { self?.background.recordSample(at: Date()) }
        }
        engine.onGesture = { [weak self] gesture in self?.act(on: gesture) }
        spotify.onLog = { [weak self] in self?.note(.spotify, $0, isError: $1) }
        ride.onLog = { [weak self] in self?.note(.ride, $0, isError: $1) }
        // Data protection engages when a phone with a passcode locks.
        NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.background.recordLock() }
        }
    }

    // MARK: Gestures

    private func act(on gesture: HeadGesture) {
        background.recordGesture()
        ride.countGesture()
        let action = settings[gesture].action
        Task {
            let succeeded = await spotify.perform(action)
            background.recordCommand(succeeded: succeeded)
        }
    }

    func saveCalibration(_ new: CalibrationProfile) {
        profile = new
        store(new, Key.profile)
        // Learning the shake is what makes it reliable enough to switch on.
        settings.shake.isEnabled = new.shakeAngle != nil
        engine.configure(settings: settings, profile: new)
        note(.gesture, "Calibration saved: \(Int(new.nodAngle))° nod, \(new.quality.rawValue)")
    }

    func clearCalibration() {
        profile = nil
        defaults.removeObject(forKey: Key.profile)
        engine.configure(settings: settings, profile: nil)
        note(.gesture, "Calibration removed")
    }

    private func settingsChanged() {
        store(settings, Key.settings)
        engine.configure(settings: settings, profile: profile)
    }

    // MARK: Ride

    /// A ride exists to be controlled by gestures, so starting one switches them on.
    func startRide() {
        if !isOn { isOn = true }
        ride.start()
    }

    // MARK: Lifecycle

    func becameActive() async {
        engine.publishesReadings = true
        route.refresh()
        // Not in init: the sensor is only started once the app is on screen.
        engine.setDemand(.gestures, isOn)
        engine.refreshStatus()
        if let report = background.enterForeground(at: Date()) {
            lastBackgroundReport = report
            store(report, Key.report)
            note(.app, "Back on screen after \(Int(report.duration)) s: \(report.samples) readings, longest gap \(Int(report.longestGap)) s")
        }
        await spotify.becameActive()
    }

    func enteredBackground() {
        engine.publishesReadings = false
        if engine.isListening { background.enterBackground(at: Date(), rideActive: ride.isRiding) }
        spotify.enteredBackground()
        note(.app, ride.isRiding ? "Left the screen during a ride" : "Left the screen; iOS will suspend HeadPlay")
    }

    func note(_ category: LogEntry.Category, _ message: String, isError: Bool = false) {
        log.add(category, message, isError: isError)
    }

    private func store(_ value: some Encodable, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
