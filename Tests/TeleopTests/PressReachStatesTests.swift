import TeleopCore
import XCTest
@testable import Teleop

/// The strip heights the app gives buttons mode are the ones `PressReachTests` (core) lists for its states, which the
/// core tests cannot read from the app. When one changes here, change it in `PressReachTests.states` too.
final class PressReachStatesTests: XCTestCase {
    func testTheStripHeightsAreTheOnesThePressReachTestUses() throws {
        let ready = try XCTUnwrap(OperatingFixtures.all["buttons_ready"])
        let resetOnly = StopExits(exits: [.resetScene], recordingMayStayOff: false)
        let release = StopExits(exits: [.resetScene, .releaseKeepScene], recordingMayStayOff: false)
        let releaseWithLine = StopExits(exits: [.resetScene, .releaseKeepScene], recordingMayStayOff: true)

        /// `height`: at a height of 874 pt, before the wide button. `wide`: the state has a release or reconnect button.
        func check(
            _ name: String, _ state: OperatingState, exits: StopExits? = nil, practice: Bool = false,
            height: Double, wide: Bool = false, line: UInt = #line
        ) {
            var display = ready
            display.state = state
            display.practice = practice
            if let exits { display.stopExits = exits }
            for scale in [1.0, 669.0 / 874.0] {
                let button: Double = wide ? max(60, 60 * scale) : 0
                let expected: Double = height * scale + button
                XCTAssertEqual(
                    OperatingDrawing.stripHeight(display, scale: scale), expected, accuracy: 1e-9,
                    "\(name), scale \(scale)", line: line)
                let plan = OperatingDrawing.plan(display, scale: scale, voiceEntry: false)
                XCTAssertEqual(plan.wideButton != nil, wide, "\(name): the wide button", line: line)
            }
        }

        check("ready", .ready, height: 96)
        check("not connected", .notConnected(reason: nil), height: 96)
        check("practice", .ready, practice: true, height: 120)
        check("stopped, no release", .stopped(cause: .button), exits: resetOnly, height: 130)
        check("paused and stopped", .simulatorPaused(stopped: true), height: 130)
        check("stopped, release", .stopped(cause: .button), exits: release, height: 142, wide: true)
        check(
            "stopped, recording line, release", .stopped(cause: .button), exits: releaseWithLine, height: 186,
            wide: true)
        check(
            "practice stopped, release", .stopped(cause: .button), exits: release, practice: true, height: 166,
            wide: true)
        check("stalled, reconnect", .simulatorStalled(stopped: false), height: 142, wide: true)
    }
}
