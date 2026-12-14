import TeleopCore
import XCTest
@testable import Teleop

/// Voice fine control on the operating screen, in practice on the test's clock, with a recogniser the test speaks for
/// and a repeat-back player that starts nothing until told: when its microphone is drawn, the press, what a listen
/// hands back, the hand-over to the door, the sentence said as the move starts and what cuts it, the endings, what
/// clears a result, the record, and the feature off.
final class VoiceControlTests: XCTestCase {
    private var savedLanguage = L10n.language
    private var model: AppModel!
    private var ears: VoiceCheckEars!
    private var sentences: QueuedSpeech!
    private var cueSpeech: SpySpeech!
    private var clock = 10_000
    private var listens: [(kind: String, details: [String: Any])] = []
    private var door: [(kind: String, details: [String: Any])] = []
    private let layout = SurfaceLayout(
        width: 375, height: 667, safeTop: 20, safeBottom: 0, constants: TestProfiles.so101.inputConstants)
    private var nextTouch = 1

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

    // MARK: Harness

    /// Practice, connected, on the operating screen in a phone mode, the feature on and ready, the app quiet.
    private func bringUp(control: Bool = true, profile: RobotProfile = TestProfiles.so101) {
        ears = VoiceCheckEars()
        sentences = QueuedSpeech()
        cueSpeech = SpySpeech()
        clock = 10_000
        listens = []
        door = []
        model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: cueSpeech,
            repeatBackSpeech: { [unowned self] in sentences }, pose: { TestPose.portrait }, liveLink: false,
            nowMs: { [unowned self] in clock }, inputClock: { [unowned self] in Double(clock) / 1000 },
            profile: profile, voiceCheckRecognizer: ears, voiceCheckAccess: VoiceCheckGate(now: .ready),
            voiceCheckAudio: VoiceCheckCategory(), voiceCheckOn: false, voiceControlOn: control,
            voiceContinuous: false, sessionRecord: SessionRecord(url: nil))
        // The examples rotate on the clock and at each listen; the lines below are asserted with the first.
        model.voiceControl.pinExample(0)
        model.onVoiceListenEvent = { [unowned self] in listens.append(($0, $1)) }
        model.onSpokenEvent = { [unowned self] in door.append(($0, $1)) }
        model.controlMode = .screenTurns
        model.surfaceChanged(width: 375, height: 667, safeTop: 20, safeBottom: 0)
        model.send(.connect)
        waitUntil("the app is quiet") { self.model.voiceListenAllowed }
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

    /// One press of the microphone: the touch going down and lifting inside it.
    private func press() {
        model.voiceControlDown()
        model.voiceControlLift()
    }

    /// A press that listens, then the recogniser's final result for `phrase`.
    private func speak(_ phrase: String, line: UInt = #line) {
        press()
        XCTAssertTrue(model.voiceControl.listening, "a listen started for \(phrase)", line: line)
        ears.hear(phrase, final: true)
    }

    private var result: VoiceControlResult { model.voiceControl.result }
    private var line1: String { VoiceControlWords.line1(result, voice: model.profile.voice) }
    private var line2: String { VoiceControlWords.line2(result, example: model.voiceControl.example) }
    private func listen(_ kind: String) -> [String: Any]? { listens.last { $0.kind == kind }?.details }
    private func doorSaid(_ kind: String) -> [String: Any]? { door.last { $0.kind == kind }?.details }

    /// Ticks the controller for `ms` on the test's clock.
    private func run(ms: Int) {
        let end = clock + ms
        while clock < end {
            clock += 33
            model.controller.tick()
        }
    }

    /// Ticks until the spoken hold has ended, at most 10 s.
    private func runToTheEnd() {
        let end = clock + 10_000
        while clock < end, model.controller.spokenHoldLive {
            clock += 33
            model.controller.tick()
        }
    }

    private func touch(_ phase: TouchSample.Phase, id: Int, at point: (Double, Double)) {
        model.touch(TouchSample(id: id, phase: phase, x: point.0, y: point.1, majorRadius: 8), at: Double(clock) / 1000)
    }

    private var gear: (Double, Double) {
        (layout.gear.x + layout.gear.width / 2, layout.gear.y + layout.gear.height / 2)
    }
    private var surfaceMiddle: (Double, Double) {
        (
            layout.controlSurface.x + layout.controlSurface.width / 2,
            layout.controlSurface.y + layout.controlSurface.height / 2
        )
    }

    private func cues(since mark: Int) -> [CueKey] { model.cueLog.dropFirst(mark).map(\.event) }

    // MARK: When it is drawn (item 4)

    /// Each condition alone removes the control, judged on the display and the facts it does not carry.
    func testEachConditionAloneRemovesTheControl() throws {
        let base = try XCTUnwrap(OperatingDisplay.fixture(named: "ready"))
        func drawn(
            _ display: OperatingDisplay, ready: Bool = true, voiceEntry: Bool = false, camera: Bool = false,
            panel: Bool = false
        ) -> Bool {
            AppModel.voiceControlDrawn(
                display, ready: ready, voiceEntry: voiceEntry, cameraStopped: camera, panelOpen: panel)
        }
        XCTAssertTrue(drawn(base))
        XCTAssertFalse(drawn(base, ready: false), "not ready")
        XCTAssertFalse(drawn(base, voiceEntry: true), "-voiceEntry YES")
        XCTAssertFalse(drawn(base, camera: true), "the camera interrupted")
        XCTAssertFalse(drawn(base, panel: true), "the fine panel open")
        var display = base
        display.mode = .buttons
        XCTAssertFalse(drawn(display), "buttons mode")
        display = base
        display.linkUp = false
        XCTAssertFalse(drawn(display), "no link")
        display = base
        display.precisionPanelOpen = true
        XCTAssertFalse(drawn(display), "the panel as the display shows it")
        let named: [(String, OperatingState)] = [
            ("stopped", .stopped(cause: .button)), ("simulator stalled", .simulatorStalled(stopped: false)),
            ("simulator stalled, stopped", .simulatorStalled(stopped: true)),
            ("simulator paused", .simulatorPaused(stopped: false)),
        ]
        for (name, state) in named {
            display = base
            display.state = state
            XCTAssertFalse(drawn(display), name)
        }
        display = base
        display.state = .simulatorStalled(stopped: false)
        XCTAssertTrue(OperatingWords.offersReconnect(display), "reconnect offered")
        let release = try XCTUnwrap(OperatingDisplay.fixture(named: "stopped_release"))
        XCTAssertTrue(OperatingWords.offersRelease(release), "release offered")
        XCTAssertFalse(drawn(release))
        display = base
        display.state = .trackingLost
        XCTAssertTrue(drawn(display), "tracking lost alone does not remove it: the camera mark does")
    }

