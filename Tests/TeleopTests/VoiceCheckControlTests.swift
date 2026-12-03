import AVFoundation
import TeleopCore
import XCTest
@testable import Teleop

/// A recogniser the test speaks for: it records each start and stop, and the test sends the results.
private final class VoiceCheckEars: AxisSpeechRecognizing {
    var onEvent: ((Int, AxisSpeechEvent) -> Void)?
    var starts: [(epoch: Int, language: String)] = []
    var stops = 0
    var listening: Int?
    /// False: a start does not report that it is listening, as when it fails before taking any audio.
    var startsListening = true
    func start(epoch: Int, language: String) {
        starts.append((epoch, language))
        listening = epoch
        if startsListening { onEvent?(epoch, .listening) }
    }
    func stop() {
        stops += 1
        listening = nil
    }
    /// A partial text, or the final result followed, as from the device's recogniser, by how the listen ended.
    func hear(_ text: String, final: Bool = false, endedBy end: AxisSpeechEnd = .finalResult) {
        let epoch = starts.last!.epoch
        onEvent?(epoch, .transcript(text, final: final, capturedAt: 0))
        if final, listening == epoch { onEvent?(epoch, .ended(end)) }
    }
    func send(_ event: AxisSpeechEvent) { onEvent?(starts.last!.epoch, event) }
}

/// A speech synthesiser that takes each utterance and starts none until the test says: the stage between handing a
/// sentence over and its start.
private final class QueuedSpeech: SpeechPlaying {
    var onStarted: ((Int) -> Void)?
    var onFinished: ((Int) -> Void)?
    /// Handed over and not started, oldest first, with their text.
    var waiting: [(id: Int, text: String)] = []
    var started: [Int] = []
    var stopped: [Int] = []
    func speak(_ text: String, language: String, interrupt: Bool, id: Int) { waiting.append((id, text)) }
    func stop(id: Int) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index)
        stopped.append(id)
        onFinished?(id)
    }
    /// Starts the oldest utterance waiting, if any.
    func startNext() {
        guard !waiting.isEmpty else { return }
        let id = waiting.removeFirst().id
        started.append(id)
        onStarted?(id)
    }
}

/// The link's far end: keeps every message the app sends.
private final class VoiceCheckWire: LinkTransport {
    var onText: ((String) -> Void)?
    var onClose: (() -> Void)?
    var sent: [[String: Any]] = []
    var now: () -> Int = { 0 }
    func open() {}
    func close() {}
    func send(_ text: String) {
        sent.append(try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any])
    }
    func receive(_ type: String, _ payload: [String: Any] = [:]) {
        let envelope: [String: Any] = ["v": 1, "type": type, "ts": now(), "seq": 0, "payload": payload]
        onText?(String(data: try! JSONSerialization.data(withJSONObject: envelope), encoding: .utf8)!)
    }
}

/// The audio session's category for the voice check: keeps each change asked for (true for recording), and answers at
/// once, or when the test says while `held` is not nil.
private final class VoiceCheckCategory: VoiceCheckAudioSession {
    var asked: [Bool] = []
    /// Each hold and release of the session, oldest first.
    var holds: [Bool] = []
    /// What a change answers: nil for done, else what failed.
    var failure: String?
    /// Answers held back by the test, oldest first; nil answers each at once.
    var held: [(String?) -> Void]?
    func setCategory(recording: Bool, _ completion: @escaping (String?) -> Void) {
        asked.append(recording)
        if held != nil { held?.append(completion) } else { completion(failure) }
    }
    /// Answers the oldest held change.
    func answer(_ failure: String? = nil) { held?.removeFirst()(failure) }
    func hold(_ held: Bool) { holds.append(held) }
}

/// The audio session as `CueAudioSession` sets it, scripted: keeps each call, and fails `setActive` while told to.
/// Used on the session's queue; read on the main queue after `CueAudioSession.afterPendingChanges`.
private final class ScriptedAudioSession: CueSessionSetting {
    var calls: [String] = []
    var activeFails = false
    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws {
        calls.append(category == .playAndRecord ? "record" : category == .playback ? "playback" : category.rawValue)
    }
    func setActive(_ active: Bool) throws {
        calls.append("active")
        if activeFails { throw NSError(domain: "test", code: 1) }
    }
}

private final class VoiceCheckGate: VoiceCheckAccessing {
    var now: VoiceCheckReadiness?
    var answer: VoiceCheckReadiness
    var asked = 0
    init(now: VoiceCheckReadiness?, answer: VoiceCheckReadiness = .ready) {
        self.now = now
        self.answer = answer
    }
    func current() -> VoiceCheckReadiness? { now }
    func request(_ completion: @escaping (VoiceCheckReadiness) -> Void) {
        asked += 1
        now = answer
        completion(answer)
    }
}

/// The voice check behind Settings' test switch: off by default and then nothing changes; on, it asks for the
/// permissions not yet answered and shows the mic only when ready; each tap listens once, only while input is idle and
/// no cue plays; a try counts as right, wrong command or not understood, with the latency from the last change of the
/// partial text to the final result; the repeat-back is said, nothing moves, and the audio session stays in the
/// recording category while the switch is on and ready, so a listen changes no category; each try is recorded and sent
/// as telemetry.
final class VoiceCheckControlTests: XCTestCase {
    private var savedLanguage = L10n.language
    private var ears: VoiceCheckEars!
    private var gate: VoiceCheckGate!
    /// The cues' speech player.
    private var speech: SpySpeech!
    /// The repeat-backs' own speech player; `queued` in its place under `queueSpeech`.
    private var repeatBack: SpySpeech!
    private var queued: QueuedSpeech!
    /// How many times the repeat-backs' player was made.
    private var repeatBackMade = 0
    private var clock = 100.0
    /// The live link's clock, in milliseconds.
    private var linkClock = 10_000
    private var category: VoiceCheckCategory!
    /// Whether the app's cue audio counts as playing, for the voice check.
    private var cuePlaying = false
    /// Work the model put off by more than a turn of the main queue, oldest first; `runLater` runs it.
    private var deferred: [() -> Void] = []
    private var events: [(String, [String: Any])] = []

    override func setUp() {
        super.setUp()
        savedLanguage = L10n.language
        L10n.language = .en
    }

    override func tearDown() {
        L10n.language = savedLanguage
        super.tearDown()
    }

