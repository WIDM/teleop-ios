import AVFoundation
import TeleopCore
import XCTest
@testable import Teleop

/// Voice fine control's switch beside the voice check's test switch, over the one listener they share: off by default
/// and stored apart from the test switch; only one of the two on, either way, also during a listen and while a
/// permission answer is pending; a launch with both stored keeps the feature; the launch asks for the recording
/// category when either is stored on and nothing after it asks again; whether the feature is ready to listen, says to
/// reopen the app, or could not get the microphone; and a profile with no `voice` section offering none of it.
final class VoiceControlSwitchTests: XCTestCase {
    private var savedLanguage = L10n.language
    private var ears: VoiceCheckEars!
    private var gate: VoiceCheckGate!
    private var category: VoiceCheckCategory!
    private var checkEvents: [(String, [String: Any])] = []
    private var controlEvents: [(String, [String: Any])] = []

    override func setUp() {
        super.setUp()
        savedLanguage = L10n.language
        L10n.language = .en
    }

    override func tearDown() {
        L10n.language = savedLanguage
        super.tearDown()
    }

    /// A model with both switches handed in, so nothing is read from or written to the saved settings.
    private func makeModel(
        check: Bool, control: Bool, readiness: VoiceCheckReadiness? = .ready, answer: VoiceCheckReadiness = .ready,
        late: Bool = false, profile: RobotProfile = TestProfiles.so101, record: SessionRecord = SessionRecord(url: nil),
        categoryAnswersLate: Bool = false, categorySets: Bool = true
    ) -> AppModel {
        ears = VoiceCheckEars()
        gate = VoiceCheckGate(now: readiness, answer: answer)
        gate.answersLate = late
        category = VoiceCheckCategory()
        category.answersLate = categoryAnswersLate
        category.sets = categorySets
        checkEvents = []
        controlEvents = []
        let model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
            repeatBackSpeech: { SpySpeech() }, pose: { TestPose.portrait }, liveLink: false, profile: profile,
            voiceCheckRecognizer: ears, voiceCheckAccess: gate, voiceCheckAudio: category, voiceCheckOn: check,
            voiceControlOn: control, voiceContinuous: false, sessionRecord: record)
        let recordCheck = model.voiceCheck.record
        model.voiceCheck.record = { [unowned self] kind, details in
            checkEvents.append((kind, details))
            recordCheck(kind, details)
        }
        model.onVoiceControlEvent = { [unowned self] kind, details in controlEvents.append((kind, details)) }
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

