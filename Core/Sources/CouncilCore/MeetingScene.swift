import Foundation

/// The little stick-figure meeting shown while the council works. It turns a time into plain shapes, so the drawing can be
/// checked without a simulator. The app's `MeetingView` paints the shapes.
enum MeetingScene {
    struct Point: Equatable {
        var x, y: Double
        init(_ x: Double, _ y: Double) { (self.x, self.y) = (x, y) }
        func mixed(with other: Point, _ amount: Double) -> Point {
            Point(x + (other.x - x) * amount, y + (other.y - y) * amount)
        }
    }

    enum Ink: Equatable { case member(ProviderID), table, tableEdge, paper, pencil, bubble, bubbleText }

    enum Shape: Equatable {
        case line([Point], width: Double, Ink)
        case polygon([Point], fill: Ink, stroke: Ink?)
        case ellipse(center: Point, rx: Double, ry: Double, Ink)
        case text(String, at: Point, size: Double, Ink)
    }

    static let width = 320.0
    static let height = 190.0

    private struct Seat {
        var member: ProviderID
        var head: Point
        var hip: Point
        /// Where this member writes on the table.
        var page: Point
        var isBehindTable: Bool
        /// +1 when facing right.
        var facing: Double
    }

    private static let seats = [
        Seat(member: .claude, head: Point(46, 88), hip: Point(38, 142), page: Point(102, 128), isBehindTable: false, facing: 1),
        Seat(member: .chatGPT, head: Point(122, 62), hip: Point(122, 118), page: Point(136, 117), isBehindTable: true, facing: 1),
        Seat(member: .gemini, head: Point(198, 62), hip: Point(198, 118), page: Point(184, 117), isBehindTable: true, facing: -1),
        Seat(member: .grok, head: Point(274, 88), hip: Point(282, 142), page: Point(218, 128), isBehindTable: false, facing: -1),
    ]

    /// Who hands a note to whom, in order. Each note leaves from where the last one landed.
    private static let passes = [(0, 1), (1, 3), (3, 2), (2, 0), (0, 3), (3, 1), (1, 2), (2, 1), (1, 0)]
    private static let passLength = 1.9
    private static let chatter = ["!", "?", "...", "!!", "?!", "#*!", "~", "...", "*", "!?"]

    static func shapes(at time: Double) -> [Shape] {
        let time = max(0, time)
        let turn = Int(time / passLength)
        let progress = time / passLength - Double(turn)
        let (from, to) = passes[turn % passes.count]
        // The note waits in the giver's hand, flies, then settles.
        let flight = smooth((progress - 0.2) / 0.55)
        let start = noteSpot(from), end = noteSpot(to)
        var note = start.mixed(with: end, flight)
        note.y -= sin(flight * .pi) * 16

        var reach = [Int: Point]()
        let letGo = smooth((progress - 0.2) / 0.2), grab = smooth((progress - 0.5) / 0.25)
        if letGo < 1 { reach[from] = note.mixed(with: restingHand(from), letGo) }
        if grab > 0 { reach[to] = restingHand(to).mixed(with: note, grab) }

        var shapes: [Shape] = []
        for (index, seat) in seats.enumerated() where seat.isBehindTable { shapes += body(seat, index) }
        shapes += table
        for (index, seat) in seats.enumerated() where !seat.isBehindTable { shapes += body(seat, index) }
        for (index, seat) in seats.enumerated() { shapes += page(seat, index, time) }
        shapes += sheet(at: note, tilt: sin(flight * .pi) * 0.5 * (end.x > start.x ? 1 : -1), size: 7)
        for (index, seat) in seats.enumerated() { shapes += arms(seat, index, time, reach: reach[index]) }
        for (index, seat) in seats.enumerated() { shapes += head(seat, index, time) + speech(seat, index, time) }
        return shapes
    }

    // MARK: Pieces

    private static let table: [Shape] = [
        .line([Point(160, 140), Point(160, 178)], width: 9, .tableEdge),
        .line([Point(132, 180), Point(188, 180)], width: 6, .tableEdge),
        .ellipse(center: Point(160, 132), rx: 88, ry: 26, .tableEdge),
        .ellipse(center: Point(160, 127), rx: 88, ry: 26, .table),
    ]

    private static func smooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    private static func noteSpot(_ index: Int) -> Point {
        let seat = seats[index]
        return seat.isBehindTable ? Point(seat.page.x - seat.facing * 28, 121) : Point(seat.page.x + seat.facing * 10, 142)
    }

    private static func restingHand(_ index: Int) -> Point {
        let seat = seats[index]
        return seat.isBehindTable ? Point(seat.head.x - seat.facing * 15, 112) : Point(seat.page.x - seat.facing * 12, 137)
    }

    private static func neck(_ seat: Seat) -> Point { Point(seat.head.x, seat.head.y + 12) }

