import HeadPlayCore

extension SensorStatus {
    var label: String {
        switch self {
        case .unavailable: "Not available"
        case .permissionNeeded: "Needs permission"
        case .permissionDenied: "Permission off"
        case .idle: "Off"
        case .noHeadphones: "No headphones"
        case .searching: "Checking"
        case .unsupportedHeadphones: "No readings"
        case .streaming: "Receiving"
        case .interrupted: "Interrupted"
        }
    }

    var tone: Tone {
        switch self {
        case .streaming: .good
        case .idle, .searching, .permissionNeeded: .off
        default: .caution
        }
    }

    /// What is happening and what to do about it.
    var explanation: String {
        switch self {
        case .unavailable: "This iPhone cannot read head movement from headphones."
        case .permissionNeeded: "HeadPlay needs Motion & Fitness access to read head movement."
        case .permissionDenied: "Motion & Fitness access is off. Turn it on in Settings, under HeadPlay."
        case .idle: "Turn on gestures to start reading head movement."
        case .noHeadphones: "Put in your headphones and connect them in Settings, under Bluetooth."
        case .searching: "Waiting for the first head movement reading."
        case .unsupportedHeadphones: "Your headphones are connected but are not sending head movement. Most Bluetooth headphones cannot. If yours are AirPods Pro, AirPods Max, AirPods 3 or later, put both in your ears and disconnect them from other devices. HeadPlay keeps trying."
        case .streaming: "Head movement is coming through."
        case .interrupted: "Head movement stopped arriving. Check that your headphones are in your ears."
        }
    }
}

extension SpotifyController {
    var statusLabel: String {
        switch account {
        case .notConfigured: "Not set up"
        case .signedOut: "Not connected"
        case .signingIn: "Connecting"
        case .signedIn: isAppLinked ? "Connected" : "Connected online"
        }
    }

    var tone: Tone {
        switch account {
        case .signedIn: error == nil ? .good : .caution
        case .notConfigured: .caution
        default: .off
        }
    }
}