    /// Keeps the saved values of `keys`, removes them for the test, and puts them back afterwards.
    private func withSaved(_ keys: [String], _ body: () -> Void) {
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) } }
        body()
    }

    private var profileWithoutVoice: RobotProfile {
        var profile = TestProfiles.so101
        profile.voice = nil
        return profile
    }

    // MARK: The switch (design section 7, item 1)

    func testTheSwitchIsOffByDefaultAndStoredApartFromTheTestSwitch() {
        withSaved([VoiceControlModel.key, VoiceCheckModel.key]) {
            let fresh = AppModel(
                start: .p4, speech: NoSpeech(), liveLink: false, voiceCheckRecognizer: VoiceCheckEars(),
                voiceCheckAccess: VoiceCheckGate(now: .ready), voiceContinuous: false,
                sessionRecord: SessionRecord(url: nil))
            XCTAssertFalse(fresh.voiceControlOn)
            XCTAssertFalse(fresh.voiceControl.readyToListen)
            XCTAssertTrue(fresh.voiceControl.available)

            UserDefaults.standard.set(true, forKey: VoiceCheckModel.key)
            let testOnly = AppModel(
                start: .p4, speech: NoSpeech(), liveLink: false, voiceCheckRecognizer: VoiceCheckEars(),
                voiceCheckAccess: VoiceCheckGate(now: .ready), voiceContinuous: false,
                sessionRecord: SessionRecord(url: nil))
            XCTAssertFalse(testOnly.voiceControlOn, "the stored test switch is not taken as its value")
            XCTAssertFalse(testOnly.voiceCheckOn, "a stored check is no longer read")
            XCTAssertNil(UserDefaults.standard.object(forKey: VoiceControlModel.key), "nothing written for it")
        }
    }

    func testTheStoredSwitchSurvivesARelaunch() {
        withSaved([VoiceControlModel.key, VoiceCheckModel.key]) {
            func launch() -> AppModel {
                AppModel(
                    start: .p4, speech: NoSpeech(), liveLink: false, voiceCheckRecognizer: VoiceCheckEars(),
                    voiceCheckAccess: VoiceCheckGate(now: .ready), voiceContinuous: false,
                    sessionRecord: SessionRecord(url: nil))
            }
            let first = launch()
            XCTAssertFalse(first.voiceControlOn)
            first.voiceControlOn = true
            XCTAssertEqual(UserDefaults.standard.object(forKey: VoiceControlModel.key) as? Bool, true)
            let relaunched = launch()
            XCTAssertTrue(relaunched.voiceControlOn, "kept across launches")
            XCTAssertTrue(relaunched.voiceControl.readyToListen, "stored on: the launch asked for recording")
            relaunched.voiceControlOn = false
            XCTAssertFalse(launch().voiceControlOn)
        }
    }

    /// Turning one on turns the other off, in both directions, as one change: readiness is kept, nothing is asked
    /// again, and each switch records its own change.
    func testTurningOneOnTurnsTheOtherOffBothWays() {
        let model = makeModel(check: true, control: false, readiness: nil, answer: .ready)
        XCTAssertEqual(gate.asked, 1)
        XCTAssertTrue(model.voiceCheck.showsMic)
        model.setVoiceSwitch(.control, on: true, save: false)
        XCTAssertTrue(model.voiceControl.on)
        XCTAssertFalse(model.voiceCheck.on)
        XCTAssertFalse(model.voiceCheck.showsMic)
        XCTAssertEqual(model.voiceControl.readiness, .ready, "readiness kept")
        XCTAssertTrue(model.voiceControl.readyToListen)
        XCTAssertEqual(gate.asked, 1, "nothing asked again")
        XCTAssertEqual(checkEvents.filter { $0.0 == "switch" }.map { $0.1["on"] as? Bool }, [false])
        XCTAssertEqual(controlEvents.filter { $0.0 == "switch" }.map { $0.1["on"] as? Bool }, [true])

        model.setVoiceSwitch(.check, on: true, save: false)
        XCTAssertTrue(model.voiceCheck.on)
        XCTAssertFalse(model.voiceControl.on)
        XCTAssertFalse(model.voiceControl.readyToListen)
        XCTAssertTrue(model.voiceCheck.showsMic)
        XCTAssertEqual(model.voiceCheck.readiness, .ready)
        XCTAssertEqual(gate.asked, 1)
        XCTAssertEqual(controlEvents.filter { $0.0 == "switch" }.map { $0.1["on"] as? Bool }, [true, false])

        model.setVoiceSwitch(.check, on: false, save: false)
        XCTAssertNil(model.voiceListener.readiness, "both off: forgotten")
        model.setVoiceSwitch(.control, on: true, save: false)
        XCTAssertEqual(model.voiceControl.readiness, .ready, "read again")
        XCTAssertEqual(gate.asked, 1, "already answered: read, not asked")
    }

    /// The feature turned on while the check listens: the check's listen is cancelled uncounted; its final result
    /// arriving afterwards counts nothing; and when the check listens again, a result of the old listen arriving then
    /// is dropped and the new listen's own result counts once.
    func testAHandOverDuringAListenLeavesNoListenOfTheOldUser() {
        let model = makeModel(check: true, control: false)
        waitUntil("the app is quiet") { model.voiceCheck.mayListen() }
        let meant = model.voiceCheck.check.prompt!.meant
        model.voiceCheck.tap()
        XCTAssertTrue(model.voiceCheck.listening)
        let old = ears.starts.last!.epoch
        model.setVoiceSwitch(.control, on: true, save: false)
        XCTAssertFalse(model.voiceCheck.listening)
        XCTAssertNil(model.voiceListener.user, "no listen of the old user survives")
        XCTAssertNil(ears.listening, "the recogniser was stopped")
        XCTAssertEqual(checkEvents.last { $0.0 == "listen_cancelled" }?.1["reason"] as? String, "switch_off")
        ears.send(.transcript(meant.canonicalPhrase, final: true, capturedAt: 0), epoch: old)
        ears.send(.ended(.finalResult), epoch: old)
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty, "the old result counts nothing")
        XCTAssertNil(model.voiceListener.user)

        model.setVoiceSwitch(.check, on: true, save: false)
        model.voiceCheck.tap()
        let new = ears.starts.last!.epoch
        XCTAssertGreaterThan(new, old, "the number only grows")
        ears.send(.transcript(meant.canonicalPhrase, final: true, capturedAt: 0), epoch: old)
        ears.send(.ended(.finalResult), epoch: old)
        XCTAssertTrue(model.voiceCheck.listening, "an old final after the new listen started is dropped")
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty)
        ears.hear(meant.canonicalPhrase, final: true)
        XCTAssertEqual(model.voiceCheck.check.tries.map(\.outcome), [.right])
    }

    /// The same, the other way: the check turned on again while the feature is on hands the switch back, and the
    /// feature has no listen afterwards.
    func testTurningTheCheckOnTurnsTheFeatureOffAndItHasNoListen() {
        let model = makeModel(check: false, control: true)
        XCTAssertTrue(model.voiceControl.readyToListen)
        model.setVoiceSwitch(.check, on: true, save: false)
        XCTAssertFalse(model.voiceControl.on)
        XCTAssertFalse(model.voiceControl.listening)
        XCTAssertFalse(model.voiceControl.readyToListen)
        XCTAssertTrue(model.voiceCheck.showsMic, "the launch asked for recording because of the feature")
    }

    /// A permission answer pending while the switch changes hands lands on the listener: the switch now on gets it,
    /// and records it as its own. One arriving after both switches are off changes nothing.
    func testAPermissionAnswerPendingAcrossAHandOverLandsOnTheListener() {
        let model = makeModel(check: true, control: false, readiness: nil, answer: .ready, late: true)
        XCTAssertEqual(gate.asked, 1)
        XCTAssertNil(model.voiceCheck.readiness)
        model.setVoiceSwitch(.control, on: true, save: false)
        XCTAssertEqual(gate.asked, 1, "not asked twice")
        XCTAssertNil(model.voiceControl.readiness, "still asking")
        XCTAssertEqual(VoiceControlWords.status(on: true, readiness: nil), L10n.string("voice_check.status.asking"))
        gate.giveAnswer()
        XCTAssertEqual(model.voiceListener.readiness, .ready)
        XCTAssertEqual(model.voiceControl.readiness, .ready)
        XCTAssertTrue(model.voiceControl.readyToListen)
        XCTAssertNil(model.voiceCheck.readiness, "the check is off")
        XCTAssertEqual(controlEvents.last { $0.0 == "readiness" }?.1["readiness"] as? String, "ready")
        XCTAssertFalse(checkEvents.contains { $0.0 == "readiness" }, "recorded by the switch that is on")

        let off = makeModel(check: false, control: true, readiness: nil, answer: .ready, late: true)
        XCTAssertEqual(gate.asked, 1)
        off.setVoiceSwitch(.control, on: false, save: false)
        gate.giveAnswer()
        XCTAssertNil(off.voiceListener.readiness, "an answer after both are off changes nothing")
        XCTAssertFalse(off.voiceControl.on)
        XCTAssertFalse(controlEvents.contains { $0.0 == "readiness" })
    }

    /// A launch that finds both stored on keeps the feature; the stored check is not read, so the feature alone asks for
    /// recording, and nothing is written for the check; with the switches handed in, nothing is written either.
    func testALaunchWithBothStoredKeepsTheFeature() {
        withSaved([VoiceControlModel.key, VoiceCheckModel.key]) {
            UserDefaults.standard.set(true, forKey: VoiceControlModel.key)
            UserDefaults.standard.set(true, forKey: VoiceCheckModel.key)
            let launchCategory = VoiceCheckCategory()
            let model = AppModel(
                start: .p4, speech: NoSpeech(), liveLink: false, voiceCheckRecognizer: VoiceCheckEars(),
                voiceCheckAccess: VoiceCheckGate(now: .ready), voiceCheckAudio: launchCategory,
                voiceContinuous: false, sessionRecord: SessionRecord(url: nil))
            XCTAssertTrue(model.voiceControlOn)
            XCTAssertFalse(model.voiceCheckOn)
            XCTAssertEqual(
                UserDefaults.standard.object(forKey: VoiceCheckModel.key) as? Bool, true,
                "nothing written for the check")
            XCTAssertEqual(launchCategory.asked, 1, "one ask for recording")
            XCTAssertTrue(model.voiceControl.readyToListen)

            UserDefaults.standard.set(true, forKey: VoiceCheckModel.key)
            let handed = makeModel(check: true, control: true)
            XCTAssertTrue(handed.voiceControlOn)
            XCTAssertFalse(handed.voiceCheckOn)
            XCTAssertEqual(
                UserDefaults.standard.object(forKey: VoiceCheckModel.key) as? Bool, true, "handed in: nothing written")
        }
    }

    func testTheSettingsRecordNamesBothSwitches() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceControl-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.log")
        let record = SessionRecord(url: url)
        let model = makeModel(check: false, control: true, record: record)
        model.setVoiceSwitch(.check, on: true, save: false)
        record.flush()
        let log = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        XCTAssertTrue(log.contains("voiceCheck=false voiceControl=true"), log)
        XCTAssertTrue(log.contains("voiceCheck=true voiceControl=false"), log)
        XCTAssertTrue(log.contains("voice_control switch on=false"), log)
        XCTAssertTrue(log.contains("voice_check switch on=true"), log)
    }

    /// A readiness found while the feature is on is written as its own line.
    func testTheReadinessIsRecordedAsTheFeaturesLine() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceControl-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.log")
        let record = SessionRecord(url: url)
        let model = makeModel(check: false, control: false, readiness: nil, answer: .refused, record: record)
        model.setVoiceSwitch(.control, on: true, save: false)
        record.flush()
        let log = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        XCTAssertTrue(log.contains("voice_control switch on=true"), log)
        XCTAssertTrue(log.contains("voice_control readiness readiness=refused"), log)
        XCTAssertFalse(log.contains("voice_check readiness"), log)
    }

    /// A profile with no `voice` section: no row (the model is not available), no control, and a stored feature switch
    /// counts as off: the launch does not ask for recording because of it, and a stored test switch stays on.
    func testAProfileWithNoVoiceSectionOffersNothingAndAsksNoRecording() {
        let alone = makeModel(check: false, control: true, profile: profileWithoutVoice)
        XCTAssertFalse(alone.voiceControl.available, "no row")
        XCTAssertFalse(alone.voiceControl.on)
        XCTAssertFalse(alone.voiceControl.readyToListen, "no control")
        XCTAssertEqual(category.asked, 0, "the launch does not ask for recording because of it")
        XCTAssertNil(alone.voiceListener.recordingAtLaunch)
        alone.setVoiceSwitch(.control, on: true, save: false)
        XCTAssertFalse(alone.voiceControl.on, "it cannot be turned on")
        XCTAssertTrue(controlEvents.isEmpty)

        let both = makeModel(check: true, control: true, profile: profileWithoutVoice)
        XCTAssertTrue(both.voiceCheckOn, "the stored test switch stays on")
        XCTAssertFalse(both.voiceControl.on)
        XCTAssertEqual(category.asked, 1, "asked for the test switch")
        XCTAssertTrue(both.voiceCheck.showsMic)

        // Turning the feature on there leaves the check on: nothing is turned off for a switch that cannot go on.
        both.setVoiceSwitch(.control, on: true, save: false)
        XCTAssertTrue(both.voiceCheckOn, "the check stays on")
        XCTAssertFalse(both.voiceControl.on)
        XCTAssertTrue(both.voiceCheck.showsMic)
        XCTAssertFalse(checkEvents.contains { $0.0 == "switch" }, "the check's switch did not move")
    }

    // MARK: The check's start on the shared listener

    /// The check records its start once the listener has taken the listen, so a failure inside the recogniser's start
    /// is recorded after it; and when another user's listen holds the listener, nothing is recorded as started and
    /// the tap counts as could not start.
    func testTheChecksStartIsRecordedOnlyOnceTheListenerTookIt() {
        let model = makeModel(check: true, control: false)
        waitUntil("the app is quiet") { model.voiceCheck.mayListen() }
        ears.failsOnStart = .unavailable
        model.voiceCheck.tap()
        XCTAssertEqual(checkEvents.map(\.0), ["listen_started", "not_started"], "started, then the failure")
        XCTAssertEqual(model.voiceCheck.notice, .couldNotStart("unavailable"))

        let busy = makeModel(check: true, control: false)
        waitUntil("the app is quiet") { busy.voiceCheck.mayListen() }
        busy.voiceListener.start(for: .control, language: "zh-TW") { _, _ in }
        let starts = ears.starts.count
        busy.voiceCheck.tap()
        XCTAssertFalse(checkEvents.contains { $0.0 == "listen_started" }, "never recorded as started")
        XCTAssertEqual(checkEvents.last?.0, "not_started")
        XCTAssertEqual(checkEvents.last?.1["failure"] as? String, "busy")
        XCTAssertEqual(busy.voiceCheck.notice, .couldNotStart("busy"))
        XCTAssertEqual(busy.voiceCheck.check.notStarted, 1)
        XCTAssertEqual(ears.starts.count, starts, "the recogniser was not started again")
        XCTAssertFalse(busy.voiceCheck.listening)
    }

    /// The feature's cancel records its reason with the listen's number, and only for a listen it had.
    func testTheFeaturesCancelRecordsItsReason() {
        let model = makeModel(check: false, control: true)
        var listens: [(String, [String: Any])] = []
        model.onVoiceListenEvent = { listens.append(($0, $1)) }
        model.voiceControl.cancel(reason: "input")
        XCTAssertTrue(listens.isEmpty, "no listen, nothing recorded")
        let listen = model.voiceListener.start(for: .control, language: "zh-TW") { _, _ in }
        model.voiceControl.cancel(reason: "volume_key")
        XCTAssertEqual(listens.map(\.0), ["cancelled"])
        XCTAssertEqual(listens.first?.1["reason"] as? String, "volume_key")
        XCTAssertEqual(listens.first?.1["n"] as? Int, listen)
        XCTAssertNil(model.voiceListener.user)
    }

    // MARK: The launch rule (item 2)

    func testRecordingIsAskedWhenEitherSwitchIsStoredOn() {
        for (check, control, asked) in [(false, false, 0), (true, false, 1), (false, true, 1)] {
            let model = makeModel(check: check, control: control)
            XCTAssertEqual(category.asked, asked, "check \(check), control \(control)")
            XCTAssertEqual(model.voiceListener.recordingAsked, asked == 1)
            XCTAssertEqual(model.voiceListener.recordingAtLaunch, asked == 1 ? true : nil)
        }
    }

    /// Turned on after a launch with only the test switch on, the feature is ready without reopening, and the reverse;
    /// after a launch with neither, it says to reopen and is not ready.
    func testTheLaunchRuleWithTwoSwitches() {
        let afterTest = makeModel(check: true, control: false)
        afterTest.setVoiceSwitch(.control, on: true, save: false)
        XCTAssertNil(afterTest.voiceControl.reopen)
        XCTAssertTrue(afterTest.voiceControl.readyToListen, "ready without reopening")
        XCTAssertEqual(
            VoiceControlWords.status(
                on: true, readiness: afterTest.voiceControl.readiness, reopen: afterTest.voiceControl.reopen,
                continuous: afterTest.voiceControl.continuous),
            L10n.string("voice_control.status.ready_tap"))
        XCTAssertEqual(
            VoiceControlWords.status(on: true, readiness: .ready, continuous: true),
            L10n.string("voice_control.status.ready_continuous"), "the other wording, by the setting")

        let afterFeature = makeModel(check: false, control: true)
        afterFeature.setVoiceSwitch(.check, on: true, save: false)
        XCTAssertNil(afterFeature.voiceCheck.reopen)
        XCTAssertTrue(afterFeature.voiceCheck.showsMic, "the reverse")

        let neither = makeModel(check: false, control: false)
        neither.setVoiceSwitch(.control, on: true, save: false)
        XCTAssertEqual(neither.voiceControl.readiness, .ready)
        XCTAssertEqual(neither.voiceControl.reopen, .turnedOnAfterOpening)
        XCTAssertFalse(neither.voiceControl.readyToListen, "no control")
        XCTAssertEqual(
            VoiceControlWords.status(
                on: true, readiness: neither.voiceControl.readiness, reopen: neither.voiceControl.reopen),
            L10n.string("voice_check.status.reopen_turned_on"))
        XCTAssertEqual(category.asked, 0, "nothing sets a category after the launch")
        XCTAssertEqual(VoiceControlWords.status(on: false, readiness: nil), L10n.string("voice_control.status.off"))
    }

    /// A launch that asked and did not get the category says so; also when its answer arrives after the switch
    /// changed hands.
    func testALaunchThatDidNotGetTheCategorySaysSo() {
        let failed = makeModel(check: false, control: true, categorySets: false)
        XCTAssertEqual(failed.voiceControl.reopen, .microphoneUnavailable)
        XCTAssertFalse(failed.voiceControl.readyToListen)
        XCTAssertEqual(
            VoiceControlWords.status(on: true, readiness: .ready, reopen: .microphoneUnavailable),
            L10n.string("voice_check.status.reopen_microphone"))
        XCTAssertEqual(
            VoiceControlWords.status(on: true, readiness: .refused, reopen: .microphoneUnavailable),
            L10n.string("voice_check.status.refused") + "\n" + L10n.string("voice_check.status.reopen_microphone"))

        let late = makeModel(check: true, control: false, categoryAnswersLate: true)
        XCTAssertNil(late.voiceCheck.reopen, "the answer has not come")
        late.setVoiceSwitch(.control, on: true, save: false)
        XCTAssertFalse(late.voiceControl.readyToListen, "not before the answer")
        XCTAssertNil(late.voiceControl.reopen)
        category.answer(false)
        XCTAssertEqual(late.voiceControl.reopen, .microphoneUnavailable)
        XCTAssertFalse(late.voiceControl.readyToListen)

        let lateSet = makeModel(check: true, control: false, categoryAnswersLate: true)
        lateSet.setVoiceSwitch(.control, on: true, save: false)
        category.answer(true)
        XCTAssertNil(lateSet.voiceControl.reopen)
        XCTAssertTrue(lateSet.voiceControl.readyToListen)
    }

    /// In a whole run of listens, switch changes, spoken commands, a cue, a scene reset and the background, after the
    /// launch nothing asks the session for a category: only the launch's two calls reach it.
    func testAfterTheLaunchNoCategoryCallReachesTheSession() {
        defer { CueAudioSession.useForTests(nil) }
        let session = ScriptedAudioSession()
        CueAudioSession.useForTests(session)
        ears = VoiceCheckEars()
        gate = VoiceCheckGate(now: .ready)
        var doorEvents = 0
        // Stand-in players, so nothing is heard; the first `activate` the device's players would make at launch is
        // made here, as they make it.
        let model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
            repeatBackSpeech: { SpySpeech() }, pose: { TestPose.portrait }, liveLink: false,
            voiceCheckRecognizer: ears, voiceCheckAccess: gate, voiceCheckAudio: CueAudioCategory(),
            voiceCheckOn: false, voiceControlOn: true, voiceContinuous: false, sessionRecord: SessionRecord(url: nil))
        CueAudioSession.activate()
        model.onSpokenEvent = { _, _ in doorEvents += 1 }
        let launched = expectation(description: "the launch's calls are made")
        CueAudioSession.afterPendingChanges { launched.fulfill() }
        wait(for: [launched], timeout: 10)
        XCTAssertEqual(session.calls, ["record", "active"])
        XCTAssertTrue(model.voiceControl.readyToListen)

        for _ in 0..<3 {
            model.setVoiceSwitch(.check, on: true, save: false)
            waitUntil("the app is quiet") { model.voiceCheck.mayListen() }
            let meant = model.voiceCheck.check.prompt!.meant
            model.voiceCheck.tap()
            ears.hear(meant.canonicalPhrase, final: true)
            model.voiceCheck.tap()
            model.send(.stop)
            model.setVoiceSwitch(.control, on: true, save: false)
            model.controller.spoken(.move(.forward, .little))
            model.controller.spoken(.gripper(.close))
            model.runReset()
        }
        model.activeChanged(false)
        model.activeChanged(true)
        XCTAssertGreaterThan(doorEvents, 0, "the spoken door was reached")
        XCTAssertEqual(model.voiceCheck.check.tries.count, 3)
        let settled = expectation(description: "every call is made")
        CueAudioSession.afterPendingChanges { settled.fulfill() }
        wait(for: [settled], timeout: 10)
        XCTAssertEqual(session.calls, ["record", "active"], "only the launch's calls")
    }

    // MARK: Readiness (item 3)

    /// Refused and unsupported leave the feature not ready to listen and say so under the switch.
    func testRefusedOrUnsupportedAreNotReadyAndSaySo() {
        let cases: [(VoiceCheckReadiness?, VoiceCheckReadiness, VoiceCheckReadiness)] = [
            (nil, .refused, .refused), (.refused, .ready, .refused), (.unsupported, .ready, .unsupported),
        ]
        for (now, answer, expected) in cases {
            let model = makeModel(check: false, control: true, readiness: now, answer: answer)
            XCTAssertEqual(model.voiceControl.readiness, expected)
            XCTAssertFalse(model.voiceControl.readyToListen)
            XCTAssertNil(model.voiceControl.reopen)
            XCTAssertEqual(gate.asked, now == nil ? 1 : 0, "only an undecided permission is asked for")
        }
        XCTAssertEqual(
            VoiceControlWords.status(on: true, readiness: .refused),
            "Microphone or speech recognition is not allowed. Allow both in the iPhone's Settings, under Privacy & "
                + "Security.")
        XCTAssertEqual(
            VoiceControlWords.status(on: true, readiness: .unsupported),
            "This iPhone cannot recognise Taiwan Mandarin on the device, so voice fine control cannot be used. It "
                + "never uses the network.")
        L10n.language = .zhHant
        XCTAssertEqual(
            VoiceControlWords.status(on: true, readiness: .unsupported),
            "這支 iPhone 無法在手機上辨識台灣華語，所以不能用語音微調。不會改用網路辨識。")
    }

    /// Permissions allowed in the iPhone's Settings show when the app is active again, with the feature's switch on.
    func testPermissionsAllowedInSettingsShowWhenTheAppIsActiveAgain() {
        let model = makeModel(check: false, control: true, readiness: .refused)
        XCTAssertFalse(model.voiceControl.readyToListen)
        model.activeChanged(false)
        gate.now = .ready
        model.activeChanged(true)
        XCTAssertEqual(model.voiceControl.readiness, .ready)
        XCTAssertTrue(model.voiceControl.readyToListen)
        XCTAssertEqual(controlEvents.last { $0.0 == "readiness" }?.1["readiness"] as? String, "ready")
        XCTAssertEqual(gate.asked, 0)
    }

    /// A listen that fails for a permission turns the shared readiness refused, so the feature, turned on afterwards,
    /// is not ready to listen and says so.
    func testAListenThatFailsForAPermissionTurnsItRefused() {
        let model = makeModel(check: true, control: false)
        waitUntil("the app is quiet") { model.voiceCheck.mayListen() }
        model.voiceCheck.tap()
        ears.send(.failed(.permission))
        XCTAssertEqual(model.voiceListener.readiness, .refused)
        model.setVoiceSwitch(.control, on: true, save: false)
        XCTAssertEqual(model.voiceControl.readiness, .refused)
        XCTAssertFalse(model.voiceControl.readyToListen)
        XCTAssertEqual(
            VoiceControlWords.status(on: true, readiness: model.voiceControl.readiness),
            L10n.string("voice_check.status.refused"))
    }

    // MARK: What you can say (design section 6)

    /// The Voice page's rows come from the phrase table, with this arm's distances, in both languages.
    func testThePhraseRowsSayTheArmsDistances() {
        var voice = TestProfiles.so101.voice!
        let rows = VoiceCommand.phraseRows
        L10n.language = .zhHant
        let little = VoiceControlWords.phraseRow(rows[0], voice: voice)
        XCTAssertEqual(little.phrases, "「前進一點」、「後退一點」、「往左一點」、「往右一點」、「往上一點」、「往下一點」")
        XCTAssertEqual(little.meaning, "往那個方向移動 \(VoiceCheckWords.centimetres(voice.littleM)) 公分")
        XCTAssertEqual(little.others, "也可以說：往前、向前、往後、向後、向左、向右、向上、向下、一點點")
        let again = VoiceControlWords.phraseRow(rows[2], voice: voice)
        XCTAssertEqual(again.meaning, "照上一次的方向再移動 \(VoiceCheckWords.centimetres(voice.againM)) 公分")
        let jaws = VoiceControlWords.phraseRow(rows[3], voice: voice)
        XCTAssertEqual(jaws.phrases, "「夾緊」、「張開」")
        XCTAssertEqual(jaws.others, "也可以說：夾住、打開")
        L10n.language = .en
        let centimetres = VoiceControlWords.phraseRow(rows[1], voice: voice)
        XCTAssertEqual(centimetres.phrases, "「前進一公分」, 「前進兩公分」, 「前進三公分」")
        XCTAssertEqual(centimetres.meaning, "Moves that many centimetres, in any direction")
        XCTAssertEqual(centimetres.others, "Also: 1公分, 二公分, 2公分, 3公分")
        voice.littleM = 0.015
        voice.againM = 0.02
        XCTAssertEqual(VoiceControlWords.phraseRow(rows[0], voice: voice).meaning, "Moves 1.5 cm that way")
        XCTAssertEqual(
            VoiceControlWords.phraseRow(rows[2], voice: voice).meaning, "2 cm more, the same way as the last move")
    }
}