    private static func body(_ seat: Seat, _ index: Int) -> [Shape] {
        let ink = Ink.member(seat.member)
        guard !seat.isBehindTable else { return [.line([neck(seat), seat.hip], width: 4, ink)] }
        let knee = Point(seat.hip.x + seat.facing * 25, seat.hip.y + 4)
        let back = seat.hip.x - seat.facing * 9
        return [
            // Stool, then spine and bent legs.
            .line([Point(back - 3, 147), Point(back + seat.facing * 20, 147)], width: 5, .tableEdge),
            .line([Point(back + seat.facing * 8, 147), Point(back + seat.facing * 8, 181)], width: 4, .tableEdge),
            .line([neck(seat), seat.hip, knee, Point(knee.x - seat.facing * 2, 180), Point(knee.x + seat.facing * 7, 180)], width: 4, ink),
        ]
    }

    /// Everyone scribbles in bursts, out of step with each other.
    private static func pen(_ seat: Seat, _ index: Int, _ time: Double) -> Point {
        let busy = sin(time * 0.9 + Double(index) * 1.7) > -0.5 ? 1.0 : 0.0
        return Point(seat.page.x + sin(time * 17 + Double(index)) * 3.2 * busy + sin(time * 1.6 + Double(index)) * 2,
                     seat.page.y + cos(time * 13 + Double(index)) * 1.2 * busy)
    }

    private static func arms(_ seat: Seat, _ index: Int, _ time: Double, reach: Point?) -> [Shape] {
        let shoulder = Point(neck(seat).x, neck(seat).y + 9)
        let ink = Ink.member(seat.member)
        func arm(to hand: Point) -> Shape {
            var elbow = shoulder.mixed(with: hand, 0.5)
            elbow.y += 7
            return .line([shoulder, elbow, hand], width: 3.5, ink)
        }
        let tip = pen(seat, index, time)
        let hand = Point(tip.x - seat.facing * 3, tip.y - 6)
        return [
            arm(to: reach ?? restingHand(index)), arm(to: hand),
            .line([tip, Point(hand.x - seat.facing * 2, hand.y - 5)], width: 2, .pencil),
        ]
    }

    private static func head(_ seat: Seat, _ index: Int, _ time: Double) -> [Shape] {
        let center = Point(seat.head.x + sin(time * 1.3 + Double(index) * 2) * 1.2, seat.head.y + sin(time * 2.6 + Double(index)) * 1.2)
        // Two dots for eyes, looking toward the middle of the table.
        return [.ellipse(center: center, rx: 12, ry: 12, .member(seat.member))] + [1.0, 7.0].map {
            .ellipse(center: Point(center.x + seat.facing * $0, center.y + 0.5), rx: 1.6, ry: 1.9, .paper)
        }
    }

    private static func page(_ seat: Seat, _ index: Int, _ time: Double) -> [Shape] {
        sheet(at: seat.page, tilt: seat.facing * 0.12, size: 10)
    }

    private static func sheet(at center: Point, tilt: Double, size: Double) -> [Shape] {
        func corner(_ x: Double, _ y: Double) -> Point {
            Point(center.x + (x * cos(tilt) - y * sin(tilt)) * size, center.y + (x * sin(tilt) + y * cos(tilt)) * size)
        }
        return [
            .polygon([corner(-1, -0.5), corner(1, -0.5), corner(1, 0.5), corner(-1, 0.5)], fill: .paper, stroke: .pencil),
            .line([corner(-0.6, -0.15), corner(0.5, -0.15)], width: 0.8, .pencil),
            .line([corner(-0.6, 0.18), corner(0.2, 0.18)], width: 0.8, .pencil),
        ]
    }

    private static func speech(_ seat: Seat, _ index: Int, _ time: Double) -> [Shape] {
        let length = 2.3 + Double(index) * 0.35
        let clock = time + Double(index) * 0.9
        let turn = Int(clock / length)
        let progress = clock / length - Double(turn)
        // Pops up, stays, pops away, then a pause.
        let size = smooth(progress / 0.1) * (1 - smooth((progress - 0.62) / 0.1))
        guard size > 0.05 else { return [] }
        let words = chatter[(turn * 3 + index * 4) % chatter.count]
        let center = Point(seat.head.x + seat.facing * 5, seat.head.y - 31 - sin(progress * .pi) * 3)
        let halfWidth = 16 * size, halfHeight = 11 * size
        return [
            .polygon([Point(center.x - 5 * size, center.y + halfHeight * 0.6), Point(center.x + 4 * size, center.y + halfHeight * 0.6),
                      Point(center.x - seat.facing * 5 * size, center.y + halfHeight + 7 * size)], fill: .bubble, stroke: nil),
            .ellipse(center: center, rx: halfWidth, ry: halfHeight, .bubble),
            .text(words, at: center, size: 14 * size, .bubbleText),
        ]
    }
}
