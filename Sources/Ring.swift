import SwiftUI
import UniformTypeIdentifiers

enum Ring {
    static let size: CGFloat = 260
    static let diameter: CGFloat = 240
    static let innerRadius: CGFloat = 52

    static func angle(_ index: Int, actions: [DragAction]) -> Double {
        let start = actions.first == .trash ? Double.pi / 2 : -.pi / 2
        return start + Double(index) * 2 * .pi / Double(actions.count)
    }

    static func sector(at point: CGPoint, actions: [DragAction], scale: CGFloat = 1) -> Int? {
        actions.indices.first {
            Wedge(angle: angle($0, actions: actions), count: actions.count)
                .path(in: CGRect(x: 0, y: 0, width: size, height: size)).contains(CGPoint(x: point.x / scale, y: point.y / scale))
        }
    }
}

struct Wedge: Shape {
    let angle: Double
    let count: Int

    func path(in rect: CGRect) -> Path {
        let outer = Ring.diameter / 2
        let inner = Ring.innerRadius
        let spread = Double.pi / Double(count)
        let outerHalf = spread - 0.036
        let innerHalf = spread - 0.082
        let corner: CGFloat = 8

        func point(_ radius: CGFloat, _ offset: Double) -> CGPoint {
            CGPoint(x: rect.midX + radius * cos(angle + offset),
                    y: rect.midY + radius * sin(angle + offset))
        }

        // Cut the arc short at each end and use the original vertex as a
        // quadratic control point to round the four joins.
        var path = Path()
        path.move(to: point(outer - corner, -outerHalf))
        path.addQuadCurve(to: point(outer, -outerHalf + corner / outer),
                          control: point(outer, -outerHalf))
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: outer,
                    startAngle: .radians(angle - outerHalf + corner / outer),
                    endAngle: .radians(angle + outerHalf - corner / outer), clockwise: false)
        path.addQuadCurve(to: point(outer - corner, outerHalf), control: point(outer, outerHalf))
        path.addLine(to: point(inner + corner, innerHalf))
        path.addQuadCurve(to: point(inner, innerHalf - corner / inner),
                          control: point(inner, innerHalf))
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: inner,
                    startAngle: .radians(angle + innerHalf - corner / inner),
                    endAngle: .radians(angle - innerHalf + corner / inner), clockwise: true)
        path.addQuadCurve(to: point(inner + corner, -innerHalf), control: point(inner, -innerHalf))
        path.closeSubpath()
        return path
    }
}

@MainActor
final class RingState: ObservableObject {
    @Published var scale: CGFloat = 1
    @Published var actions: [DragAction] = []
    @Published var visible = false
    @Published var hovered: Int?
}

struct RingView: View {
    @ObservedObject var state: RingState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let tint = Color(red: 72 / 255, green: 28 / 255, blue: 41 / 255)
    private let cream = Color(red: 244 / 255, green: 235 / 255, blue: 221 / 255)

    var body: some View {
        ZStack {
            ForEach(state.actions.indices, id: \.self) { index in
                let angle = Ring.angle(index, actions: state.actions)
                let wedge = Wedge(angle: angle, count: state.actions.count)
                let center = UnitPoint(x: 0.5 + 86 * cos(angle) / Ring.size,
                                       y: 0.5 + 86 * sin(angle) / Ring.size)
                ZStack {
                    glass(wedge)
                    wedge.strokeBorderHighlight()
                    Text(state.actions[index].rawValue)
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(0.5)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(cream)
                        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                        .position(x: center.x * Ring.size, y: center.y * Ring.size)
                }
                .frame(width: Ring.size, height: Ring.size)
                .scaleEffect(state.hovered == index && !reduceMotion ? 1.06 : 1, anchor: center)
            }
        }
        .scaleEffect(state.visible || reduceMotion ? 1 : 0.78)
        .scaleEffect(state.scale)
        .frame(width: Ring.size * state.scale, height: Ring.size * state.scale)
        .opacity(state.visible ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: state.hovered)
    }

    @ViewBuilder
    private func glass(_ wedge: Wedge) -> some View {
        if #available(macOS 26, *) {
            Color.clear.glassEffect(.regular.tint(tint.opacity(0.42)), in: wedge)
        } else {
            wedge.fill(.ultraThinMaterial)
                .overlay(wedge.fill(tint.opacity(0.48)))
        }
    }
}

private extension Wedge {
    func strokeBorderHighlight() -> some View {
        stroke(
            LinearGradient(colors: [.white.opacity(0.52), .white.opacity(0.10), .white.opacity(0.24)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            lineWidth: 0.8
        )
    }
}
