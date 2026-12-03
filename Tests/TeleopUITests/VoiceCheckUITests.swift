import UIKit
import XCTest

/// The voice check on screen. Its switch is reached only by a launch that pins it (`-voiceCheck YES`), never by
/// turning it in the app, so no other UI test launches with it saved; `-voiceCheckReadiness` stands in for the
/// permissions and `-voiceCheckHears` for the microphone. With the switch off nothing of it shows; on and ready, the
/// mic, redo and restart sit in the bottom row beside Fine controls and the card with the prompt above them, all on
/// the screen, clear of each other and of the STOP band; a tap counts a try and moves to the next prompt.
final class VoiceCheckUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(
        _ extra: [String], language: String = "en", short: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication.teleop(
            ["-startRoute", "p4_standby"] + extra + (short ? ["-screenFrame", "375x667x20x0"] : []),
            language: language)
        app.launch()
        expectLabel(app.element("operating.state"), language == "en" ? "Available" : "可操作", timeout: 8)
        return app
    }

    func testWithTheSwitchOffNothingOfTheCheckShows() {
        let app = launch([])
        expect(app, "precision.open")
        for id in ["voice_check.mic", "voice_check.card", "voice_check.redo", "voice_check.restart"] {
            XCTAssertFalse(app.element(id).exists, id)
        }
        app.element("operating.gear").tap()
        app.element("settings.aids").tap()
        let toggle = app.element("settings.voice_check")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertEqual(toggle.label, "Voice fine control (test)")
        XCTAssertEqual(
            app.element("settings.voice_check_status").label,
            "A test: the operating screen gets a mic button that only listens. Nothing moves.")
    }

    func testReadyShowsTheMicAndTheCardInsideTheScreen() {
        for (language, short) in [("en", false), ("zh-Hant", false), ("en", true), ("zh-Hant", true)] {
            let what = "\(language) \(short ? 667 : 874)"
            let app = launch(["-voiceCheck", "YES", "-voiceCheckReadiness", "ready"], language: language, short: short)
            expect(app, "voice_check.mic")
            let prompt = app.element("voice_check.prompt")
            XCTAssertTrue(prompt.exists, what)
            if language == "en" {
                XCTAssertTrue(prompt.label.hasPrefix("Say: ") && prompt.label.hasSuffix("(1/63)"), prompt.label)
            } else {
                XCTAssertTrue(prompt.label.hasPrefix("請說：") && prompt.label.hasSuffix("（1/63）"), prompt.label)
            }
            let screen = short ? CGRect(x: 0, y: 0, width: 375, height: 667) : app.windows.firstMatch.frame
            let stop = app.element("operating.stop").frame
            let frames = [
                "voice_check.card", "voice_check.mic", "voice_check.redo", "voice_check.restart",
                "precision.open", "operating.hint",
            ].map { ($0, app.element($0).frame) }
            for (id, frame) in frames {
                XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(what): \(id) \(frame) leaves")
                XCTAssertLessThanOrEqual(frame.maxY, stop.minY + 0.5, "\(what): \(id) reaches the STOP band")
            }
            for (index, a) in frames.enumerated() {
                for b in frames.dropFirst(index + 1) {
                    let overlap = a.1.intersection(b.1)
                    XCTAssertFalse(
                        !overlap.isNull && overlap.width > 1 && overlap.height > 1,
                        "\(what): \(a.0) \(a.1) runs into \(b.0) \(b.1)")
                }
            }
            XCTAssertTrue(app.element("voice_check.mic").isHittable, what)
            XCTAssertFalse(app.element("voice_check.redo").isEnabled, "\(what): no try to redo yet")
            attachScreenshot("voice-check-ready-\(language)-\(short ? 667 : 874)")
            app.terminate()
        }
    }

    func testATapListensOnceCountsTheTryAndMovesToTheNextPrompt() {
        let app = launch(["-voiceCheck", "YES", "-voiceCheckReadiness", "ready", "-voiceCheckHears", "前進一點"])
        expect(app, "voice_check.mic")
        XCTAssertTrue(app.element("voice_check.prompt").label.hasSuffix("(1/63)"))
        app.element("voice_check.mic").tap()
        let next = NSPredicate(format: "label ENDSWITH '(2/63)'")
        XCTAssertEqual(
            XCTWaiter().wait(
                for: [XCTNSPredicateExpectation(predicate: next, object: app.element("voice_check.prompt"))],
                timeout: 5),
            .completed, app.element("voice_check.prompt").label)
        let line = app.element("voice_check.line").label
        XCTAssertTrue(line.hasPrefix("Heard “前進一點” → forward, a little · "), line)
        XCTAssertTrue(line.hasSuffix(" ms"), line)
        XCTAssertTrue(app.element("voice_check.redo").isEnabled)
        expectLabel(app.element("operating.state"), "Available")
        attachScreenshot("voice-check-after-a-try")
        app.element("voice_check.redo").tap()
        expectLabel(app.element("voice_check.line"), "Tap the mic, then say it.")
        XCTAssertTrue(app.element("voice_check.prompt").label.hasSuffix("(1/63)"))
    }

    func testRefusedOrUnsupportedShowNoMicAndSaySoInSettings() {
        let cases = [
            (
                "refused",
                "Microphone or speech recognition is not allowed. Allow both in the iPhone's Settings, under "
                    + "Privacy & Security."
            ),
            (
                "unsupported",
                "This iPhone cannot recognise Taiwan Mandarin on the device, so the check cannot run. It "
                    + "never uses the network."
            ),
        ]
        for (readiness, status) in cases {
            let app = launch(["-voiceCheck", "YES", "-voiceCheckReadiness", readiness])
            expect(app, "precision.open")
            XCTAssertFalse(app.element("voice_check.mic").exists, readiness)
            XCTAssertFalse(app.element("voice_check.card").exists, readiness)
            app.element("operating.gear").tap()
            app.element("settings.aids").tap()
            let toggle = app.element("settings.voice_check")
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertEqual(toggle.value as? String, "1", readiness)
            XCTAssertEqual(app.element("settings.voice_check_status").label, status)
            attachScreenshot("voice-check-settings-\(readiness)")
            app.terminate()
        }
    }
}
