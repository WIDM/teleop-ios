import TeleopCore
import UIKit
import XCTest
@testable import Teleop

/// The touches of one touch surface after another: the operating screen makes a new one each time it comes back.
@MainActor
final class TouchSurfaceViewTests: XCTestCase {
    private final class Finger: UITouch {
        private let at: CGPoint

        init(_ at: CGPoint) {
            self.at = at
            super.init()
        }

        override var timestamp: TimeInterval { 1 }
        override var majorRadius: CGFloat { 8 }
        override func location(in view: UIView?) -> CGPoint { at }
    }

    func testATouchOnANewSurfaceNeverHasTheIdOfOneLeftOnTheLast() {
        var seen: [TouchSample] = []
        let left = Finger(CGPoint(x: 200, y: 350)), next = Finger(CGPoint(x: 475, y: 605))
        let old = TouchSurfaceView(), new = TouchSurfaceView()
        old.onTouch = { sample, _ in seen.append(sample) }
        new.onTouch = { sample, _ in seen.append(sample) }
        old.touchesBegan([left], with: nil)
        new.touchesBegan([next], with: nil)
        new.touchesEnded([next], with: nil)
        XCTAssertEqual(seen.map(\.phase), [.began, .began, .ended])
        XCTAssertNotEqual(seen[0].id, seen[1].id)
        XCTAssertEqual(seen[1].id, seen[2].id, "one touch keeps its id")
    }
}
