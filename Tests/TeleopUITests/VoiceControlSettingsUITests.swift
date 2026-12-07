import UIKit
import XCTest

/// Voice fine control's row on the Voice page, which the Aids page's last row opens: its label in both languages, its
/// value, and the line under it while off and in each readiness; with it on, the continuous setting and what the
/// operator can say. The voice check's switch is not on the page. The feature's switch is reached only by a launch that
/// pins it (`-voiceControl YES`), never by turning it in the app, so no other UI test launches with it saved;
/// `-voiceControlReadiness` stands in for the permissions.
final class VoiceControlSettingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openAids(_ extra: [String], language: String = "en") -> XCUIApplication {
        let app = XCUIApplication.teleop(["-startRoute", "p4_standby"] + extra, language: language)
        app.launch()
        expectLabel(app.element("operating.state"), language == "en" ? "Available" : "可操作", timeout: 8)
        app.element("operating.gear").tap()
        app.element("settings.aids").tap()
        app.element("settings.voice").tap()
        XCTAssertTrue(app.element("settings.voice_control").waitForExistence(timeout: 5))
        return app
    }

    func testWithTheSwitchOffTheRowSaysWhatItDoesAndIsAloneOnThePage() {
        for language in ["en", "zh-Hant"] {
            let app = openAids([], language: language)
            let toggle = app.element("settings.voice_control")
            XCTAssertEqual(toggle.value as? String, "0", language)
            for id in ["settings.voice_check", "settings.voice_continuous", "settings.voice_phrases.move_little"] {
                XCTAssertFalse(app.element(id).exists, "\(language): no \(id) with the switch off")
            }
            if language == "en" {
                XCTAssertEqual(toggle.label, "Voice fine control")
                XCTAssertEqual(
                    app.element("settings.voice_control_status").label,
                    "Tap the microphone on the operating screen and say a command such as 「前進一點」 (forward a "
                        + "little): the arm moves and the app says what it does. Screen turns and Key turns only. "
                        + "Recognised on the phone; nothing is sent over the network.")
            } else {
                XCTAssertEqual(toggle.label, "語音微調")
                XCTAssertEqual(
                    app.element("settings.voice_control_status").label,
                    "在操作畫面按一下麥克風，說出指令，例如「前進一點」：手臂會移動，App 會說出它在做什麼。"
                        + "只有「螢幕轉腕」和「按鍵轉腕」模式可用。在手機上辨識，不會傳到網路。")
            }
            attachScreenshot("voice-control-settings-off-\(language)")
            app.terminate()
        }
    }

    func testEachReadinessIsSaidUnderTheRow() {
        let cases = [
            (
                "ready",
                "Ready. Tap the microphone on the operating screen and say one command after another; it keeps "
                    + "listening until you tap it again. Screen turns and Key turns only; there is no microphone in "
                    + "Buttons.\nWhile the switch is on, the app's sounds and speech may be silent during a phone call: "
                    + "do not operate during a call. STOP itself still stops the arm."
            ),
            (
                "refused",
                "Microphone or speech recognition is not allowed. Allow both in the iPhone's Settings, under "
                    + "Privacy & Security."
            ),
            (
                "unsupported",
                "This iPhone cannot recognise Taiwan Mandarin on the device, so voice fine control cannot be used. "
                    + "It never uses the network."
            ),
        ]
        for (readiness, status) in cases {
            let app = openAids(["-voiceControl", "YES", "-voiceControlReadiness", readiness, "-voiceContinuous", "YES"])
            let toggle = app.element("settings.voice_control")
            XCTAssertEqual(toggle.value as? String, "1", readiness)
            XCTAssertEqual(app.element("settings.voice_control_status").label, status, readiness)
            XCTAssertFalse(app.element("settings.voice_check").exists, "\(readiness): no test switch on the page")
            attachScreenshot("voice-control-settings-\(readiness)")
            app.terminate()
        }
    }

    /// Both pinned on for one launch: the feature is kept and the test switch is off.
    func testALaunchWithBothOnKeepsTheFeature() {
        let app = openAids(["-voiceControl", "YES", "-voiceCheck", "YES", "-voiceControlReadiness", "ready"])
        XCTAssertEqual(app.element("settings.voice_control").value as? String, "1")
        XCTAssertFalse(app.element("settings.voice_check").exists, "no test switch on the page")
    }

    /// With continuous listening off, ready says each tap listens once.
    func testReadyWithContinuousOffSaysEachTapListensOnce() {
        let app = openAids(["-voiceControl", "YES", "-voiceControlReadiness", "ready", "-voiceContinuous", "NO"])
        XCTAssertEqual(
            app.element("settings.voice_control_status").label,
            "Ready. Tap the microphone on the operating screen, then say one command; each tap listens once. "
                + "Screen turns and Key turns only; there is no microphone in Buttons.\nWhile the switch is on, "
                + "the app's sounds and speech may be silent during a phone call: do not operate during a call. "
                + "STOP itself still stops the arm.")
        XCTAssertEqual(app.element("settings.voice_continuous").value as? String, "0")
    }

    /// With the switch on, in both languages: the continuous setting under it, on, with what it does, then what the
    /// operator can say, the moves with this arm's distances (the bundled SO-101 profile: a little is 1 cm, a little
    /// more 0.5 cm) and the other words for each.
    func testWithTheSwitchOnThePageHasTheSettingAndWhatYouCanSay() {
        // In the page's order, top to bottom: (identifier, English, Chinese).
        let words: [(String, String, String)] = [
            (
                "settings.voice_continuous",
                "Keep listening",
                "連續聆聽"
            ),
            (
                "settings.voice_continuous_help",
                "On: one tap of the microphone and it keeps listening; tap again to turn it off. It pauses while "
                    + "the app speaks, the arm moves or your hand is on the controls, then listens again by itself. "
                    + "After two minutes with no command and no hand on the controls it turns itself off. Off: each "
                    + "tap listens for one phrase.",
                "開：按一次麥克風後會一直聽，再按一次關掉。App 說話、手臂在動、你的手按著時先暫停，之後自己接著聽。"
                    + "兩分鐘沒有指令也沒有動手，會自己關掉。關：每按一次聽一句。"
            ),
            (
                "settings.voice_phrases.move_little",
                "「前進一點」, 「後退一點」, 「往左一點」, 「往右一點」, 「往上一點」, 「往下一點」",
                "「前進一點」、「後退一點」、「往左一點」、「往右一點」、「往上一點」、「往下一點」"
            ),
            (
                "settings.voice_phrases.move_little.meaning",
                "Moves 1 cm that way",
                "往那個方向移動 1 公分"
            ),
            (
                "settings.voice_phrases.move_little.others",
                "Also: 往前, 向前, 往後, 向後, 向左, 向右, 向上, 向下, 一點點",
                "也可以說：往前、向前、往後、向後、向左、向右、向上、向下、一點點"
            ),
            (
                "settings.voice_phrases.move_centimetres",
                "「前進一公分」, 「前進兩公分」, 「前進三公分」",
                "「前進一公分」、「前進兩公分」、「前進三公分」"
            ),
            (
                "settings.voice_phrases.move_centimetres.meaning",
                "Moves that many centimetres, in any direction",
                "任何方向都可以，移動說的公分數"
            ),
            (
                "settings.voice_phrases.again",
                "「再一點」",
                "「再一點」"
            ),
            (
                "settings.voice_phrases.again.meaning",
                "0.5 cm more, the same way as the last move",
                "照上一次的方向再移動 0.5 公分"
            ),
            (
                "settings.voice_phrases.jaws",
                "「夾緊」, 「張開」",
                "「夾緊」、「張開」"
            ),
            (
                "settings.voice_phrases.jaws.others",
                "Also: 夾住, 打開",
                "也可以說：夾住、打開"
            ),
        ]
        for language in ["en", "zh-Hant"] {
            let app = openAids(
                ["-voiceControl", "YES", "-voiceControlReadiness", "ready", "-voiceContinuous", "YES"],
                language: language)
            XCTAssertFalse(app.element("settings.voice_check").exists, "\(language): no test switch on the page")
            let toggle = app.element("settings.voice_continuous")
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), language)
            XCTAssertEqual(toggle.value as? String, "1", "\(language): on")
            XCTAssertGreaterThan(
                toggle.frame.minY, app.element("settings.voice_control").frame.maxY, "\(language): under the feature")
            attachScreenshot("voice-page-on-\(language)")
            for (id, english, chinese) in words {
                let label = language == "en" ? english : chinese
                let element = app.element(id)
                var swipes = 0
                while !element.exists, swipes < 6 {
                    app.swipeUp()
                    swipes += 1
                }
                XCTAssertEqual(element.label, label, "\(language): \(id)")
            }
            attachScreenshot("voice-page-on-\(language)-phrases")
            app.terminate()
        }
    }
}
