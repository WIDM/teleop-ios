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
        app.element("settings.voice").tap()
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

    /// The card covers nothing on the operating screen: not the guide's read-outs (height, jaws, target), its views,
    /// the state, the hint or any button, while a try is asked and with the whole summary at the end, at 874 pt and
    /// 667 pt, in both languages. `-voiceCheckFinished YES` starts with a check done whose summary has every line.
    func testTheCardCoversNoneOfTheGuidesReadOutsNorAnythingElse() {
        for finished in [false, true] {
            for (language, short) in [("en", false), ("zh-Hant", false), ("en", true), ("zh-Hant", true)] {
                let what = "\(finished ? "summary" : "asking") \(language) \(short ? 667 : 874)"
                let app = XCUIApplication.teleop(
                    [
                        "-assist", "YES", "-lockVariant", "off", "-operatingFixture", "ready_aids", "-startRoute",
                        "p4_standby", "-voiceCheck", "YES", "-voiceCheckReadiness", "ready",
                    ] + (finished ? ["-voiceCheckFinished", "YES"] : [])
                        + (short ? ["-screenFrame", "375x667x20x0"] : []),
                    language: language)
                app.launch()
                expect(app, "voice_check.card")
                let lines = app.descendants(matching: .any).matching(identifier: "voice_check.line").count
                XCTAssertEqual(lines, finished ? 7 : 1, "\(what): the card's lines under the first")
                if finished {
                    let title = app.element("voice_check.prompt").label
                    XCTAssertTrue(title == "Check done" || title == "檢查完成", "\(what): \(title)")
                }
                let readouts = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "identifier BEGINSWITH 'readout.'")).allElementsBoundByIndex
                let readoutIDs = Set(readouts.map(\.identifier))
                for id in ["readout.height", "readout.jaws", "readout.target"] {
                    XCTAssertTrue(readoutIDs.contains(id), "\(what): \(id) is drawn")
                }
                let screen = short ? CGRect(x: 0, y: 0, width: 375, height: 667) : app.windows.firstMatch.frame
                let card = app.element("voice_check.card").frame
                XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(card), "\(what): the card \(card) leaves")
                var others = readouts.map { ($0.identifier, $0.frame) }
                for id in [
                    "operating.state", "operating.detail", "guide.above", "guide.behind", "operating.hint",
                    "operating.hint_open", "operating.hint_close", "precision.open", "voice_check.mic",
                    "voice_check.redo", "voice_check.restart", "operating.stop", "operating.gear",
                ] where app.element(id).exists {
                    others.append((id, app.element(id).frame))
                }
                XCTAssertGreaterThanOrEqual(others.count, 12, "\(what): \(others.map(\.0))")
                for (id, frame) in others {
                    let overlap = card.intersection(frame)
                    XCTAssertFalse(
                        !overlap.isNull && overlap.width > 0.5 && overlap.height > 0.5,
                        "\(what): the card \(card) covers \(id) \(frame)")
                }
                attachScreenshot(
                    "voice-check-guide-\(finished ? "summary" : "asking")-\(language)-\(short ? 667 : 874)")
                app.terminate()
            }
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

    /// The card's summary gives the number of round 2's misses and says where they are; the Voice page, opened from the
    /// Aids page, lists the last finished check's summary and every miss on a line of its own, in a page that scrolls.
    func testTheAidsPageListsTheLastSummaryAndEveryRoundTwoMiss() {
        let app = launch(["-voiceCheck", "YES", "-voiceCheckReadiness", "ready", "-voiceCheckFinished", "YES"])
        expect(app, "voice_check.card")
        let lines = app.descendants(matching: .any).matching(identifier: "voice_check.line").allElementsBoundByIndex
        XCTAssertEqual(lines.last?.label, "Round 2 not understood: 2, listed in Settings → Aids → Voice")
        app.element("operating.gear").tap()
        app.element("settings.aids").tap()
        app.element("settings.voice").tap()
        XCTAssertTrue(app.element("settings.voice_check").waitForExistence(timeout: 5))
        let misses = app.descendants(matching: .any).matching(identifier: "settings.voice_check_miss")
        var swipes = 0
        while misses.count < 2, swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertEqual(misses.allElementsBoundByIndex.map(\.label), ["“再半公分”", "“把夾爪合起來”"])
        let summary = app.descendants(matching: .any).matching(identifier: "settings.voice_check_summary")
            .allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(summary.contains { $0.hasPrefix("Round 1: right ") }, "\(summary)")
        XCTAssertTrue(summary.contains { $0.hasPrefix("Not passed: ") || $0.hasPrefix("Passed: ") }, "\(summary)")
        attachScreenshot("voice-check-aids-summary")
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
            app.element("settings.voice").tap()
            let toggle = app.element("settings.voice_check")
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertEqual(toggle.value as? String, "1", readiness)
            XCTAssertEqual(app.element("settings.voice_check_status").label, status)
            attachScreenshot("voice-check-settings-\(readiness)")
            app.terminate()
        }
    }
}