    /// The three states that remove the control, each with no release and no reconnect offered, so that the state
    /// alone removes it: stopped while a recording runs (the stop offers only a scene reset), and the simulator stalled
    /// or paused in practice, which offers no reconnect.
    func testEachStateAloneRemovesTheControl() throws {
        let base = try XCTUnwrap(OperatingDisplay.fixture(named: "ready"))
        let states: [(String, OperatingState, Bool)] = [
            ("stopped, a recording running", .stopped(cause: .button), false),
            ("simulator stalled in practice", .simulatorStalled(stopped: false), true),
            ("simulator stalled and stopped in practice", .simulatorStalled(stopped: true), true),
            ("simulator paused", .simulatorPaused(stopped: false), false),
            ("simulator paused and stopped", .simulatorPaused(stopped: true), false),
        ]
        for (name, state, practice) in states {
            var display = base
            display.state = state
            display.practice = practice
            display.stopExits = StopExits(exits: [.resetScene], recordingMayStayOff: false)
            XCTAssertFalse(OperatingWords.offersRelease(display), "\(name): no release offered")
            XCTAssertFalse(OperatingWords.offersReconnect(display), "\(name): no reconnect offered")
            XCTAssertFalse(
                AppModel.voiceControlDrawn(
                    display, ready: true, voiceEntry: false, cameraStopped: false, panelOpen: false),
                name)
        }
    }

    /// In practice: drawn with the feature ready; a mode change to buttons, the panel and the camera remove it, and a
    /// listen in progress ends when it goes, whatever made it go. The camera ends it as a camera stop; buttons mode,
    /// which nothing else catches, and the panel, before the input rule sees it, end it as the control going
    /// (`control_gone`).
    func testAListenEndsWhenTheControlGoes() {
        let removals: [(String, String, (AppModel) -> Void)] = [
            ("buttons mode", "control_gone", { $0.controlMode = .buttons }),
            ("the panel", "control_gone", { $0.setPrecisionPanelOpen(true) }),
            ("the camera", "camera_stopped", { $0.controller.cameraInterrupted(true) }),
        ]
        for (name, reason, remove) in removals {
            bringUp()
            XCTAssertTrue(model.voiceControlDrawn, name)
            press()
            XCTAssertTrue(model.voiceControl.listening, name)
            let old = ears.starts.last!.epoch
            remove(model)
            XCTAssertFalse(model.voiceControlDrawn, name)
            XCTAssertFalse(model.voiceControl.listening, name)
            XCTAssertEqual(listen("cancelled")?["reason"] as? String, reason, name)
            XCTAssertEqual(listens.filter { $0.kind == "cancelled" }.count, 1, "\(name): cancelled once")
            ears.send(.transcript("前進一點", final: true, capturedAt: 0), epoch: old)
            ears.send(.ended(.finalResult), epoch: old)
            XCTAssertTrue(door.isEmpty, "\(name): nothing reaches the door")
            XCTAssertEqual(result, .ready, name)
        }
    }

    func testNotDrawnWithTheFeatureOffOrNotReady() {
        bringUp(control: false)
        XCTAssertFalse(model.voiceControlDrawn)
        press()
        XCTAssertTrue(ears.starts.isEmpty, "the feature off: nothing new on the operating screen")
        XCTAssertTrue(listens.isEmpty)
    }

    // MARK: The press (item 5)

    func testALiftStartsAListenWhenNothingIsHeldAndTheGateHolds() {
        bringUp()
        model.voiceControlDown()
        XCTAssertTrue(ears.starts.isEmpty, "nothing at the touch going down")
        model.voiceControlLift()
        XCTAssertEqual(ears.starts.count, 1)
        XCTAssertEqual(ears.starts.first?.language, "zh-TW")
        XCTAssertEqual(result.outcome, .listening)
        XCTAssertEqual(line1, "請說")
        XCTAssertEqual(line2, "例如「前進一點」")
        XCTAssertEqual(listen("started")?["n"] as? Int, ears.starts.first?.epoch)
    }

    /// A touch the system cancels never lifts, and a control that goes away under the finger starts nothing; the next
    /// press listens.
    func testATouchThatNeverLiftsInsideStartsNothing() {
        bringUp()
        model.voiceControlDown()
        XCTAssertTrue(ears.starts.isEmpty, "cancelled by the system: no lift")
        model.voiceControlDown()
        model.controlMode = .buttons
        model.voiceControlLift()
        XCTAssertTrue(ears.starts.isEmpty, "the control went away under the finger")
        XCTAssertEqual(result, .ready, "nothing is shown for it")
        model.controlMode = .screenTurns
        press()
        XCTAssertEqual(ears.starts.count, 1, "the next press listens")
    }

    /// The capsule's own touch rules (`VoiceControlTouch`, which the view calls): the going down reported once however
    /// often the touch moves; a lift only inside the capsule, its edges included and a point just past them not; a touch
    /// the system cancels, or one left when the capsule goes away, is no lift, and the next touch going down is reported
    /// again.
    func testTheCapsulesTouchRules() {
        let width = 199.0
        let height = 44.0
        var touch = VoiceControlTouch()
        XCTAssertTrue(touch.changed(), "the touch going down is reported")
        XCTAssertFalse(touch.changed(), "a move is not a second going down")
        XCTAssertFalse(touch.changed())
        XCTAssertTrue(touch.ended(at: CGPoint(x: 100, y: 22), width: width, height: height), "a lift inside")
        XCTAssertTrue(touch.changed(), "the next touch going down is reported")
        XCTAssertTrue(touch.ended(at: CGPoint(x: 0, y: 0), width: width, height: height), "the corner counts")
        for outside in [
            CGPoint(x: -1, y: 22), CGPoint(x: width, y: 22), CGPoint(x: 100, y: -1), CGPoint(x: 100, y: height),
            CGPoint(x: 100, y: 200),
        ] {
            XCTAssertTrue(touch.changed(), "\(outside): down reported after the last touch ended")
            XCTAssertFalse(touch.ended(at: outside, width: width, height: height), "\(outside): dragged out, no lift")
        }
        // Cancelled by the system, or the capsule went away under the finger: reset, no lift.
        XCTAssertTrue(touch.changed())
        touch.reset()
        XCTAssertFalse(touch.touching)
        XCTAssertTrue(touch.changed(), "after a cancel the next touch going down is reported again")
        touch.reset()
        XCTAssertEqual(touch, VoiceControlTouch(), "back to its start")
    }

    func testASecondPressCancelsAndNothingReachesTheDoor() {
        bringUp()
        press()
        let old = ears.starts.last!.epoch
        press()
        XCTAssertFalse(model.voiceControl.listening)
        XCTAssertEqual(listen("cancelled")?["reason"] as? String, "tapped_again")
        XCTAssertEqual(result, .ready)
        ears.send(.transcript("前進一點", final: true, capturedAt: 0), epoch: old)
        ears.send(.ended(.finalResult), epoch: old)
        XCTAssertTrue(door.isEmpty)
        XCTAssertEqual(ears.starts.count, 1, "the second press started nothing")
    }

