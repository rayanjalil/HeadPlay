import HeadPlayCore
import SwiftUI

/// The last few seconds of head tilt, drawn as a horizon that dips when you nod.
/// The stretch that was recognized as a gesture turns green.
struct HeadTrace: View {
    var points: [MotionEngine.TracePoint]
    var recognized: ClosedRange<TimeInterval>?

    var body: some View {
        Canvas { context, size in
            let middle = size.height * 0.42
            guard points.count > 1, let last = points.last else {
                var flat = Path()
                flat.move(to: CGPoint(x: 0, y: middle))
                flat.addLine(to: CGPoint(x: size.width, y: middle))
                context.stroke(flat, with: .color(.graphite), lineWidth: 2)
                return
            }
            // Draw relative to the usual posture, so leaning forward does not push the line away.
            let resting = points.map(\.pitch).sorted()[points.count / 2]
            let scale = size.height / 60
            func place(_ p: MotionEngine.TracePoint) -> CGPoint {
                let x = size.width * (1 - (last.time - p.time) / MotionEngine.traceSeconds)
                let y = middle - (p.pitch - resting) * scale
                return CGPoint(x: x, y: min(max(y, 4), size.height - 4))
            }
            func line(_ points: some Collection<MotionEngine.TracePoint>) -> Path {
                var path = Path()
                path.addLines(points.map(place))
                return path
            }
            let style = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
            context.stroke(line(points), with: .color(.white), style: style)

            if let recognized {
                let hit = points.filter { recognized.contains($0.time) }
                if hit.count > 1, let first = hit.first, let end = hit.last {
                    var fill = line(hit)
                    fill.addLine(to: CGPoint(x: place(end).x, y: middle))
                    fill.addLine(to: CGPoint(x: place(first).x, y: middle))
                    fill.closeSubpath()
                    context.fill(fill, with: .color(.signal.opacity(0.22)))
                    context.stroke(line(hit), with: .color(.signal), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
            }
            let tip = place(last)
            context.fill(Path(ellipseIn: CGRect(x: tip.x - 11, y: tip.y - 5, width: 10, height: 10)), with: .color(.signal))
        }
        .accessibilityElement()
        .accessibilityLabel("Head tilt")
        .accessibilityValue(points.isEmpty ? "No signal" : "Live")
    }
}
