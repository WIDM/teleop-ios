import AVFoundation
import TeleopCore
import XCTest
@testable import Teleop

/// Runs a session's delayed looks by hand, on the test's clock: each is due its delay after it was scheduled.
final class ManualLater {
    private struct Item {
        let id: Int
        let dueMs: Int
        let work: () -> Void
    }
    private var items: [Item] = []
    private var nextID = 0
    var now: () -> Int = { 0 }
    /// Every delay asked for, in seconds, in order.
    private(set) var delays: [TimeInterval] = []
    var pending: Int { items.count }

    func schedule(_ seconds: TimeInterval, _ work: @escaping () -> Void) -> () -> Void {
        nextID += 1
        let id = nextID
        delays.append(seconds)
        items.append(Item(id: id, dueMs: now() + Int((seconds * 1000).rounded()), work: work))
        return { [weak self] in self?.items.removeAll { $0.id == id } }
    }

    /// Runs every look due by now, the earliest first, also one a look schedules that is already due.
    func runDue() {
        while let index = items.indices.filter({ items[$0].dueMs <= now() }).min(by: {
            items[$0].dueMs < items[$1].dueMs
        }) {
            items.remove(at: index).work()
        }
    }
}

/// Continuous listening (design for 1.9.0, sections 1 to 4): one press starts a session that listens again by itself,
/// pauses and resumes, ends for its reasons, and records what it did. Practice, on the test's clock, with a recogniser
/// the test speaks for, the session's looks run by hand, and speech that starts nothing until told.
final class VoiceContinuousTests: XCTestCase {
    private var savedLanguage = L10n.language
    private var model: AppModel!
    private var ears: VoiceCheckEars!
    private var sentences: QueuedSpeech!
    private var cueSpeech: SpySpeech!
    private var felt: SpyHaptics!
    private var later: ManualLater!
    private var clock = 10_000
    private var listens: [(kind: String, details: [String: Any])] = []
    private var sessions: [(kind: String, details: [String: Any])] = []
    private var telemetry: [String] = []
    private var door: [(kind: String, details: [String: Any])] = []
    private let layout = SurfaceLayout(
        width: 375, height: 667, safeTop: 20, safeBottom: 0, constants: TestProfiles.so101.inputConstants)

    override func setUp() {
        super.setUp()
        savedLanguage = L10n.language
        L10n.language = .zhHant
        UserDefaults.standard.set(false, forKey: AppModel.taskAidKey)
    }

    override func tearDown() {
        model = nil
        L10n.language = savedLanguage
        UserDefaults.standard.removeObject(forKey: AppModel.taskAidKey)
        UserDefaults.standard.removeObject(forKey: AppModel.controlModeKey)
        super.tearDown()
    }

    // MARK: Test ground (item 0)

    private func bringUp(continuous: Bool = true, record: SessionRecord = SessionRecord(url: nil)) {
        ears = VoiceCheckEars()
        sentences = QueuedSpeech()
        cueSpeech = SpySpeech()
        cueSpeech.holds = true
        felt = SpyHaptics()
        later = ManualLater()
        later.now = { [unowned self] in clock }
        clock = 10_000
        listens = []
        sessions = []
        telemetry = []
        door = []
        model = AppModel(
            start: .p4, haptics: felt, sounds: SpySounds(), speech: cueSpeech,
            repeatBackSpeech: { [unowned self] in sentences }, pose: { TestPose.portrait }, liveLink: false,
            nowMs: { [unowned self] in clock }, inputClock: { [unowned self] in Double(clock) / 1000 },
            voiceCheckRecognizer: ears, voiceCheckAccess: VoiceCheckGate(now: .ready),
            voiceCheckAudio: VoiceCheckCategory(), voiceCheckOn: false, voiceControlOn: true,
            voiceContinuous: continuous, voiceLater: { [unowned self] in later.schedule($0, $1) }, sessionRecord: record
        )
        model.onVoiceListenEvent = { [unowned self] in listens.append(($0, $1)) }
        model.onVoiceListenTelemetry = { [unowned self] kind, _ in telemetry.append(kind) }
        model.onVoiceSessionEvent = { [unowned self] in sessions.append(($0, $1)) }
        model.onSpokenEvent = { [unowned self] in door.append(($0, $1)) }
        model.controlMode = .screenTurns
        model.surfaceChanged(width: 375, height: 667, safeTop: 20, safeBottom: 0)
        model.send(.connect)
        waitUntil("the app is quiet") { self.model.voiceListenAllowed }
    }

    private func waitUntil(_ what: String, _ done: @escaping () -> Bool) {
        let reached = expectation(description: what)
        func look() {
            if done() { return reached.fulfill() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: look)
        }
        look()
        wait(for: [reached], timeout: 30)
    }

    private func press() {
        model.voiceControlDown()
        model.voiceControlLift()
    }

    /// `ms` of the app's life: the controller's 30 Hz tick (the refresh, the first look) and the looks that are due.
    private func run(ms: Int, step: Int = 33) {
        let end = clock + ms
        while clock < end {
            clock += step
            model.controller.tick()
            later.runDue()
        }
    }

