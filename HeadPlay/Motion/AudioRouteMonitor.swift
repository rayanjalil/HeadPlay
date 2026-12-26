import AVFAudio
import Foundation
import HeadPlayCore
import Observation

/// Reports which headphones audio is going to. HeadPlay never plays sound or activates an
/// audio session, so it cannot interrupt the music.
@MainActor @Observable
final class AudioRouteMonitor {
    private(set) var output: AudioOutput?
    @ObservationIgnored var onChange: ((AudioOutput?) -> Void)?

    init() {
        refresh()
        // Lives as long as the app, so the observer is never removed.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let current = AVAudioSession.sharedInstance().currentRoute.outputs.first.map {
            AudioOutput(name: $0.portName, kind: Self.kind(of: $0.portType))
        }
        guard current != output else { return }
        output = current
        onChange?(current)
    }

    private static func kind(of port: AVAudioSession.Port) -> AudioOutput.Kind {
        switch port {
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: .bluetooth
        case .headphones: .wired
        case .builtInSpeaker, .builtInReceiver: .builtIn
        default: .other
        }
    }
}
