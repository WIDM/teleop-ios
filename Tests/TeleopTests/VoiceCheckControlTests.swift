import AVFoundation
import Speech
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

/// The launch's choice of category for the voice check: counts the asks for recording and answers at once, or, with
/// `answersLate`, keeps the answer until the test gives it (`answer`).
private final class VoiceCheckCategory: VoiceCheckAudioSession {
    var asked = 0
    /// What the launch answers: whether recording was set.
    var sets = true
    var answersLate = false
    private var pending: ((Bool) -> Void)?
    func recordAtLaunch(_ answer: @escaping (Bool) -> Void) {
        asked += 1
        if answersLate { pending = answer } else { answer(sets) }
    }
    /// The late answer: whether recording was set.
    func answer(_ set: Bool) {
        pending?(set)
        pending = nil
    }
}

/// The audio session as `CueAudioSession` sets it, scripted: keeps each call, with playback's options, and can fail the
/// recording category's `setCategory` or its `setActive`, as during a call. Used on the session's queue; read on the
/// main queue after `CueAudioSession.afterPendingChanges`.
private final class ScriptedAudioSession: CueSessionSetting {
    enum Failure { case category, active }
    var calls: [String] = []
    var fails: Failure?
    private var recording = false
    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws {
        calls.append(category == .playAndRecord ? "record" : category == .playback ? "playback" : category.rawValue)
        if category == .playback { XCTAssertEqual(options, [.mixWithOthers], "playback as on main") }
        recording = category == .playAndRecord
        if recording, fails == .category { throw NSError(domain: "test", code: 1) }
    }
    func setActive(_ active: Bool) throws {
        calls.append("active")
        if recording, fails == .active { throw NSError(domain: "test", code: 2) }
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
/// partial text to the final result; the repeat-back is said, nothing moves, and the audio session's category is
/// chosen once, at launch, from the stored switch, so a listen changes no category; each try is recorded and sent as
/// telemetry.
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

    /// Waits until every call asked of the audio session so far has been made and answered.
    private func settled() {
        let done = expectation(description: "the session's calls are made")
        CueAudioSession.afterPendingChanges { done.fulfill() }
        wait(for: [done], timeout: 10)
    }

    /// Launches as the app does: the model first, then the device's sound and speech players, made by the model
    /// itself, whose first `activate` sets the session, here `session` (nil: the device's own). Repeat-backs are said
    /// on a stand-in, so a whole check need not wait for each. The caller puts the device's session back
    /// (`CueAudioSession.useForTests(nil)`). `recognizer` nil: one the test speaks for (`ears`).
    private func launch(
        on: Bool, readiness: VoiceCheckReadiness?, session: ScriptedAudioSession?,
        recognizer: AxisSpeechRecognizing? = nil
    ) -> AppModel {
        CueAudioSession.useForTests(session)
        ears = VoiceCheckEars()
        gate = VoiceCheckGate(now: readiness, answer: readiness ?? .refused)
        repeatBack = SpySpeech()
        let model = AppModel(
            start: .p4, haptics: NoHaptics(), repeatBackSpeech: { [unowned self] in repeatBack }, playsCues: true,
            pose: { TestPose.portrait }, liveLink: false, voiceCheckRecognizer: recognizer ?? ears,
            voiceCheckAccess: gate,
            voiceCheckAudio: CueAudioCategory(), voiceCheckOn: on, sessionRecord: SessionRecord(url: nil))
        settled()
        return model
    }

    /// Launch, in the order the app makes things, with the switch stored on and the phone refused, undecided or ready:
    /// the session gets the recording category and active, or, after a failure of either, playback and active in the
    /// same block, and the check learns recording is not available. Stored off: main's two calls. Never no call.
    func testTheLaunchSetsRecordingOrPlaybackWhateverTheReadiness() {
        defer { CueAudioSession.useForTests(nil) }
        let expected: [(ScriptedAudioSession.Failure?, [String], Bool)] = [
            (nil, ["record", "active"], true),
            (.category, ["record", "playback", "active"], false),
            (.active, ["record", "active", "playback", "active"], false),
        ]
        for readiness in [VoiceCheckReadiness.refused, nil, .ready] {
            for (failure, calls, recording) in expected {
                let what = "\(readiness?.rawValue ?? "undecided"), \(failure.map { "\($0)" } ?? "no failure")"
                let session = ScriptedAudioSession()
                session.fails = failure
                let model = launch(on: true, readiness: readiness, session: session)
                XCTAssertEqual(session.calls, calls, what)
                XCTAssertEqual(model.voiceCheck.recordingAtLaunch, recording, what)
                XCTAssertEqual(model.voiceCheck.reopen, recording ? nil : .microphoneUnavailable, what)
                if !recording { XCTAssertFalse(model.voiceCheck.showsMic, what) }
            }
        }
        let session = ScriptedAudioSession()
        let off = launch(on: false, readiness: .ready, session: session)
        XCTAssertEqual(session.calls, ["playback", "active"], "stored off: main's calls")
        XCTAssertNil(off.voiceCheck.recordingAtLaunch)
    }

    /// On the device's own audio session: stored on, the launch leaves it recording with the speaker as default
    /// output; stored off, on playback mixed with others, exactly as main sets it. Off goes last, so the session is
    /// left as main leaves it.
    func testTheDeviceSessionIsRecordingWhenStoredOnAndMainsPlaybackWhenOff() {
        defer { CueAudioSession.useForTests(nil) }
        let device = AVAudioSession.sharedInstance()
        let on = launch(on: true, readiness: .ready, session: nil)
        XCTAssertEqual(on.voiceCheck.recordingAtLaunch, true)
        XCTAssertEqual(device.category, .playAndRecord)
        XCTAssertTrue(device.categoryOptions.contains(.defaultToSpeaker))
        XCTAssertTrue(on.voiceCheck.showsMic)
        let off = launch(on: false, readiness: .ready, session: nil)
        XCTAssertNil(off.voiceCheck.recordingAtLaunch)
        XCTAssertEqual(device.category, .playback)
        XCTAssertEqual(device.categoryOptions, [.mixWithOthers])
        XCTAssertEqual(device.mode, .default)
    }

    /// After the launch nothing reaches the session: not a whole check, the switch turned off and on, a cue during a
    /// listen, nor going to the background and back.
    func testAfterTheLaunchNoCategoryCallReachesTheSession() {
        defer { CueAudioSession.useForTests(nil) }
        let session = ScriptedAudioSession()
        let model = launch(on: true, readiness: .ready, session: session)
        XCTAssertEqual(session.calls, ["record", "active"])
        waitUntil("the app is quiet") { model.voiceCheck.mayListen() }
        for _ in 0..<84 {
            guard let prompt = model.voiceCheck.check.prompt else { break }
            say(model, [prompt.meant.canonicalPhrase], final: prompt.meant.canonicalPhrase)
        }
        XCTAssertTrue(model.voiceCheck.check.finished, "the whole check ran")
        XCTAssertEqual(repeatBack.spoken.count, 84, "each try said back")
        model.voiceCheck.setOn(false, save: false)
        model.voiceCheck.setOn(true, save: false)
        model.voiceCheck.restart()
        model.voiceCheck.tap()
        XCTAssertTrue(model.voiceCheck.listening)
        model.send(.stop)
        XCTAssertFalse(model.voiceCheck.listening, "the cue ended the listen")
        model.activeChanged(false)
        model.activeChanged(true)
        settled()
        XCTAssertEqual(session.calls, ["record", "active"], "only the launch's calls")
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

    /// A whole listen (start, a phrase, the end) through the recogniser the app makes for the check
    /// (`AppModel.voiceCheckRecognizer`), with only the system's steps stood in for: no call reaches the session, no
    /// category, no `prepareRecording`, no `reactivate`. The same stand-in sees those calls: the hidden axis control's
    /// recogniser, which prepares audio, makes the recording category's two, and an interruption's end makes the
    /// session active again.
    func testAListenThroughTheAppsRecogniserMakesNoCallOnTheSession() {
        defer { CueAudioSession.useForTests(nil) }
        let session = ScriptedAudioSession()
        var asked: [String] = []
        var send: ((AxisSpeechEvent) -> Void)?
        let system = AxisSpeechSystem(
            recognizer: { SFSpeechRecognizer(locale: Locale(identifier: $0)) },
            authorize: { done in
                asked.append("speech")
                done(true)
            },
            recordPermission: { done in
                asked.append("microphone")
                done(true)
            },
            takeAudio: { events in
                send = events
                events(.listening)
            })
        let model = launch(
            on: true, readiness: .ready, session: session, recognizer: AppModel.voiceCheckRecognizer(system: system))
        XCTAssertEqual(session.calls, ["record", "active"], "the launch")
        waitUntil("the app is quiet") { model.voiceCheck.mayListen() }
        let meant = model.voiceCheck.check.prompt!.meant
        model.voiceCheck.tap()
        waitUntil("the audio is taken") { send != nil }
        XCTAssertEqual(asked, ["speech", "microphone"])
        XCTAssertTrue(model.voiceCheck.listening)
        send?(.transcript(meant.canonicalPhrase, final: false, capturedAt: 0))
        send?(.transcript(meant.canonicalPhrase, final: true, capturedAt: 0))
        send?(.ended(.finalResult))
        XCTAssertFalse(model.voiceCheck.listening)
        XCTAssertEqual(model.voiceCheck.check.tries.map(\.outcome), [.right])
        XCTAssertEqual(repeatBack.spoken, [VoiceCheckWords.repeatBack(meant, voice: TestProfiles.so101.voice)])
        settled()
        XCTAssertEqual(session.calls, ["record", "active"], "the listen made no call on the session")

        send = nil
        let axis = AxisSpeechRecognizer(system: system)
        axis.start(epoch: 1, language: "zh-TW")
        waitUntil("the axis control's audio is taken") { send != nil }
        axis.stop()
        settled()
        XCTAssertEqual(
            session.calls, ["record", "active", "record", "active"], "prepareRecording reaches the stand-in")
        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue])
        settled()
        // One per speech player alive, the launched model's at least.
        let reactivated = session.calls.dropFirst(4)
        XCTAssertFalse(reactivated.isEmpty, "reactivate reaches the stand-in")
        XCTAssertEqual(Set(reactivated), ["active"])
        withExtendedLifetime(model) {}
    }

