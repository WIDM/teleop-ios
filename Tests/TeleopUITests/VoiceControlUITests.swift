import UIKit
import XCTest

/// Voice fine control's microphone on the operating screen. Its switch is reached only by a launch that pins it
/// (`-voiceControl YES`); `-voiceControlReadiness` stands in for the permissions, `-voiceControlHears` for the
/// microphone, and `-voiceControlShows` puts the control in a named result, as practice cannot be too far from a
/// target and a real listen ends by itself. The capsule is one VoiceOver button: its label is the first line, its
/// value the second.
final class VoiceControlUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String], language: String = "en", short: Bool = false) -> XCUIApplication {
        let app = XCUIApplication.teleop(
            ["-startRoute", "p4_standby", "-voiceControl", "YES", "-voiceControlReadiness", "ready"] + extra
                + (short ? ["-screenFrame", "375x667x20x0"] : []),
            language: language)
        app.launch()
        expectLabel(app.element("operating.state"), language == "en" ? "Available" : "可操作", timeout: 8)
        return app
    }

    /// Inside the screen at 874 and 667 pt in both languages, above the STOP band, overlapping neither Fine controls,
    /// the scheme's hint, the guide nor a read-out, with the guide and its aids drawn.
    func testTheMicIsInsideTheScreenAndClearOfEverything() {
        for (language, short) in [("en", false), ("zh-Hant", false), ("en", true), ("zh-Hant", true)] {
            let what = "\(language) \(short ? 667 : 874)"
            let app = launch(
                [
                    "-assist", "YES", "-lockVariant", "off", "-operatingFixture", "ready_aids", "-voiceControlExample",
                    "0",
                ],
                language: language, short: short)
            expect(app, "voice_control.mic")
            let mic = app.element("voice_control.mic")
            XCTAssertEqual(mic.label, language == "en" ? "Tap to speak" : "按一下說話", what)
            XCTAssertEqual(mic.value as? String, language == "en" ? "For example 「前進一點」" : "例如「前進一點」", what)
            XCTAssertTrue(mic.isHittable, what)
            let screen = short ? CGRect(x: 0, y: 0, width: 375, height: 667) : app.windows.firstMatch.frame
            let stop = app.element("operating.stop").frame
            let frame = mic.frame
            XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(what): the mic \(frame) leaves")
            XCTAssertLessThanOrEqual(frame.maxY, stop.minY + 0.5, "\(what): the mic reaches the STOP band")
            var others = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'readout.'")).allElementsBoundByIndex
                .map { ($0.identifier, $0.frame) }
            XCTAssertFalse(others.isEmpty, "\(what): the read-outs are drawn")
            for id in [
                "precision.open", "operating.hint", "operating.hint_open", "operating.hint_close", "guide.above",
                "guide.behind", "operating.state",
            ] where app.element(id).exists {
                others.append((id, app.element(id).frame))
            }
            XCTAssertTrue(others.contains { $0.0 == "precision.open" }, what)
            XCTAssertTrue(others.contains { $0.0 == "guide.above" }, what)
            for (id, other) in others {
                let overlap = frame.intersection(other)
                XCTAssertFalse(
                    !overlap.isNull && overlap.width > 1 && overlap.height > 1,
                    "\(what): the mic \(frame) runs into \(id) \(other)")
            }
            attachScreenshot("voice-control-guide-\(language)-\(short ? 667 : 874)")
            app.terminate()
        }
    }

    /// One flow in practice: a press, a scripted phrase, and the accepted line with what was heard.
    func testAPressOfTheMicMovesTheArmAndSaysItBack() {
        for language in ["en", "zh-Hant"] {
            let app = launch(["-voiceControlHears", "往前一公分", "-voiceContinuous", "NO"], language: language)
            expect(app, "voice_control.mic")
            let mic = app.element("voice_control.mic")
            mic.tap()
            let sentence = language == "en" ? "Forward 1 cm." : "前進 1 公分。"
            XCTAssertEqual(
                XCTWaiter().wait(
                    for: [
                        XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", sentence), object: mic)
                    ],
                    timeout: 8), .completed, "\(language): \(mic.label)")
            XCTAssertEqual(mic.value as? String, language == "en" ? "Heard 「往前一公分」" : "聽到「往前一公分」", language)
            app.terminate()
        }
    }

    /// Each named result, as its lines read and as it looks, in both languages and at both heights.
    func testTheResultsAsTheyLook() {
        let results: [(String, (String, String), (String, String))] = [
            ("ready", ("Tap to speak", "For example 「前進一點」"), ("按一下說話", "例如「前進一點」")),
            ("listening", ("Speak now", "For example 「前進一點」"), ("請說", "例如「前進一點」")),
            ("accepted", ("Forward 1 cm.", "Heard 「前進一點」"), ("前進 1 公分。", "聽到「前進一點」")),
            ("refused", ("Too far from the target", "Heard 「前進一點」"), ("離目標太遠", "聽到「前進一點」")),
            (
                "not_understood", ("Not understood 「網上一點」", "For example 「前進一點」"),
                ("沒聽懂「網上一點」", "例如「前進一點」")
            ),
        ]
        for (name, english, chinese) in results {
            for (language, short) in [("en", false), ("zh-Hant", false), ("en", true), ("zh-Hant", true)] {
                let what = "\(name) \(language) \(short ? 667 : 874)"
                let app = launch(
                    ["-voiceControlShows", name, "-voiceControlExample", "0"], language: language, short: short)
                expect(app, "voice_control.mic")
                let mic = app.element("voice_control.mic")
                let lines = language == "en" ? english : chinese
                XCTAssertEqual(mic.label, lines.0, what)
                XCTAssertEqual((mic.value as? String) ?? "", lines.1, what)
                let screen = short ? CGRect(x: 0, y: 0, width: 375, height: 667) : app.windows.firstMatch.frame
                XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(mic.frame), what)
                attachScreenshot("voice-control-\(name)-\(language)-\(short ? 667 : 874)")
                app.terminate()
            }
        }
    }

    /// The hidden axis control's launch argument: the microphone is not drawn.
    func testWithTheVoiceEntryArgumentTheMicIsNotDrawn() {
        let app = launch(["-voiceEntry", "YES"])
        expect(app, "voice.axis")
        XCTAssertFalse(app.element("voice_control.mic").exists)
    }

    /// A session's own lines, pinned: paused, drawn as ready with nothing under it, and listening after a miss, drawn
    /// as listening, with what was heard and an example; in both languages and at both heights.
    func testThePausedAndAfterMissLinesAsTheyLook() {
        let results: [(String, (String, String), (String, String))] = [
            ("paused", ("Paused", ""), ("暫停聆聽", "")),
            (
                "listening_after_miss", ("Not understood 「網上一點」", "For example 「再一點」"),
                ("沒聽懂「網上一點」", "例如「再一點」")
            ),
        ]
        for (name, english, chinese) in results {
            for (language, short) in [("en", false), ("zh-Hant", false), ("en", true), ("zh-Hant", true)] {
                let what = "\(name) \(language) \(short ? 667 : 874)"
                let app = launch(
                    ["-voiceControlShows", name, "-voiceControlExample", "2"], language: language, short: short)
                expect(app, "voice_control.mic")
                let mic = app.element("voice_control.mic")
                let lines = language == "en" ? english : chinese
                XCTAssertEqual(mic.label, lines.0, what)
                XCTAssertEqual((mic.value as? String) ?? "", lines.1, what)
                let screen = short ? CGRect(x: 0, y: 0, width: 375, height: 667) : app.windows.firstMatch.frame
                XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(mic.frame), what)
                attachScreenshot("voice-control-\(name)-\(language)-\(short ? 667 : 874)")
                app.terminate()
            }
        }
    }

    /// With continuous listening on, a press starts a session: the control listens, with an example under it, and
    /// goes on listening (the stand-in hears nothing until stopped); a second press ends it and the control is ready.
    func testAPressWithContinuousOnListensUntilASecondPress() {
        for language in ["en", "zh-Hant"] {
            let app = launch(
                ["-voiceControlSilent", "YES", "-voiceContinuous", "YES", "-voiceControlExample", "0"],
                language: language)
            expect(app, "voice_control.mic")
            let mic = app.element("voice_control.mic")
            mic.tap()
            expectLabel(mic, language == "en" ? "Speak now" : "請說", timeout: 5)
            XCTAssertEqual(mic.value as? String, language == "en" ? "For example 「前進一點」" : "例如「前進一點」", language)
            attachScreenshot("voice-control-session-listening-\(language)")
            mic.tap()
            expectLabel(mic, language == "en" ? "Tap to speak" : "按一下說話", timeout: 5)
            XCTAssertEqual(mic.value as? String, language == "en" ? "For example 「前進一點」" : "例如「前進一點」", language)
            app.terminate()
        }
    }
}
