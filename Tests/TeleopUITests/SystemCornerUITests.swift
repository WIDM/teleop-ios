import XCTest

/// The operating screen drawn with the system's corner of an iPhone Duo (the cover screen's height, bottom safe area
/// and corner, narrowed to the test device's width so all of it is on the glass): nothing the screen shows for a
/// finger or the eye reaches within 8 pt of the corner, in all three modes and stopped.
final class SystemCornerUITests: XCTestCase {
    static let frame = "402x678x0x34+corner=318,0,84,174"
    /// The corner (318, 0, 84, 174) grown by 8 pt.
    static let keepOut = CGRect(x: 310, y: -8, width: 100, height: 190)

    override func setUp() {
        continueAfterFailure = false
    }

    /// Elements the operating screen draws for a finger or the eye near the top: the top row, the state words, the
    /// pad, the wide buttons, the guide.
    private static func checked(_ identifier: String) -> Bool {
        guard identifier != "operating.stop", identifier != "guide" else { return false }
        return ["operating.", "buttons.", "stop.", "stall.", "precision.", "guide.", "practice."].contains {
            identifier.hasPrefix($0)
        }
    }

    private func flatten(_ snapshot: XCUIElementSnapshot) -> [(String, CGRect)] {
        [(snapshot.identifier, snapshot.frame)] + snapshot.children.flatMap(flatten)
    }

    func testNothingOnTheOperatingScreenReachesTheCorner() throws {
        let fixtures = [
            "ready", "turning", "buttons_ready", "buttons_stopped", "stopped", "stopped_release", "not_connected",
            "practice_ready", "buttons_practice", "not_tracking_no_view",
        ]
        for fixture in fixtures {
            let app = XCUIApplication.teleop(
                ["-operatingFixture", fixture, "-startRoute", "p4_standby", "-screenFrame", Self.frame],
                language: "zh-Hant")
            app.launch()
            XCTAssertTrue(app.element("operating.state").waitForExistence(timeout: 8), fixture)
            attachScreenshot("corner-\(fixture)")
            let seen = flatten(try app.snapshot()).filter { Self.checked($0.0) }
            XCTAssertTrue(seen.contains { $0.0 == "operating.mode" }, "\(fixture): the mode chip is drawn")
            for (identifier, frame) in seen where !frame.isEmpty {
                XCTAssertFalse(
                    frame.intersects(Self.keepOut),
                    "\(fixture): \(identifier) \(frame) reaches within 8 pt of the corner")
            }
            app.terminate()
        }
    }
}