    /// Turned on after the launch: no mic, and the row says to close the app and open it again; a tap listens to
    /// nothing. Stored on and turned off: the mic goes at once and a listen ends uncounted; on again in the same run,
    /// the session the launch set is still there, so the mic comes back. Recording not set at launch: no mic, and the
    /// row says why, under the readiness line when that is not ready.
    func testTheMicNeedsTheSwitchOnAtLaunchAndGoesAtOnceWhenTurnedOff() {
        let later = makeModel(on: false, readiness: .ready)
        later.voiceCheck.setOn(true, save: false)
        XCTAssertEqual(later.voiceCheck.readiness, .ready)
        XCTAssertFalse(later.voiceCheck.showsMic)
        XCTAssertEqual(later.voiceCheck.reopen, .turnedOnAfterOpening)
        XCTAssertEqual(
            VoiceCheckWords.status(on: true, readiness: .ready, reopen: later.voiceCheck.reopen),
            L10n.string("voice_check.status.reopen_turned_on"))
        later.voiceCheck.tap()
        XCTAssertTrue(ears.starts.isEmpty)

        let stored = makeModel(on: true)
        XCTAssertTrue(stored.voiceCheck.showsMic)
        stored.voiceCheck.tap()
        XCTAssertTrue(stored.voiceCheck.listening)
        stored.voiceCheck.setOn(false, save: false)
        XCTAssertFalse(stored.voiceCheck.showsMic, "hidden at once")
        XCTAssertFalse(stored.voiceCheck.listening)
        XCTAssertTrue(stored.voiceCheck.check.tries.isEmpty, "uncounted")
        XCTAssertNil(stored.voiceCheck.reopen)
        stored.voiceCheck.setOn(true, save: false)
        XCTAssertTrue(stored.voiceCheck.showsMic, "the launch's recording category is still set")

        let busy = VoiceCheckCategory()
        busy.sets = false
        let busyEars = VoiceCheckEars()
        let failed = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(), liveLink: false,
            voiceCheckRecognizer: busyEars, voiceCheckAccess: VoiceCheckGate(now: .ready), voiceCheckAudio: busy,
            voiceCheckOn: true, sessionRecord: SessionRecord(url: nil))
        XCTAssertEqual(busy.asked, 1)
        XCTAssertFalse(failed.voiceCheck.showsMic)
        XCTAssertEqual(failed.voiceCheck.reopen, .microphoneUnavailable)
        XCTAssertEqual(
            VoiceCheckWords.status(on: true, readiness: .ready, reopen: .microphoneUnavailable),
            L10n.string("voice_check.status.reopen_microphone"))
        XCTAssertEqual(
            VoiceCheckWords.status(on: true, readiness: .refused, reopen: .microphoneUnavailable),
            L10n.string("voice_check.status.refused") + "\n" + L10n.string("voice_check.status.reopen_microphone"))
        failed.voiceCheck.tap()
        XCTAssertTrue(busyEars.starts.isEmpty)
    }

    /// The launch's answer still pending, with the phone ready: no mic, and a tap listens to nothing. Then "recording
    /// set" shows the mic and a tap listens; "not set" shows the line about the microphone at launch. Turned off while
    /// pending, the check stays off after the answer arrives.
    func testNothingListensWhileTheLaunchAnswerIsPending() {
        func launch() -> (AppModel, VoiceCheckCategory, VoiceCheckEars) {
            let late = VoiceCheckCategory()
            late.answersLate = true
            let ears = VoiceCheckEars()
            let model = AppModel(
                start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
                repeatBackSpeech: { SpySpeech() }, pose: { TestPose.portrait }, liveLink: false,
                voiceCheckRecognizer: ears, voiceCheckAccess: VoiceCheckGate(now: .ready), voiceCheckAudio: late,
                voiceCheckOn: true, sessionRecord: SessionRecord(url: nil))
            XCTAssertEqual(model.voiceCheck.readiness, .ready)
            XCTAssertNil(model.voiceCheck.recordingAtLaunch, "the answer has not come")
            XCTAssertFalse(model.voiceCheck.showsMic, "no mic before the answer")
            XCTAssertNil(model.voiceCheck.reopen)
            model.voiceCheck.tap()
            XCTAssertTrue(ears.starts.isEmpty, "a tap before the answer listens to nothing")
            XCTAssertFalse(model.voiceCheck.listening)
            return (model, late, ears)
        }

        let (set, setAnswer, setEars) = launch()
        setAnswer.answer(true)
        XCTAssertEqual(set.voiceCheck.recordingAtLaunch, true)
        XCTAssertTrue(set.voiceCheck.showsMic, "recording set: the mic shows")
        set.voiceCheck.tap()
        XCTAssertEqual(setEars.starts.count, 1)
        XCTAssertTrue(set.voiceCheck.listening)

        let (notSet, notSetAnswer, notSetEars) = launch()
        notSetAnswer.answer(false)
        XCTAssertEqual(notSet.voiceCheck.recordingAtLaunch, false)
        XCTAssertFalse(notSet.voiceCheck.showsMic)
        XCTAssertEqual(notSet.voiceCheck.reopen, .microphoneUnavailable)
        XCTAssertEqual(
            VoiceCheckWords.status(on: true, readiness: .ready, reopen: notSet.voiceCheck.reopen),
            L10n.string("voice_check.status.reopen_microphone"))
        notSet.voiceCheck.tap()
        XCTAssertTrue(notSetEars.starts.isEmpty)

        let (off, offAnswer, offEars) = launch()
        off.voiceCheck.setOn(false, save: false)
        offAnswer.answer(true)
        XCTAssertFalse(off.voiceCheck.on, "still off after the answer")
        XCTAssertFalse(off.voiceCheck.showsMic)
        XCTAssertNil(off.voiceCheck.reopen)
        XCTAssertEqual(
            VoiceCheckWords.status(on: false, readiness: off.voiceCheck.readiness, reopen: off.voiceCheck.reopen),
            L10n.string("voice_check.status.off"))
        off.voiceCheck.tap()
        XCTAssertTrue(offEars.starts.isEmpty)
    }

    private func makeModel(
        on: Bool, readiness: VoiceCheckReadiness? = .ready, answer: VoiceCheckReadiness = .ready,
        timing: ExperimentTiming? = nil, record: SessionRecord = SessionRecord(url: nil), wire: VoiceCheckWire? = nil,
        queueSpeech: Bool = false
    ) -> AppModel {
        ears = VoiceCheckEars()
        gate = VoiceCheckGate(now: readiness, answer: answer)
        speech = SpySpeech()
        repeatBack = SpySpeech()
        queued = QueuedSpeech()
        repeatBackMade = 0
        category = VoiceCheckCategory()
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

    /// The owner's words in Chinese name each thing one way: a wrong command is 聽成別的指令 everywhere (never 聽錯), and
    /// running to the limit is 聽滿, on the result line as on the summary.
    func testTheChineseWordsNameAWrongCommandAndTheLimitOneWay() {
        L10n.language = .zhHant
        let summary = VoiceCheck(voice: TestProfiles.so101.voice).summary
        var one = VoiceCheck(voice: TestProfiles.so101.voice)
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

    /// Stored on at launch and undecided: the permissions are asked for, and the mic shows once they are allowed.
    func testOnAtLaunchAsksForUndecidedPermissionsAndShowsTheMicWhenReady() {
        let model = makeModel(on: true, readiness: nil, answer: .ready)
        XCTAssertEqual(gate.asked, 1)
        XCTAssertEqual(model.voiceCheck.readiness, .ready)
        XCTAssertTrue(model.voiceCheck.showsMic)
        XCTAssertNil(model.voiceCheck.reopen)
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
        XCTAssertEqual(repeatBack.spoken, [VoiceCheckWords.repeatBack(meant, voice: TestProfiles.so101.voice)])
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertNil(model.session.state.gripperMoving)
        XCTAssertFalse(model.session.state.wristMoving)
    }

    /// The distances of "a little" and "a little more" are the arm's: bench arm B's 1.5 cm and 1 cm; with no `voice`
    /// section the sentence is the phrase's meaning, with no number.
    func testTheRepeatBackSaysTheProfilesNumbers() {
        let bench = TestProfiles.benchB.voice
        XCTAssertEqual(VoiceCheckWords.repeatBack(.move(.forward, .little), voice: bench), "Forward 1.5 cm.")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.again, voice: bench), "Again 1 cm.")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.move(.left, .centimetres(2)), voice: bench), "Left 2 cm.")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.move(.forward, .little), voice: nil), "forward, a little")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.again, voice: nil), "a little more, the same way")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.move(.left, .centimetres(2)), voice: nil), "Left 2 cm.")
        L10n.language = .zhHant
        XCTAssertEqual(VoiceCheckWords.repeatBack(.move(.forward, .little), voice: bench), "前進 1.5 公分。")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.again, voice: bench), "再 1 公分。")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.move(.forward, .little), voice: nil), "往前，一點")
    }

    func testTheRepeatBackSaysTheNumbers() {
        XCTAssertEqual(
            VoiceCheckWords.repeatBack(.move(.forward, .little), voice: TestProfiles.so101.voice), "Forward 1 cm.")
        XCTAssertEqual(
            VoiceCheckWords.repeatBack(.move(.left, .centimetres(2)), voice: TestProfiles.so101.voice), "Left 2 cm.")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.again, voice: TestProfiles.so101.voice), "Again 0.5 cm.")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.gripper(.close), voice: TestProfiles.so101.voice), "Close.")
        L10n.language = .zhHant
        XCTAssertEqual(
            VoiceCheckWords.repeatBack(.move(.forward, .little), voice: TestProfiles.so101.voice), "前進 1 公分。")
        XCTAssertEqual(
            VoiceCheckWords.repeatBack(.move(.down, .centimetres(3)), voice: TestProfiles.so101.voice), "往下 3 公分。")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.again, voice: TestProfiles.so101.voice), "再 0.5 公分。")
        XCTAssertEqual(VoiceCheckWords.repeatBack(.gripper(.open), voice: TestProfiles.so101.voice), "張開。")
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
        XCTAssertEqual(
            repeatBack.spoken, [VoiceCheckWords.repeatBack(other, voice: TestProfiles.so101.voice)],
            "nothing is said for no command")
        let summary = model.voiceCheck.check.summary
        XCTAssertEqual(summary.read.wrongCommand, 1)
        XCTAssertEqual(summary.read.notUnderstood, 1)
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

    func testACueThatStartsWhileListeningEndsTheListenUncounted() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        XCTAssertTrue(model.voiceCheck.listening)
        model.send(.stop)
        XCTAssertFalse(model.voiceCheck.listening)
        XCTAssertNil(ears.listening, "the recogniser was stopped")
        XCTAssertEqual(model.voiceCheck.notice, .stopped)
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty)
        ears.hear("前進一點", final: true)
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty, "a late result of that listen is not counted")
    }

    func testTheRepeatBackIsSaidAtOnce() {
        let model = makeModel(on: true)
        let meant = model.voiceCheck.check.prompt!.meant
        say(model, [meant.canonicalPhrase], final: meant.canonicalPhrase)
        XCTAssertEqual(repeatBack.spoken, [VoiceCheckWords.repeatBack(meant, voice: TestProfiles.so101.voice)])
    }

    func testAVolumeKeyEndsTheListenAndStillReachesTheInputRules() {
        let model = makeModel(on: true)
        model.voiceCheck.tap()
        model.keyEvent(.upper, down: true)
        XCTAssertFalse(model.voiceCheck.listening)
        XCTAssertEqual(model.voiceCheck.notice, .stopped)
        XCTAssertTrue(model.voiceCheck.check.tries.isEmpty)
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
            XCTAssertEqual(
                queued.waiting.map(\.text), [VoiceCheckWords.repeatBack(meant, voice: TestProfiles.so101.voice)],
                "\(what): handed over")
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

    /// The device's own speech player: for an utterance stopped after it was handed over and before it started, the
    /// player never reports a start and does report an end, and the utterance does not hold back one handed over
    /// later. The stopped one is a count to 120, far longer to say than the 20 s this test allows (the count was not
    /// timed; a cue sentence takes as long on the CI runner as locally), and the synthesiser says its utterances in
    /// order: were the stopped one left to be said, the later one could not start in time. (Handed over in the same
    /// turn of the main queue as the stop, the later one is cut by the synthesiser too, so it waits for the stopped
    /// one's end to be reported, or 5 s.) An utterance that starts and is cut at once by the guard in `didStart` is not seen
    /// here: the player hides that start. Which name the end is reported under is not asserted, since systems differ:
    /// the iOS 27.2 simulator reports it cut, the iOS 26.2 simulator of the CI runner reported it finished, 83 ms and
    /// 241 ms into the test in two runs. The test prints the player's reports with their times, so a run's log shows
    /// what the system did.
    func testTheRealSpeechPlayerNeverStartsAnUtteranceStoppedBeforeItStarted() {
        let player = SpeechPlayer()
        let stoppedStarted = expectation(description: "the stopped utterance starts")
        stoppedStarted.isInverted = true
        let stoppedEnded = XCTestExpectation(description: "the stopped utterance's end is reported")
        let laterStarted = expectation(description: "the later utterance starts")
        let began = Date()
        let note = { (what: String) in
            print("speech player test: \(what) at \(Int(Date().timeIntervalSince(began) * 1000)) ms")
        }
        player.onStarted = { id in
            note("started id=\(id)")
            if id == -7 { stoppedStarted.fulfill() }
            if id == -8 { laterStarted.fulfill() }
        }
        player.onEnded = { id, cut in
            note("ended id=\(id) cut=\(cut)")
            if id == -7 { stoppedEnded.fulfill() }
        }
        let count = (1...120).map(String.init).joined(separator: "，")
        player.speak(count, language: "zh-TW", interrupt: false, id: -7)
        player.stop(id: -7)
        let reported = XCTWaiter.wait(for: [stoppedEnded], timeout: 5)
        note("the end was \(reported == .completed ? "reported" : "not reported"); the later utterance is handed over")
        XCTAssertEqual(reported, .completed, "the stopped utterance's end is reported, as cut or as finished")
        player.speak("後退 1 公分。", language: "zh-TW", interrupt: false, id: -8)
        wait(for: [laterStarted], timeout: 15)
        wait(for: [stoppedStarted], timeout: 0.5)
        player.stop(id: -8)
    }

    /// The repeat-back is said on its own player: a cue cuts it off there, and the cue's sentence goes on, on the cues'.
    func testACueCutsOffARepeatBackBeingSaid() {
        let model = makeModel(on: true)
        speech.holds = true
        repeatBack.holds = true
        let meant = model.voiceCheck.check.prompt!.meant
        say(model, [meant.canonicalPhrase], final: meant.canonicalPhrase)
        XCTAssertEqual(repeatBack.spoken, [VoiceCheckWords.repeatBack(meant, voice: TestProfiles.so101.voice)])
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
            VoiceCheckWords.notice(model.voiceCheck.notice!), "Listening could not start (audio); not a try.")
        XCTAssertEqual(
            VoiceCheckWords.notice(.couldNotStart("unavailable")),
            "Listening could not start (unavailable); not a try. Check that Siri and Dictation are on.",
            "Siri and Dictation only when the recogniser is not available")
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
                XCTAssertEqual(
                    repeatBack.spoken.last, VoiceCheckWords.repeatBack(prompt.meant, voice: TestProfiles.so101.voice),
                    "the same sentence")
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
                "Latency: median 300 ms, worst 300 ms (incl. 500 ms wait at phrase end); 0 hit 6 s",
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
