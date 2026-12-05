import UIKit
import XCTest

/// Voice fine control's row on the Voice page, which the Aids page's last row opens, directly above the voice check's
/// test switch: its label in both languages, its value, and the line under it while off and in each readiness. Its
/// switch is reached only by a launch that pins it (`-voiceControl YES`), never by turning it in the app, so no other UI
/// test launches with it saved; `-voiceControlReadiness` stands in for the permissions.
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

    func testWithTheSwitchOffTheRowSaysWhatItDoesAboveTheTestSwitch() {
        for language in ["en", "zh-Hant"] {
            let app = openAids([], language: language)
            let toggle = app.element("settings.voice_control")
            XCTAssertEqual(toggle.value as? String, "0", language)
            let check = app.element("settings.voice_check")
            XCTAssertTrue(check.exists, language)
            XCTAssertLessThan(toggle.frame.minY, check.frame.minY, "\(language): above the test switch")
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
                "Ready. Tap the microphone on the operating screen, then say one command; each tap listens once. "
                    + "Screen turns and Key turns only; there is no microphone in Buttons.\nWhile the switch is on, "
                    + "the app's sounds and speech may be silent during a phone call: do not operate during a call. "
                    + "STOP itself still stops the arm."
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
            let app = openAids(["-voiceControl", "YES", "-voiceControlReadiness", readiness])
            let toggle = app.element("settings.voice_control")
            XCTAssertEqual(toggle.value as? String, "1", readiness)
            XCTAssertEqual(app.element("settings.voice_control_status").label, status, readiness)
            XCTAssertEqual(app.element("settings.voice_check").value as? String, "0", "\(readiness): one at a time")
            attachScreenshot("voice-control-settings-\(readiness)")
            app.terminate()
        }
    }

    /// Both pinned on for one launch: the feature is kept and the test switch is off.
    func testALaunchWithBothOnKeepsTheFeature() {
        let app = openAids(["-voiceControl", "YES", "-voiceCheck", "YES", "-voiceControlReadiness", "ready"])
        XCTAssertEqual(app.element("settings.voice_control").value as? String, "1")
        XCTAssertEqual(app.element("settings.voice_check").value as? String, "0")
    }
}
