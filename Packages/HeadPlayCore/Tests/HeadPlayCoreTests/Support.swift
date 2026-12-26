import Foundation
import HeadPlaySimulation
@testable import HeadPlayCore

typealias Movement = HeadSimulator.Movement

struct Run {
    var recognized: [HeadGesture] = []
    var rejected: [RejectionReason] = []
    var confidences: [Double] = []
}

func run(
    _ script: [Movement], settings: GestureSettings = .everything, profile: CalibrationProfile? = nil,
    configure: (inout HeadSimulator) -> Void = { _ in }
) -> Run {
    var simulator = HeadSimulator()
    configure(&simulator)
    return run(samples: simulator.samples(script), settings: settings, profile: profile)
}

func run(samples: [MotionSample], settings: GestureSettings = .everything, profile: CalibrationProfile? = nil) -> Run {
    var pipeline = MotionPipeline()
    var recognizer = GestureRecognizer(settings: settings, profile: profile)
    var result = Run()
    for sample in samples {
        guard let output = pipeline.process(sample) else { continue }
        for event in recognizer.process(output) {
            switch event {
            case .recognized(let g):
                result.recognized.append(g.gesture)
                result.confidences.append(g.confidence)
            case .rejected(_, let reason, _): result.rejected.append(reason)
            }
        }
    }
    return result
}

extension GestureSettings {
    static var everything: GestureSettings {
        var s = GestureSettings()
        s.shake.isEnabled = true
        return s
    }
}

/// What a completed calibration would have learned: nods start downward.
let calibrated = CalibrationProfile(
    nodAngle: 18, nodPeakRate: 90, nodDuration: 0.55, nodDirection: -1, shakeAngle: 35, shakePeakRate: 190)

final class MemoryStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: SpotifyTokens?
    init(_ tokens: SpotifyTokens? = nil) { self.tokens = tokens }
    func load() -> SpotifyTokens? { lock.withLock { tokens } }
    func save(_ t: SpotifyTokens?) { lock.withLock { tokens = t } }
}

/// Answers requests from a script and remembers what was asked.
final class StubHTTP: HTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Int) throws -> (Int, String, [String: String])
    private let lock = NSLock()
    private var log: [URLRequest] = []
    private let handler: Handler
    private let delay: Duration

    init(delay: Duration = .zero, _ handler: @escaping Handler) {
        self.delay = delay
        self.handler = handler
    }

    var requests: [URLRequest] { lock.withLock { log } }
    var summary: [String] { requests.map { "\($0.httpMethod ?? "") \($0.url!.path)" } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let index = lock.withLock { log.append(request); return log.count - 1 }
        if delay > .zero { try await Task.sleep(for: delay) }
        let (status, body, headers) = try handler(request, index)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
    }
}
