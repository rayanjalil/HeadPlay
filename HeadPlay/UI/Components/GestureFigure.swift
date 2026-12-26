import HeadPlayCore
import SwiftUI

/// Demonstrates a gesture on a helmeted head: from the side for nods, from above for shakes.
struct GestureFigure: View {
    var gesture: HeadGesture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4)
            Group {
                if gesture == .shake {
                    fromAbove.rotationEffect(.degrees(reduceMotion ? 18 : shake(t)))
                } else {
                    fromTheSide.rotationEffect(.degrees(reduceMotion ? 14 : nod(t)), anchor: UnitPoint(x: 0.42, y: 0.95))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(description)
    }

    private var description: String {
        switch gesture {
        case .nod: "Dip your chin once and bring it straight back up"
        case .doubleNod: "Nod twice in quick succession"
        case .shake: "Turn your head left, right and back to the centre"
        }
    }

    private func nod(_ t: Double) -> Double {
        func dip(_ start: Double) -> Double {
            let x = (t - start) / 0.55
            return (0...1).contains(x) ? 20 * (1 - cos(2 * .pi * x)) / 2 : 0
        }
        return gesture == .doubleNod ? dip(0.4) + dip(1.0) : dip(0.6)
    }

    private func shake(_ t: Double) -> Double {
        let x = (t - 0.5) / 1.1
        guard (0...1).contains(x) else { return 0 }
        return 26 * sin(3 * .pi * x) * sin(.pi * x)
    }

    private var fromTheSide: some View {
        Canvas { context, size in
            let k = min(size.width, size.height) / 100
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            var shell = Path()
            shell.move(to: p(24, 78))
            shell.addCurve(to: p(48, 14), control1: p(8, 46), control2: p(18, 14))
            shell.addCurve(to: p(84, 46), control1: p(70, 14), control2: p(83, 26))
            shell.addLine(to: p(88, 70))
            shell.addCurve(to: p(74, 84), control1: p(89, 78), control2: p(83, 84))
            shell.addLine(to: p(34, 84))
            shell.addCurve(to: p(24, 78), control1: p(29, 84), control2: p(26, 82))
            shell.closeSubpath()
            context.fill(shell, with: .color(.graphite))
            context.stroke(shell, with: .color(.white), lineWidth: 2.5 * k)

            var visor = Path()
            visor.move(to: p(84, 42))
            visor.addLine(to: p(56, 38))
            visor.addCurve(to: p(56, 62), control1: p(49, 38), control2: p(49, 62))
            visor.addLine(to: p(87, 64))
            visor.closeSubpath()
            context.fill(visor, with: .color(.black))
            context.stroke(visor, with: .color(.white), lineWidth: 2 * k)
            // The earbud, which is where the movement is measured.
            context.fill(Path(ellipseIn: CGRect(origin: p(35, 50), size: CGSize(width: 9 * k, height: 9 * k))), with: .color(.signal))
        }
    }

    private var fromAbove: some View {
        Canvas { context, size in
            let k = min(size.width, size.height) / 100
            func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
                CGRect(x: x * k, y: y * k, width: w * k, height: h * k)
            }
            let shell = Path(ellipseIn: rect(22, 14, 56, 72))
            context.fill(shell, with: .color(.graphite))
            context.stroke(shell, with: .color(.white), lineWidth: 2.5 * k)
            var visor = Path()
            visor.move(to: CGPoint(x: 29 * k, y: 28 * k))
            visor.addQuadCurve(to: CGPoint(x: 71 * k, y: 28 * k), control: CGPoint(x: 50 * k, y: 8 * k))
            context.stroke(visor, with: .color(.black), style: StrokeStyle(lineWidth: 8 * k, lineCap: .round))
            for x in [17.0, 74] { context.fill(Path(ellipseIn: rect(x, 46, 9, 9)), with: .color(.signal)) }
        }
    }
}