    /// A finger resting on the gear: let go first, NO, nothing started, and nothing starts after the finger lifts
    /// until the next press.
    func testWithAFingerOnTheGearThePressSaysLetGoFirst() {
        bringUp()
        touch(.began, id: 1, at: gear)
        XCTAssertTrue(model.controller.holdsAnything)
        let mark = model.cueLog.count
        press()
        XCTAssertTrue(ears.starts.isEmpty)
        XCTAssertEqual(result.outcome, .held)
        XCTAssertEqual(line1, OperatingWords.reason(.letGoFirst))
        XCTAssertEqual(line1, "先放開")
        XCTAssertEqual(line2, "")
        XCTAssertEqual(cues(since: mark), [.voiceControl(.notNow)])
        XCTAssertEqual(listen("not_now")?["why"] as? String, "held")
        touch(.cancelled, id: 1, at: gear)
        XCTAssertTrue(ears.starts.isEmpty, "what held at the press starts nothing when it no longer holds")
        // The gear's own set changes after the touch's refresh, which still saw the finger; the app's 30 Hz tick is
        // the next refresh, so one tick brings the line back.
        run(ms: 33)
        XCTAssertEqual(result, .ready, "let go first is stale once nothing is held, at the next tick at the latest")
        press()
        XCTAssertEqual(ears.starts.count, 1)
    }

    /// The gate failing (the app's own speech in progress): not now, NO, nothing started.
    func testWithTheGateFailingThePressSaysNotNow() {
        bringUp()
        cueSpeech.holds = true
        model.raise(.refused(.noLink))
        XCTAssertFalse(model.voiceListenAllowed)
        let mark = model.cueLog.count
        press()
        XCTAssertTrue(ears.starts.isEmpty)
        XCTAssertEqual(result.outcome, .notNow)
        XCTAssertEqual(line1, "現在不行")
        XCTAssertEqual(cues(since: mark), [.voiceControl(.notNow)])
        XCTAssertEqual(listen("not_now")?["why"] as? String, "gate")
        XCTAssertEqual(model.operating.state, .refused(.noLink), "the state word stays the refusal's")
    }

    /// The listen starts outside the controller's step: a recogniser that fails inside the call that starts it finds
    /// no step running, and the control says the voice is not available, pointing at Siri and Dictation.
    func testTheListenStartsOutsideTheControllersStep() {
        bringUp()
        var insideAStep: [Bool] = []
        ears.onStartCall = { [unowned self] in insideAStep.append(model.controller.runningAStep) }
        ears.failsOnStart = .unavailable
        let mark = model.cueLog.count
        press()
        XCTAssertEqual(insideAStep, [false])
        XCTAssertEqual(result.outcome, .couldNotStart(.unavailable))
        XCTAssertEqual(line1, "語音不能用")
        XCTAssertEqual(line2, "請開啟 Siri 與聽寫")
        XCTAssertEqual(cues(since: mark), [.voiceControl(.notNow)], "felt, not spoken")
        XCTAssertEqual(listen("not_started")?["failure"] as? String, "unavailable")
        XCTAssertEqual(listen("started")?["n"] as? Int, listen("not_started")?["n"] as? Int, "one listen's number")
        ears.failsOnStart = .audio
        press()
        XCTAssertEqual(line2, "", "another failure names no setting")
    }

    /// A press while another user's listen holds the listener: this listen could not start, felt and not spoken, with
    /// no number and the failure `busy`; nothing new reaches the recogniser.
    func testAPressWhileAnotherListenHoldsTheListener() {
        bringUp()
        XCTAssertNotNil(model.voiceListener.start(for: .check, language: "zh-TW", handBack: { _, _ in }))
        XCTAssertEqual(ears.starts.count, 1)
        XCTAssertFalse(model.voiceControl.listening)
        let mark = model.cueLog.count
        press()
        XCTAssertEqual(ears.starts.count, 1, "nothing new started")
        XCTAssertEqual(result, VoiceControlResult(outcome: .couldNotStart(nil), heard: nil))
        XCTAssertEqual(line1, "語音不能用")
        XCTAssertEqual(line2, "")
        XCTAssertEqual(cues(since: mark), [.voiceControl(.notNow)], "felt, not spoken")
        XCTAssertTrue(listen("not_started")?["n"] is NSNull, "no number")
        XCTAssertEqual(listen("not_started")?["failure"] as? String, "busy")
        XCTAssertNil(listen("started"))
        XCTAssertEqual(model.voiceListener.user, .check, "the other listen goes on")
    }

    /// The step's own judgement of a lift, asked alone: start with nothing held and the gate holding; something held
    /// says let go first; a gate that does not hold says not now.
    func testTheStepAsksTheGateItself() {
        bringUp()
        XCTAssertEqual(model.judgeVoiceLift(holding: false), .start)
        XCTAssertEqual(model.judgeVoiceLift(holding: true), .held)
        cueSpeech.holds = true
        model.raise(.refused(.noLink))
        XCTAssertFalse(model.voiceListenAllowed)
        XCTAssertEqual(model.judgeVoiceLift(holding: false), .notNow, "the gate inside the step")
    }

    /// A lift asked from inside a controller step (here the door's step, refusing a phrase silently) is judged by its
    /// own step later in the same drain and acted on at the next turn of the main queue. What changed in between is
    /// asked again before a listen starts: the control gone, something held, or the gate, each alone, starts nothing.
    /// The control gone shows and plays nothing and is written `control_gone`; something held says let go first and is
    /// written `held`; the gate says not now and is written `gate`; both play NO.
    func testTheDeferredStartAsksAgain() {
        struct Case {
            let name: String
            let change: (VoiceControlTests) -> Void
            let drawn: Bool
            let outcome: VoiceControlResult.Outcome
            let why: String
            /// The press's NO played.
            let felt: Bool
        }
        let cases = [
            Case(
                name: "the control gone", change: { $0.model.controlMode = .buttons }, drawn: false, outcome: .ready,
                why: "control_gone", felt: false),
            Case(
                name: "a finger on the gear", change: { $0.touch(.began, id: 1, at: $0.gear) }, drawn: true,
                outcome: .held, why: "held", felt: true),
            Case(
                name: "the gate",
                change: {
                    $0.cueSpeech.holds = true
                    $0.model.raise(.refused(.noLink))
                }, drawn: true, outcome: .notNow, why: "gate", felt: true),
        ]
        for c in cases {
            let name = c.name
            let change = c.change
            bringUp()
            var judged: OperatingController.VoiceLift?
            var lifted = false
            model.onSpokenEvent = { [unowned self] kind, details in
                door.append((kind, details))
                guard !lifted else { return }
                lifted = true
                XCTAssertTrue(model.controller.runningAStep, name)
                // Queued ahead of the lift's own turn, after the lift's step has judged it.
                DispatchQueue.main.async {
                    judged = self.model.judgeVoiceLift(holding: self.model.controller.holdsAnything)
                    change(self)
                }
                model.voiceControlLift()
            }
            let mark = model.cueLog.count
            model.controller.spoken(.move(.forward, .centimetres(0)))
            XCTAssertEqual(doorSaid("refused")?["reason"] as? String, "no_distance", name)
            waitUntil("the lift acted: \(name)") { self.listen("not_now") != nil || !self.ears.starts.isEmpty }
            XCTAssertEqual(judged, .start, "\(name): the step's judgement was start")
            XCTAssertTrue(ears.starts.isEmpty, "\(name): nothing starts")
            XCTAssertEqual(model.voiceControlDrawn, c.drawn, "\(name): drawn")
            XCTAssertEqual(result.outcome, c.outcome, name)
            XCTAssertEqual(listen("not_now")?["why"] as? String, c.why, name)
            XCTAssertEqual(
                cues(since: mark).filter { $0 == .voiceControl(.notNow) }.count, c.felt ? 1 : 0, "\(name): NO")
        }
    }

