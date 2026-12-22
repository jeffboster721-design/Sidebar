import XCTest
@testable import CouncilCore

final class MeetingSceneTests: XCTestCase {
    func testEverythingStaysInThePictureForAWholeDebate() {
        for step in 0..<(180 * 10) {
            for shape in MeetingScene.shapes(at: Double(step) / 10) {
                let points: [MeetingScene.Point]
                switch shape {
                case .line(let line, _, _): points = line
                case .polygon(let corners, _, _): points = corners
                case .ellipse(let c, let rx, let ry, _): points = [.init(c.x - rx, c.y - ry), .init(c.x + rx, c.y + ry)]
                case .text(_, let point, _, _): points = [point]
                }
                for point in points {
                    XCTAssertTrue((0...MeetingScene.width).contains(point.x) && (0...MeetingScene.height).contains(point.y), "\(shape)")
                }
            }
        }
    }
}
