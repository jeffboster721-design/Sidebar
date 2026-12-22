import SwiftUI

/// Four stick figures arguing around a table. Shown from the moment a question is sent until the answer is in.
struct MeetingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            // With Reduce Motion on, this is a still picture from the middle of the meeting.
            let time = reduceMotion ? 1.0 : timeline.date.timeIntervalSince(start)
            Canvas { context, size in
                let scale = min(size.width / MeetingScene.width, size.height / MeetingScene.height)
                context.translateBy(x: (size.width - MeetingScene.width * scale) / 2, y: (size.height - MeetingScene.height * scale) / 2)
                context.scaleBy(x: scale, y: scale)
                for shape in MeetingScene.shapes(at: time) { draw(shape, in: context) }
            }
        }
        .aspectRatio(CGFloat(MeetingScene.width / MeetingScene.height), contentMode: .fit)
        .frame(maxWidth: 340)
        .accessibilityElement()
        .accessibilityLabel("The council is working on your question")
    }

    private func draw(_ shape: MeetingScene.Shape, in context: GraphicsContext) {
        switch shape {
        case .line(let points, let width, let ink):
            var path = Path()
            path.addLines(points.map(\.cgPoint))
            context.stroke(path, with: .color(ink.color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        case .polygon(let points, let fill, let stroke):
            var path = Path()
            path.addLines(points.map(\.cgPoint))
            path.closeSubpath()
            context.fill(path, with: .color(fill.color))
            if let stroke { context.stroke(path, with: .color(stroke.color), lineWidth: 0.8) }
        case .ellipse(let center, let rx, let ry, let ink):
            context.fill(Path(ellipseIn: CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)), with: .color(ink.color))
        case .text(let words, let point, let size, let ink):
            context.draw(Text(words).font(.system(size: size, weight: .heavy, design: .rounded)).foregroundStyle(ink.color), at: point.cgPoint)
        }
    }
}

private extension MeetingScene.Point {
    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

private extension MeetingScene.Ink {
    var color: Color {
        switch self {
        case .member(let id): id.color
        case .table: Color(hex: 0xC99A66)
        case .tableEdge: Color(hex: 0x97693B)
        case .paper: .white
        case .pencil: Color(hex: 0x6B6B70)
        case .bubble: Color(.systemGray5)
        case .bubbleText: Color.primary
        }
    }
}
