import XCTest

/// Touches on the operating screen reach the model through the touch surface and the input rules: each test checks
/// what the model did by what the screen then shows.
final class OperatingTouchTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication.teleop(["-startRoute", "p4_standby", "-recordHaptics", "YES"])
        app.launch()
        expectLabel(app.element("operating.state"), "Available")
    }

    func testATapOnTheStopBandStopsAndAHoldOnReleaseLeavesTheStop() {
        app.element("operating.stop").tap()
        expectLabel(app.element("operating.state"), "STOPPED")
        XCTAssertTrue(app.staticTexts["You pressed stop"].exists, "the cause")
        XCTAssertTrue(app.staticTexts["Hold the top edge to reset"].exists)
        // Practice has no recorder, so Release, keep scene is offered (§6.5); a short press does nothing.
        let release = app.element("stop.release")
        XCTAssertTrue(release.waitForExistence(timeout: 2))
        release.press(forDuration: 0.3)
        XCTAssertEqual(app.element("operating.state").label, "STOPPED")
        release.press(forDuration: 1.3)
        expectLabel(app.element("operating.state"), "Available")
        XCTAssertFalse(release.exists)
    }

    func testATapOnTheGearOpensSettings() {
        app.element("operating.gear").tap()
        expect(app, "settings.done")
        app.element("settings.done").tap()
        expectLabel(app.element("operating.state"), "Available")
    }

    /// The gear answers a finger from 2 pt past the strip the edge-grip filter drops to 2 pt short of its right end: on
    /// the test device, on a short phone, and with an iPhone Duo's outer and inner screens (the outer one narrowed to
    /// the test device's width; of the inner one only the left part, with the gear, is on the glass).
    func testAPressAtEitherEndOfTheGearOpensSettings() {
        let screens: [(name: String, frame: String?, ends: [CGPoint])] = [
            ("874", nil, [CGPoint(x: 14, y: 94), CGPoint(x: 54, y: 94)]),
            ("667", "375x667x20x0", [CGPoint(x: 14, y: 44), CGPoint(x: 54, y: 44)]),
            ("duo-outer", "402x678x0x34+corner=318,0,84,174", [CGPoint(x: 14, y: 25), CGPoint(x: 54, y: 25)]),
            ("duo-inner", "951x669x0x34+corner=867,0,84,124", [CGPoint(x: 16, y: 24), CGPoint(x: 80, y: 24)]),
        ]
        for screen in screens {
            for end in screen.ends {
                app.terminate()
                app = XCUIApplication.teleop(
                    ["-startRoute", "p4_standby"] + (screen.frame.map { ["-screenFrame", $0] } ?? []))
                app.launch()
                expect(app, "operating.gear")
                if end == screen.ends.first { attachScreenshot("gear-\(screen.name)") }
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: end.x, dy: end.y))
                    .press(forDuration: 0.1)
                XCTAssertTrue(
                    app.element("settings.done").waitForExistence(timeout: 5), "\(screen.name): a press at \(end)")
            }
        }
    }

    /// The gear opens Settings while stopped too, and Settings then says plainly that the robot is stopped and how to
    /// leave the stop, so the stop is never hidden behind it.
    func testSettingsShowsTheStopWhileStopped() {
        app.element("operating.gear").tap()
        expect(app, "settings.done")
        XCTAssertFalse(app.element("settings.stopped").exists, "nothing while not stopped")
        app.element("settings.done").tap()

        app.element("operating.stop").tap()
        expectLabel(app.element("operating.state"), "STOPPED")
        app.element("operating.gear").tap()
        expect(app, "settings.stopped")
        let band = app.element("settings.stopped")
        XCTAssertTrue(band.label.contains("STOPPED"), band.label)
        XCTAssertTrue(band.label.contains("Tap Done, then hold the top edge to reset."), band.label)
        XCTAssertLessThan(band.frame.minY, app.element("settings.done").frame.minY, "above everything else")
        attachScreenshot("settings-stopped")
        app.element("settings.done").tap()
        expectLabel(app.element("operating.state"), "STOPPED")
    }

    func testTheStopBandOnSettingsStopsToo() {
        app.element("operating.gear").tap()
        expect(app, "stop")
        app.element("stop").tap()
        expectLabel(app.element("operating.state"), "STOPPED")
    }
}