    /// The hand-over's precondition: the door answers before the hand-over returns only outside a controller step. A
    /// result that arrives inside one (here the door's step, refusing a phrase silently) hands nothing over: the
    /// precondition reports, the arm stays, and the control says not now, felt only.
    func testAResultInsideAStepHandsNothingOver() {
        bringUp()
        var failed: [String] = []
        model.voiceControl.preconditionFailed = { failed.append($0) }
        press()
        XCTAssertTrue(model.voiceControl.listening)
        var heard = false
        model.onSpokenEvent = { [unowned self] kind, details in
            door.append((kind, details))
            guard !heard else { return }
            heard = true
            XCTAssertTrue(model.controller.runningAStep)
            ears.hear("前進一點", final: true)
        }
        let mark = model.cueLog.count
        model.controller.spoken(.move(.forward, .centimetres(0)))
        XCTAssertEqual(failed.count, 1, "the precondition reports")
        XCTAssertEqual(doorSaid("refused")?["reason"] as? String, "no_distance")
        XCTAssertNil(doorSaid("accepted"), "nothing reached the door")
        XCTAssertFalse(model.controller.spokenHoldLive, "the arm stays")
        XCTAssertEqual(result, VoiceControlResult(outcome: .notNow, heard: "前進一點"))
        XCTAssertEqual(listen("outcome")?["result"] as? String, "not_now")
        XCTAssertEqual(listen("outcome")?["reason"] as? String, "inside_a_step")
        XCTAssertEqual(cues(since: mark), [.voiceControl(.notNow)], "felt, not spoken")
    }

    /// Each cancel ends the listen and nothing reaches the door, also when the old listen's result arrives afterwards.
    func testEachCancelEndsTheListenAndNothingReachesTheDoor() {
        let cancels: [(String, String, (VoiceControlTests) -> Void)] = [
            ("a cue", "cue_audio", { $0.model.raise(.refused(.noLink)) }),
            ("a volume key", "volume_key", { $0.model.keyEvent(.upper, down: true) }),
            ("a touch", "input", { $0.touch(.began, id: 7, at: $0.surfaceMiddle) }),
            ("the screen left", "left_screen", { $0.model.operatingScreenLeft() }),
            ("the app inactive", "app_inactive", { $0.model.activeChanged(false) }),
            ("the scene reset", "scene_reset", { $0.model.controller.sceneReset() }),
            ("a reset in practice", "scene_reset", { $0.model.runReset() }),
            ("the camera", "camera_stopped", { $0.model.controller.cameraInterrupted(true) }),
            ("the switch", "switch_off", { $0.model.setVoiceSwitch(.control, on: false, save: false) }),
        ]
        for (name, reason, cancel) in cancels {
            bringUp()
            press()
            XCTAssertTrue(model.voiceControl.listening, name)
            let old = ears.starts.last!.epoch
            cancel(self)
            XCTAssertFalse(model.voiceControl.listening, name)
            XCTAssertNil(model.voiceListener.user, name)
            XCTAssertEqual(listen("cancelled")?["reason"] as? String, reason, name)
            XCTAssertEqual(listen("cancelled")?["n"] as? Int, old, name)
            ears.send(.transcript("前進一點", final: true, capturedAt: 0), epoch: old)
            ears.send(.ended(.finalResult), epoch: old)
            XCTAssertTrue(door.isEmpty, "\(name): nothing reaches the door")
            XCTAssertNil(listen("ended"), "\(name): no ending for a cancelled listen")
        }
    }

    /// The screen changing size (a fold or an unfold) ends a listen in progress, as a camera stop does: the phrase
    /// said before the fold and recognised after it starts no move.
    func testASizeChangeEndsTheListenAndItsLateResultStartsNothing() {
        bringUp()
        press()
        XCTAssertTrue(model.voiceControl.listening)
        let old = ears.starts.last!.epoch
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        XCTAssertFalse(model.voiceControl.listening)
        XCTAssertNil(model.voiceListener.user)
        XCTAssertEqual(listen("cancelled")?["reason"] as? String, "surface_resized")
        ears.send(.transcript("前進一點", final: true, capturedAt: 0), epoch: old)
        ears.send(.ended(.finalResult), epoch: old)
        XCTAssertTrue(door.isEmpty, "nothing reaches the door")
        XCTAssertFalse(model.session.state.armMoving, "no move starts")
    }

    // MARK: What a listen hands back (item 6)