    private func makeModel(
        on: Bool, readiness: VoiceCheckReadiness? = .ready, answer: VoiceCheckReadiness = .ready,
        timing: ExperimentTiming? = nil, record: SessionRecord = SessionRecord(url: nil), wire: VoiceCheckWire? = nil,
        holdCategory: Bool = false, queueSpeech: Bool = false, realCueLink: Bool = false
    ) -> AppModel {
        ears = VoiceCheckEars()
        gate = VoiceCheckGate(now: readiness, answer: answer)
        speech = SpySpeech()
        repeatBack = SpySpeech()
        queued = QueuedSpeech()
        repeatBackMade = 0
        category = VoiceCheckCategory()
        if holdCategory { category.held = [] }
        deferred = []
        let model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: speech,
            repeatBackSpeech: { [unowned self] in
                repeatBackMade += 1
                return queueSpeech ? queued : repeatBack
            },
            pose: { TestPose.portrait },
            liveLink: wire != nil, makeTransport: { _ in wire ?? VoiceCheckWire() },
            makeObserverTransport: { _ in VoiceCheckWire() }, nowMs: { [unowned self] in linkClock },
            inputClock: { [unowned self] in Double(linkClock) / 1000 }, voiceCheckRecognizer: ears,
            voiceCheckAccess: gate, voiceCheckAudio: category, voiceCheckOn: on, sessionRecord: record,
            experimentTiming: timing)
        model.voiceCheck.now = { [unowned self] in clock }
        // `realCueLink` keeps the app's own link from the cues (`cues.hasAudio`) in place of the test's flag.
        if !realCueLink { model.voiceCheck.cueAudioPlaying = { [unowned self] in cuePlaying } }
        model.voiceCheck.later = { [unowned self] delay, work in
            if delay == 0 { work() } else { deferred.append(work) }
        }
        let recordOne = model.voiceCheck.record
        model.voiceCheck.record = { [unowned self] kind, details in
            events.append((kind, details))
            recordOne(kind, details)
        }
        speech.spoken = []
        repeatBack.spoken = []
        if let wire {
            // A live link with the arm still and inputs accepted.
            wire.now = { [unowned self] in linkClock }
            model.session.state.setSmoothing(0)
            model.session.state.serverAddress = "127.0.0.1:8765"
            model.connect()
            wire.receive(
                "welcome",
                [
                    "control_points": ["link_origin"], "telemetry_version": 1, "server_clock_id": "s",
                    "connection_id": "c",
                ])
            model.surfaceChanged(width: 375, height: 667, safeTop: 20, safeBottom: 0)
            for _ in 0..<2 {
                linkClock += 50
                wire.receive(
                    "state",
                    [
                        "estop": false, "ik": "ok", "gripper": "open", "gripper_deg": 90, "episode": 1,
                        "ee_pos": [0.0, -0.2, 0.24], "tool_pos": [0.0, -0.2, 0.15],
                    ])
            }
            speech.spoken = []
        }
        return model
    }

    /// Runs the work put off so far, and what that puts off in turn, up to `rounds` times.
    private func runLater(rounds: Int = 1) {
        for _ in 0..<rounds {
            let work = deferred
            deferred = []
            work.forEach { $0() }
        }
    }

    /// One whole try: a tap, partials, and the final result `latency` seconds after the last change.
    private func say(_ model: AppModel, _ partials: [String], final: String, latency: Double = 0.4) {
        model.voiceCheck.tap()
        for partial in partials {
            ears.hear(partial)
            clock += 0.2
        }
        clock += latency - 0.2
        ears.hear(final, final: true)
    }

    func testWithTheSwitchOffThereIsNoMicAndNothingListens() {
        let model = makeModel(on: false)
        XCTAssertFalse(model.voiceCheck.on)
        XCTAssertFalse(model.voiceCheck.showsMic)
        XCTAssertNil(model.voiceCheck.readiness)
        XCTAssertEqual(gate.asked, 0, "no permission is asked for")
        model.voiceCheck.tap()
        XCTAssertTrue(ears.starts.isEmpty)
        XCTAssertTrue(events.isEmpty)
        model.send(.stop)
        XCTAssertEqual(repeatBackMade, 0, "the repeat-backs' player is never made")
    }

    /// On the device's own audio session (`CueAudioSession`, the one `SoundPlayer` uses), not a stand-in: the switch on
    /// and ready holds the recording category and off puts playback back; with the switch off, cues, taps, leaving and
    /// coming back leave the session on playback, as in the version before the voice check.
    func testTheRealSessionIsOnPlaybackWithTheSwitchOffAndRecordingOnlyWhileItIsOn() {
        func settled() {
            let done = expectation(description: "the session's changes are applied")
            CueAudioSession.afterPendingChanges { done.fulfill() }
            wait(for: [done], timeout: 10)
        }
        let session = AVAudioSession.sharedInstance()
        let on = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SoundPlayer(), speech: NoSpeech(), liveLink: false,
            voiceCheckRecognizer: VoiceCheckEars(), voiceCheckAccess: VoiceCheckGate(now: .ready), voiceCheckOn: true,
            sessionRecord: SessionRecord(url: nil))
        settled()
        XCTAssertEqual(session.category, .playAndRecord, "on and ready: recording")
        XCTAssertTrue(session.categoryOptions.contains(.defaultToSpeaker), "with the speaker as default output")
        XCTAssertEqual(on.voiceCheck.recordingCategory, true)
        on.voiceCheck.setOn(false, save: false)
        settled()
        XCTAssertEqual(session.category, .playback, "off: playback again")
        XCTAssertEqual(on.voiceCheck.recordingCategory, false)

        let off = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SoundPlayer(), speech: NoSpeech(), liveLink: false,
            voiceCheckRecognizer: VoiceCheckEars(), voiceCheckAccess: VoiceCheckGate(now: .ready),
            voiceCheckOn: false, sessionRecord: SessionRecord(url: nil))
        off.send(.stop)
        off.voiceCheck.tap()
        off.keyEvent(.upper, down: true)
        off.keyEvent(.upper, down: false)
        off.operatingScreenLeft()
        off.activeChanged(false)
        off.activeChanged(true)
        settled()
        XCTAssertEqual(session.category, .playback, "switch off: the session stays on playback")
        XCTAssertFalse(session.categoryOptions.contains(.defaultToSpeaker))
        XCTAssertEqual(off.voiceCheck.recordingCategory, false, "never changed")
        XCTAssertFalse(off.voiceCheck.changingCategory)
    }

    /// The device's players with a scripted session: the change to recording sets the category and then fails to make
    /// the session active. While the switch is on no player sets the category when it plays, so with a cue sentence
    /// and a sound playing no category call is made; a tap asks for the change again, and it is made only once the
    /// cue is over, through the voice check's own rule. With the switch off the players set playback as before.
    func testAfterAFailedChangeNoPlayerSetsTheCategoryWhileACuePlays() {
        func settled() {
            let done = expectation(description: "the session's changes are applied")
            CueAudioSession.afterPendingChanges { done.fulfill() }
            wait(for: [done], timeout: 10)
        }
        // The players are made first, as at launch; the session is scripted from the voice check's model on.
        let sounds = SoundPlayer()
        let speech = SpeechPlayer()
        settled()
        let session = ScriptedAudioSession()
        session.activeFails = true
        CueAudioSession.useForTests(session)
        defer { CueAudioSession.useForTests(nil) }
        let model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: sounds, speech: speech,
            repeatBackSpeech: { SpeechPlayer() }, liveLink: false, voiceCheckRecognizer: VoiceCheckEars(),
            voiceCheckAccess: VoiceCheckGate(now: .ready), voiceCheckOn: true, sessionRecord: SessionRecord(url: nil))
        settled()
        XCTAssertEqual(session.calls, ["record", "active"], "only the voice check's change, and it failed")
        XCTAssertNil(model.voiceCheck.recordingCategory)
        session.calls = []
        session.activeFails = false
        model.send(.stop)
        sounds.play(.saved)
        XCTAssertTrue(model.voiceCheck.cueAudioPlaying(), "the stop's sentence plays")
        model.voiceCheck.tap()
        XCTAssertEqual(model.voiceCheck.notice, .notNow)
        settled()
        XCTAssertEqual(session.calls, [], "no category call while the cue plays")
        let changed = expectation(description: "the change is made again")
        changed.assertForOverFulfill = false
        var playingWhenAsked: Bool?
        let record = model.voiceCheck.record
        model.voiceCheck.record = { [unowned model] kind, details in
            record(kind, details)
            if kind == "category" {
                playingWhenAsked = model.voiceCheck.cueAudioPlaying()
                changed.fulfill()
            }
        }
        wait(for: [changed], timeout: 30)
        XCTAssertEqual(playingWhenAsked, false, "made once the cue was over")
        XCTAssertEqual(session.calls, ["record", "active"], "through the voice check, and no player's call")
        XCTAssertEqual(model.voiceCheck.recordingCategory, true)

        session.calls = []
        model.voiceCheck.setOn(false, save: false)
        settled()
        XCTAssertEqual(session.calls, ["playback", "active"], "the switch off: back to playback")
        session.calls = []
        CueAudioSession.useForTests(session)
        sounds.play(.saved)
        settled()
        XCTAssertEqual(session.calls, ["playback", "active"], "switch off: the player sets playback as before")
        XCTAssertEqual(CueAudioSession.heldByVoiceCheck, false)
    }

    /// The owner's words in Chinese name each thing one way: a wrong command is 聽成別的指令 everywhere (never 聽錯), and
    /// running to the limit is 聽滿, on the result line as on the summary.
    func testTheChineseWordsNameAWrongCommandAndTheLimitOneWay() {
        L10n.language = .zhHant
        let summary = VoiceCheck().summary
        var one = VoiceCheck()
        let meant = one.prompt!.meant
        let limited = one.record(heard: meant.canonicalPhrase, latencyMs: nil, reachedLimit: true)!
        let lines =
            VoiceCheckWords.summary(summary) + [
                VoiceCheckWords.result(limited), VoiceCheckWords.outcome(.wrongCommand),
                VoiceCheckWords.status(on: true, readiness: .ready),
            ]
        for line in lines { XCTAssertFalse(line.contains("聽錯"), line) }
        XCTAssertTrue(lines.last!.contains("聽成別的指令"))
        XCTAssertTrue(VoiceCheckWords.summary(summary).last!.hasPrefix("未通過：聽成別的指令 0"))
        XCTAssertTrue(VoiceCheckWords.result(limited).hasSuffix("聽滿 6 秒上限"), VoiceCheckWords.result(limited))
        XCTAssertTrue(lines.filter { $0.contains("秒上限") }.allSatisfy { $0.contains("聽滿") }, "\(lines)")
    }

    func testTheSwitchIsOffByDefault() {
        let key = VoiceCheckModel.key
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        let model = AppModel(
            start: .p4, speech: NoSpeech(), liveLink: false, voiceCheckRecognizer: VoiceCheckEars(),
            voiceCheckAccess: VoiceCheckGate(now: .ready))
        XCTAssertFalse(model.voiceCheckOn)
        XCTAssertFalse(model.voiceCheck.showsMic)
    }

    func testTurningOnAsksForUndecidedPermissionsAndShowsTheMicWhenReady() {
        let model = makeModel(on: false, readiness: nil, answer: .ready)
        model.voiceCheck.setOn(true, save: false)
        XCTAssertEqual(gate.asked, 1)
        XCTAssertEqual(model.voiceCheck.readiness, .ready)
        XCTAssertTrue(model.voiceCheck.showsMic)
        XCTAssertEqual(VoiceCheckWords.status(on: true, readiness: .ready), L10n.string("voice_check.status.ready"))
        model.voiceCheck.setOn(false, save: false)
        XCTAssertFalse(model.voiceCheck.showsMic)
        XCTAssertNil(model.voiceCheck.readiness)
    }

    func testRefusedOrUnsupportedHideTheMicAndSaySo() {
        let cases: [(VoiceCheckReadiness?, VoiceCheckReadiness, VoiceCheckReadiness)] = [
            (nil, .refused, .refused), (.refused, .ready, .refused), (.unsupported, .ready, .unsupported),
        ]
        for (now, answer, expected) in cases {
            let model = makeModel(on: false, readiness: now, answer: answer)
            model.voiceCheck.setOn(true, save: false)
            XCTAssertEqual(model.voiceCheck.readiness, expected)
            XCTAssertFalse(model.voiceCheck.showsMic)
            XCTAssertEqual(gate.asked, now == nil ? 1 : 0, "only an undecided permission is asked for")
            model.voiceCheck.tap()
            XCTAssertTrue(ears.starts.isEmpty)
        }
        XCTAssertEqual(
            VoiceCheckWords.status(on: true, readiness: .refused),
            "Microphone or speech recognition is not allowed. Allow both in the iPhone's Settings, under Privacy & "
                + "Security.")
        XCTAssertEqual(
            VoiceCheckWords.status(on: true, readiness: .unsupported),
            "This iPhone cannot recognise Taiwan Mandarin on the device, so the check cannot run. It never uses the "
                + "network.")
    }

    func testPermissionsAllowedInSettingsShowWhenTheAppIsActiveAgain() {
        let model = makeModel(on: true, readiness: .refused)
        XCTAssertFalse(model.voiceCheck.showsMic)
        model.activeChanged(false)
        gate.now = .ready
        model.activeChanged(true)
        XCTAssertEqual(model.voiceCheck.readiness, .ready, "read again without turning the switch")
        XCTAssertTrue(model.voiceCheck.showsMic)
        XCTAssertEqual(events.last { $0.0 == "readiness" }?.1["readiness"] as? String, "ready")
        gate.now = .refused
        model.activeChanged(false)
        model.activeChanged(true)
        XCTAssertFalse(model.voiceCheck.showsMic, "taken back in Settings")
        XCTAssertEqual(gate.asked, 0, "nothing is asked for")
        let off = makeModel(on: false, readiness: .refused)
        gate.now = .ready
        off.activeChanged(true)
        XCTAssertNil(off.voiceCheck.readiness, "with the switch off nothing is read")
    }

    func testARightTryCountsWithItsLatencyAndIsSaidBackWithNothingMoving() {
        let model = makeModel(on: true)
        let meant = model.voiceCheck.check.prompt!.meant
        XCTAssertEqual(meant, VoiceCheck.readOrder[0])
        say(model, ["前", meant.canonicalPhrase], final: meant.canonicalPhrase, latency: 0.4)
        XCTAssertEqual(ears.starts.map(\.language), ["zh-TW"])
        XCTAssertFalse(model.voiceCheck.listening)
        let last = model.voiceCheck.lastTry
        XCTAssertEqual(last?.outcome, .right)
        XCTAssertEqual(last?.latencyMs, 400)
        XCTAssertEqual(last?.round, .read)
        XCTAssertEqual(model.voiceCheck.check.prompt?.index, 1)
        XCTAssertEqual(repeatBack.spoken, [VoiceCheckWords.repeatBack(meant)])
        XCTAssertEqual(
            category.asked, [true], "recording since the switch was on and ready; the listen changed nothing")
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertNil(model.session.state.gripperMoving)
        XCTAssertFalse(model.session.state.wristMoving)
    }

    func testTheRepeatBackSaysTheNumbers() {
        XCTAssertEqual(VoiceCheckWords.repeatBack(.move(.forward, .little)), "Forward 1 cm.")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.move(.left, .centimetres(2))), "Left 2 cm.")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.again), "Again 0.5 cm.")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.gripper(.close)), "Close.")
        L10n.language = .zhHant
        XCTAssertEqual(VoiceCheckWords.repeatBack(.move(.forward, .little)), "前進 1 公分。")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.move(.down, .centimetres(3))), "往下 3 公分。")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.again), "再 0.5 公分。")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.gripper(.open)), "張開。")
        XCTAssertEqual(
            VoiceCheckWords.prompt(
                VoiceCheck.Prompt(round: .read, index: 0, count: 63, meant: .move(.forward, .little))),
            "請說：前進一點（1/63）")
        XCTAssertEqual(
            VoiceCheckWords.prompt(
                VoiceCheck.Prompt(round: .ownWords, index: 0, count: 21, meant: .move(.forward, .little))),
            "用你自己的說法：往前，一點（1/21）")
    }

    /// Each of round 2's 21 prompts, said as written, is a wording the table accepts for the command meant.
    func testEveryRoundTwoMeaningIsAWordingTheTableAcceptsForIt() {
        L10n.language = .zhHant
        XCTAssertEqual(VoiceCheck.ownWordsOrder.count, 21)
        for meant in VoiceCheck.ownWordsOrder {
            let meaning = VoiceCheckWords.meaning(meant)
            XCTAssertEqual(VoiceCommand.parse(meaning), meant, meaning)
        }
        XCTAssertEqual(VoiceCheckWords.meaning(.move(.forward, .little)), "往前，一點")
        XCTAssertEqual(VoiceCheckWords.meaning(.move(.left, .centimetres(2))), "往左，2 公分")
        XCTAssertEqual(VoiceCheckWords.meaning(.move(.up, .centimetres(1))), "往上，1 公分")
        XCTAssertEqual(VoiceCheckWords.meaning(.again), "再一點")
        XCTAssertEqual(VoiceCheckWords.meaning(.gripper(.close)), "夾緊")
        L10n.language = .en
        XCTAssertEqual(VoiceCheckWords.meaning(.move(.forward, .little)), "forward, a little")
        XCTAssertEqual(VoiceCheckWords.meaning(.again), "a little more, the same way")
    }

    func testWrongCommandAndNotUnderstoodAreCountedApartAndOnlyAParsedTryIsSaidBack() {
        let model = makeModel(on: true)
        let meant = model.voiceCheck.check.prompt!.meant
        let other = VoiceCommand.canonical.first { $0 != meant }!
        say(model, [], final: other.canonicalPhrase)
        XCTAssertEqual(model.voiceCheck.lastTry?.outcome, .wrongCommand)
        XCTAssertEqual(model.voiceCheck.lastTry?.parsed, other)
        say(model, [], final: "前進四公分")
        XCTAssertEqual(model.voiceCheck.lastTry?.outcome, .notUnderstood)
        XCTAssertEqual(repeatBack.spoken, [VoiceCheckWords.repeatBack(other)], "nothing is said for no command")
        let summary = model.voiceCheck.check.summary
        XCTAssertEqual(summary.read.wrongCommand, 1)
        XCTAssertEqual(summary.read.notUnderstood, 1)
        XCTAssertEqual(category.asked, [true], "no category change per listen")
    }

    func testTheLatencyRunsFromTheLastChangeOfThePartialText() {
        let model = makeModel(on: true)
        let meant = model.voiceCheck.check.prompt!.meant
        model.voiceCheck.tap()
        ears.hear("前")
        clock += 0.3
        ears.hear(meant.canonicalPhrase)
        clock += 0.25
        ears.hear(meant.canonicalPhrase)
        clock += 0.25
        ears.hear(meant.canonicalPhrase, final: true)
        XCTAssertEqual(model.voiceCheck.lastTry?.latencyMs, 500, "a repeated partial is no change")
    }

    func testAListenThatEndsWithoutAFinalResultCountsTheLastPartialWithNoLatency() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        ears.hear("往前")
        ears.send(.ended(.limit))
        XCTAssertEqual(model.voiceCheck.lastTry?.heard, "往前")
        XCTAssertNil(model.voiceCheck.lastTry?.latencyMs)
        XCTAssertEqual(model.voiceCheck.lastTry?.outcome, .notUnderstood)
        XCTAssertEqual(category.asked, [true])
    }

    func testAListenThatHearsNothingCountsAsNothingHeardAndMovesOn() {
        let model = makeModel(on: true)
        let first = model.voiceCheck.check.prompt!
        model.voiceCheck.tap()
        ears.send(.ended(.noSpeech))
        XCTAssertEqual(model.voiceCheck.check.tries.count, 1)
        XCTAssertEqual(model.voiceCheck.lastTry?.outcome, .nothingHeard)
        XCTAssertEqual(model.voiceCheck.lastTry?.meant, first.meant)
        XCTAssertNil(model.voiceCheck.lastTry?.latencyMs)
        XCTAssertEqual(model.voiceCheck.check.prompt?.index, 1, "the prompt advances")
        XCTAssertNil(model.voiceCheck.notice)
        XCTAssertFalse(model.voiceCheck.listening)
        XCTAssertEqual(category.asked, [true])
        XCTAssertTrue(repeatBack.spoken.isEmpty, "nothing to say back")
        XCTAssertEqual(VoiceCheckWords.result(model.voiceCheck.lastTry!), "Heard nothing → nothing heard · counted")
        let one = events.first { $0.0 == "try" }?.1
        XCTAssertEqual(one?["outcome"] as? String, "nothing_heard")
        XCTAssertEqual(one?["heard"] as? String, "")
        XCTAssertEqual(model.voiceCheck.check.summary.read.nothingHeard, 1)
    }

    /// The 6 s rule takes how the listen ended from the recogniser, not from when the final arrived.
    func testATryTheRecogniserEndedAtTheLimitIsCountedNotTimed() {
        let model = makeModel(on: true)
        let meant = model.voiceCheck.check.prompt!.meant
        model.voiceCheck.tap()
        clock += 1
        ears.hear(meant.canonicalPhrase)
        clock += 0.4
        ears.hear(meant.canonicalPhrase, final: true, endedBy: .limit)
        let last = model.voiceCheck.lastTry
        XCTAssertEqual(last?.outcome, .right, "counted")
        XCTAssertEqual(last?.reachedLimit, true, "the recogniser says the limit ended it, though the final came early")
        XCTAssertNil(last?.latencyMs, "not timed")
        XCTAssertTrue(VoiceCheckWords.result(last!).hasSuffix("ran to the 6 s limit"), VoiceCheckWords.result(last!))
        let one = events.first { $0.0 == "try" }?.1
        XCTAssertEqual(one?["reached_limit"] as? Bool, true)
        XCTAssertEqual(one?["ended_by"] as? String, "limit")
        XCTAssertTrue(one?["latency_ms"] is NSNull)
        XCTAssertEqual(model.voiceCheck.check.summary.reachedLimit, 1)
        XCTAssertNil(model.voiceCheck.check.summary.medianLatencyMs)
    }

    /// Reaching the 6 s limit is kept apart from how the recognition ended: a listen whose audio ran to the limit counts
    /// as reached-limit when the recogniser then says no speech (1110), and when it then fails.
    func testAListenThatRanToTheLimitCountsAsReachedLimitHoweverRecognitionEnds() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        ears.hear("往")
        ears.send(.reachedLimit)
        XCTAssertTrue(model.voiceCheck.listening, "the limit ends the audio; the recogniser has not answered yet")
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty)
        ears.send(.ended(.noSpeech))
        let silent = model.voiceCheck.lastTry
        XCTAssertEqual(silent?.outcome, .nothingHeard)
        XCTAssertEqual(silent?.reachedLimit, true, "ran to the limit, then no speech")
        XCTAssertEqual(events.last { $0.0 == "try" }?.1["reached_limit"] as? Bool, true)
        XCTAssertEqual(events.last { $0.0 == "try" }?.1["ended_by"] as? String, "no_speech")

        model.voiceCheck.tap()
        ears.hear("往前")
        ears.send(.reachedLimit)
        ears.send(.failed(.unavailable))
        let failed = model.voiceCheck.lastTry
        XCTAssertEqual(failed?.outcome, .listeningFailed)
        XCTAssertEqual(failed?.reachedLimit, true, "ran to the limit, then failed")
        XCTAssertEqual(events.last { $0.0 == "try" }?.1["reached_limit"] as? Bool, true)
        XCTAssertEqual(events.last { $0.0 == "try" }?.1["ended_by"] as? String, "failure")

        model.voiceCheck.tap()
        ears.hear("往後", final: true, endedBy: .phraseEnd)
        XCTAssertEqual(model.voiceCheck.lastTry?.reachedLimit, false, "the next listen starts afresh")
        XCTAssertEqual(model.voiceCheck.check.summary.reachedLimit, 2)
    }

    /// A final that arrives after 6 s from the tap, but at the end of a phrase, is timed: 800 ms here.
    func testALateFinalAtTheEndOfAPhraseIsTimed() {
        let model = makeModel(on: true)
        let meant = model.voiceCheck.check.prompt!.meant
        model.voiceCheck.tap()
        clock += 5.2
        ears.hear(meant.canonicalPhrase)
        clock += 0.8
        ears.hear(meant.canonicalPhrase, final: true, endedBy: .phraseEnd)
        XCTAssertEqual(model.voiceCheck.lastTry?.reachedLimit, false)
        XCTAssertEqual(model.voiceCheck.lastTry?.latencyMs, 800)
        XCTAssertEqual(events.last { $0.0 == "try" }?.1["ended_by"] as? String, "phrase_end")
    }

    /// Only the recogniser's "no speech detected" (1110) counts as nothing heard; 203, a failed recognition, is a failure
    /// like any other; a cancel by the system and any other failure count as listening failed, on their own line, and
    /// as round 1 misses.
    func testNoSpeechIsNothingHeardAndAnyOtherFailureIsATryOfItsOwn() {
        guard
            case .ended(.noSpeech) = AxisSpeechRecognizer.completion(
                for: NSError(domain: "kAFAssistantErrorDomain", code: 1110), vocabulary: .voiceCommands)
        else { return XCTFail("1110 is no speech") }
        guard
            case .failed(.unavailable) = AxisSpeechRecognizer.completion(
                for: NSError(domain: "kAFAssistantErrorDomain", code: 203), vocabulary: .voiceCommands)
        else { return XCTFail("203 is a failure, not no speech") }
        for (domain, code) in [("kLSRErrorDomain", 301), ("kAFAssistantErrorDomain", 216)] {
            let event = AxisSpeechRecognizer.completion(
                for: NSError(domain: domain, code: code), vocabulary: .voiceCommands)
            guard case .ended(.cancelled) = event else { return XCTFail("\(domain) \(code): \(event)") }
        }
        guard
            case .failed(.unavailable) = AxisSpeechRecognizer.completion(
                for: NSError(domain: "kAFAssistantErrorDomain", code: 203))
        else { return XCTFail("the hidden axis control keeps its rule") }

        let model = makeModel(on: true)
        model.voiceCheck.tap()
        ears.hear("往")
        ears.send(.ended(.noSpeech))
        XCTAssertEqual(model.voiceCheck.lastTry?.outcome, .nothingHeard, "no speech, whatever partial came")
        model.voiceCheck.tap()
        ears.hear("往前")
        ears.send(.failed(.audio))
        let failed = model.voiceCheck.lastTry
        XCTAssertEqual(failed?.outcome, .listeningFailed)
        XCTAssertEqual(failed?.failure, "audio")
        XCTAssertNil(model.voiceCheck.notice)
        XCTAssertEqual(model.voiceCheck.check.prompt?.index, 2, "a try: the prompt advances")
        XCTAssertEqual(VoiceCheckWords.result(failed!), "Listening failed (audio) → listening failed · counted")
        model.voiceCheck.tap()
        ears.send(.ended(.cancelled))
        XCTAssertEqual(model.voiceCheck.lastTry?.failure, "cancelled")
        let tries = events.filter { $0.0 == "try" }.map(\.1)
        XCTAssertEqual(
            tries.map { $0["outcome"] as? String }, ["nothing_heard", "listening_failed", "listening_failed"])
        XCTAssertEqual(tries[1]["failure"] as? String, "audio")
        XCTAssertEqual(tries[1]["ended_by"] as? String, "failure")
        let summary = model.voiceCheck.check.summary
        XCTAssertEqual(summary.read.listeningFailed, 2)
        XCTAssertEqual(summary.read.missed, 3)
        XCTAssertTrue(
            VoiceCheckWords.summary(summary).contains(
                "Listening failed: round 1 2, round 2 0; could not start 0, not tries"))
    }

    func testNoListeningWhileTheAppSpeaks() {
        let model = makeModel(on: true)
        speech.holds = true
        model.send(.stop)
        XCTAssertFalse(speech.speaking.isEmpty, "the stop's sentence is still being said")
        model.voiceCheck.tap()
        XCTAssertTrue(ears.starts.isEmpty)
        XCTAssertEqual(model.voiceCheck.notice, .notNow)
    }

    func testACueThatStartsWhileListeningEndsTheListenUncountedAndChangesNoCategory() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        XCTAssertTrue(model.voiceCheck.listening)
        cuePlaying = true
        model.send(.stop)
        XCTAssertFalse(model.voiceCheck.listening)
        XCTAssertNil(ears.listening, "the recogniser was stopped")
        XCTAssertEqual(model.voiceCheck.notice, .stopped)
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty)
        runLater(rounds: 3)
        cuePlaying = false
        runLater(rounds: 3)
        XCTAssertEqual(category.asked, [true], "the category stays recording through the listen, the cue and after")
        XCTAssertEqual(model.voiceCheck.recordingCategory, true)
        ears.hear("前進一點", final: true)
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty, "a late result of that listen is not counted")
    }

    func testAVolumeKeyDuringAListenChangesNoCategory() {
        let model = makeModel(on: true)
        model.voiceCheck.later = { [unowned self] _, work in deferred.append(work) }
        model.voiceCheck.tap()
        model.keyEvent(.upper, down: true)
        cuePlaying = true
        runLater()
        cuePlaying = false
        runLater()
        XCTAssertEqual(category.asked, [true])
        model.keyEvent(.upper, down: false)
        XCTAssertTrue(model.voiceCheck.audioReady, "the next tap may listen as soon as input is idle")
    }

    /// A failed category change is recorded and left: it is not asked for again on its own, and a tap asks again.
    func testAFailedCategoryChangeIsRecordedAndATapAsksAgain() {
        let model = makeModel(on: false)
        category.failure = "session busy"
        model.voiceCheck.setOn(true, save: false)
        XCTAssertEqual(category.asked, [true])
        XCTAssertNil(model.voiceCheck.recordingCategory, "the category is not known after a failure")
        let failed = events.first { $0.0 == "category_failed" }
        XCTAssertEqual(failed?.1["error"] as? String, "session busy")
        XCTAssertEqual(failed?.1["category"] as? String, "record")
        cuePlaying = true
        cuePlaying = false
        runLater(rounds: 3)
        XCTAssertEqual(category.asked, [true], "not asked again on its own")
        category.failure = nil
        model.voiceCheck.tap()
        XCTAssertTrue(ears.starts.isEmpty, "no listen without the recording category")
        XCTAssertEqual(model.voiceCheck.notice, .notNow)
        XCTAssertEqual(category.asked, [true, true], "the tap asked again")
        XCTAssertTrue(model.voiceCheck.audioReady)
        model.voiceCheck.tap()
        XCTAssertEqual(ears.starts.count, 1, "now it listens")
        model.voiceCheck.tap()
        model.voiceCheck.setOn(false, save: false)
        XCTAssertEqual(category.asked, [true, true, false], "back to playback with the switch off")
        XCTAssertEqual(category.holds, [false, true, false], "the session held only while the switch is on")
    }

    func testTheRepeatBackIsSaidAtOnceInTheRecordingCategory() {
        let model = makeModel(on: true)
        let meant = model.voiceCheck.check.prompt!.meant
        say(model, [meant.canonicalPhrase], final: meant.canonicalPhrase)
        XCTAssertEqual(repeatBack.spoken, [VoiceCheckWords.repeatBack(meant)])
        XCTAssertEqual(category.asked, [true])
    }

    func testAVolumeKeyEndsTheListenAndStillReachesTheInputRules() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        model.keyEvent(.upper, down: true)
        XCTAssertFalse(model.voiceCheck.listening)
        XCTAssertEqual(model.voiceCheck.notice, .stopped)
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty)
        XCTAssertEqual(category.asked, [true])
        model.keyEvent(.upper, down: false)
        XCTAssertEqual(events.last?.0, "listen_cancelled")
        XCTAssertEqual(events.last?.1["reason"] as? String, "volume_key")
    }

    func testLeavingTheScreenOrTheAppEndsTheListen() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        model.operatingScreenLeft()
        XCTAssertFalse(model.voiceCheck.listening)
        model.voiceCheck.tap()
        model.activeChanged(false)
        XCTAssertFalse(model.voiceCheck.listening)
        model.activeChanged(true)
        XCTAssertEqual(category.asked, [true], "leaving changes no category")
    }

    /// A repeat-back already handed to the speech synthesiser and not started yet is cut when the switch goes off, the
    /// screen is left, the app goes to the background or the check restarts, and never starts.
    func testARepeatBackTheSynthesiserHoldsIsCutWhenTheCheckIsLeft() {
        let leaves: [(String, (AppModel) -> Void)] = [
            ("switch off", { $0.voiceCheck.setOn(false, save: false) }),
            ("screen left", { $0.operatingScreenLeft() }),
            ("background", { $0.activeChanged(false) }),
            ("restart", { $0.voiceCheck.restart() }),
        ]
        for (what, leave) in leaves {
            let model = makeModel(on: true, queueSpeech: true)
            let meant = model.voiceCheck.check.prompt!.meant
            say(model, [meant.canonicalPhrase], final: meant.canonicalPhrase)
            XCTAssertEqual(queued.waiting.map(\.text), [VoiceCheckWords.repeatBack(meant)], "\(what): handed over")
            XCTAssertTrue(queued.started.isEmpty, "\(what): not started")
            let id = queued.waiting[0].id
            leave(model)
            XCTAssertTrue(queued.waiting.isEmpty, "\(what): cut")
            XCTAssertEqual(queued.stopped, [id], what)
            queued.startNext()
            XCTAssertTrue(queued.started.isEmpty, "\(what): it never starts")
        }
        let model = makeModel(on: true, queueSpeech: true)
        let meant = model.voiceCheck.check.prompt!.meant
        say(model, [meant.canonicalPhrase], final: meant.canonicalPhrase)
        queued.startNext()
        XCTAssertEqual(queued.started.count, 1, "with nothing in between it starts")
    }

    /// The device's own speech player: an utterance stopped after it was handed over and before it started never starts,
    /// while one handed over later does. (Handed over in the same turn of the main queue as the stop, the later one is
    /// cut by the synthesiser too.)
    func testTheRealSpeechPlayerNeverStartsAnUtteranceStoppedBeforeItStarted() {
        let player = SpeechPlayer()
        let cutStarted = expectation(description: "the stopped utterance starts")
        cutStarted.isInverted = true
        let cutEnded = expectation(description: "the stopped utterance is reported cut")
        let keptStarted = expectation(description: "the later utterance starts")
        player.onStarted = { id in
            if id == -7 { cutStarted.fulfill() }
            if id == -8 { keptStarted.fulfill() }
        }
        player.onEnded = { id, cut in if id == -7, cut { cutEnded.fulfill() } }
        player.speak("前進 1 公分。", language: "zh-TW", interrupt: false, id: -7)
        player.stop(id: -7)
        wait(for: [cutEnded], timeout: 10)
        player.speak("後退 1 公分。", language: "zh-TW", interrupt: false, id: -8)
        wait(for: [keptStarted], timeout: 15)
        wait(for: [cutStarted], timeout: 0.5)
        player.stop(id: -8)
    }

    /// The repeat-back is said on its own player: a cue cuts it off there, and the cue's sentence goes on, on the cues'.
    func testACueCutsOffARepeatBackBeingSaid() {
        let model = makeModel(on: true)
        speech.holds = true
        repeatBack.holds = true
        let meant = model.voiceCheck.check.prompt!.meant
        say(model, [meant.canonicalPhrase], final: meant.canonicalPhrase)
        XCTAssertEqual(repeatBack.spoken, [VoiceCheckWords.repeatBack(meant)])
        XCTAssertEqual(repeatBack.speaking.count, 1, "being said")
        XCTAssertTrue(speech.spoken.isEmpty, "not on the cues' player")
        model.send(.stop)
        XCTAssertTrue(repeatBack.speaking.isEmpty, "the repeat-back was cut off")
        XCTAssertEqual(speech.spoken.count, 1, "the stop's sentence is said: \(speech.spoken)")
        XCTAssertEqual(speech.speaking.count, 1, "only the stop's sentence goes on")
        XCTAssertGreaterThan(speech.speaking[0], 0, "the one going on is the cue's")
        XCTAssertEqual(repeatBackMade, 1, "one player for the repeat-backs")
    }

    /// The device's own players, with no wait between the calls: a repeat-back handed over and not started is cut, and
    /// in the same turn of the main queue the stop's sentence is handed over; it starts and is said to the end, because
    /// cutting the repeat-back stops only the repeat-backs' player.
    func testARepeatBackCutInTheSameTurnAsACueLeavesTheCueSentenceWhole() {
        let clock = Int(Date().timeIntervalSince1970 * 1000)
        let cues = CuePlayer(
            haptics: NoHaptics(), sounds: SpySounds(), speech: SpeechPlayer(), nowMs: { clock },
            makeRepeatBackSpeech: { SpeechPlayer() })
        let cueStarted = expectation(description: "the stop's sentence starts")
        let cueFinished = expectation(description: "the stop's sentence is said to the end")
        cueStarted.assertForOverFulfill = false
        cueFinished.assertForOverFulfill = false
        let cueCut = expectation(description: "the stop's sentence is cut")
        cueCut.isInverted = true
        let repeatBackStarted = expectation(description: "the repeat-back starts")
        repeatBackStarted.isInverted = true
        cues.onSpeechEvent = { stage, id, _ in
            if stage == "start" { id > 0 ? cueStarted.fulfill() : repeatBackStarted.fulfill() }
        }
        cues.onSpeechLog = { line in
            guard line.hasPrefix("speech end id="), !line.hasPrefix("speech end id=-") else { return }
            if line.hasSuffix(" finished") { cueFinished.fulfill() }
            if line.hasSuffix(" cut") { cueCut.fulfill() }
        }
        cues.sayVoiceCheck("前進 1 公分。")
        cues.raise(.emergencyStop(.button, takeDiscarded: false))
        wait(for: [cueStarted], timeout: 15)
        wait(for: [cueFinished], timeout: 30)
        wait(for: [cueCut, repeatBackStarted], timeout: 0.5)
    }

    /// A listen that fails before the recogniser takes any audio (no recogniser, the audio engine would not start) is
    /// not a try: the prompt stays, the gate counts nothing, the card says listening could not start, and the event is
    /// recorded and sent as its own kind, with its own count on the summary. A failure after listening started stays a
    /// try, counted as listening failed.
    func testAListenThatNeverStartedIsNotATry() {
        let wire = VoiceCheckWire()
        let model = makeModel(on: true, wire: wire)
        let before = wire.sent.count
        let first = model.voiceCheck.check.prompt
        ears.startsListening = false
        for failure in [AxisSpeechFailure.unavailable, .audio] {
            model.voiceCheck.tap()
            ears.send(.failed(failure))
            XCTAssertFalse(model.voiceCheck.listening)
            XCTAssertEqual(model.voiceCheck.check.prompt, first, "\(failure): the prompt does not advance")
            XCTAssertTrue(model.voiceCheck.check.tries.isEmpty, "\(failure): not a try")
            XCTAssertNil(model.voiceCheck.lastTry)
            XCTAssertEqual(model.voiceCheck.notice, .couldNotStart(failure.rawValue))
        }
        XCTAssertEqual(
            VoiceCheckWords.notice(model.voiceCheck.notice!),
            "Listening could not start (audio); not a try. Check that Siri and Dictation are on.")
        let summary = model.voiceCheck.check.summary
        XCTAssertEqual(summary.notStarted, 2)
        XCTAssertEqual(summary.read.total, 0)
        XCTAssertEqual(summary.read.missed, 0, "nothing for the gate")
        XCTAssertTrue(
            VoiceCheckWords.counts(summary).contains(
                "Listening failed: round 1 0, round 2 0; could not start 2, not tries"))
        let recorded = events.filter { $0.0 == "not_started" }.map(\.1)
        XCTAssertEqual(recorded.map { $0["failure"] as? String }, ["unavailable", "audio"])
        XCTAssertEqual(recorded.last?["not_started"] as? Int, 2)
        XCTAssertEqual(recorded.last?["index"] as? Int, 1)
        XCTAssertFalse(events.contains { $0.0 == "try" })
        let sent = wire.sent.dropFirst(before).filter { $0["type"] as? String == "telemetry" }
            .compactMap { $0["payload"] as? [String: Any] }
        XCTAssertEqual(
            sent.filter { $0["kind"] as? String == "voice_check_not_started" }.count, 2, "sent as its own kind")

        ears.startsListening = true
        model.voiceCheck.tap()
        ears.send(.failed(.audio))
        XCTAssertEqual(model.voiceCheck.lastTry?.outcome, .listeningFailed, "after listening started: a try")
        XCTAssertEqual(model.voiceCheck.check.prompt?.index, 1)
        XCTAssertEqual(model.voiceCheck.check.notStarted, 2)
    }

    func testASecondTapStopsTheListenUncounted() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        model.voiceCheck.tap()
        XCTAssertFalse(model.voiceCheck.listening)
        XCTAssertEqual(ears.starts.count, 1)
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty)
    }

    func testAPermissionRefusedWhileListeningHidesTheMic() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        ears.send(.failed(.permission))
        XCTAssertEqual(model.voiceCheck.lastTry?.outcome, .listeningFailed, "counted as a try")
        XCTAssertEqual(model.voiceCheck.readiness, .refused)
        XCTAssertFalse(model.voiceCheck.showsMic)
        XCTAssertEqual(category.asked, [true, false], "no longer ready: back to playback")
    }

    func testRedoAsksTheSamePromptAgainAndRestartBeginsAgain() {
        let model = makeModel(on: true)
        let first = model.voiceCheck.check.prompt!
        say(model, [], final: "聽不懂")
        model.voiceCheck.redoLast()
        XCTAssertEqual(model.voiceCheck.check.prompt, first)
        XCTAssertNil(model.voiceCheck.lastTry)
        let redo = events.last { $0.0 == "redo" }?.1
        XCTAssertEqual(redo?["redone"] as? Bool, true, "the redone try stays in the record, marked")
        XCTAssertEqual(redo?["heard"] as? String, "聽不懂")
        XCTAssertEqual(redo?["outcome"] as? String, "not_understood")
        XCTAssertEqual(model.voiceCheck.check.redone.count, 1)
        say(model, [], final: first.meant.canonicalPhrase)
        say(model, [], final: "x")
        model.voiceCheck.restart()
        XCTAssertEqual(model.voiceCheck.check.prompt, first)
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty)
    }

    func testAPassReachedByRedoingAWrongCommandShowsNextToTheGate() {
        let model = makeModel(on: true)
        let first = model.voiceCheck.check.prompt!.meant
        say(model, [], final: VoiceCommand.canonical.first { $0 != first }!.canonicalPhrase)
        model.voiceCheck.redoLast()
        while let prompt = model.voiceCheck.check.prompt {
            say(model, [prompt.meant.canonicalPhrase], final: prompt.meant.canonicalPhrase, latency: 0.3)
        }
        let summary = model.voiceCheck.check.summary
        XCTAssertEqual(summary.read.wrongCommand, 0)
        XCTAssertEqual(summary.redoneWrongCommand, 1)
        XCTAssertTrue(
            VoiceCheckWords.summary(summary).contains { $0.hasPrefix("Passed: wrong command 0 (redone wrong 1);") })
        XCTAssertEqual(events.last { $0.0 == "summary" }?.1["redone_wrong_command"] as? Int, 1)
    }

    /// In round 2, 往前一公分 answers 「往前，一點」: right, the same 1 cm, said back as such, and the record keeps the
    /// amount word that was said.
    func testOneCentimetreAnswersALittleInOwnWords() {
        let model = makeModel(on: true)
        while let prompt = model.voiceCheck.check.prompt {
            if prompt.round == .ownWords, case .move(let direction, .little) = prompt.meant {
                let words = VoiceCommand.move(direction, .centimetres(1))
                say(model, [], final: oneCentimetre(direction))
                XCTAssertEqual(model.voiceCheck.lastTry?.outcome, .right, oneCentimetre(direction))
                XCTAssertEqual(model.voiceCheck.lastTry?.parsed, words)
                XCTAssertEqual(events.last { $0.0 == "try" }?.1["parsed"] as? String, words.code)
                XCTAssertEqual(repeatBack.spoken.last, VoiceCheckWords.repeatBack(prompt.meant), "the same sentence")
            } else {
                say(model, [prompt.meant.canonicalPhrase], final: prompt.meant.canonicalPhrase)
            }
        }
        let summary = model.voiceCheck.check.summary
        XCTAssertEqual(summary.ownWords.right, 21)
        XCTAssertEqual(summary.ownWords.wrongCommand, 0)
        XCTAssertTrue(summary.gatePassed)
    }

    /// 往前一公分, 往左一公分: own words, not the round 1 phrase.
    private func oneCentimetre(_ direction: VoiceDirection) -> String {
        let words: [VoiceDirection: String] = [
            .forward: "往前", .back: "往後", .left: "往左", .right: "往右", .up: "往上", .down: "往下",
        ]
        return words[direction]! + "一公分"
    }

    func testRoundTwoMissesAreListedAndDoNotFailTheGate() {
        let model = makeModel(on: true)
        while let prompt = model.voiceCheck.check.prompt {
            if prompt.round == .ownWords, prompt.index < 2 {
                say(model, [], final: prompt.index == 0 ? "再半公分" : "合起來")
            } else {
                say(model, [prompt.meant.canonicalPhrase], final: prompt.meant.canonicalPhrase, latency: 0.3)
            }
        }
        let summary = model.voiceCheck.check.summary
        XCTAssertTrue(summary.gatePassed)
        XCTAssertEqual(summary.ownWords.notUnderstood, 2)
        XCTAssertEqual(
            VoiceCheckWords.summary(summary).last, "Round 2 not understood: 2, listed in Settings → Aids",
            "the card gives their number and where the list is")
        XCTAssertEqual(summary.ownWordsMisses.map(VoiceCheckWords.quoted), ["“再半公分”", "“合起來”"])
        XCTAssertEqual(VoiceCheckWords.counts(summary), Array(VoiceCheckWords.summary(summary).dropFirst().dropLast()))
        XCTAssertEqual(
            events.last { $0.0 == "summary" }?.1["own_missed_heard"] as? [String], ["再半公分", "合起來"])
        L10n.language = .zhHant
        XCTAssertEqual(VoiceCheckWords.summary(summary).last, "第 2 輪沒聽懂：2 句，逐句列在設定 → 輔助")
        XCTAssertEqual(VoiceCheckWords.quoted("再半公分"), "「再半公分」")
    }

    /// The last finished check's summary stays for the Aids page through leaving the operating screen and a restart,
    /// for the run of the app only.
    func testTheLastSummaryOutlivesLeavingTheScreenForThisRunOnly() {
        let model = makeModel(on: true)
        XCTAssertNil(model.voiceCheck.lastSummary)
        while let prompt = model.voiceCheck.check.prompt {
            let missed = prompt.round == .ownWords && prompt.index == 3
            say(model, [], final: missed ? "合起來" : prompt.meant.canonicalPhrase)
        }
        let summary = model.voiceCheck.check.summary
        XCTAssertEqual(model.voiceCheck.lastSummary, summary)
        model.operatingScreenLeft()
        model.voiceCheck.restart()
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty, "restarted")
        XCTAssertEqual(model.voiceCheck.lastSummary, summary, "kept")
        XCTAssertEqual(model.voiceCheck.lastSummary?.ownWordsMisses, ["合起來"])
        XCTAssertNil(makeModel(on: true).voiceCheck.lastSummary, "a new run of the app starts with none")
    }

    func testTheWholeCheckEndsWithItsSummaryAndTheMicStopsListening() {
        let model = makeModel(on: true)
        while let prompt = model.voiceCheck.check.prompt {
            say(model, [prompt.meant.canonicalPhrase], final: prompt.meant.canonicalPhrase, latency: 0.3)
        }
        let summary = model.voiceCheck.check.summary
        XCTAssertEqual(summary.read.right, 63)
        XCTAssertEqual(summary.ownWords.right, 21)
        XCTAssertEqual(summary.medianLatencyMs, 300)
        XCTAssertTrue(summary.gatePassed)
        XCTAssertEqual(events.last?.0, "summary")
        let starts = ears.starts.count
        model.voiceCheck.tap()
        XCTAssertEqual(ears.starts.count, starts, "nothing more to ask")
        XCTAssertEqual(
            VoiceCheckWords.summary(summary),
            [
                "Check done", "Round 1: right 63, wrong command 0, not understood 0",
                "Round 2: right 21, wrong command 0, not understood 0", "Nothing heard: round 1 0, round 2 0",
                "Listening failed: round 1 0, round 2 0; could not start 0, not tries",
                "Latency: median 300 ms, worst 300 ms, incl. the 500 ms wait if at a phrase end; 0 ran to 6 s",
                "Passed: wrong command 0 (redone wrong 0); round 1 missed 0/63, max a tenth",
            ])
    }

    func testEachTryIsRecordedAndSentAsTelemetry() {
        var sent: [[String: Any]] = []
        let timing = ExperimentTiming()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceCheck-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.log")
        let record = SessionRecord(url: url)
        let model = makeModel(on: true, timing: timing, record: record)
        timing.send = { type, payload in if type == "telemetry" { sent.append(payload) } }
        timing.receive(
            type: "welcome", payload: ["telemetry_version": 1, "server_clock_id": "s", "connection_id": "c"],
            localMonotonicNs: 1)
        let meant = model.voiceCheck.check.prompt!.meant
        say(model, [meant.canonicalPhrase], final: meant.canonicalPhrase, latency: 0.35)
        let tries = sent.filter { $0["kind"] as? String == "voice_check_try" }
        XCTAssertEqual(tries.count, 1)
        let details = tries.first?["details"] as? [String: Any]
        XCTAssertEqual(details?["round"] as? Int, 1)
        XCTAssertEqual(details?["index"] as? Int, 1)
        XCTAssertEqual(details?["meant"] as? String, meant.code)
        XCTAssertEqual(details?["heard"] as? String, meant.canonicalPhrase)
        XCTAssertEqual(details?["parsed"] as? String, meant.code)
        XCTAssertEqual(details?["outcome"] as? String, "right")
        XCTAssertEqual(details?["latency_ms"] as? Int, 350)
        XCTAssertEqual(details?["on_device"] as? Bool, true)
        XCTAssertEqual(sent.filter { ($0["kind"] as? String)?.hasPrefix("voice_check") == true }.count, 1)
        record.flush()
        let log = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        XCTAssertTrue(log.contains("voice_check try "), log)
        XCTAssertTrue(log.contains("meant=\(meant.code)"), log)
        XCTAssertTrue(log.contains("voice_check listen_started"), log)
    }

    func testTheCheckRequestAsksForTheTableOnDevice() {
        let request = AxisSpeechRecognizer.makeRequest(language: "zh-TW", vocabulary: .voiceCommands)
        XCTAssertTrue(request.requiresOnDeviceRecognition)
        XCTAssertTrue(request.shouldReportPartialResults)
        XCTAssertEqual(request.contextualStrings, VoiceCommand.contextualStrings)
        XCTAssertLessThanOrEqual(request.contextualStrings.count, 100)
    }

    func testTheSettingsRecordNamesTheSwitch() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceCheck-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.log")
        let record = SessionRecord(url: url)
        _ = makeModel(on: true, record: record)
        record.flush()
        let log = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        XCTAssertTrue(log.contains("voiceCheck=true"), log)
    }

    // MARK: Gaps the reviews found

    func testAFinalTextThatDiffersFromTheLastPartialIsTimedFromThatPartial() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        ears.hear("往左")
        clock += 0.3
        ears.hear("往左兩公分")
        clock += 0.7
        ears.hear("往左2公分", final: true)
        XCTAssertEqual(model.voiceCheck.lastTry?.heard, "往左2公分", "the final text is what counts")
        XCTAssertEqual(model.voiceCheck.lastTry?.latencyMs, 700, "not 0: the final does not move the start")
        XCTAssertEqual(model.voiceCheck.lastTry?.parsed, .move(.left, .centimetres(2)))
    }

    func testAFinalWithNoPartialHasNoLatency() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        clock += 1.2
        ears.hear("夾緊", final: true)
        XCTAssertEqual(model.voiceCheck.lastTry?.parsed, .gripper(.close))
        XCTAssertNil(model.voiceCheck.lastTry?.latencyMs)
        XCTAssertTrue(events.last { $0.0 == "try" }?.1["latency_ms"] is NSNull)
    }

    /// A change to recording answers late, after something else happened: no listen starts while it is in flight, and
    /// once it answers the category follows what the switch wants then.
    func testACategoryChangeThatAnswersLateAfterEachInterruption() {
        let cases: [(String, (AppModel) -> Void, [Bool], Bool?)] = [
            ("switch off", { $0.voiceCheck.setOn(false, save: false) }, [true, false], false),
            ("refused", { _ in }, [true, false], false),
            ("STOP", { $0.send(.stop) }, [true], true),
            ("restart", { $0.voiceCheck.restart() }, [true], true),
            ("background", { $0.activeChanged(false) }, [true], true),
        ]
        for (what, interrupt, asked, after) in cases {
            let model = makeModel(on: true, holdCategory: true)
            XCTAssertEqual(category.asked, [true], what)
            XCTAssertFalse(model.voiceCheck.audioReady, what)
            model.voiceCheck.tap()
            XCTAssertTrue(ears.starts.isEmpty, "\(what): no listen while the change is in flight")
            XCTAssertEqual(model.voiceCheck.notice, .notNow, what)
            interrupt(model)
            if what == "refused" {
                gate.now = .refused
                model.activeChanged(true)
            }
            XCTAssertEqual(category.asked, [true], "\(what): nothing more is asked while one change is in flight")
            category.answer()
            while category.held?.isEmpty == false { category.answer() }
            XCTAssertEqual(category.asked, asked, what)
            XCTAssertEqual(model.voiceCheck.recordingCategory, after, what)
        }
    }

    /// Every way input is not idle keeps a tap from listening and ends a listen in progress, uncounted.
    func testEachInputThatIsNotIdleBlocksAListenAndEndsOne() {
        let conditions: [(String, (AppModel) -> Void)] = [
            ("Fine controls open", { $0.setPrecisionPanelOpen(true) }),
            ("a volume key held", { $0.keyEvent(.upper, down: true) }),
            (
                "a pad button held",
                {
                    $0.setPrecisionPanelOpen(true)
                    $0.buttonDown(.forward)
                }
            ),
            (
                "the arm moving",
                {
                    $0.session.state.armMoving = true
                    $0.inputsChanged()
                }
            ),
            (
                "the wrist moving",
                {
                    $0.session.state.wristMoving = true
                    $0.inputsChanged()
                }
            ),
            (
                "the jaws moving",
                {
                    $0.session.state.gripperMoving = .closed
                    $0.inputsChanged()
                }
            ),
        ]
        // The fine panel and the volume keys belong to the phone modes; the mode is a saved setting, put back after.
        let savedMode = UserDefaults.standard.object(forKey: AppModel.controlModeKey)
        defer { UserDefaults.standard.set(savedMode, forKey: AppModel.controlModeKey) }
        for (what, hold) in conditions {
            let blocked = makeModel(on: true, wire: VoiceCheckWire())
            blocked.controlMode = .screenTurns
            hold(blocked)
            XCTAssertTrue(
                blocked.operating.precisionPanelOpen || blocked.controller.arbiter.isHoldingAnInput
                    || blocked.session.state.armMoving || blocked.session.state.wristMoving
                    || blocked.session.state.gripperMoving != nil,
                "\(what): the input is not idle")
            blocked.voiceCheck.tap()
            XCTAssertTrue(ears.starts.isEmpty, "\(what): no listen starts")
            XCTAssertEqual(blocked.voiceCheck.notice, .notNow, what)

            let ended = makeModel(on: true, wire: VoiceCheckWire())
            ended.controlMode = .screenTurns
            ended.voiceCheck.tap()
            XCTAssertTrue(ended.voiceCheck.listening, what)
            hold(ended)
            XCTAssertFalse(ended.voiceCheck.listening, "\(what): the listen ends")
            XCTAssertNil(ears.listening, what)
            XCTAssertTrue(ended.voiceCheck.check.tries.isEmpty, "\(what): uncounted")
            XCTAssertEqual(ended.voiceCheck.notice, .stopped, what)
        }
    }

    /// A finger held on the control surface engages the controller (`isEngaged`) with the Fine controls panel closed:
    /// that alone keeps a tap from listening and ends a listen in progress, uncounted. A plain volume key hold does the
    /// same, with the panel closed, and so does a finger on the top band, which engages only the reset countdown.
    func testAFingerOrAKeyHeldWithThePanelClosedBlocksAListenAndEndsOne() {
        let savedMode = UserDefaults.standard.object(forKey: AppModel.controlModeKey)
        defer { UserDefaults.standard.set(savedMode, forKey: AppModel.controlModeKey) }
        let holds: [(String, (AppModel) -> Void, (AppModel) -> Void)] = [
            (
                "a finger on the control surface",
                { model in
                    let surface = model.operating.layout!.controlSurface
                    model.touch(
                        TouchSample(
                            id: 1, phase: .began, x: surface.x + surface.width / 2, y: surface.y + surface.height / 2,
                            majorRadius: 8), at: Double(self.linkClock) / 1000)
                    model.inputsChanged()
                },
                { model in
                    let surface = model.operating.layout!.controlSurface
                    model.touch(
                        TouchSample(
                            id: 1, phase: .ended, x: surface.x + surface.width / 2, y: surface.y + surface.height / 2,
                            majorRadius: 8), at: Double(self.linkClock) / 1000)
                }
            ),
            ("a volume key", { $0.keyEvent(.upper, down: true) }, { $0.keyEvent(.upper, down: false) }),
            (
                "a finger on the top band (reset countdown)",
                { model in
                    let top = model.operating.layout!.topBand.maxY - 20
                    model.touch(
                        TouchSample(id: 2, phase: .began, x: 200, y: top, majorRadius: 8),
                        at: Double(self.linkClock) / 1000)
                    for _ in 0..<20 {
                        self.linkClock += 33
                        model.controller.tick()
                    }
                    model.inputsChanged()
                    XCTAssertTrue(model.controller.isEngaged, "engaged by the countdown")
                    XCTAssertFalse(model.controller.arbiter.isHoldingAnInput, "and by nothing else")
                },
                { model in
                    let top = model.operating.layout!.topBand.maxY - 20
                    model.touch(
                        TouchSample(id: 2, phase: .ended, x: 200, y: top, majorRadius: 8),
                        at: Double(self.linkClock) / 1000)
                }
            ),
        ]
        for (what, hold, release) in holds {
            let blocked = makeModel(on: true, wire: VoiceCheckWire())
            blocked.controlMode = .screenTurns
            hold(blocked)
            XCTAssertFalse(blocked.operating.precisionPanelOpen, "\(what): the panel is closed")
            XCTAssertTrue(
                blocked.controller.isEngaged || blocked.controller.arbiter.isHoldingAnInput,
                "\(what): the controller holds an input")
            blocked.voiceCheck.tap()
            XCTAssertTrue(ears.starts.isEmpty, "\(what): no listen starts")
            XCTAssertEqual(blocked.voiceCheck.notice, .notNow, what)
            release(blocked)

            let ended = makeModel(on: true, wire: VoiceCheckWire())
            ended.controlMode = .screenTurns
            ended.voiceCheck.tap()
            XCTAssertTrue(ended.voiceCheck.listening, what)
            hold(ended)
            XCTAssertFalse(ended.voiceCheck.listening, "\(what): the listen ends")
            XCTAssertTrue(ended.voiceCheck.check.tries.isEmpty, "\(what): uncounted")
            XCTAssertEqual(ended.voiceCheck.notice, .stopped, what)
            release(ended)
        }
    }

    /// Item 1's rule in both orders. Cue audio first: a change the switch asks for waits until the cue is over. A change
    /// first: cue audio that wants to start waits until it answers, at most 0.5 s, and the wait is recorded.
    func testACategoryChangeWaitsForCueAudioAndCueAudioWaitsForAChange() {
        // Cue audio first.
        let first = makeModel(on: false, holdCategory: true)
        speech.holds = true
        first.send(.stop)
        XCTAssertFalse(speech.speaking.isEmpty, "the stop's sentence is being said")
        cuePlaying = true
        first.voiceCheck.setOn(true, save: false)
        XCTAssertTrue(category.asked.isEmpty, "no change while cue audio plays")
        runLater()
        XCTAssertTrue(category.asked.isEmpty, "still playing")
        cuePlaying = false
        runLater()
        XCTAssertEqual(category.asked, [true], "asked once the cue is over")
        category.answer()
        XCTAssertTrue(first.voiceCheck.audioReady)

        // A change first, answered in time.
        let second = makeModel(on: false, holdCategory: true)
        second.voiceCheck.setOn(true, save: false)
        XCTAssertEqual(category.asked, [true])
        let spokenBefore = speech.spoken.count
        second.send(.stop)
        XCTAssertEqual(speech.spoken.count, spokenBefore, "the stop's sentence waits for the change")
        clock += 0.12
        category.answer()
        XCTAssertEqual(speech.spoken.count, spokenBefore + 1, "and is said once the change answers")
        let waited = events.last { $0.0 == "cue_waited" }?.1
        XCTAssertEqual(waited?["wait_ms"] as? Int, 120)
        XCTAssertEqual(waited?["timed_out"] as? Bool, false)
        runLater()
        XCTAssertEqual(speech.spoken.count, spokenBefore + 1, "said once, the time limit finds nothing to play")

        // A change first, answered late: the cue plays at 0.5 s anyway.
        let third = makeModel(on: false, holdCategory: true)
        third.voiceCheck.setOn(true, save: false)
        let before = speech.spoken.count
        third.send(.stop)
        XCTAssertEqual(speech.spoken.count, before)
        clock += 0.5
        runLater()
        XCTAssertEqual(speech.spoken.count, before + 1, "played anyway at the limit")
        let late = events.last { $0.0 == "cue_waited" }?.1
        XCTAssertEqual(late?["wait_ms"] as? Int, 500)
        XCTAssertEqual(late?["timed_out"] as? Bool, true)
        category.answer()
        XCTAssertEqual(speech.spoken.count, before + 1, "not played twice")
        XCTAssertEqual(third.voiceCheck.recordingCategory, true)
    }

    /// The app's own link from the cues to the check (`cues.hasAudio`), not the test's flag: a real cue held playing
    /// keeps a category change the switch asks for waiting, and once the cue ends the change is made.
    func testACategoryChangeWaitsForARealCueThroughTheAppsOwnLink() {
        let model = makeModel(on: false, realCueLink: true)
        speech.holds = true
        model.send(.stop)
        XCTAssertFalse(speech.speaking.isEmpty, "the stop's sentence is being said")
        XCTAssertTrue(model.voiceCheck.cueAudioPlaying(), "the cues say audio plays")
        model.voiceCheck.setOn(true, save: false)
        XCTAssertTrue(category.asked.isEmpty, "the change waits for the cue")
        runLater()
        XCTAssertTrue(category.asked.isEmpty, "still waiting while the cue plays")
        XCTAssertFalse(model.voiceCheck.audioReady)
        speech.finish()
        XCTAssertFalse(model.voiceCheck.cueAudioPlaying(), "the cue ended")
        runLater()
        XCTAssertEqual(category.asked, [true], "made once the cue ended")
        XCTAssertEqual(model.voiceCheck.recordingCategory, true)
        XCTAssertTrue(model.voiceCheck.audioReady)
    }

    /// Over a whole check on a live link, the app sends the server nothing that moves anything: every message that
    /// goes out is telemetry.
    func testTheLinkCarriesNoMotionCommandDuringAWholeCheck() {
        let wire = VoiceCheckWire()
        let model = makeModel(on: true, wire: wire)
        let before = wire.sent.count
        var tries = 0
        while let prompt = model.voiceCheck.check.prompt {
            say(model, [prompt.meant.canonicalPhrase], final: prompt.meant.canonicalPhrase)
            tries += 1
            XCTAssertLessThanOrEqual(tries, 84)
        }
        XCTAssertEqual(model.voiceCheck.check.tries.count, 84, "the whole check ran")
        let during = wire.sent.dropFirst(before)
        let types = Set(during.compactMap { $0["type"] as? String })
        XCTAssertTrue(types.isSubset(of: ["telemetry"]), "only telemetry goes out: \(types)")
        let kinds = during.compactMap { ($0["payload"] as? [String: Any])?["kind"] as? String }
        XCTAssertEqual(kinds.filter { $0 == "voice_check_try" }.count, 84, "each try as telemetry: \(Set(kinds))")
        XCTAssertFalse(model.session.state.armMoving)
    }

    func testANotUnderstoodTryAndTheSummaryNumbersInTheRecordAndTelemetry() {
        var sent: [[String: Any]] = []
        let timing = ExperimentTiming()
        let model = makeModel(on: true, timing: timing)
        timing.send = { type, payload in if type == "telemetry" { sent.append(payload) } }
        timing.receive(
            type: "welcome", payload: ["telemetry_version": 1, "server_clock_id": "s", "connection_id": "c"],
            localMonotonicNs: 1)
        let first = model.voiceCheck.check.prompt!.meant
        say(model, [], final: VoiceCommand.canonical.first { $0 != first }!.canonicalPhrase)
        model.voiceCheck.redoLast()
        while let prompt = model.voiceCheck.check.prompt {
            switch (prompt.round, prompt.index) {
            case (.read, 0):
                model.voiceCheck.tap()
                ears.send(.ended(.noSpeech))
            case (.read, 1):
                say(model, [], final: "網上一點")
            case (.ownWords, 0):
                say(model, ["再半"], final: "再半公分", latency: 0.5)
            default:
                say(model, [prompt.meant.canonicalPhrase], final: prompt.meant.canonicalPhrase, latency: 0.4)
            }
        }
        let tries = sent.filter { $0["kind"] as? String == "voice_check_try" }
            .compactMap { $0["details"] as? [String: Any] }
        XCTAssertEqual(tries.count, 85, "every try, the redone one too")
        let missed = tries.first { $0["heard"] as? String == "網上一點" }
        XCTAssertEqual(missed?["outcome"] as? String, "not_understood")
        XCTAssertEqual(missed?["parsed"] as? String, "none")
        XCTAssertTrue(missed?["latency_ms"] is NSNull, "no partial before the final: null")
        XCTAssertEqual(missed?["reached_limit"] as? Bool, false)
        let silent = tries.first { $0["outcome"] as? String == "nothing_heard" }
        XCTAssertTrue(silent?["latency_ms"] is NSNull)
        let summary = events.last { $0.0 == "summary" }?.1 ?? [:]
        let numbers: [String: Int] = [
            "read_right": 61, "read_wrong_command": 0, "read_not_understood": 1, "read_nothing_heard": 1,
            "read_listening_failed": 0, "own_right": 20, "own_wrong_command": 0, "own_not_understood": 1,
            "own_nothing_heard": 0, "own_listening_failed": 0,
            "median_latency_ms": 400, "worst_latency_ms": 400, "reached_limit": 0, "end_wait_ms": 500,
            "redone_wrong_command": 1, "not_started": 0,
        ]
        for (key, value) in numbers { XCTAssertEqual(summary[key] as? Int, value, key) }
        XCTAssertEqual(summary["own_missed_heard"] as? [String], ["再半公分"])
        XCTAssertEqual(summary["gate_passed"] as? Bool, true)
    }

    /// The telemetry envelopes that reach the link carry each try, each redo with the try it took back, each restart
    /// with what it dropped, and the summary with every count, the gate, the end wait and the redone wrong commands.
    func testRedoRestartAndTheSummaryReachTheLinkAsTelemetry() {
        let wire = VoiceCheckWire()
        let model = makeModel(on: true, wire: wire)
        let before = wire.sent.count
        say(model, [], final: "聽不懂")
        say(model, [], final: "還是聽不懂")
        model.voiceCheck.restart()
        let first = model.voiceCheck.check.prompt!.meant
        say(model, [], final: VoiceCommand.canonical.first { $0 != first }!.canonicalPhrase)
        model.voiceCheck.redoLast()
        while let prompt = model.voiceCheck.check.prompt {
            if prompt.round == .ownWords, prompt.index == 0 {
                say(model, [], final: "合起來")
            } else if prompt.round == .read, prompt.index == 5 {
                model.voiceCheck.tap()
                ears.send(.ended(.noSpeech))
            } else {
                say(model, [prompt.meant.canonicalPhrase], final: prompt.meant.canonicalPhrase, latency: 0.3)
            }
        }
        let envelopes = wire.sent.dropFirst(before).filter { $0["type"] as? String == "telemetry" }
            .compactMap { $0["payload"] as? [String: Any] }
        func details(_ kind: String) -> [[String: Any]] {
            envelopes.filter { $0["kind"] as? String == kind }.compactMap { $0["details"] as? [String: Any] }
        }
        XCTAssertEqual(details("voice_check_try").count, 2 + 1 + 84, "every try, those before the restart too")
        let restart = details("voice_check_restart")
        XCTAssertEqual(restart.count, 1)
        XCTAssertEqual(restart.first?["tries_dropped"] as? Int, 2)
        XCTAssertEqual(restart.first?["redone_dropped"] as? Int, 0)
        XCTAssertEqual(restart.first?["index"] as? Int, 3, "where the check was")
        let redo = details("voice_check_redo")
        XCTAssertEqual(redo.count, 1)
        XCTAssertEqual(redo.first?["redone"] as? Bool, true)
        XCTAssertEqual(redo.first?["outcome"] as? String, "wrong_command")
        XCTAssertEqual(redo.first?["meant"] as? String, first.code)
        let summaries = details("voice_check_summary")
        XCTAssertEqual(summaries.count, 1)
        let summary = summaries.first ?? [:]
        let numbers: [String: Int] = [
            "read_right": 62, "read_wrong_command": 0, "read_not_understood": 0, "read_nothing_heard": 1,
            "read_listening_failed": 0, "own_right": 20, "own_wrong_command": 0, "own_not_understood": 1,
            "own_nothing_heard": 0, "own_listening_failed": 0, "median_latency_ms": 300, "worst_latency_ms": 300,
            "reached_limit": 0, "end_wait_ms": 500, "redone_wrong_command": 1, "not_started": 0,
        ]
        for (key, value) in numbers { XCTAssertEqual(summary[key] as? Int, value, key) }
        XCTAssertEqual(summary["own_missed_heard"] as? [String], ["合起來"])
        XCTAssertEqual(summary["gate_passed"] as? Bool, true)
        let kinds = Set(envelopes.compactMap { $0["kind"] as? String }.filter { $0.hasPrefix("voice_check") })
        XCTAssertEqual(kinds, ["voice_check_try", "voice_check_redo", "voice_check_restart", "voice_check_summary"])
    }

    func testTheStoredSwitchSurvivesARelaunch() {
        let key = VoiceCheckModel.key
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        let first = AppModel(
            start: .p4, speech: NoSpeech(), liveLink: false, voiceCheckRecognizer: VoiceCheckEars(),
            voiceCheckAccess: VoiceCheckGate(now: .ready), sessionRecord: SessionRecord(url: nil))
        XCTAssertFalse(first.voiceCheckOn)
        first.voiceCheckOn = true
        let relaunched = AppModel(
            start: .p4, speech: NoSpeech(), liveLink: false, voiceCheckRecognizer: VoiceCheckEars(),
            voiceCheckAccess: VoiceCheckGate(now: .ready), sessionRecord: SessionRecord(url: nil))
        XCTAssertTrue(relaunched.voiceCheckOn, "kept across launches")
        XCTAssertTrue(relaunched.voiceCheck.showsMic)
        relaunched.voiceCheckOn = false
        let again = AppModel(
            start: .p4, speech: NoSpeech(), liveLink: false, voiceCheckRecognizer: VoiceCheckEars(),
            voiceCheckAccess: VoiceCheckGate(now: .ready), sessionRecord: SessionRecord(url: nil))
        XCTAssertFalse(again.voiceCheckOn)
    }
}
