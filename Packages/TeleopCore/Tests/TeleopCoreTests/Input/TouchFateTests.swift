import XCTest
@testable import TeleopCore

/// What the rules say they made of a touch, for the phone's record.
final class TouchFateTests: XCTestCase {
    typealias Rig = ArbiterRig

    func testTheFateOfATouchIsWhatTheRulesDid() {
        let edge = SIMD2<Double>(6, 440)
        let gearEdge = SIMD2<Double>(6, 90)
        let cases: [(SIMD2<Double>, Double, InputArbiter.TouchFate)] = [
            (Rig.middle, 8, .judged), (Rig.topBand, 8, .judged), (Rig.gear, 8, .judged), (Rig.bottomBand, 8, .judged),
            (Rig.bottomBand, 95, .judged), (Rig.gap, 8, .ignored), (SIMD2(201, 860), 8, .ignored),
            (edge, 8, .ignored), (gearEdge, 8, .ignored), (Rig.middle, 95, .ignored),
        ]
        for scheme in [InputScheme.screenTurns, .keyTurns] {
            for (point, radius, fate) in cases {
                var rig = Rig(scheme)
                XCTAssertNil(rig.arbiter.fate(ofTouch: 1))
                rig.touchDown(1, at: point, radius: radius)
                XCTAssertEqual(rig.arbiter.fate(ofTouch: 1), fate, "\(point) \(radius)")
                rig.wait(0.05)
                XCTAssertEqual(rig.arbiter.fate(ofTouch: 1), fate)
                rig.lift(1)
                XCTAssertNil(rig.arbiter.fate(ofTouch: 1), "a lifted touch has none")
            }
        }
    }

    func testAPalmThatGrowsAndASecondFingerAreIgnored() {
        var rig = Rig(.screenTurns)
        rig.touchDown(1, at: Rig.rightHalf)
        rig.touchDown(2, at: Rig.leftHalf, after: 0.01)
        XCTAssertEqual(rig.arbiter.fate(ofTouch: 1), .judged)
        XCTAssertEqual(rig.arbiter.fate(ofTouch: 2), .ignored)
        rig.move(1, to: Rig.rightHalf, radius: 95, after: 0.01)
        XCTAssertEqual(rig.arbiter.fate(ofTouch: 1), .ignored)
    }

    func testAForgottenTouchHasNoFate() {
        var rig = Rig(.screenTurns)
        rig.touchDown(1, at: Rig.middle)
        rig.arbiter.forgetTouches()
        XCTAssertNil(rig.arbiter.fate(ofTouch: 1))
    }

    func testAskingForAFateChangesNothing() {
        var asked = Rig(.screenTurns)
        var alone = Rig(.screenTurns)
        for (id, point) in [Rig.middle, Rig.gap, Rig.gear].enumerated() {
            asked.touchDown(id, at: point)
            alone.touchDown(id, at: point)
            for other in 0..<4 { _ = asked.arbiter.fate(ofTouch: other) }
            XCTAssertEqual(asked.wait(0.2), alone.wait(0.2))
            XCTAssertEqual(asked.arbiter.held, alone.arbiter.held)
            XCTAssertEqual(asked.lift(id), alone.lift(id))
        }
        XCTAssertEqual(asked.log, alone.log)
    }
}