    func testWhatAListenHandsBack() {
        bringUp()
        // A final result.
        speak("前進一點")
        XCTAssertEqual(doorSaid("accepted")?["command"] as? String, "move_forward_little")
        XCTAssertEqual(listen("ended")?["ended_by"] as? String, "final_result")
        XCTAssertEqual(listen("ended")?["parsed"] as? String, "move_forward_little")
        XCTAssertEqual(listen("ended")?["reached_limit"] as? Bool, false)
        model.voiceControlDown()
        model.voiceControlLift()
        sentences.waiting.forEach { _ in sentences.startNext() }
        sentences.finishSpeaking()
        waitUntil("quiet") { self.model.voiceListenAllowed }

        // The last partial when there is no final, ended at a phrase end.
        door = []
        press()
        ears.hear("夾緊")
        ears.send(.ended(.phraseEnd))
        XCTAssertEqual(doorSaid("accepted")?["command"] as? String, "close")
        XCTAssertEqual(listen("ended")?["ended_by"] as? String, "phrase_end")
        XCTAssertEqual(listen("ended")?["heard"] as? String, "夾緊")
        press()
        waitUntil("quiet") { self.model.voiceListenAllowed }

        // No speech after a partial: nothing heard.
        door = []
        var mark = model.cueLog.count
        press()
        ears.hear("前進一點")
        ears.send(.ended(.noSpeech))
        XCTAssertTrue(door.isEmpty)
        XCTAssertEqual(result.outcome, .nothingHeard)
        XCTAssertEqual(line1, "沒聽到")
        XCTAssertEqual(line2, "例如「前進一點」")
        XCTAssertEqual(cues(since: mark), [.voiceControl(.nothingHeard)])
        XCTAssertEqual(listen("ended")?["ended_by"] as? String, "no_speech")
        XCTAssertEqual(listen("outcome")?["result"] as? String, "nothing_heard")
        waitUntil("quiet") { self.model.voiceListenAllowed }

        // The limit: not understood, even with a table phrase as text.
        mark = model.cueLog.count
        press()
        ears.send(.reachedLimit)
        ears.hear("前進一點", final: true, endedBy: .limit)
        XCTAssertTrue(door.isEmpty, "the limit reaches neither parse nor the door")
        XCTAssertEqual(result.outcome, .notUnderstood)
        XCTAssertEqual(line1, "沒聽懂「前進一點」")
        XCTAssertEqual(line2, "例如「前進一點」")
        XCTAssertEqual(cues(since: mark), [.voiceControl(.notUnderstood)])
        XCTAssertEqual(listen("ended")?["reached_limit"] as? Bool, true)
        XCTAssertEqual(listen("ended")?["parsed"] as? String, "none")
        XCTAssertEqual(listen("ended")?["ended_by"] as? String, "limit")
        waitUntil("quiet") { self.model.voiceListenAllowed }

        // The limit flag beside another ending.
        press()
        ears.send(.reachedLimit)
        ears.hear("前進一點", final: true, endedBy: .finalResult)
        XCTAssertTrue(door.isEmpty)
        XCTAssertEqual(result.outcome, .notUnderstood)
        waitUntil("quiet") { self.model.voiceListenAllowed }

        // A text that is no phrase.
        press()
        ears.hear("網上一點", final: true)
        XCTAssertTrue(door.isEmpty)
        XCTAssertEqual(result, VoiceControlResult(outcome: .notUnderstood, heard: "網上一點"))
        waitUntil("quiet") { self.model.voiceListenAllowed }

        // An empty text: nothing heard.
        press()
        ears.hear("", final: true)
        XCTAssertEqual(result.outcome, .nothingHeard)
        waitUntil("quiet") { self.model.voiceListenAllowed }

        // A system cancel and a failure after the start, each with a table phrase as partial: say it again.
        for (name, end) in [("system cancel", AxisSpeechEvent.ended(.cancelled)), ("failure", .failed(.audio))] {
            mark = model.cueLog.count
            press()
            ears.hear("後退一點")
            ears.send(end)
            XCTAssertTrue(door.isEmpty, name)
            XCTAssertEqual(result.outcome, .brokeOff, name)
            XCTAssertEqual(line1, "再說一次", name)
            XCTAssertEqual(line2, "", name)
            XCTAssertEqual(cues(since: mark), [.voiceControl(.sayAgain)], name)
            XCTAssertEqual(listen("ended")?["heard"] as? String, "後退一點", name)
            XCTAssertEqual(listen("ended")?["parsed"] as? String, "none", name)
            XCTAssertEqual(listen("outcome")?["result"] as? String, "broke_off", name)
            waitUntil("quiet") { self.model.voiceListenAllowed }
        }
        XCTAssertEqual(listens.filter { $0.kind == "ended" }.last?.details["failure"] as? String, "audio")
        XCTAssertEqual(
            listens.filter { $0.kind == "ended" }.dropLast().last?.details["failure"] as? String, "cancelled")

        // A failure before the start.
        ears.startsListening = false
        press()
        ears.send(.failed(.permission))
        XCTAssertEqual(result.outcome, .couldNotStart(.permission))
        XCTAssertEqual(line1, "語音不能用")
        XCTAssertEqual(listen("not_started")?["failure"] as? String, "permission")
    }

    // MARK: The hand-over (item 7)

    /// Every wording of the table reaches the door as its command.
    func testEveryWordingReachesTheDoorAsItsCommand() {
        bringUp()
        for (phrase, command) in VoiceCommand.variants {
            door = []
            speak(phrase)
            let said = door.first { $0.kind == "accepted" || $0.kind == "refused" }
            XCTAssertEqual(said?.details["command"] as? String, command.code, phrase)
            // The control's press ends a hold the door started; its lift does nothing.
            model.voiceControlDown()
            model.voiceControlLift()
            XCTAssertFalse(model.controller.spokenHoldLive, phrase)
            waitUntil("quiet after \(phrase)") { self.model.voiceListenAllowed }
        }
    }

    /// For the six directions "a little" and "one centimetre" show and say the same sentence, the distance from the
    /// profile; a move is said back once, after the acceptance; the jaws are not said back; a refused command never.
    func testTheSentenceAndTheLine() {
        bringUp()
        for direction in VoiceDirection.allCases {
            let words = VoiceCommand.variants.filter {
                $0.command == .move(direction, .little) || $0.command == .move(direction, .centimetres(1))
            }.map(\.phrase)
            var shown: Set<String> = []
            for phrase in words {
                let handed = sentences.handed.count
                let acceptedAt = door.count
                speak(phrase)
                XCTAssertEqual(door.dropFirst(acceptedAt).first?.kind, "accepted", phrase)
                XCTAssertEqual(sentences.handed.count, handed + 1, "\(phrase): said back once")
                XCTAssertEqual(sentences.handed.last, line1, "\(phrase): the line shows the sentence said")
                XCTAssertEqual(line2, "聽到「\(phrase)」", phrase)
                shown.insert(line1)
                model.voiceControlDown()
                model.voiceControlLift()
                waitUntil("quiet") { self.model.voiceListenAllowed }
            }
            XCTAssertEqual(shown.count, 1, "\(direction): \(shown)")
        }
        XCTAssertEqual(
            VoiceControlWords.line1(
                VoiceControlResult(outcome: .accepted(.move(.forward, .little)), heard: "往前一公分"),
                voice: model.profile.voice), "前進 1 公分。")

        let handed = sentences.handed.count
        speak("夾緊")
        XCTAssertEqual(doorSaid("accepted")?["hold"] as? String, "jaws")
        XCTAssertEqual(line1, "夾緊。")
        XCTAssertEqual(sentences.handed.count, handed, "the jaws are not said back")
        model.voiceControlDown()
        model.voiceControlLift()
        waitUntil("quiet") { self.model.voiceListenAllowed }

        speak("再一點")
        XCTAssertNil(door.last { $0.kind == "accepted" && $0.details["command"] as? String == "again" })
        XCTAssertEqual(doorSaid("refused")?["reason"] as? String, "say_direction_first")
        XCTAssertEqual(sentences.handed.count, handed, "a refused command is never said back")
    }

