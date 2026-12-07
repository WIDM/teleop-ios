import TeleopCore
import XCTest
@testable import Teleop

/// The cancels the controller owns: a camera stop and a scene reset end the listen in progress, whichever user it is
/// for, from the controller itself, so a caller that reaches the controller directly cannot bypass them. Nothing of
/// the old listen counts or reaches the door when its result arrives afterwards.
final class VoiceListenCancelTests: XCTestCase {
    private var ears: VoiceCheckEars!
    private var checkEvents: [(String, [String: Any])] = []

    private func makeModel(check: Bool, control: Bool) -> AppModel {
        ears = VoiceCheckEars()
        checkEvents = []
        let model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
            repeatBackSpeech: { SpySpeech() }, pose: { TestPose.portrait }, liveLink: false,
            voiceCheckRecognizer: ears, voiceCheckAccess: VoiceCheckGate(now: .ready),
            voiceCheckAudio: VoiceCheckCategory(), voiceCheckOn: check, voiceControlOn: control,
            voiceContinuous: false, sessionRecord: SessionRecord(url: nil))
        let recordCheck = model.voiceCheck.record
        model.voiceCheck.record = { [unowned self] kind, details in
            checkEvents.append((kind, details))
            recordCheck(kind, details)
        }
        return model
    }

    /// Waits on the main queue until `done` holds.
    private func waitUntil(_ what: String, _ done: @escaping () -> Bool) {
        let reached = expectation(description: what)
        func look() {
            if done() { return reached.fulfill() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: look)
        }
        look()
        wait(for: [reached], timeout: 30)
    }

    /// The three ways in: the controller's camera stop, its scene reset, and a reset in practice, which reaches the
    /// controller's reset.
    private let cancels: [(String, String, (AppModel) -> Void)] = [
        ("camera", "camera_stopped", { $0.controller.cameraInterrupted(true) }),
        ("scene reset", "scene_reset", { $0.controller.sceneReset() }),
        ("practice reset", "scene_reset", { $0.runReset() }),
    ]

    func testACameraStopOrAResetEndsTheChecksListenUncounted() {
        for (name, reason, cancel) in cancels {
            let model = makeModel(check: true, control: false)
            waitUntil("the app is quiet") { model.voiceCheck.mayListen() }
            let meant = model.voiceCheck.check.prompt!.meant
            model.voiceCheck.tap()
            XCTAssertTrue(model.voiceCheck.listening, name)
            let old = ears.starts.last!.epoch
            cancel(model)
            XCTAssertFalse(model.voiceCheck.listening, name)
            XCTAssertNil(model.voiceListener.user, name)
            XCTAssertNil(ears.listening, "\(name): the recogniser was stopped")
            XCTAssertEqual(
                checkEvents.last { $0.0 == "listen_cancelled" }?.1["reason"] as? String, reason, name)
            XCTAssertEqual(model.voiceCheck.notice, .stopped, name)
            ears.send(.transcript(meant.canonicalPhrase, final: true, capturedAt: 0), epoch: old)
            ears.send(.ended(.finalResult), epoch: old)
            XCTAssertTrue(model.voiceCheck.check.tries.isEmpty, "\(name): the old result counts nothing")
        }
    }
}
