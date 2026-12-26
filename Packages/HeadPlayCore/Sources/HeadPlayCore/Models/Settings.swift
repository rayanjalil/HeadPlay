import Foundation

public enum HeadGesture: String, CaseIterable, Codable, Sendable, Identifiable {
    case nod, doubleNod, shake
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .nod: "Nod"
        case .doubleNod: "Double nod"
        case .shake: "Head shake"
        }
    }
}

public enum PlaybackAction: String, CaseIterable, Codable, Sendable, Identifiable {
    case next, previous, playPause
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .next: "Next track"
        case .previous: "Previous track"
        case .playPause: "Play or pause"
        }
    }
}

public struct GestureBinding: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    public var action: PlaybackAction

    public init(isEnabled: Bool, action: PlaybackAction) {
        self.isEnabled = isEnabled
        self.action = action
    }
}

public struct GestureSettings: Equatable, Sendable {
    public static let cooldownRange = 0.5...5.0

    public var nod = GestureBinding(isEnabled: true, action: .next)
    public var doubleNod = GestureBinding(isEnabled: true, action: .playPause)
    /// Off until the user completes shake calibration: looking around in traffic is the
    /// movement most easily confused with it.
    public var shake = GestureBinding(isEnabled: false, action: .previous)
    /// 0 needs a large, crisp movement; 1 accepts a slight one.
    public var sensitivity = 0.5 { didSet { sensitivity = min(max(sensitivity, 0), 1) } }
    public var cooldown = 1.5 {
        didSet { cooldown = min(max(cooldown, Self.cooldownRange.lowerBound), Self.cooldownRange.upperBound) }
    }

    public init() {}

    public subscript(gesture: HeadGesture) -> GestureBinding {
        get {
            switch gesture {
            case .nod: nod
            case .doubleNod: doubleNod
            case .shake: shake
            }
        }
        set {
            switch gesture {
            case .nod: nod = newValue
            case .doubleNod: doubleNod = newValue
            case .shake: shake = newValue
            }
        }
    }
}

extension GestureSettings: Codable {
    private enum CodingKeys: String, CodingKey { case nod, doubleNod, shake, sensitivity, cooldown }

    /// Missing or unknown fields fall back to defaults so an app update never loses the rest.
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try? c.decode(GestureBinding.self, forKey: .nod) { nod = v }
        if let v = try? c.decode(GestureBinding.self, forKey: .doubleNod) { doubleNod = v }
        if let v = try? c.decode(GestureBinding.self, forKey: .shake) { shake = v }
        if let v = try? c.decode(Double.self, forKey: .sensitivity) { setSensitivity(v) }
        if let v = try? c.decode(Double.self, forKey: .cooldown) { setCooldown(v) }
    }

    // Property observers do not run inside init, so clamping needs a method call.
    private mutating func setSensitivity(_ v: Double) { sensitivity = v }
    private mutating func setCooldown(_ v: Double) { cooldown = v }
}