    /// Lets the cue player's own 50 ms timer run, for a tick that waits for the haptic channel.
    private func letTheCueTimerRun() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    }

    private var control: VoiceControlModel { model.voiceControl }
    private var result: VoiceControlResult { control.result }
    private var lastEpoch: Int { ears.starts.last!.epoch }
    private func listen(_ kind: String) -> [String: Any]? { listens.last { $0.kind == kind }?.details }
    private func session(_ kind: String) -> [[String: Any]] { sessions.filter { $0.kind == kind }.map(\.details) }
    private func cues(since mark: Int) -> [CueKey] { model.cueLog.dropFirst(mark).map(\.event) }
    private var goes: Int { felt.felt.filter { $0 == .play(.go) }.count }
    /// The ticks raised; a spoken move's own GO is not one.
    private var ticks: Int { model.cueLog.filter { $0.event == .voiceControl(.listenAgain) }.count }
    private var accepted: [String] {
        door.filter { $0.kind == "accepted" }.compactMap { $0.details["command"] as? String }
    }

    private func touch(_ phase: TouchSample.Phase, id: Int, at point: (Double, Double)) {
        model.touch(TouchSample(id: id, phase: phase, x: point.0, y: point.1, majorRadius: 8), at: Double(clock) / 1000)
    }
    private var gear: (Double, Double) {
        (layout.gear.x + layout.gear.width / 2, layout.gear.y + layout.gear.height / 2)
    }

    /// The spoken move or jaw hold runs to its end, and the repeat-back is said through.
    private func finishTheHold() {
        let end = clock + 10_000
        while clock < end, model.controller.spokenHoldLive {
            clock += 33
            model.controller.tick()
        }
        if !sentences.waiting.isEmpty { sentences.startNext() }
        sentences.finishSpeaking()
    }

    /// Runs until the next listen has started, at most 5 s; false if none did.
    @discardableResult
    private func untilTheNextListen(_ ms: Int = 5000) -> Bool {
        let starts = ears.starts.count
        let end = clock + ms
        while clock < end, ears.starts.count == starts {
            run(ms: 33)
            letTheCueTimerRunIfWaiting()
        }
        return ears.starts.count > starts
    }

    private func letTheCueTimerRunIfWaiting() {
        if control.sessionOn, !control.listening, later.pending == 0 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
    }

    // MARK: 1. One press, several phrases

    func testOnePressThenThreePhrasesWithNoFurtherPress() {
        bringUp()
        press()
        XCTAssertTrue(control.sessionOn)
        XCTAssertEqual(session("started").count, 1)
        for phrase in ["前進一點", "往下一點", "夾緊"] {
            XCTAssertTrue(control.listening, phrase)
            ears.hear(phrase, final: true)
            XCTAssertTrue(model.controller.spokenHoldLive, phrase)
            finishTheHold()
            XCTAssertTrue(untilTheNextListen(), "\(phrase): the session listens again by itself")
        }
        XCTAssertEqual(accepted, ["move_forward_little", "move_down_little", "close"], "each once")
        XCTAssertEqual(ears.starts.count, 4, "one listen per phrase, and the one listening now")
        XCTAssertTrue(ears.starts.allSatisfy { $0.timing == .session })

        // A hand on the controls that ends with no cue: the refresh alone resumes.
        touch(.began, id: 9, at: gear)
        run(ms: 100)
        XCTAssertFalse(control.listening, "cancelled for the input")
        touch(.cancelled, id: 9, at: gear)
        XCTAssertTrue(untilTheNextListen())
        XCTAssertTrue(control.sessionOn)
    }

    // MARK: 2. The second look

    func testTheSecondLookStartsNothingWhileAnotherPhraseIsQueued() {
        bringUp()
        press()
        model.raise(.voiceControl(.sayDirectionFirst))
        model.raise(.voiceControl(.tooLong))
        XCTAssertFalse(control.listening, "the cue's audio paused it")
        let starts = ears.starts.count
        cueSpeech.finish()
        XCTAssertTrue(cueSpeech.speaking.count == 1, "the next queued phrase is being said")
        run(ms: 1000)
        XCTAssertEqual(ears.starts.count, starts, "nothing starts between the two phrases")
        cueSpeech.finish()
        XCTAssertTrue(untilTheNextListen())
    }

    // MARK: 3. Pausing reasons

    func testEachPausingReasonKeepsTheSessionAndWhatWasHeardNeverReachesTheDoor() {
        let reasons: [(String, (VoiceContinuousTests) -> Void, (VoiceContinuousTests) -> Void)] = [
            ("cue_audio", { $0.model.raise(.voiceControl(.tooLong)) }, { $0.cueSpeech.finish() }),
            ("volume_key", { $0.model.keyEvent(.lower, down: true) }, { $0.model.keyEvent(.lower, down: false) }),
            (
                "input",
                {
                    $0.touch(.began, id: 7, at: $0.gear); $0.run(ms: 66)
                }, { $0.touch(.cancelled, id: 7, at: $0.gear) }
            ),
        ]
        for (reason, pause, clear) in reasons {
            bringUp()
            press()
            let old = lastEpoch
            ears.send(.transcript("前進一點", final: false, capturedAt: 0))
            pause(self)
            XCTAssertEqual(listen("cancelled")?["reason"] as? String, reason)
            XCTAssertTrue(control.sessionOn, reason)
            ears.send(.transcript("前進一點", final: true, capturedAt: 0), epoch: old)
            ears.send(.ended(.finalResult), epoch: old)
            XCTAssertTrue(door.isEmpty, "\(reason): the cancelled listen hands back nothing")
            clear(self)
            if reason == "volume_key" { finishTheHold() }
            XCTAssertTrue(untilTheNextListen(), reason)
            XCTAssertGreaterThan(lastEpoch, old, "\(reason): a new listen number")
            ears.hear("前進一點", final: true)
            XCTAssertEqual(accepted, ["move_forward_little"], "\(reason): said again, it is a new command")
        }
    }

    // MARK: 4. What ends a session

    func testEachEndingEndsTheSessionListeningOrPaused() {
        let endings: [(String, String, (VoiceContinuousTests) -> Void)] = [
            ("buttons mode", "control_gone", { $0.model.controlMode = .buttons }),
            (
                "the emergency stop", "control_gone",
                {
                    $0.model.send(.stop); $0.run(ms: 33)
                }
            ),
            ("left_screen", "left_screen", { $0.model.operatingScreenLeft() }),
            ("app_inactive", "app_inactive", { $0.model.activeChanged(false) }),
            ("scene_reset", "scene_reset", { $0.model.controller.sceneReset() }),
            ("camera_stopped", "camera_stopped", { $0.model.controller.cameraInterrupted(true) }),
            ("switch_off", "switch_off", { $0.model.setVoiceSwitch(.control, on: false, save: false) }),
            ("setting_off", "setting_off", { $0.control.setContinuous(false, save: false) }),
            ("tapped_again", "tapped_again", { $0.press() }),
        ]
        for (name, why, end) in endings {
            for paused in [false, true] {
                let what = "\(name), \(paused ? "paused" : "listening")"
                bringUp()
                press()
                ears.hear("前進一點", final: true)
                finishTheHold()
                XCTAssertTrue(untilTheNextListen(), what)
                XCTAssertEqual(model.controller.rememberedDirection, .forward, what)
                if paused {
                    touch(.began, id: 5, at: gear)
                    run(ms: 66)
                    XCTAssertEqual(result.outcome, .paused, what)
                }
                end(self)
                XCTAssertFalse(control.sessionOn, what)
                XCTAssertEqual(session("ended").last?["why"] as? String, why, what)
                XCTAssertFalse(control.listening, what)
                XCTAssertNil(model.controller.rememberedDirection, "\(what): the direction is forgotten")
                if paused { touch(.cancelled, id: 5, at: gear) }
                let starts = ears.starts.count
                let raised = ticks
                run(ms: 3000)
                letTheCueTimerRun()
                run(ms: 500)
                XCTAssertEqual(ears.starts.count, starts, "\(what): nothing listens until a press")
                XCTAssertEqual(ticks, raised, "\(what): no tick either")
            }
        }
    }

    /// The screen changing size ends a session, listening or paused, as a camera stop does: it does not listen again
    /// by itself afterwards.
    func testASizeChangeEndsTheSession() {
        for paused in [false, true] {
            bringUp()
            press()
            XCTAssertTrue(control.listening)
            if paused {
                touch(.began, id: 5, at: gear)
                run(ms: 66)
                XCTAssertEqual(result.outcome, .paused)
            }
            model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
            XCTAssertFalse(control.sessionOn, "paused \(paused)")
            XCTAssertFalse(control.listening)
            XCTAssertEqual(session("ended").last?["why"] as? String, "surface_resized")
            let starts = ears.starts.count
            run(ms: 3000)
            letTheCueTimerRun()
            run(ms: 500)
            XCTAssertEqual(ears.starts.count, starts, "paused \(paused): nothing listens until a press")
        }
    }

    /// The recogniser fails inside the start of a listen the session began by itself: the session ends, and says so on
    /// the control.
    func testAListenThatCannotStartEndsTheSessionListeningOrPaused() {
        for paused in [false, true] {
            let what = paused ? "paused" : "listening"
            bringUp()
            press()
            if paused {
                touch(.began, id: 5, at: gear)
                run(ms: 66)
                XCTAssertEqual(result.outcome, .paused, what)
            }
            ears.failsOnStart = .audio
            if paused { touch(.cancelled, id: 5, at: gear) } else { ears.send(.ended(.noSpeech)) }
            XCTAssertTrue(untilTheNextListen(), "\(what): the session asks for its next listen")
            XCTAssertFalse(control.sessionOn, what)
            XCTAssertFalse(control.listening, what)
            XCTAssertEqual(session("ended").last?["why"] as? String, "could_not_start", what)
            XCTAssertEqual(listen("not_started")?["failure"] as? String, "audio", what)
            XCTAssertEqual(result.outcome, .couldNotStart(.audio), what)
            ears.failsOnStart = nil
            let starts = ears.starts.count
            let raised = ticks
            run(ms: 3000)
            letTheCueTimerRun()
            run(ms: 500)
            XCTAssertEqual(ears.starts.count, starts, "\(what): nothing listens until a press")
            XCTAssertEqual(ticks, raised, "\(what): no tick either")
        }
    }

    /// A start already scheduled (here after a miss) does not outlive a pause: the resume waits its own delay and
    /// plays its tick, however late in the first wait the pause ended.
    func testAPauseDropsAStartAlreadyScheduledAndTheResumeWaitsItsOwnDelay() {
        bringUp()
        press()
        ears.hear("網上一點", final: true)
        run(ms: 33)
        XCTAssertEqual(later.pending, 1, "the next listen is scheduled")
        touch(.began, id: 4, at: gear)
        run(ms: 900)
        XCTAssertEqual(later.pending, 0, "the pause drops it")
        touch(.cancelled, id: 4, at: gear)
        let released = clock
        let played = goes
        XCTAssertTrue(untilTheNextListen())
        let waited = Int((VoiceControlModel.resumeAfterPause + VoiceControlModel.listenAfterTick) * 1000)
        XCTAssertGreaterThanOrEqual(clock - released, waited, "the pause's delay and the tick, from the release")
        XCTAssertEqual(goes, played + 1, "the tick is felt")
    }

    // MARK: 5. The press

    func testAPressWithTheSessionOnEndsIt() {
        bringUp()
        press()
        touch(.began, id: 3, at: gear)
        press()
        XCTAssertFalse(control.sessionOn, "ended with something held too")
        XCTAssertEqual(session("ended").last?["why"] as? String, "tapped_again")
        touch(.cancelled, id: 3, at: gear)

        // The press that stops a spoken move: the move at the touch going down, the session at the lift.
        bringUp()
        press()
        ears.hear("前進一點", final: true)
        XCTAssertTrue(model.controller.spokenHoldLive)
        model.voiceControlDown()
        XCTAssertFalse(model.controller.spokenHoldLive)
        XCTAssertTrue(control.sessionOn)
        model.voiceControlLift()
        XCTAssertFalse(control.sessionOn)
        XCTAssertEqual(result, .ready)
    }

    func testTheTouchGoingDownCancelsTheListenAndATouchEndingOffTheControlResumes() {
        bringUp()
        press()
        let old = lastEpoch
        model.voiceControlDown()
        XCTAssertFalse(control.listening)
        XCTAssertEqual(listen("cancelled")?["reason"] as? String, "press")
        ears.send(.transcript("前進一點", final: true, capturedAt: 0), epoch: old)
        ears.send(.ended(.finalResult), epoch: old)
        XCTAssertTrue(door.isEmpty)
        run(ms: 1000)
        XCTAssertEqual(ears.starts.count, 1, "nothing listens while the finger is down")
        let goesBefore = goes
        model.voiceControlTouchEnded()
        XCTAssertTrue(control.sessionOn, "a touch that ends off the control leaves the session on")
        XCTAssertTrue(untilTheNextListen())
        XCTAssertEqual(goes, goesBefore + 1, "with a tick")

        // The control goes while the finger is down: the session and the press end.
        model.voiceControlDown()
        model.controlMode = .buttons
        XCTAssertFalse(control.sessionOn)
        XCTAssertEqual(session("ended").last?["why"] as? String, "control_gone")
        XCTAssertFalse(control.pressInProgress)
        model.controlMode = .screenTurns
        let starts = ears.starts.count
        run(ms: 2000)
        XCTAssertEqual(ears.starts.count, starts)
    }

    // MARK: 6 to 8. What a listen's result does

    func testNothingHeardRaisesNoCueAndTheControlStaysListening() {
        bringUp()
        press()
        let mark = model.cueLog.count
        let first = lastEpoch
        run(ms: 2000)
        ears.send(.ended(.noSpeech))
        XCTAssertEqual(result.outcome, .listening)
        XCTAssertTrue(untilTheNextListen())
        XCTAssertEqual(result.outcome, .listening, "no blink")
        XCTAssertEqual(cues(since: mark), [], "silence is neither said nor felt")
        XCTAssertEqual(goes, 0)
        XCTAssertGreaterThan(lastEpoch, first)
    }

    func testNotUnderstoodIsFeltOnceAndTheResumeWaitsForTheNo() {
        bringUp()
        press()
        run(ms: 2000)
        let mark = model.cueLog.count
        ears.hear("網上一點", final: true)
        XCTAssertEqual(cues(since: mark), [.voiceControl(.quietMiss)])
        XCTAssertTrue(cueSpeech.spoken.isEmpty, "nothing said")
        XCTAssertEqual(result, VoiceControlResult(outcome: .listeningAfterMiss, heard: "網上一點"))
        XCTAssertEqual(later.delays.last ?? 0, VoiceControlModel.afterNo, accuracy: 0.001)
        let starts = ears.starts.count
        run(ms: Int(VoiceControlModel.afterNo * 1000) - 66)
        XCTAssertEqual(ears.starts.count, starts, "not before the NO has played")
        XCTAssertTrue(untilTheNextListen(200))
        XCTAssertEqual(result.outcome, .listeningAfterMiss, "the miss stays shown while it listens again")
        XCTAssertEqual(goes, 0, "no tick after a miss")
    }

    func testThreeListensThatBrokeOffEndTheSessionTwoAndAGoodOneDoNot() {
        bringUp()
        press()
        for _ in 0..<2 {
            ears.send(.ended(.cancelled))
            XCTAssertTrue(untilTheNextListen())
        }
        ears.hear("前進一點", final: true)
        finishTheHold()
        XCTAssertTrue(untilTheNextListen())
        for _ in 0..<2 {
            ears.send(.ended(.cancelled))
            XCTAssertTrue(untilTheNextListen())
        }
        XCTAssertTrue(control.sessionOn, "two and a good one, then two")
        let mark = model.cueLog.count
        ears.send(.ended(.cancelled))
        XCTAssertFalse(control.sessionOn)
        XCTAssertEqual(session("ended").last?["why"] as? String, "broke_off")
        XCTAssertEqual(result.outcome, .brokeOff)
        XCTAssertEqual(cues(since: mark), [.voiceControl(.quietMiss)], "NO, not said")
    }

    func testTenQuickSilencesAreSpacedASecondApartAndEndTheSession() {
        bringUp()
        var startedAt: [Int] = []
        ears.onStartCall = { [unowned self] in startedAt.append(clock) }
        press()
        for _ in 0..<9 {
            ears.send(.ended(.noSpeech))
            XCTAssertTrue(untilTheNextListen())
        }
        XCTAssertTrue(control.sessionOn, "nine")
        for (earlier, next) in zip(startedAt, startedAt.dropFirst()) {
            XCTAssertGreaterThanOrEqual(next - earlier, 1000, "a second apart")
        }
        run(ms: 1500)
        ears.send(.ended(.noSpeech))
        XCTAssertTrue(untilTheNextListen(), "nine and a longer one do not end it")
        for _ in 0..<9 {
            ears.send(.ended(.noSpeech))
            XCTAssertTrue(untilTheNextListen())
        }
        let mark = model.cueLog.count
        ears.send(.ended(.noSpeech))
        XCTAssertFalse(control.sessionOn)
        XCTAssertEqual(session("ended").last?["why"] as? String, "no_audio")
        XCTAssertEqual(result, VoiceControlResult(outcome: .couldNotStart(nil), heard: nil))
        XCTAssertEqual(VoiceControlWords.line2(result, example: control.example), "")
        XCTAssertEqual(cues(since: mark), [.voiceControl(.notNow)])
    }

    // MARK: 9. The idle limit

    func testTheIdleLimit() {
        bringUp()
        press()
        let mark = model.cueLog.count
        run(ms: 119_000, step: 500)
        XCTAssertTrue(control.sessionOn)
        run(ms: 1500, step: 500)
        XCTAssertFalse(control.sessionOn)
        XCTAssertEqual(session("ended").last?["why"] as? String, "idle")
        XCTAssertEqual(listen("cancelled")?["reason"] as? String, "idle")
        XCTAssertEqual(cues(since: mark).filter { $0 == .voiceControl(.sessionIdleEnded) }.count, 1)
        XCTAssertEqual(cueSpeech.spoken, ["語音聆聽關了。"])

        // A hold at 119 s moves it on.
        bringUp()
        press()
        run(ms: 119_000, step: 500)
        touch(.began, id: 4, at: gear)
        run(ms: 500)
        touch(.cancelled, id: 4, at: gear)
        run(ms: 60_000, step: 500)
        XCTAssertTrue(control.sessionOn, "a hand on the controls is activity")

        // An accepted command at 119 s moves it on; a refused one does not.
        bringUp()
        press()
        run(ms: 119_000, step: 500)
        ears.hear("前進一點", final: true)
        finishTheHold()
        run(ms: 60_000, step: 500)
        XCTAssertTrue(control.sessionOn, "an accepted command is activity")
        bringUp()
        press()
        run(ms: 110_000, step: 500)
        ears.hear("再一點", final: true)
        XCTAssertEqual(door.last?.kind, "refused")
        cueSpeech.finish()
        run(ms: 11_000, step: 500)
        XCTAssertFalse(control.sessionOn, "a refused command is not")

        // A pause held by a hand longer than the limit does not end it.
        bringUp()
        press()
        touch(.began, id: 6, at: gear)
        run(ms: 130_000, step: 500)
        XCTAssertTrue(control.sessionOn)
        touch(.cancelled, id: 6, at: gear)
    }

    // MARK: 10. The tick

    func testTheTickIsPlayedOnAResumeAfterAPauseOnly() {
        bringUp()
        press()
        model.raise(.voiceControl(.tooLong))
        cueSpeech.finish()
        XCTAssertTrue(untilTheNextListen())
        XCTAssertEqual(goes, 1, "after speech")
        ears.send(.ended(.noSpeech))
        XCTAssertTrue(untilTheNextListen())
        ears.hear("網上一點", final: true)
        XCTAssertTrue(untilTheNextListen())
        XCTAssertEqual(goes, 1, "not after silence or a miss")
        ears.hear("前進一點", final: true)
        finishTheHold()
        XCTAssertTrue(untilTheNextListen())
        XCTAssertEqual(goes, 3, "after a move: the move's own GO, and the tick")
    }

    /// A tick behind a pattern still playing waits and plays; the listen starts after it, and not at all if the third
    /// look fails.
    func testAWaitingTickPlaysAndTheListenFollowsIt() {
        bringUp()
        press()
        run(ms: 1000)
        touch(.began, id: 2, at: gear)
        run(ms: 66)
        touch(.cancelled, id: 2, at: gear)
        run(ms: 33)
        run(ms: 231)
        model.raise(.voiceControl(.notNow))
        run(ms: 99)
        XCTAssertEqual(later.pending, 0, "the second look ran and raised the tick")
        XCTAssertEqual(goes, 0, "the tick waits behind the NO")
        XCTAssertFalse(control.listening)
        clock += 400
        letTheCueTimerRun()
        XCTAssertEqual(goes, 1, "played once the channel was free")
        XCTAssertFalse(control.listening, "the listen comes after the tick")
        run(ms: 132)
        XCTAssertTrue(control.listening)

        // The third look fails: nothing starts.
        touch(.began, id: 2, at: gear)
        run(ms: 66)
        touch(.cancelled, id: 2, at: gear)
        let starts = ears.starts.count
        while goes < 2, clock < 20_000_000 { run(ms: 33) }
        touch(.began, id: 8, at: gear)
        run(ms: 132)
        XCTAssertEqual(ears.starts.count, starts, "the third look found a hand")
        touch(.cancelled, id: 8, at: gear)
        XCTAssertTrue(untilTheNextListen())
        XCTAssertEqual(goes, 3, "still paused, so a new tick")
    }

    /// A pause by a hand, then a NO that still plays when the second look raises the tick, a second after the listen.
    private func tickWaitingBehindANo() {
        run(ms: 1000)
        touch(.began, id: 2, at: gear)
        run(ms: 66)
        touch(.cancelled, id: 2, at: gear)
        run(ms: 264)
        model.raise(.voiceControl(.notNow))
        run(ms: 99)
        XCTAssertEqual(ticks, 1, "raised")
        XCTAssertEqual(goes, 0, "waiting")
    }

    func testATickThatIsForgottenOrDroppedStartsNothing() {
        // Forgotten (the cue player reports it was not played): nothing starts; the next event resumes with a new tick.
        bringUp()
        press()
        tickWaitingBehindANo()
        control.listenAgainSettled(played: false)
        let starts = ears.starts.count
        run(ms: 66)
        XCTAssertEqual(ears.starts.count, starts)
        XCTAssertTrue(untilTheNextListen())

        // A session that ends while a tick waits plays no tick.
        bringUp()
        press()
        tickWaitingBehindANo()
        press()
        clock += 1000
        letTheCueTimerRun()
        XCTAssertEqual(goes, 0, "no tick after the session ended")

        // A cue that starts speaking while the tick waits drops it.
        bringUp()
        press()
        tickWaitingBehindANo()
        model.raise(.voiceControl(.tooLong))
        clock += 1000
        letTheCueTimerRun()
        XCTAssertEqual(goes, 0, "no GO into the speech")
        XCTAssertTrue(control.sessionOn)
    }

    func testAfterARefusalTheNextListenWaitsForTheNo() {
        bringUp()
        press()
        run(ms: 2000)
        ears.hear("再一點", final: true)
        XCTAssertEqual(door.last?.kind, "refused")
        XCTAssertGreaterThanOrEqual(later.delays.last ?? 0, VoiceControlModel.afterNo - 0.001)
        cueSpeech.finish()
        XCTAssertTrue(untilTheNextListen())
    }

    func testAFingerOnTheGearCancelsASessionsListenButNotATapsListen() {
        bringUp(continuous: false)
        press()
        touch(.began, id: 1, at: gear)
        run(ms: 66)
        XCTAssertTrue(control.listening, "outside a session a resting finger does not cancel, as in 1.8.0")
        touch(.cancelled, id: 1, at: gear)
        bringUp()
        press()
        touch(.began, id: 1, at: gear)
        run(ms: 66)
        XCTAssertFalse(control.listening)
        XCTAssertEqual(listen("cancelled")?["reason"] as? String, "input")
        touch(.cancelled, id: 1, at: gear)
        XCTAssertTrue(untilTheNextListen())
    }

    // MARK: 11. Paused by a look

    func testAPauseFoundByALookShowsPausedAndIsRecordedOnce() {
        bringUp()
        press()
        ears.send(.ended(.noSpeech))
        touch(.began, id: 1, at: gear)
        model.controller.tick()
        XCTAssertEqual(result.outcome, .paused)
        XCTAssertEqual(VoiceControlWords.line1(result, voice: nil), "暫停聆聽")
        XCTAssertEqual(VoiceControlWords.line2(result, example: control.example), "")
        run(ms: 500)
        XCTAssertEqual(session("paused").map { $0["why"] as? String }, ["held"], "once, with its first reason")
        touch(.cancelled, id: 1, at: gear)
        XCTAssertTrue(untilTheNextListen())
        XCTAssertEqual(goes, 1)
        XCTAssertEqual(session("resumed").count, 1)

        // A cue spoken in the delay after a miss.
        ears.hear("網上一點", final: true)
        model.raise(.voiceControl(.tooLong))
        later.runDue()
        XCTAssertEqual(result.outcome, .paused)
        XCTAssertEqual(session("paused").last?["why"] as? String, "cue_audio")
        cueSpeech.finish()
        XCTAssertTrue(untilTheNextListen())
        XCTAssertEqual(goes, 2)
    }

    func testTheDirectionOfALittleMoreIsKeptAcrossAPauseAndForgottenWhenTheSessionEnds() {
        bringUp()
        press()
        ears.hear("前進一點", final: true)
        finishTheHold()
        XCTAssertTrue(untilTheNextListen())
        XCTAssertEqual(model.controller.rememberedDirection, .forward, "kept across the pause of the move")
        press()
        XCTAssertNil(model.controller.rememberedDirection)
    }

    // MARK: 12. Records

    func testTheRecordsOfASession() {
        bringUp()
        press()
        XCTAssertEqual(listen("started")?["session"] as? Bool, true)
        ears.hear("網上一點", final: true)
        XCTAssertEqual(listen("ended")?["heard"] as? String, "")
        XCTAssertEqual(listen("ended")?["heard_chars"] as? Int, 4)
        XCTAssertEqual(listen("ended")?["matched"] as? String, "none")
        XCTAssertTrue(untilTheNextListen())
        ears.send(.reachedLimit)
        ears.hear("前進一點", final: true, endedBy: .limit)
        XCTAssertEqual(listen("ended")?["matched"] as? String, "move_forward_little", "cut by the limit")
        XCTAssertEqual(listen("ended")?["parsed"] as? String, "none")
        XCTAssertEqual(listen("ended")?["heard"] as? String, "")
        XCTAssertTrue(door.isEmpty)
        XCTAssertTrue(untilTheNextListen())
        ears.hear("前進一點", final: false)
        ears.send(.ended(.cancelled))
        XCTAssertEqual(listen("ended")?["matched"] as? String, "move_forward_little", "a broken-off partial")
        XCTAssertEqual(listen("ended")?["heard"] as? String, "")
        XCTAssertTrue(untilTheNextListen())
        ears.hear("前進一點", final: true)
        XCTAssertEqual(listen("ended")?["heard"] as? String, "前進一點", "handed to the door: kept")
        XCTAssertNil(listen("ended")?["heard_chars"])
        finishTheHold()
        XCTAssertTrue(untilTheNextListen())
        telemetry = []
        ears.send(.ended(.noSpeech))
        XCTAssertEqual(listens.suffix(2).map(\.kind), ["ended", "outcome"], "still written to the phone's record")
        XCTAssertEqual(telemetry, [], "a silent listen sends no telemetry")
        XCTAssertTrue(untilTheNextListen())
        press()
        XCTAssertEqual(session("ended").last?["listens"] as? Int, ears.starts.count)
        XCTAssertEqual(session("ended").last?["commands"] as? Int, 1)
        XCTAssertEqual(session("paused").first?["why"] as? String, "held")
        XCTAssertNotNil(session("resumed").first?["after_ms"] as? Int)
    }

    func testOutsideASessionTheRecordsAreOneEightsAndTheLogsLines() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Continuous-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.log")
        let record = SessionRecord(url: url)
        bringUp(continuous: false, record: record)
        press()
        XCTAssertEqual(listen("started")?["session"] as? Bool, false)
        ears.hear("網上一點", final: true)
        XCTAssertEqual(listen("ended")?["heard"] as? String, "網上一點")
        XCTAssertNil(listen("ended")?["matched"])
        XCTAssertNil(listen("ended")?["heard_chars"])
        XCTAssertTrue(telemetry.contains("ended"))
        model.voiceContinuousOn = true
        cueSpeech.finish()
        waitUntil("quiet") { self.model.voiceListenAllowed }
        press()
        press()
        record.flush()
        let log = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        XCTAssertTrue(log.contains("voiceControl=true voiceContinuous=false"), log)
        XCTAssertTrue(log.contains("voice_control continuous on=true"), log)
        XCTAssertTrue(log.contains("voice_listen started n=\(lastEpoch) session=true"), log)
        XCTAssertTrue(log.contains("voice_session started"), log)
        XCTAssertTrue(log.contains("voice_session ended commands=0 listens=1 why=tapped_again"), log)
        XCTAssertTrue(log.contains("audio haptics_while_recording ok=true"), log)
    }

    // MARK: 13. The timing a listen asks for

    func testASessionsListenAsksForTheSessionTimingAndATapsForOneEights() {
        bringUp(continuous: false)
        press()
        XCTAssertEqual(ears.starts.last?.timing, .tap)
        bringUp()
        press()
        XCTAssertEqual(ears.starts.last?.timing, .session)
    }

    // MARK: 14. The haptics option

    func testTheHapticsOptionIsSetOnceWithTheLaunchsRecordingCategory() {
        defer { CueAudioSession.useForTests(nil) }
        func launch(control: Bool, session: ScriptedAudioSession, record: SessionRecord = SessionRecord(url: nil))
            -> AppModel
        {
            CueAudioSession.useForTests(session)
            let model = AppModel(
                start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
                repeatBackSpeech: { SpySpeech() }, pose: { TestPose.portrait }, liveLink: false,
                voiceCheckRecognizer: VoiceCheckEars(), voiceCheckAccess: VoiceCheckGate(now: .ready),
                voiceCheckAudio: CueAudioCategory(), voiceCheckOn: false, voiceControlOn: control,
                voiceContinuous: true,
                sessionRecord: record)
            CueAudioSession.activate()
            let done = expectation(description: "the launch's calls")
            CueAudioSession.afterPendingChanges { done.fulfill() }
            wait(for: [done], timeout: 10)
            return model
        }
        let on = ScriptedAudioSession()
        let recording = launch(control: true, session: on)
        XCTAssertEqual(on.calls, ["record", "active"], "the old calls, in their order")
        XCTAssertEqual(on.hapticsCalls.map(\.allow), [true])
        XCTAssertEqual(on.hapticsCalls.map(\.recording), [true], "with the recording category")
        XCTAssertTrue(recording.voiceControl.readyToListen)
        let prepared = expectation(description: "prepareRecording")
        CueAudioSession.prepareRecording { _ in prepared.fulfill() }
        wait(for: [prepared], timeout: 10)
        XCTAssertEqual(on.hapticsCalls.count, 1, "not by prepareRecording")

        let off = ScriptedAudioSession()
        _ = launch(control: false, session: off)
        XCTAssertEqual(off.calls, ["playback", "active"])
        XCTAssertTrue(off.hapticsCalls.isEmpty, "never with playback")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Haptics-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.log")
        let record = SessionRecord(url: url)
        let throwing = ScriptedAudioSession()
        throwing.hapticsFails = true
        let launched = launch(control: true, session: throwing, record: record)
        waitUntil("the answer arrived") { launched.voiceListener.recordingAtLaunch != nil }
        XCTAssertEqual(throwing.calls, ["record", "active"], "a throw does not stop the launch")
        XCTAssertEqual(launched.voiceListener.recordingAtLaunch, true)
        record.flush()
        let log = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        XCTAssertTrue(log.contains("audio haptics_while_recording ok=false"), log)
    }

    // MARK: 15. Off

    func testWithTheSettingOffAPressListensOnceAndNothingResumes() {
        bringUp(continuous: false)
        press()
        XCTAssertFalse(control.sessionOn)
        ears.send(.ended(.noSpeech))
        run(ms: 3000)
        XCTAssertEqual(ears.starts.count, 1)
        XCTAssertEqual(result.outcome, .nothingHeard)
        XCTAssertTrue(sessions.isEmpty)
    }

    // MARK: The control's words (design section 5)

    private var line1: String { VoiceControlWords.line1(result, voice: model.profile.voice) }
    private var line2: String { VoiceControlWords.line2(result, example: control.example) }

    /// The five examples are the table's own wordings of five commands.
    func testTheExamplesAreTheTablesWordings() {
        XCTAssertEqual(VoiceControlModel.examples.map(\.canonicalPhrase), ["前進一點", "往左兩公分", "再一點", "夾緊", "張開"])
        for command in VoiceControlModel.examples {
            XCTAssertEqual(VoiceCommand.parse(command.canonicalPhrase), command)
        }
    }

    /// Shown for four seconds on the model's clock, the example moves on, and at each listen's start; in both modes.
    func testTheExampleMovesOnAfterFourSecondsAndAtEachListenStart() {
        for continuous in [false, true] {
            bringUp(continuous: continuous)
            let first = control.exampleIndex
            XCTAssertEqual(line2, "例如「\(VoiceControlModel.examples[first].canonicalPhrase)」")
            run(ms: 3900)
            XCTAssertEqual(control.exampleIndex, first, "\(continuous): not before four seconds")
            run(ms: 200)
            let second = (first + 1) % VoiceControlModel.examples.count
            XCTAssertEqual(control.exampleIndex, second, "\(continuous): after four seconds")
            press()
            let third = (second + 1) % VoiceControlModel.examples.count
            XCTAssertEqual(control.exampleIndex, third, "\(continuous): a listen's start moves it on")
            XCTAssertEqual(result.outcome, .listening)
            XCTAssertEqual(line1, "請說")
            XCTAssertEqual(line2, "例如「\(VoiceControlModel.examples[third].canonicalPhrase)」", "\(continuous)")
        }
    }

    /// A pinned example stays, through the clock and listens; an index past the end is taken round the list.
    func testAPinnedExampleStays() {
        bringUp()
        control.pinExample(7)
        XCTAssertEqual(control.example, VoiceControlModel.examples[2])
        run(ms: 9000)
        press()
        ears.send(.ended(.noSpeech))
        XCTAssertTrue(untilTheNextListen())
        XCTAssertEqual(control.example, .again)
        XCTAssertEqual(line2, "例如「再一點」")
    }

    /// In a session a miss shows the text heard in the first line and an example in the second while it listens
    /// again; a listen that broke off has no text, so 「沒聽懂」 alone.
    func testAMissInASessionShowsWhatWasHeardAndAnExample() {
        bringUp()
        control.pinExample(0)
        press()
        XCTAssertEqual(line2, "例如「前進一點」", "listening, with an example")
        run(ms: 2000)
        ears.hear("網上一點", final: true)
        XCTAssertEqual(result.outcome, .listeningAfterMiss)
        XCTAssertEqual(line1, "沒聽懂「網上一點」")
        XCTAssertEqual(line2, "例如「前進一點」")
        XCTAssertTrue(untilTheNextListen())
        ears.send(.ended(.cancelled))
        XCTAssertEqual(result, VoiceControlResult(outcome: .listeningAfterMiss, heard: nil))
        XCTAssertEqual(line1, "沒聽懂")
        XCTAssertEqual(line2, "例如「前進一點」")
        L10n.language = .en
        XCTAssertEqual(line1, "Not understood")
        XCTAssertEqual(line2, "For example 「前進一點」")
    }

    /// A text heard longer than eight characters is cut to its first eight and 「…」; eight or fewer are whole.
    func testTheNotUnderstoodLineCutsALongTextAtEightCharacters() {
        XCTAssertEqual(VoiceControlWords.notUnderstood(heard: "一二三四五六七八"), "沒聽懂「一二三四五六七八」")
        XCTAssertEqual(VoiceControlWords.notUnderstood(heard: "一二三四五六七八九"), "沒聽懂「一二三四五六七八…」")
        XCTAssertEqual(VoiceControlWords.notUnderstood(heard: ""), "沒聽懂")
        XCTAssertEqual(VoiceControlWords.notUnderstood(heard: nil), "沒聽懂")
        L10n.language = .en
        XCTAssertEqual(VoiceControlWords.notUnderstood(heard: "網上一點"), "Not understood 「網上一點」")
        let shown = VoiceControlResult(outcome: .notUnderstood, heard: "請把手臂往前移動一點")
        XCTAssertEqual(VoiceControlWords.line1(shown, voice: nil), "Not understood 「請把手臂往前移動…」")
    }
}