    /// In the English interface the line and the sentence are English and the example stays the Chinese phrase.
    func testTheEnglishInterface() {
        L10n.language = .en
        bringUp()
        XCTAssertEqual(line1, "Tap to speak")
        XCTAssertEqual(line2, "For example 「前進一點」")
        speak("往前一公分")
        XCTAssertEqual(line1, "Forward 1 cm.")
        XCTAssertEqual(line2, "Heard 「往前一公分」")
        XCTAssertEqual(sentences.handed.last, "Forward 1 cm.")
    }

    // MARK: The sentence and its move (item 8)

    /// A cue that cuts the sentence does not end the move; the move's own ending (unmeasured, in practice) leaves a
    /// sentence alone.
    func testACueThatCutsTheSentenceDoesNotEndTheMove() {
        bringUp()
        speak("前進一點")
        XCTAssertEqual(sentences.waiting.count, 1)
        model.raise(.refused(.noLink))
        XCTAssertEqual(sentences.stopped.count, 1, "the cue cut the sentence")
        XCTAssertTrue(model.controller.spokenHoldLive, "the move goes on")
        runToTheEnd()
        XCTAssertEqual(doorSaid("ended")?["verdict"] as? String, "unmeasured")

        waitUntil("quiet") { self.model.voiceListenAllowed }
        speak("後退一點")
        sentences.startNext()
        runToTheEnd()
        XCTAssertEqual(doorSaid("ended")?["verdict"] as? String, "unmeasured")
        XCTAssertNotNil(sentences.speaking, "unmeasured leaves the sentence to finish")
        XCTAssertEqual(line1, "後退 1 公分。", "and the line")
    }

    /// Each ending in practice other than arrived and unmeasured cuts the sentence, before the synthesiser started it
    /// and while it is said, and it is not heard afterwards.
    func testEachOtherEndingCutsTheSentence() {
        let endings: [(String, String, (VoiceControlTests) -> Void)] = [
            ("the control pressed", "input", { $0.model.voiceControlDown() }),
            ("a volume key", "input", { $0.model.keyEvent(.upper, down: true) }),
            ("a touch", "input", { $0.touch(.began, id: 9, at: $0.surfaceMiddle) }),
            ("STOP", "stop", { $0.model.send(.stop) }),
            ("the app inactive", "app_inactive", { $0.model.activeChanged(false) }),
            ("the camera", "camera_stopped", { $0.model.controller.cameraInterrupted(true) }),
            ("a reset", "scene_reset", { $0.model.controller.sceneReset() }),
        ]
        for started in [false, true] {
            for (name, verdict, end) in endings {
                bringUp()
                speak("往左一點")
                let id = started ? sentences.waiting.first!.id : nil
                if started { sentences.startNext() }
                end(self)
                let what = "\(name), started \(started)"
                XCTAssertEqual(doorSaid("ended")?["verdict"] as? String, verdict, what)
                XCTAssertEqual(sentences.stopped.count, 1, "\(what): cut")
                XCTAssertTrue(sentences.waiting.isEmpty, what)
                XCTAssertNil(sentences.speaking, what)
                if let id { XCTAssertEqual(sentences.stopped, [id], what) }
                sentences.startNext()
                XCTAssertTrue(sentences.started.count == (started ? 1 : 0), "\(what): never heard afterwards")
                XCTAssertEqual(result, .ready, "\(what): ready again")
            }
        }
    }

    func testTheSwitchGoingOffCutsTheSentence() {
        bringUp()
        speak("往上一點")
        sentences.startNext()
        model.setVoiceSwitch(.control, on: false, save: false)
        XCTAssertEqual(sentences.stopped.count, 1)
        XCTAssertNil(sentences.speaking)
        XCTAssertEqual(result, .ready)
    }

    /// Cutting a move's sentence leaves a cue's speech whole, and a late report of a cut sentence leaves a later move's
    /// sentence whole.
    func testCuttingASentenceLeavesOtherSpeechWhole() {
        bringUp()
        speak("往右一點")
        sentences.startNext()
        cueSpeech.holds = true
        // A cue sentence handed to the cues' synthesiser cuts the sentence; the cue's speech stays whole when the move
        // ends.
        model.raise(.refused(.posture))
        XCTAssertEqual(cueSpeech.speaking.count, 1)
        let first = sentences.stopped.first
        XCTAssertNotNil(first)
        model.voiceControlDown()
        XCTAssertFalse(model.controller.spokenHoldLive)
        XCTAssertEqual(cueSpeech.speaking.count, 1, "the cue's speech is whole")
        cueSpeech.finish()
        cueSpeech.holds = false
        model.voiceControlLift()
        waitUntil("quiet") { self.model.voiceListenAllowed }

        speak("往下一點")
        let second = sentences.waiting.first!.id
        sentences.startNext()
        sentences.reportLate(first!)
        XCTAssertEqual(sentences.speaking, second, "the later sentence is whole")
        XCTAssertFalse(model.voiceListenAllowed, "and still counts as the app's audio")
        XCTAssertFalse(sentences.stopped.contains(second))
    }

    // MARK: Refusals (item 9)

    /// Each refusal's first line, from the typed refusal, in both languages.
    func testEachRefusalsLineInBothLanguages() {
        let voice = TestProfiles.so101.voice
        let refusals: [(SpokenRefusal, String, String)] = [
            (.voice(.sayDirectionFirst), "先說方向", "Say a direction first"),
            (.voice(.longerThanLargestStep), "最多 3 公分", "At most 3 cm"),
            (.tooFarFromTarget, "離目標太遠", "Too far from the target"),
            (.input(.noLink), "沒有連線", "No link"),
            (.wait, "請稍等", "Wait"),
            (.alreadyGripping, "已經夾住了", "Already gripping"),
            (.notStarted(.busy), "請稍等", "Wait"),
            (.notStarted(nil), "現在不行", "Not now"),
            (.engaged, "先放開", "Let go first"),
            (.notOperating, "現在不行", "Not now"),
            (.voice(.noDistance), "現在不行", "Not now"),
            (.voice(.notAvailable), "現在不行", "Not now"),
            (.notAvailable, "現在不行", "Not now"),
            (.notInThisMode, "現在不行", "Not now"),
        ]
        for (refusal, chinese, english) in refusals {
            let shown = VoiceControlResult(outcome: .refused(refusal), heard: "前進一點")
            L10n.language = .zhHant
            XCTAssertEqual(VoiceControlWords.line1(shown, voice: voice), chinese, refusal.code)
            XCTAssertEqual(
                VoiceControlWords.line2(shown, example: VoiceControlModel.examples[0]), "聽到「前進一點」", refusal.code)
            L10n.language = .en
            XCTAssertEqual(VoiceControlWords.line1(shown, voice: voice), english, refusal.code)
        }
        let spoken: [(VoiceFeedback, String, String)] = [
            (.nothingHeard, "沒聽到。", "Nothing heard."), (.notUnderstood, "沒聽懂。", "Not understood."),
            (.sayAgain, "再說一次。", "Say it again."), (.sayDirectionFirst, "先說方向。", "Say a direction first."),
            (.tooLong, "距離太長。", "That distance is too long."),
            (.tooFar, "離目標太遠，先用手靠近。", "Too far from the target. Get closer by hand."),
            (.tryAnotherWay, "換個方式移。", "Trying another way."),
        ]
        for (feedback, chinese, english) in spoken {
            let phrases = CueTable.phrases(for: .voiceControl(feedback))
            L10n.language = .zhHant
            XCTAssertEqual(SpeechText.string(phrases), chinese, "\(feedback)")
            L10n.language = .en
            XCTAssertEqual(SpeechText.string(phrases), english, "\(feedback)")
        }
    }

    /// An arm whose largest step is 2 cm: three centimetres is refused, the line says at most 2 cm and "That distance
    /// is too long." is said.
    func testTheLargestStepFromTheProfile() {
        var profile = TestProfiles.so101
        profile.voice?.maxStepM = 0.02
        bringUp(profile: profile)
        let mark = model.cueLog.count
        speak("前進3公分")
        XCTAssertEqual(doorSaid("refused")?["reason"] as? String, "longer_than_largest_step")
        XCTAssertEqual(line1, "最多 2 公分")
        XCTAssertEqual(line2, "聽到「前進3公分」")
        XCTAssertEqual(cues(since: mark), [.voiceControl(.tooLong)])
        XCTAssertEqual(listen("outcome")?["result"] as? String, "refused")
        XCTAssertEqual(listen("outcome")?["reason"] as? String, "longer_than_largest_step")
        XCTAssertEqual(model.operating.state, .ready, "the state word is not replaced")
    }

    /// A refusal's line comes from the refusal, not from an older refusal the screen still shows.
    func testARefusalsLineWhileTheScreenShowsAnOlderRefusal() {
        bringUp()
        model.raise(.refused(.posture))
        XCTAssertEqual(model.operating.state, .refused(.posture))
        waitUntil("quiet") { self.model.voiceListenAllowed }
        speak("再一點")
        XCTAssertEqual(line1, "先說方向")
    }

    // MARK: Endings (item 10)

    /// Arrived, unmeasured and every jaw ending leave the line; time limit and blocked say the move did not get there;
    /// every other ending returns the control to ready. The jaws' own time limit, in practice, leaves the line.
    func testWhatEachEndingDoesToTheControl() {
        let keep: [SpokenEnding] = [
            .move(.arrived), .move(.unmeasured), .jaws(.contact), .jaws(.still), .jaws(.fullyOpen), .jaws(.timeLimit),
        ]
        for ending in keep { XCTAssertEqual(VoiceControlModel.afterEnding(ending), .keep, ending.code) }
        for ending in [SpokenEnding.move(.timeLimit), .move(.blocked)] {
            XCTAssertEqual(VoiceControlModel.afterEnding(ending), .stoppedShort, ending.code)
        }
        let ready: [SpokenEnding] = [
            .input, .stop, .linkLost, .slowLink, .leftScreen, .appInactive, .cameraStopped, .sceneReset, .endedByLink,
        ]
        for ending in ready { XCTAssertEqual(VoiceControlModel.afterEnding(ending), .ready, ending.code) }

        bringUp()
        speak("夾緊")
        let mark = model.cueLog.count
        runToTheEnd()
        XCTAssertEqual(doorSaid("ended")?["verdict"] as? String, "time_limit")
        XCTAssertEqual(line1, "夾緊。", "the jaws' time limit leaves the line")
        XCTAssertFalse(cues(since: mark).contains { if case .voiceControl = $0 { true } else { false } })
    }

    /// A move ending at its time limit or blocked, told to the control as the door tells it: the line says it did not
    /// get there with what was heard, the sentence is cut, and nothing new is said.
    func testAMoveThatStoppedShort() {
        for verdict in [SpokenStep.Verdict.timeLimit, .blocked] {
            bringUp()
            speak("前進一點")
            let mark = model.cueLog.count
            model.voiceControl.doorSaid(
                .ended(
                    .move(.forward, .little), .move, .move(verdict),
                    SpokenEndFacts(commandedMm: 6, measuredMm: 5, durationMs: 900, readings: 4)))
            XCTAssertEqual(line1, "沒走完", "\(verdict)")
            XCTAssertEqual(line2, "聽到「前進一點」", "\(verdict)")
            XCTAssertEqual(sentences.stopped.count, 1, "\(verdict): the sentence is cut")
            XCTAssertEqual(cues(since: mark), [], "\(verdict): nothing new is said")
        }
    }

    // MARK: The control during a spoken hold (item 11)

    /// The control pressed during a spoken move, and during a spoken jaw hold, ends it at the touch going down; the
    /// lift, or a drag out, starts nothing; the next press listens.
    func testThePressEndsASpokenHoldAtTheTouchGoingDown() {
        for phrase in ["前進一點", "張開"] {
            bringUp()
            speak(phrase)
            XCTAssertTrue(model.controller.spokenHoldLive, phrase)
            let starts = ears.starts.count
            model.voiceControlDown()
            XCTAssertFalse(model.controller.spokenHoldLive, "\(phrase): ended at the touch going down")
            XCTAssertEqual(doorSaid("ended")?["verdict"] as? String, "input", phrase)
            model.voiceControlLift()
            XCTAssertEqual(ears.starts.count, starts, "\(phrase): the lift starts nothing")
            model.voiceControlDown()
            XCTAssertEqual(ears.starts.count, starts, "\(phrase): a drag out after that starts nothing")
            waitUntil("quiet") { self.model.voiceListenAllowed }
            press()
            XCTAssertEqual(ears.starts.count, starts + 1, "\(phrase): the next press listens")
        }
    }

    /// A press that began during the listen and lifts after its own command was accepted does nothing: the line stays
    /// the accepted one, no NO, no record line, no listen.
    func testAPressBegunDuringTheListenDoesNothingAfterTheCommand() {
        bringUp()
        press()
        model.voiceControlDown()
        ears.hear("後退一點", final: true)
        XCTAssertTrue(model.controller.spokenHoldLive)
        let shown = result
        XCTAssertEqual(shown.outcome, .accepted(.move(.back, .little)))
        let mark = model.cueLog.count
        let lines = listens.count
        model.voiceControlLift()
        XCTAssertTrue(model.controller.spokenHoldLive, "the move goes on")
        XCTAssertEqual(ears.starts.count, 1)
        XCTAssertEqual(result, shown, "the line does not change")
        XCTAssertEqual(cues(since: mark), [], "no NO")
        XCTAssertEqual(listens.count, lines, "no record line")
        XCTAssertNil(listen("not_now"))
    }

    // MARK: What clears a result (item 12)

    func testAResultIsClearedByEachOfItsEnds() {
        let clears: [(String, (VoiceControlTests) -> Void)] = [
            ("a new listen", { $0.press() }),
            ("a hold by hand", { $0.model.keyEvent(.upper, down: true) }),
            ("a mode change", { $0.model.controlMode = .keyTurns }),
            ("the screen left", { $0.model.operatingScreenLeft() }),
            ("the switch off", { $0.model.setVoiceSwitch(.control, on: false, save: false) }),
        ]
        for (name, clear) in clears {
            bringUp()
            speak("網上一點")
            XCTAssertEqual(result.outcome, .notUnderstood, name)
            waitUntil("quiet") { self.model.voiceListenAllowed }
            clear(self)
            XCTAssertTrue([.ready, .listening].contains(result.outcome), "\(name): \(result)")
        }
    }

    /// A press while a volume key holds says let go first, and the line stays while the key holds; once the key lifts
    /// and nothing is held, the control is ready again, by the state brought up to date and no timer.
    func testAPressWhileAKeyHoldsSaysLetGoFirstUntilTheKeyLifts() {
        bringUp()
        model.keyEvent(.upper, down: true)
        XCTAssertTrue(model.controller.holdsAnything, "a key holds")
        press()
        XCTAssertTrue(ears.starts.isEmpty)
        XCTAssertEqual(result, VoiceControlResult(outcome: .held, heard: nil))
        XCTAssertEqual(line1, "先放開")
        run(ms: 500)
        XCTAssertTrue(model.controller.holdsAnything, "the key still holds")
        XCTAssertEqual(result.outcome, .held, "the line stays while the key holds")
        XCTAssertEqual(line1, "先放開")
        model.keyEvent(.upper, down: false)
        XCTAssertFalse(model.controller.holdsAnything, "nothing is held")
        XCTAssertEqual(result, .ready, "the key lifted: ready again")
        XCTAssertEqual(line1, VoiceControlWords.line1(.ready, voice: model.profile.voice))
    }

    /// The door's "Let go first." for a command that met a key's hold stays on the control while the key holds: a hold
    /// that is not a spoken one clears a result as it starts, and this one started before the refusal. Once the key
    /// lifts and nothing is held, the control is ready again.
    func testTheDoorsLetGoFirstStaysWhileAKeyHolds() {
        bringUp()
        model.voiceControl.handOver = { [unowned self] command in
            model.keyEvent(.upper, down: true)
            XCTAssertNotNil(model.operating.engaged, "a key holds")
            model.controller.spoken(command)
        }
        speak("前進一點")
        XCTAssertEqual(doorSaid("refused")?["reason"] as? String, "engaged")
        XCTAssertNotNil(model.operating.engaged, "the key still holds")
        XCTAssertEqual(result, VoiceControlResult(outcome: .refused(.engaged), heard: "前進一點"))
        XCTAssertEqual(line1, "先放開")
        run(ms: 500)
        XCTAssertNotNil(model.operating.engaged, "the key still holds")
        XCTAssertEqual(result.outcome, .refused(.engaged), "the line stays while the key holds")
        model.keyEvent(.upper, down: false)
        XCTAssertFalse(model.controller.holdsAnything, "nothing is held")
        XCTAssertEqual(result, .ready, "the key lifted: ready again")
    }

    /// Only a result that says to let go first returns to ready when nothing is held; any other stays until one of its
    /// own ends.
    func testOtherResultsStayWhenNothingIsHeld() {
        bringUp()
        speak("網上一點")
        XCTAssertEqual(result.outcome, .notUnderstood)
        XCTAssertFalse(model.controller.holdsAnything)
        run(ms: 500)
        XCTAssertEqual(result.outcome, .notUnderstood, "nothing held does not clear it")
    }

    // MARK: The record (item 13)

    func testTheRecordLinesShareTheListensNumber() {
        bringUp()
        speak("前進一點")
        let first = ears.starts.last!.epoch
        for kind in ["started", "ended", "outcome"] {
            XCTAssertEqual(listen(kind)?["n"] as? Int, first, kind)
        }
        XCTAssertEqual(listen("outcome")?["result"] as? String, "accepted")
        XCTAssertEqual(doorSaid("accepted")?["command"] as? String, "move_forward_little")
        model.voiceControlDown()
        model.voiceControlLift()
        waitUntil("quiet") { self.model.voiceListenAllowed }
        press()
        let second = ears.starts.last!.epoch
        press()
        XCTAssertEqual(listen("cancelled")?["n"] as? Int, second)
        press()
        let third = ears.starts.last!.epoch
        XCTAssertGreaterThan(second, first)
        XCTAssertGreaterThan(third, second, "not reused after a cancel")
        XCTAssertEqual(
            listens.map(\.kind),
            ["started", "ended", "outcome", "started", "cancelled", "started"])
        XCTAssertEqual(
            Set(AppModel.voiceListenTelemetry), ["not_started", "ended", "outcome"], "the lines sent as telemetry")
    }

    func testTheRecordAsWrittenToTheSessionLog() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceControl-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.log")
        bringUp()
        let record = SessionRecord(url: url)
        model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: cueSpeech,
            repeatBackSpeech: { [unowned self] in sentences }, pose: { TestPose.portrait }, liveLink: false,
            nowMs: { [unowned self] in clock }, inputClock: { [unowned self] in Double(clock) / 1000 },
            voiceCheckRecognizer: ears, voiceCheckAccess: VoiceCheckGate(now: .ready),
            voiceCheckAudio: VoiceCheckCategory(), voiceCheckOn: false, voiceControlOn: true, voiceContinuous: false,
            sessionRecord: record)
        model.surfaceChanged(width: 375, height: 667, safeTop: 20, safeBottom: 0)
        model.send(.connect)
        waitUntil("the app is quiet") { self.model.voiceListenAllowed }
        touch(.began, id: 1, at: gear)
        press()
        touch(.cancelled, id: 1, at: gear)
        speak("網上一點")
        record.flush()
        let log = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let n = ears.starts.last!.epoch
        XCTAssertTrue(log.contains("voice_listen not_now why=held"), log)
        XCTAssertTrue(log.contains("voice_listen started n=\(n)"), log)
        XCTAssertTrue(
            log.contains(
                "voice_listen ended ended_by=final_result failure=<null> heard=網上一點 latency_ms=<null> n=\(n) "
                    + "parsed=none reached_limit=false"), log)
        XCTAssertTrue(log.contains("voice_listen outcome n=\(n) reason=none result=not_understood"), log)
    }

    // MARK: The state word (item 14)

    func testNoSentenceOfTheFeatureReplacesTheStateWord() {
        bringUp()
        for feedback in VoiceFeedback.allCases {
            model.raise(.voiceControl(feedback))
            XCTAssertEqual(model.operating.state, .ready, "\(feedback)")
        }
    }
}
