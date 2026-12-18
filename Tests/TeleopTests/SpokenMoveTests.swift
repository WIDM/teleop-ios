import simd
import TeleopCore
import XCTest
@testable import Teleop

/// A socket that keeps what the app sends and lets the test speak for the server, stamped with the test's clock.
private final class SpokenWire: LinkTransport {
    var onText: ((String) -> Void)?
    var onClose: (() -> Void)?
    var sent: [[String: Any]] = []
    var time: () -> Int = { 0 }
    func open() {}
    func close() {}
    func send(_ text: String) {
        sent.append(try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any])
    }
    func server(_ type: String, seq: Int = 0, _ payload: [String: Any] = [:]) {
        let message: [String: Any] = ["v": 1, "type": type, "ts": time(), "seq": seq, "payload": payload]
        onText?(String(data: try! JSONSerialization.data(withJSONObject: message), encoding: .utf8)!)
    }
    func messages(_ type: String) -> [[String: Any]] { sent.filter { $0["type"] as? String == type } }
    func count(_ type: String) -> Int { messages(type).count }
}

/// The spoken door at the app over fake sockets on the test's clock: what it accepts and refuses and in which order,
/// the move it streams and every way it ends, the finger first, "a little more", the jaws, and the record. Readings come
/// on the listening connection, as during a hold on a real server.
final class SpokenMoveTests: XCTestCase {
    private var model: AppModel!
    private var wire: SpokenWire!
    private var observer: SpokenWire?
    private var clock = 10_000
    private var events: [(kind: String, details: [String: Any])] = []
    private var saved: [String: Any] = [:]
    private let keys = [AppModel.controlModeKey, AppModel.taskAidKey, AppModel.assistKey, AppModel.lockChoiceKey]
    /// The arm the scripted server reports, base frame: the gripper link and the tool point.
    private var arm = SIMD3<Double>(0.02, -0.14, 0.16)
    private var tool = SIMD3<Double>(0.03, -0.18, 0.07)
    /// The target the server reports, world frame; nil reports none.
    private var object: SIMD3<Double>?
    /// False: the phone is not tracked (ARKit gives no camera transform), with the camera running.
    private var tracked = true
    /// With voice fine control on (`bringUp(voice: true)`): the recogniser the test speaks for and the repeat-back
    /// player that starts nothing until told.
    private var ears: VoiceCheckEars?
    private var sentences: QueuedSpeech?

    override func setUp() {
        super.setUp()
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
    }

    override func tearDown() {
        model = nil
        wire = nil
        observer = nil
        UserDefaults.standard.removeObject(forKey: AppModel.assistKey)
        UserDefaults.standard.removeObject(forKey: AppModel.lockChoiceKey)
        for key in [AppModel.controlModeKey, AppModel.taskAidKey] { UserDefaults.standard.set(saved[key], forKey: key) }
        super.tearDown()
    }

    // MARK: Harness

    /// Standby on the operating screen with the link up and the listening connection up (unless `listening` is
    /// false), the server reporting the arm (unless `positions` is false), the target near it.
    private func bringUp(
        _ mode: ControlMode = .screenTurns, aids: Bool = false, tool calibrated: Bool = false,
        coordinated: Bool = false, profile: RobotProfile = TestProfiles.so101, live: Bool = true,
        listening: Bool = true, positions: Bool = true, lock: LockChoice = .off,
        record: SessionRecord = .shared, telemetry: Bool = false, voice: Bool = false, continuous: Bool = false
    ) {
        clock = 10_000
        events = []
        observer = nil
        arm = SIMD3(0.02, -0.14, 0.16)
        tool = SIMD3(0.03, -0.18, 0.07)
        tracked = true
        UserDefaults.standard.set(false, forKey: AppModel.taskAidKey)
        let ears = VoiceCheckEars()
        let sentences = QueuedSpeech()
        self.ears = voice ? ears : nil
        self.sentences = voice ? sentences : nil
        model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
            repeatBackSpeech: { sentences }, pose: { [unowned self] in tracked ? TestPose.portrait : nil },
            liveLink: live,
            makeTransport: { [unowned self] _ in
                let made = SpokenWire()
                made.time = { [unowned self] in clock }
                wire = made
                return made
            },
            makeObserverTransport: { [unowned self] _ in
                let made = SpokenWire()
                made.time = { [unowned self] in clock }
                observer = made
                return made
            },
            nowMs: { [unowned self] in clock }, inputClock: { [unowned self] in Double(clock) / 1000 },
            profile: profile, assistOn: aids, lockChoice: lock, voiceCheckRecognizer: ears,
            voiceCheckAccess: VoiceCheckGate(now: .ready), voiceCheckAudio: VoiceCheckCategory(), voiceCheckOn: false,
            voiceControlOn: voice, voiceContinuous: continuous, sessionRecord: record)
        model.onSpokenEvent = { [unowned self] in events.append(($0, $1)) }
        model.controlMode = mode
        model.surfaceChanged(width: 375, height: 667, safeTop: 20, safeBottom: 0)
        object = model.profile.frames.world(fromBase: pinch(arm: arm) + SIMD3(0.03, 0, 0))
        guard live else {
            model.send(.connect)
            return
        }
        model.session.state.serverAddress = "100.64.0.1:8765"
        model.connect()
        var welcome: [String: Any] = [:]
        if calibrated {
            welcome["control_points"] = ["link_origin", "tool"]
            welcome["tool_calibration_id"] = "test-tool"
        }
        if coordinated { welcome["tool_motion_modes"] = ["coordinated_height"] }
        if telemetry {
            welcome["telemetry_version"] = 1
            welcome["server_clock_id"] = "s"
            welcome["connection_id"] = "c"
        }
        wire.server("welcome", welcome)
        wire.server("state", positions ? statePayload() : ["estop": false, "ik": "ok", "gripper": "open"])
        if listening {
            observer?.server("welcome", ["session": "run-1"])
            observer?.server("state", positions ? statePayload() : ["estop": false, "ik": "ok", "gripper": "open"])
            XCTAssertTrue(model.link.observerUp)
        }
        events = []
    }

    /// The pinch point the app takes for the gripper link at `arm`, with the scripted tool point, base frame.
    private func pinch(arm: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3<Double>(
            model.profile.pinchPoint(gripper: SIMD3<Float>(arm), tool: SIMD3<Float>(tool), flexDeg: nil, rollDeg: nil)
                .point)
    }

    /// `ee`: false leaves out the gripper link, so the state reports only the tool point.
    private func statePayload(
        ik: String = "ok", jaw: Double? = nil, extra: [String: Any] = [:], ee: Bool = true
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "estop": false, "ik": ik, "gripper": "open", "tool_pos": [tool.x, tool.y, tool.z],
        ]
        if ee { payload["ee_pos"] = [arm.x, arm.y, arm.z] }
        if let object { payload["object_pos"] = [object.x, object.y, object.z] }
        if let jaw { payload["gripper_deg"] = jaw }
        for (key, value) in extra { payload[key] = value }
        return payload
    }

    /// One state on the listening connection, as the server sends every 200 ms during a hold.
    private func report(ik: String = "ok", jaw: Double? = nil, extra: [String: Any] = [:], ee: Bool = true) {
        observer?.server("state", statePayload(ik: ik, jaw: jaw, extra: extra, ee: ee))
    }

    /// One 33 ms tick of both timers, with the probes answered.
    private func tick() {
        clock += 33
        let before = wire?.sent.count ?? 0
        model.controller.tick()
        if model.liveLink { model.link.tick() }
        for message in Array((wire?.sent ?? []).dropFirst(before)) where message["type"] as? String == "test" {
            wire.server("test", seq: message["seq"] as! Int)
        }
    }

    /// Runs `ms` of ticks; every 200 ms the arm moves by `step` along `direction` (base frame) and is reported.
    private func run(
        ms: Int, follow direction: SIMD3<Double> = .zero, step: Double = 0, moving: (() -> Bool)? = nil,
        until done: (() -> Bool)? = nil
    ) {
        let end = clock + ms
        var nextReport = clock + 200
        while clock < end {
            if done?() == true { return }
            tick()
            if clock >= nextReport {
                nextReport += 200
                if moving?() ?? true {
                    arm += direction * step
                    tool += direction * step
                }
                report()
            }
        }
    }

    /// Ticks for `ms` with no state from the server.
    private func idle(ms: Int) {
        let end = clock + ms
        while clock < end { tick() }
    }

    /// Runs `ms` of ticks, the arm and the tool point moved by `move` every 200 ms and reported, and every stop the
    /// link sends to resync answered as a server does.
    private func runAnswering(ms: Int, move: @escaping () -> Void) {
        let end = clock + ms
        var nextReport = clock + 200
        while clock < end, model.controller.spokenHoldLive {
            let stops = wire.count("pose_stop")
            tick()
            if wire.count("pose_stop") > stops, model.session.state.armMoving { answerStop() }
            if clock >= nextReport {
                nextReport += 200
                move()
                report()
            }
        }
    }

    private func say(_ command: VoiceCommand) { model.controller.spoken(command) }

    private func little(_ direction: VoiceDirection) -> VoiceCommand { .move(direction, .little) }

    private func ended() -> [String: Any]? { events.last { $0.kind == "ended" }?.details }
    private func refused() -> String? { events.last { $0.kind == "refused" }?.details["reason"] as? String }
    private func accepted() -> [String: Any]? { events.last { $0.kind == "accepted" }?.details }

    /// The final answer to the newest translation hold's stop, then a state on the control connection.
    private func answerStop() {
        if let start = wire.messages("pose_start").last?["seq"] as? Int {
            wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "pose_stopped"])
        }
        wire.server("state", statePayload())
    }

    private func answerJawStop() {
        if let start = wire.messages("gripper_jog_start").last?["seq"] as? Int {
            wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "gripper_jog_stopped"])
        }
        wire.server("state", statePayload())
    }

    private func offsets() -> [SIMD3<Double>] {
        wire.messages("pose_update").map {
            let p = ($0["payload"] as! [String: Any])["p_rel_m"] as! [Double]
            return SIMD3(p[0], p[1], p[2])
        }
    }

    /// A spoken "a little" along `direction` with the arm following at the fine speed, to its verdict.
    @discardableResult
    private func followedMove(
        _ direction: VoiceDirection, line: UInt = #line
    ) -> [String: Any]? {
        say(little(direction))
        XCTAssertNotNil(accepted(), "\(direction)", line: line)
        let along = model.profile.frames.baseVector(OperatorDirection(direction))
        run(ms: 4_000, follow: along, step: 0.002, until: { !self.model.controller.spokenHoldLive })
        return ended()
    }

    // MARK: Accepted, the command and the speed

    /// Accepted in each phone mode with the panel closed and open, the speed switch on coarse: the command grows at
    /// the fine speed, never past the distance, and the move arrives on the measured arm with one stop.
    func testAcceptedInEachPhoneModeAtTheFineSpeedAndNeverPastTheDistance() {
        for mode in [ControlMode.screenTurns, .keyTurns] {
            for panel in [false, true] {
                bringUp(mode)
                if panel { model.setPrecisionPanelOpen(true) }
                XCTAssertEqual(model.controller.precisionPanelOpen, panel)
                say(little(.forward))
                let name = "\(mode) panel \(panel)"
                XCTAssertEqual(accepted()?["metres"] as? String, "0.0100", name)
                XCTAssertEqual(wire.count("pose_start"), 1, name)
                XCTAssertTrue(model.session.state.armMoving, name)
                XCTAssertEqual(model.operating.engaged, .translation, name)
                run(ms: 500)
                let half = simd_length(offsets().last ?? .zero)
                XCTAssertEqual(half, 0.005, accuracy: 0.0006, "\(name): fine speed, 1 cm/s")
                let along = model.profile.frames.baseVector(.forward)
                run(ms: 3_000, follow: along, step: 0.002, until: { !self.model.controller.spokenHoldLive })
                XCTAssertEqual(ended()?["verdict"] as? String, "arrived", name)
                XCTAssertEqual(wire.count("pose_stop"), 1, name)
                XCTAssertFalse(model.session.state.armMoving, name)
                XCTAssertTrue(offsets().allSatisfy { simd_length($0) <= 0.01 + 1e-6 }, name)
                let link = model.profile.frames.linkVector(.forward)
                XCTAssertTrue(offsets().allSatisfy { simd_dot($0, link) >= -1e-9 }, "\(name): only forward")
                XCTAssertEqual(model.controller.precisionPanelOpen, panel, name)
            }
        }
    }

    /// The phone need not be tracked, with the camera running, and the aids switch does not change the verdict.
    func testAcceptedUntrackedAndWithTheAidsEitherWay() {
        for aids in [false, true] {
            bringUp(aids: aids)
            tracked = false
            XCTAssertFalse(model.controller.isCameraStopped)
            XCTAssertEqual(model.inputFacts().trackingRefusal, .notTracking, "aids \(aids): tracking lost")
            say(little(.up))
            XCTAssertNotNil(accepted(), "aids \(aids)")
            XCTAssertEqual(ended()?["verdict"] as? String, nil)
            let up = model.profile.frames.baseVector(.up)
            run(ms: 3_000, follow: up, step: 0.002, until: { !self.model.controller.spokenHoldLive })
            XCTAssertEqual(ended()?["verdict"] as? String, "arrived", "aids \(aids)")
        }
    }

    // MARK: Voice fine control on the real server's link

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

    /// A press of voice fine control's microphone that listens, then the recogniser's final result for `phrase`.
    private func speak(_ phrase: String, line: UInt = #line) {
        waitUntil("the app is quiet") { self.model.voiceControlDrawn && self.model.voiceListenAllowed }
        model.voiceControlDown()
        model.voiceControlLift()
        XCTAssertTrue(model.voiceControl.listening, phrase, line: line)
        ears?.hear(phrase, final: true)
    }

    private var controlLine: String {
        VoiceControlWords.line1(model.voiceControl.result, voice: model.profile.voice)
    }

    /// The live endings of a move the control handed over: arrived leaves the line and its sentence; time limit and
    /// blocked say it did not get there, cut the sentence and say nothing new; a slow link, a lost link and the
    /// server's own ending after the door accepted (its cue heard) cut it and make the control ready.
    func testTheLiveEndingsOfAMoveTheControlHandedOver() {
        let left = TestProfiles.so101.frames.baseVector(.left)
        let cases: [(String, String, (SpokenMoveTests) -> Void)] = [
            (
                "arrived", "往左 1 公分。",
                { t in t.run(ms: 4_000, follow: left, step: 0.002, until: { !t.model.controller.spokenHoldLive }) }
            ),
            (
                "time_limit", "沒走完",
                { t in t.run(ms: 4_000, follow: left, step: 0.0004, until: { !t.model.controller.spokenHoldLive }) }
            ),
            ("blocked", "沒走完", { t in t.run(ms: 5_000, until: { !t.model.controller.spokenHoldLive }) }),
            (
                "slow_link", "按一下說話",
                {
                    $0.model.send(.linkLatency(ms: 450))
                    $0.model.send(.linkLatency(ms: 450))
                }
            ),
            ("link_lost", "按一下說話", { $0.wire.onClose?() }),
            (
                "ended_by_link", "按一下說話",
                {
                    let start = $0.wire.messages("pose_start").last!["seq"] as! Int
                    $0.wire.server(
                        "ack", seq: start, ["seq": start, "status": "rejected", "reason": "pose_watchdog_timeout"])
                }
            ),
        ]
        let saved = L10n.language
        L10n.language = .zhHant
        defer { L10n.language = saved }
        for (verdict, line, end) in cases {
            bringUp(voice: true)
            // An arm that does not follow is found blocked on a longer move, before its time limit.
            speak(verdict == "blocked" ? "往左三公分" : "往左一點")
            XCTAssertNotNil(accepted(), verdict)
            sentences?.startNext()
            let said = sentences?.speaking
            let mark = model.cueLog.count
            end(self)
            XCTAssertEqual(ended()?["verdict"] as? String, verdict)
            XCTAssertEqual(controlLine, line, verdict)
            let told = model.cueLog.dropFirst(mark).map(\.event)
            XCTAssertFalse(told.contains { if case .voiceControl = $0 { true } else { false } }, "\(verdict): \(told)")
            if verdict == "arrived" {
                XCTAssertEqual(sentences?.speaking, said, "arrived: the sentence is left to finish")
            } else {
                XCTAssertEqual(sentences?.stopped, said.map { [$0] }, "\(verdict): the sentence is cut")
            }
            if verdict == "ended_by_link" {
                XCTAssertEqual(told.count, 1, "the ending's cue is heard: \(told)")
                XCTAssertTrue(told.allSatisfy { if case .drive(.ended) = $0 { true } else { false } }, "\(told)")
            }
        }
    }

    // MARK: Refusals

    /// During a camera interruption the door refuses, moves and jaws alike, felt only: the volume keys that end a
    /// spoken hold reach the app only while the camera runs. Once the camera is back it accepts again.
    func testRefusedDuringACameraInterruption() {
        for aids in [false, true] {
            bringUp(aids: aids)
            model.controller.cameraInterrupted(true)
            for command in [little(.up), VoiceCommand.gripper(.close)] {
                let mark = model.cueLog.count
                say(command)
                XCTAssertEqual(refused(), "not_operating", "aids \(aids), \(command)")
                XCTAssertEqual(
                    model.cueLog.dropFirst(mark).map(\.event), [.voiceControl(.notNow)], "aids \(aids), \(command)")
            }
            XCTAssertEqual(wire.count("pose_start") + wire.count("gripper_jog_start"), 0, "aids \(aids)")
            model.controller.cameraInterrupted(false)
            say(little(.up))
            XCTAssertNotNil(accepted(), "aids \(aids): the camera is back")
        }
    }

    func testRefusedInButtonsModeForMovesAndJaws() {
        bringUp(.buttons)
        for command in [little(.forward), VoiceCommand.gripper(.close), .gripper(.open)] {
            say(command)
            XCTAssertEqual(refused(), "not_in_this_mode", "\(command)")
        }
        XCTAssertEqual(wire.count("pose_start") + wire.count("gripper_jog_start"), 0)
        XCTAssertNil(accepted())
    }

    func testAnArmWithoutAVoiceSectionRefusesNotAvailable() {
        var profile = TestProfiles.so101
        profile.voice = nil
        bringUp(profile: profile)
        say(little(.forward))
        XCTAssertEqual(refused(), "not_available")
        XCTAssertEqual(wire.count("pose_start"), 0)
    }

    /// Each refusal of the door with its reason, and nothing on the wire for any of them.
    func testEachRefusalWithItsReasonAndNothingOnTheWire() {
        bringUp()
        say(.again)
        XCTAssertEqual(refused(), "say_direction_first")
        say(.move(.left, .centimetres(4)))
        XCTAssertEqual(refused(), "longer_than_largest_step")
        say(.move(.left, .centimetres(0)))
        XCTAssertEqual(refused(), "no_distance")
        model.setPrecisionPanelOpen(true)
        model.buttonDown(.close)
        say(little(.left))
        XCTAssertEqual(refused(), "engaged", "a pad button is down")
        model.buttonUp(.close)
        answerJawStop()
        model.setPrecisionPanelOpen(false)
        model.keyEvent(.upper, down: true)
        say(little(.left))
        XCTAssertEqual(refused(), "engaged", "a volume key is down")
        model.keyEvent(.upper, down: false)
        answerStop()
        let starts = wire.count("pose_start")
        let jawStarts = wire.count("gripper_jog_start")
        model.send(.linkLatency(ms: 450))
        model.send(.linkLatency(ms: 450))
        XCTAssertTrue(model.session.state.commandsBlocked)
        say(little(.left))
        XCTAssertEqual(refused(), "input_slowLink")
        model.send(.linkLatency(ms: 20))
        model.send(.linkLatency(ms: 20))
        model.send(.stop)
        say(little(.left))
        XCTAssertEqual(refused(), "input_stopped")
        say(.gripper(.close))
        XCTAssertEqual(refused(), "input_stopped")
        XCTAssertEqual(wire.count("pose_start"), starts)
        XCTAssertEqual(wire.count("gripper_jog_start"), jawStarts)
        XCTAssertNil(accepted())
    }

    /// What each refusal only a spoken command has is told with: voice fine control's sentence, "Let go first." for
    /// something held, and nothing where no control could be drawn.
    func testEachSpokenRefusalIsToldInItsOwnWords() {
        bringUp()
        func told(_ command: VoiceCommand) -> [CueKey] {
            let mark = model.cueLog.count
            say(command)
            return model.cueLog.dropFirst(mark).map(\.event)
        }
        XCTAssertEqual(told(.again), [.voiceControl(.sayDirectionFirst)])
        XCTAssertEqual(told(.move(.left, .centimetres(4))), [.voiceControl(.tooLong)])
        XCTAssertEqual(told(.move(.left, .centimetres(0))), [], "no phrase says it")
        model.keyEvent(.upper, down: true)
        XCTAssertEqual(told(little(.left)), [.refused(.letGoFirst)], "something held")
        XCTAssertEqual(refused(), "engaged")
        model.keyEvent(.upper, down: false)
        answerStop()
        object = model.profile.frames.world(fromBase: pinch(arm: arm) + SIMD3(0.08, 0.08, 0))
        report()
        XCTAssertEqual(told(little(.left)), [.voiceControl(.tooFar)])
        XCTAssertEqual(refused(), "too_far_from_target")
        model.controlMode = .buttons
        XCTAssertEqual(told(little(.left)), [], "buttons mode")
        var profile = TestProfiles.so101
        profile.voice = nil
        bringUp(profile: profile)
        XCTAssertEqual(told(little(.left)), [], "no voice section")
    }

    /// A command that fails two checks is refused for the earlier: stopped (the input rules) before "a little more"
    /// with nothing to repeat (the phrase), and buttons mode before both.
    func testTheDoorRefusesInTheOrderOfItsChecks() {
        bringUp()
        model.send(.stop)
        say(.again)
        XCTAssertEqual(refused(), "input_stopped")
        bringUp()
        object = SIMD3(1, 1, 0.1)
        report()
        say(.move(.left, .centimetres(5)))
        XCTAssertEqual(refused(), "longer_than_largest_step", "the phrase before the target")
        model.controlMode = .buttons
        say(.again)
        XCTAssertEqual(refused(), "not_in_this_mode")
    }

    /// Within `near_target_m` across the table: accepted; beyond it: refused; no target reported or no fresh reading:
    /// no gate; the jaws are never gated.
    func testTheNearTargetGate() {
        bringUp()
        object = model.profile.frames.world(fromBase: pinch(arm: arm) + SIMD3(0.09, 0, 0.3))
        report()
        say(little(.left))
        XCTAssertNotNil(accepted(), "9 cm across, 30 cm above: within 10 cm across the table")
        model.controller.cameraInterrupted(true)
        answerStop()
        model.controller.cameraInterrupted(false)
        events = []
        object = model.profile.frames.world(fromBase: pinch(arm: arm) + SIMD3(0.08, 0.08, 0))
        report()
        say(little(.left))
        XCTAssertEqual(refused(), "too_far_from_target", "11.3 cm across")
        say(.gripper(.open))
        XCTAssertEqual(accepted()?["hold"] as? String, "jaws", "jaws are not gated")
        model.keyEvent(.upper, down: true)
        model.keyEvent(.upper, down: false)
        answerJawStop()
        events = []
        clock += 500
        say(little(.left))
        XCTAssertNotNil(accepted(), "a stale reading: no gate")
        model.keyEvent(.upper, down: true)
        model.keyEvent(.upper, down: false)
        answerStop()
        events = []
        object = nil
        report()
        say(little(.left))
        XCTAssertNotNil(accepted(), "no target reported: no gate")
    }

    /// The last stop answered, and a position heard since on a link that reports them: until then "wait", for jaws
    /// too, with the panel open as with it closed.
    func testTheBarrierWaitsForTheStopsAnswerAndAPositionAfterIt() {
        for panel in [false, true] {
            bringUp()
            if panel { model.setPrecisionPanelOpen(true) }
            _ = followedMove(.left)
            events = []
            say(little(.left))
            XCTAssertEqual(refused(), "wait", "panel \(panel): the stop is not answered")
            say(.gripper(.close))
            XCTAssertEqual(refused(), "wait", "panel \(panel): jaws too")
            let start = wire.messages("pose_start").last!["seq"] as! Int
            wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "pose_stopped"])
            say(little(.left))
            XCTAssertEqual(refused(), "wait", "panel \(panel): no position since the answer")
            wire.server("state", statePayload())
            say(little(.left))
            XCTAssertNotNil(accepted(), "panel \(panel)")
        }
    }

    /// A continuous-listening session after a spoken move listens again only once the last stop is answered and a
    /// position heard since: until then it is paused, `stop_unanswered`.
    func testASessionListensAgainOnlyOnceTheLastStopIsAnsweredAndAPositionHeard() {
        bringUp(voice: true, continuous: true)
        var paused: [String] = []
        model.onVoiceSessionEvent = { kind, details in
            if kind == "paused" { paused.append(details["why"] as? String ?? "") }
        }
        model.voiceControlDown()
        model.voiceControlLift()
        XCTAssertTrue(model.voiceControl.sessionOn)
        ears!.hear("前進一點", final: true)
        XCTAssertNotNil(accepted())
        let along = model.profile.frames.baseVector(OperatorDirection(.forward))
        run(ms: 4_000, follow: along, step: 0.002, until: { !self.model.controller.spokenHoldLive })
        XCTAssertEqual(ended()?["verdict"] as? String, "arrived")
        if !sentences!.waiting.isEmpty { sentences!.startNext() }
        sentences!.finishSpeaking()
        tickInRealTime(1.5)
        XCTAssertEqual(ears!.starts.count, 1, "the stop is not answered")
        XCTAssertEqual(model.voiceControl.blocker(), .stopUnanswered)
        XCTAssertEqual(model.voiceControl.pauseReason, .held, "the pause keeps its first reason, the move")
        let start = wire.messages("pose_start").last!["seq"] as! Int
        wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "pose_stopped"])
        tickInRealTime(1.5)
        XCTAssertEqual(ears!.starts.count, 1, "no position since the answer")
        XCTAssertEqual(model.voiceControl.blocker(), .stopUnanswered)
        wire.server("state", statePayload())
        tickInRealTime(1.5)
        XCTAssertEqual(ears!.starts.count, 2, "listening again")
        XCTAssertTrue(model.voiceControl.listening)
        XCTAssertEqual(paused, ["held"], "recorded once")
    }

    /// The link lost ends a continuous-listening session, listening or paused: nothing listens until a press.
    func testTheLinkLostEndsASession() {
        for paused in [false, true] {
            let what = paused ? "paused" : "listening"
            bringUp(voice: true, continuous: true)
            var ends: [String] = []
            model.onVoiceSessionEvent = { kind, details in
                if kind == "ended" { ends.append(details["why"] as? String ?? "") }
            }
            model.voiceControlDown()
            model.voiceControlLift()
            XCTAssertTrue(model.voiceControl.listening, what)
            if paused {
                model.keyEvent(.upper, down: true)
                idle(ms: 66)
                XCTAssertNotNil(model.voiceControl.pauseReason, what)
            }
            wire.onClose?()
            idle(ms: 66)
            XCTAssertFalse(model.voiceControl.sessionOn, what)
            XCTAssertFalse(model.voiceControl.listening, what)
            XCTAssertEqual(ends, ["control_gone"], what)
            if paused { model.keyEvent(.upper, down: false) }
            tickInRealTime(1.5)
            XCTAssertEqual(ears!.starts.count, 1, "\(what): nothing listens until a press")
        }
    }

    /// Ticks both timers while the main queue runs for `seconds` of wall time, for a session's looks on their own delays.
    private func tickInRealTime(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            idle(ms: 33)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    /// On a link that has never reported a position the answered stop alone is the barrier.
    func testOnALinkWithoutPositionsTheAnsweredStopAloneIsTheBarrier() {
        bringUp(positions: false)
        say(little(.right))
        XCTAssertNotNil(accepted())
        idle(ms: 2_000)
        XCTAssertEqual(ended()?["verdict"] as? String, "unmeasured")
        events = []
        say(little(.right))
        XCTAssertEqual(refused(), "wait")
        let start = wire.messages("pose_start").last!["seq"] as! Int
        wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "pose_stopped"])
        say(little(.right))
        XCTAssertNotNil(accepted(), "no position will ever come: the answer is enough")
    }

    /// The pad's two guards are unchanged: a pad press in a phone mode with the panel closed is dead, and with the
    /// panel open only the engaged pad button may start an arm hold.
    func testThePadsTwoPanelGuardsAreUnchanged() {
        bringUp()
        model.buttonDown(.forward)
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(model.cueLog.last?.event, .refused(.deadInput))
        model.buttonUp(.forward)
        model.setPrecisionPanelOpen(true)
        model.send(.holdArmStart)
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(model.cueLog.last?.event, .refused(.letGoFirst))
        model.startArmHold(.voice)
        XCTAssertFalse(model.session.state.armMoving, "no spoken move is owned: a voice start alone is refused")
        model.buttonDown(.forward)
        XCTAssertTrue(model.session.state.armMoving, "the engaged pad button may start")
        XCTAssertEqual(wire.count("pose_start"), 1)
    }

    // MARK: Endings

    /// Travel of the distance less the tolerance arrives; a hair less does not, and the move runs to its time limit.
    func testArrivalAtTheToleranceAndTheTimeLimitShort() {
        bringUp()
        let along = model.profile.frames.baseVector(.left)
        say(little(.left))
        run(ms: 1_600, follow: along, step: 0.001, moving: { self.travelled(along) < 0.0065 })
        arm += along * 0.0009
        report()
        run(ms: 200)
        XCTAssertEqual(travelled(along), 0.0079, accuracy: 1e-9)
        XCTAssertTrue(model.controller.spokenHoldLive, "7.9 mm is short")
        run(ms: 2_000)
        XCTAssertEqual(ended()?["verdict"] as? String, "time_limit")
        XCTAssertEqual(ended()?["duration_ms"] as? Int ?? 0, 3_000, accuracy: 40)
        XCTAssertEqual(wire.count("pose_stop"), 1)
        answerStop()
        events = []
        say(little(.right))
        let right = model.profile.frames.baseVector(.right)
        let from = arm
        run(ms: 1_600, follow: right, step: 0.001, moving: { simd_dot(self.arm - from, right) < 0.008 - 1e-12 })
        run(ms: 400)
        XCTAssertEqual(ended()?["verdict"] as? String, "arrived", "exactly 8 mm")
    }

    private var origin = SIMD3<Double>(0.02, -0.14, 0.16)
    private func travelled(_ along: SIMD3<Double>) -> Double { simd_dot(arm - origin, along) }

    /// The server's clamp of this hold ends the move `blocked`, with the aids off and on; the clamp cue is told as it
    /// always is. With the aids on the link turns a clamp the work-area rule foresaw into a side; it still ends.
    func testAClampEndsTheMoveBlockedWithTheAidsEitherWay() {
        for aids in [false, true] {
            bringUp(aids: aids)
            say(little(.down))
            run(ms: 300)
            report(ik: "pose_tracking")
            tick()
            report(ik: "pose_clamped")
            tick()
            XCTAssertEqual(ended()?["verdict"] as? String, "blocked", "aids \(aids)")
            XCTAssertEqual(wire.count("pose_stop"), 1, "aids \(aids)")
        }
    }

    /// An arm that does not follow ends the move `blocked` on the monitor's own rule: with the aids off its stall
    /// rule, with them on its rule for an arm that makes too little progress against a steady lead.
    func testAnArmThatDoesNotFollowEndsBlockedWithTheAidsEitherWay() {
        for aids in [false, true] {
            bringUp(aids: aids)
            say(.move(.forward, .centimetres(3)))
            XCTAssertNotNil(accepted())
            run(ms: 5_000, until: { !self.model.controller.spokenHoldLive })
            XCTAssertEqual(ended()?["verdict"] as? String, "blocked", "aids \(aids)")
            XCTAssertTrue(
                model.cueLog.contains { $0.event == .limit(.blocked) },
                "aids \(aids): the hint is said as for a finger")
            XCTAssertEqual(wire.count("pose_stop"), 1, "aids \(aids)")
        }
    }

    /// With the aids on, the commanded point past a face the work-area rule watches: the server's clamp is that
    /// crossing, so the link tells the side in place of the clamp's cue. The move still ends `blocked`: it is told
    /// before the link replaces or drops the clamp.
    func testAClampTheWorkAreaRuleForesawStillEndsTheMove() {
        bringUp(aids: true)
        let box = model.profile.gripperWorkspace
        let left = model.profile.frames.left
        let face = left.sign > 0 ? box.high[left.axis.index] : box.low[left.axis.index]
        arm[left.axis.index] = face - left.sign * 0.001
        object = model.profile.frames.world(fromBase: pinch(arm: arm))
        report()
        wire.server("state", statePayload())
        say(little(.left))
        XCTAssertNotNil(accepted())
        run(ms: 400)
        let mark = model.cueLog.count
        report(ik: "pose_tracking")
        tick()
        report(ik: "pose_clamped")
        tick()
        XCTAssertEqual(ended()?["verdict"] as? String, "blocked")
        XCTAssertFalse(
            model.cueLog.dropFirst(mark).contains { $0.event == .limit(.workspace) },
            "the clamp's own cue was replaced")
    }

    /// `commandOutside` alone, the prediction that the command lies outside the area, does not end a move; the lowest
    /// point's limit does.
    func testThePredictionAloneDoesNotEndAMoveButTheLowestLimitDoes() {
        bringUp(aids: true)
        say(.move(.down, .centimetres(3)))
        model.controller.spokenMonitorEvents([.commandOutside(.down)])
        run(ms: 400, follow: model.profile.frames.baseVector(.down), step: 0.002)
        XCTAssertTrue(model.controller.spokenHoldLive)
        model.controller.spokenMonitorEvents([.limit(.lowest)])
        tick()
        XCTAssertEqual(ended()?["verdict"] as? String, "blocked")
    }

    /// No reading at all ends the move `unmeasured` once the command has waited at its end; so do readings that stop
    /// after the first; in practice too.
    func testUnmeasuredWithoutReadingsWhenTheyStopAndInPractice() {
        bringUp(listening: false)
        say(little(.forward))
        run(ms: 2_000)
        XCTAssertEqual(ended()?["verdict"] as? String, "unmeasured")
        XCTAssertEqual(ended()?["measured_mm"] as? String, "none")
        XCTAssertEqual(ended()?["duration_ms"] as? Int ?? 0, 1_500, accuracy: 40)

        bringUp()
        say(little(.forward))
        tick()
        arm += model.profile.frames.baseVector(.forward) * 0.002
        report()
        idle(ms: 2_000)
        XCTAssertEqual(ended()?["verdict"] as? String, "unmeasured")
        XCTAssertEqual(ended()?["readings"] as? Int, 1)
        XCTAssertEqual(ended()?["measured_mm"] as? String, "2.0")

        bringUp(live: false)
        say(little(.forward))
        XCTAssertNotNil(accepted())
        XCTAssertTrue(model.session.state.armMoving)
        run(ms: 2_000)
        XCTAssertEqual(ended()?["verdict"] as? String, "unmeasured")
        XCTAssertFalse(model.session.state.armMoving)
    }

    /// One state seen on many ticks is one reading.
    func testARepeatedStateIsOneReading() {
        bringUp()
        say(little(.forward))
        run(ms: 100)
        arm += model.profile.frames.baseVector(.forward) * 0.003
        report()
        for _ in 0..<20 { tick() }
        clock += 2_000
        tick()
        XCTAssertEqual(ended()?["readings"] as? Int, 1)
    }

    /// Each ending the app causes besides the move's own: the stop goes out once and the hold is forgotten. With the
    /// aids off and on.
    func testEachNonInputEndingStopsOnce() {
        let cases: [(String, (SpokenMoveTests) -> Void)] = [
            ("app_inactive", { $0.model.activeChanged(false) }),
            ("camera_stopped", { $0.model.controller.cameraInterrupted(true) }),
            ("scene_reset", { $0.model.controller.sceneReset() }),
            ("left_screen", { $0.model.send(.openSettings) }),
            ("stop", { $0.model.send(.stop) }),
        ]
        for aids in [false, true] {
            for (verdict, end) in cases {
                bringUp(aids: aids)
                say(little(.left))
                run(ms: 300)
                end(self)
                let name = "aids \(aids), \(verdict)"
                XCTAssertEqual(ended()?["verdict"] as? String, verdict, name)
                XCTAssertFalse(model.controller.spokenHoldLive, name)
                XCTAssertFalse(model.session.state.armMoving, name)
                XCTAssertLessThanOrEqual(wire.count("pose_stop"), 1, name)
                if verdict == "stop" {
                    XCTAssertEqual(wire.count("estop"), 1, name)
                } else {
                    XCTAssertEqual(wire.count("pose_stop"), 1, name)
                }
            }
        }
    }

    /// The screen changing size (a fold or an unfold) ends a spoken move and a spoken jaw hold with their stops, once,
    /// recorded as `surface_resized`.
    func testASizeChangeEndsASpokenMoveOrJawHoldWithItsStop() {
        bringUp()
        say(little(.left))
        run(ms: 300)
        XCTAssertTrue(model.session.state.armMoving)
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        XCTAssertEqual(ended()?["verdict"] as? String, "surface_resized")
        XCTAssertFalse(model.controller.spokenHoldLive)
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(wire.count("pose_stop"), 1)

        bringUp()
        say(.gripper(.close))
        run(ms: 300)
        XCTAssertNotNil(model.session.state.gripperMoving)
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        XCTAssertEqual(ended()?["verdict"] as? String, "surface_resized", "the jaws")
        XCTAssertFalse(model.controller.spokenHoldLive)
        XCTAssertNil(model.session.state.gripperMoving)
        XCTAssertEqual(wire.count("gripper_jog_stop"), 1)
    }

    /// A finger on the control surface whose end never came across a size change does not keep the door shut.
    func testAFingerWhoseEndNeverCameAcrossASizeChangeDoesNotKeepTheDoorShut() {
        bringUp()
        touch(1, .began, at: centre(model.operating.layout!.controlSurface))
        let mark = model.cueLog.count
        say(little(.left))
        XCTAssertEqual(told(since: mark), [.refused(.letGoFirst)], "held before the change")
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        events = []
        say(little(.left))
        XCTAssertNotNil(accepted(), "the forgotten finger holds nothing")
        XCTAssertNil(refused())
    }

    /// The link lost and a slow link end it; the session dropped the hold, and the let-go words are not said.
    func testALostOrSlowLinkEndsItWithoutTheLetGoWords() {
        bringUp(aids: true)
        say(little(.left))
        run(ms: 300)
        let mark = model.cueLog.count
        model.send(.linkLatency(ms: 450))
        model.send(.linkLatency(ms: 450))
        XCTAssertEqual(ended()?["verdict"] as? String, "slow_link")
        XCTAssertFalse(model.cueLog.dropFirst(mark).contains { $0.event == .letGo(.slowLink) })

        bringUp()
        say(little(.left))
        run(ms: 300)
        wire.onClose?()
        XCTAssertEqual(ended()?["verdict"] as? String, "link_lost")
    }

    /// The server ends the hold (its watchdog after GO): the move ends `ended_by_link`, told as a move's own ending,
    /// never with the let-go words. With the aids off and on.
    func testAnEndingTheServerCausesIsNotToldAsALetGo() {
        for aids in [false, true] {
            bringUp(aids: aids)
            say(little(.left))
            run(ms: 600)
            let mark = model.cueLog.count
            let start = wire.messages("pose_start").last!["seq"] as! Int
            wire.server("ack", seq: start, ["seq": start, "status": "rejected", "reason": "pose_watchdog_timeout"])
            XCTAssertEqual(ended()?["verdict"] as? String, "ended_by_link", "aids \(aids)")
            let told = model.cueLog.dropFirst(mark).map(\.event)
            XCTAssertFalse(told.contains { if case .letGo = $0 { true } else { false } }, "aids \(aids): \(told)")
            XCTAssertEqual(told, [.drive(.ended(.linkHiccup))], "aids \(aids): the move's own ending, once")
            XCTAssertEqual(wire.count("pose_stop"), 0, "aids \(aids): the server ended it: no stop of ours")
        }
    }

    /// A resync's pause on the tool point's path does not end the move by itself: it arrives across it.
    func testAnArrivalSpansAResync() {
        bringUp(tool: true)
        say(.move(.forward, .centimetres(2)))
        XCTAssertNotNil(accepted())
        let along = model.profile.frames.baseVector(.forward)
        var resynced = false
        let end = clock + 8_000
        var nextReport = clock + 200
        while clock < end, model.controller.spokenHoldLive {
            let stops = wire.count("pose_stop")
            tick()
            if wire.count("pose_stop") > stops {
                resynced = true
                answerStop()
            }
            if clock >= nextReport {
                nextReport += 200
                // The arm lags by more than the tool cap, so the link pauses to learn where it is.
                tool += along * 0.0015
                arm += along * 0.0015
                report()
            }
        }
        XCTAssertTrue(resynced, "the link paused the hold at least once")
        XCTAssertEqual(ended()?["verdict"] as? String, "arrived")
        XCTAssertGreaterThanOrEqual(wire.count("pose_start"), 2, "re-sent starts")
    }

    /// With empty jaws on a calibrated server the tool point is steered and judged; carrying an object the gripper
    /// link is.
    func testTheSteeredPointIsTheToolPointOrTheGripperLinkWhenCarrying() {
        bringUp(tool: true)
        say(little(.left))
        let left = model.profile.frames.baseVector(.left)
        // Only the gripper link moves: the tool point is steered, so it does not arrive.
        runAnswering(ms: 4_000) { self.arm += left * 0.002 }
        XCTAssertNotEqual(ended()?["verdict"] as? String, "arrived")
        XCTAssertNotNil(ended())
        answerStop()
        events = []
        say(little(.left))
        // Only the tool point moves: it arrives.
        runAnswering(ms: 3_000) { self.tool += left * 0.002 }
        XCTAssertEqual(ended()?["verdict"] as? String, "arrived")
        answerStop()
        // The jaws close on something: the server reports contact, and the pad's path is the gripper link's.
        events = []
        say(.gripper(.close))
        report(ik: "gripper_contact", jaw: 30)
        tick()
        XCTAssertEqual(ended()?["verdict"] as? String, "contact")
        answerJawStop()
        XCTAssertTrue(model.link.holdingObject)
        events = []
        say(little(.left))
        XCTAssertNil((wire.messages("pose_start").last?["payload"] as? [String: Any])?["control_point"])
        let end2 = clock + 3_000
        var next2 = clock + 200
        while clock < end2, model.controller.spokenHoldLive {
            tick()
            if clock >= next2 {
                next2 += 200
                arm += left * 0.002
                report()
            }
        }
        XCTAssertEqual(ended()?["verdict"] as? String, "arrived", "the gripper link travelled")
    }

    /// Up and down on the coordinated-height path: the path ends the hold itself without a fresh state, and the move
    /// ends as it ends it; with states it arrives.
    func testTheCoordinatedHeightPath() {
        bringUp(tool: true, coordinated: true)
        say(little(.up))
        XCTAssertEqual(
            (wire.messages("pose_start").last?["payload"] as? [String: Any])?["tool_motion"] as? String,
            "coordinated_height")
        let up = model.profile.frames.baseVector(.up)
        let end = clock + 3_000
        var next = clock + 100
        while clock < end, model.controller.spokenHoldLive {
            tick()
            if clock >= next {
                next += 100
                tool += up * 0.001
                report(ik: "pose_tracking")
            }
        }
        XCTAssertEqual(ended()?["verdict"] as? String, "arrived")
        answerStop()
        events = []
        say(little(.down))
        idle(ms: 1_000)
        XCTAssertEqual(ended()?["verdict"] as? String, "ended_by_link", "no fresh state: the path ended it")
    }

    /// A profile whose link signs are reversed and whose world is turned: the offsets go along its link vector and the
    /// travel is judged along its base vector.
    func testReversedLinkSignsAndATurnedWorld() {
        var profile = TestProfiles.so101
        profile.frames = TestFrames.benchB
        bringUp(profile: profile)
        for direction in [VoiceDirection.forward, .up] {
            events = []
            followedMove(direction)
            XCTAssertEqual(ended()?["verdict"] as? String, "arrived", "\(direction)")
            let link = profile.frames.linkVector(OperatorDirection(direction))
            XCTAssertTrue(offsets().suffix(5).allSatisfy { simd_dot($0, link) > 0 }, "\(direction)")
            answerStop()
            wire.sent = []
        }
    }

    // MARK: The finger comes first

    /// Each kind of input that reaches the app in a phone mode ends the move, sends its stop once and is itself
    /// swallowed; the next press works as always.
    func testEachInputEndsTheMoveAndIsSwallowed() {
        let surface = { (model: AppModel) in model.operating.layout! }
        let cases: [(String, (SpokenMoveTests) -> Void, (SpokenMoveTests) -> Void)] = [
            (
                "volume key", { $0.model.keyEvent(.lower, down: true) },
                { $0.model.keyEvent(.lower, down: false) }
            ),
            (
                "control surface", { $0.touch(1, .began, at: $0.centre(surface($0.model).controlSurface)) },
                { $0.touch(1, .ended, at: $0.centre(surface($0.model).controlSurface)) }
            ),
            (
                "gear", { $0.touch(2, .began, at: $0.centre(surface($0.model).gear)) },
                { $0.touch(2, .ended, at: $0.centre(surface($0.model).gear)) }
            ),
            (
                "top band", { $0.touch(3, .began, at: $0.centre(surface($0.model).topBand)) },
                { $0.touch(3, .ended, at: $0.centre(surface($0.model).topBand)) }
            ),
            ("panel open", { $0.model.setPrecisionPanelOpen(true) }, { _ in }),
        ]
        for (name, down, up) in cases {
            bringUp()
            say(little(.left))
            run(ms: 300)
            down(self)
            XCTAssertEqual(ended()?["verdict"] as? String, "input", name)
            XCTAssertEqual(wire.count("pose_stop"), 1, name)
            XCTAssertFalse(model.session.state.armMoving, name)
            XCTAssertNil(model.session.state.gripperMoving, name)
            XCTAssertFalse(model.controller.precisionPanelOpen, "\(name): the press did nothing else")
            XCTAssertEqual(model.session.route, .p4, "\(name): no Settings")
            XCTAssertNil(model.controller.resetCountdown, "\(name): no countdown")
            up(self)
            XCTAssertFalse(model.session.state.armMoving, name)
            answerStop()
            model.keyEvent(.upper, down: true)
            XCTAssertTrue(model.session.state.armMoving, "\(name): the next press works")
            model.keyEvent(.upper, down: false)
        }
    }

    /// With the panel open: a pad button, a wrist button, the page and the panel's close end the move and do nothing
    /// else; the button is dead until lifted.
    func testWithThePanelOpenEachOfItsControlsEndsTheMove() {
        let cases: [(String, (SpokenMoveTests) -> Void)] = [
            ("pad button", { $0.model.buttonDown(.forward) }),
            ("close button", { $0.model.buttonDown(.close) }),
            ("page", { $0.model.setPanelPage(.wrist) }),
            ("panel close", { $0.model.setPrecisionPanelOpen(false) }),
        ]
        for (name, press) in cases {
            bringUp()
            model.setPrecisionPanelOpen(true)
            say(little(.left))
            run(ms: 300)
            press(self)
            XCTAssertEqual(ended()?["verdict"] as? String, "input", name)
            XCTAssertEqual(wire.count("pose_stop"), 1, name)
            XCTAssertFalse(model.session.state.armMoving, name)
            XCTAssertNil(model.session.state.gripperMoving, name)
            XCTAssertTrue(model.controller.precisionPanelOpen, name)
            XCTAssertEqual(model.controller.panelPage, .move, name)
            XCTAssertEqual(wire.count("gripper_jog_start"), 0, name)
        }
        bringUp()
        model.setPrecisionPanelOpen(true)
        model.setPanelPage(.wrist)
        say(little(.left))
        run(ms: 300)
        model.wristButtonDown(.turnLeft)
        XCTAssertEqual(ended()?["verdict"] as? String, "input", "wrist button")
        XCTAssertFalse(model.session.state.wristMoving)
        XCTAssertEqual(wire.count("orient_start"), 0)
        model.wristButtonUp(.turnLeft)
        // The pad button pressed during the move stays dead until lifted; the next press starts as always.
        model.setPanelPage(.move)
        say(little(.left))
        XCTAssertEqual(refused(), "wait")
        answerStop()
        say(little(.left))
        run(ms: 300)
        model.buttonDown(.forward)
        answerStop()
        XCTAssertFalse(model.session.state.armMoving, "dead until lifted")
        model.buttonUp(.forward)
        model.buttonDown(.forward)
        XCTAssertTrue(model.session.state.armMoving, "the next press works")
    }

    /// STOP is STOP: it ends a spoken move and forgets the direction of "a little more".
    func testStopEndsTheMoveAndForgetsTheDirection() {
        bringUp()
        say(little(.left))
        run(ms: 300)
        touch(9, .began, at: centre(model.operating.layout!.bottomBand))
        XCTAssertEqual(ended()?["verdict"] as? String, "stop")
        XCTAssertTrue(model.session.state.emergencyStop)
        XCTAssertNil(model.controller.rememberedDirection)
    }

    /// No listen may start while a spoken hold runs.
    func testNoListenWhileASpokenHoldRuns() {
        bringUp()
        XCTAssertEqual(model.voiceCheck.mayListen(), true)
        say(little(.left))
        XCTAssertEqual(model.voiceCheck.mayListen(), false)
        model.keyEvent(.lower, down: true)
        model.keyEvent(.lower, down: false)
        answerStop()
        say(.gripper(.open))
        XCTAssertEqual(model.voiceCheck.mayListen(), false)
    }

    private func centre(_ rect: SurfaceLayout.Rect) -> SIMD2<Double> {
        SIMD2(rect.x + rect.width / 2, rect.y + rect.height / 2)
    }

    private func touch(_ id: Int, _ phase: TouchSample.Phase, at point: SIMD2<Double>) {
        model.touch(TouchSample(id: id, phase: phase, x: point.x, y: point.y, majorRadius: 8), at: Double(clock) / 1000)
    }

    // MARK: A little more

    func testALittleMoreRepeatsTheLastDirectionUntilSomethingForgetsIt() {
        bringUp()
        followedMove(.left)
        answerStop()
        events = []
        say(.again)
        XCTAssertEqual(accepted()?["metres"] as? String, "0.0050")
        XCTAssertEqual(model.controller.rememberedDirection, .left)
        let left = model.profile.frames.baseVector(.left)
        run(ms: 3_000, follow: left, step: 0.002, until: { !self.model.controller.spokenHoldLive })
        answerStop()
        let forgets: [(String, (SpokenMoveTests) -> Void)] = [
            ("STOP", { $0.model.send(.stop) }),
            ("scene reset", { $0.model.controller.sceneReset() }),
            ("link lost", { $0.wire.onClose?() }),
            ("left the screen", { $0.model.send(.openSettings) }),
            ("mode change", { $0.model.controlMode = .keyTurns }),
            (
                "a key's hold",
                {
                    $0.model.keyEvent(.upper, down: true)
                    $0.model.keyEvent(.upper, down: false)
                }
            ),
            ("a jaw hold", { $0.say(.gripper(.open)) }),
        ]
        for (name, forget) in forgets {
            bringUp()
            followedMove(.right)
            answerStop()
            XCTAssertEqual(model.controller.rememberedDirection, .right, name)
            forget(self)
            XCTAssertNil(model.controller.rememberedDirection, name)
        }
    }

    // MARK: Jaws

    /// A spoken close is the Close button's message, kept alive by the link, and ends on contact.
    func testASpokenCloseSendsTheButtonsMessageAndEndsOnContact() {
        bringUp()
        model.setPrecisionPanelOpen(true)
        model.buttonDown(.close)
        let pressed = wire.messages("gripper_jog_start").last!["payload"] as! [String: Any]
        model.buttonUp(.close)
        answerJawStop()
        model.setPrecisionPanelOpen(false)
        say(.gripper(.close))
        let spoken = wire.messages("gripper_jog_start").last!["payload"] as! [String: Any]
        XCTAssertEqual(NSDictionary(dictionary: spoken), NSDictionary(dictionary: pressed))
        for _ in 0..<12 { tick() }
        XCTAssertGreaterThan(wire.count("jog_keepalive"), 0, "the link keeps it alive")
        report(ik: "gripper_contact", jaw: 20)
        tick()
        XCTAssertEqual(ended()?["verdict"] as? String, "contact")
        XCTAssertEqual(wire.count("gripper_jog_stop"), 2, "the pressed one's and the spoken one's")
    }

    func testASpokenCloseEndsOnStillnessAfterMovingAndOtherwiseAtItsLimit() {
        bringUp()
        report(jaw: 60)
        say(.gripper(.close))
        for value in [50.0, 40, 30, 25.2, 25.0, 25.3, 25.1, 25.2] {
            run(ms: 200)
            report(jaw: value)
        }
        tick()
        XCTAssertEqual(ended()?["verdict"] as? String, "still")
        answerJawStop()
        events = []
        say(.gripper(.close))
        run(ms: 7_000, until: { !self.model.controller.spokenHoldLive })
        XCTAssertEqual(ended()?["verdict"] as? String, "time_limit", "no reading moved: the 6 s limit")
        XCTAssertEqual(ended()?["duration_ms"] as? Int ?? 0, 6_000, accuracy: 40)
    }

    /// A close does not end on the reading passing `empty_at`.
    func testASpokenCloseDoesNotEndOnEmptyJaws() {
        bringUp()
        report(jaw: 60)
        say(.gripper(.close))
        for value in [40.0, 20, 5, 1] {
            run(ms: 200)
            report(jaw: value)
        }
        tick()
        XCTAssertTrue(model.controller.spokenHoldLive)
    }

    func testASpokenOpenEndsFullyOpenOrAtItsLimitAndNeverOnStillness() {
        bringUp()
        report(jaw: 10)
        say(.gripper(.open))
        for value in [30.0, 50, 50, 50, 50, 50] {
            run(ms: 200)
            report(jaw: value)
        }
        XCTAssertTrue(model.controller.spokenHoldLive, "still is no ending for an open")
        run(ms: 200)
        report(jaw: 98)
        tick()
        XCTAssertEqual(ended()?["verdict"] as? String, "fully_open")
        answerJawStop()
        events = []
        say(.gripper(.open))
        run(ms: 5_000, until: { !self.model.controller.spokenHoldLive })
        XCTAssertEqual(ended()?["verdict"] as? String, "time_limit")
        XCTAssertEqual(ended()?["duration_ms"] as? Int ?? 0, 4_000, accuracy: 40)
    }

    /// A close while already gripping is refused with the existing words.
    func testACloseWhileGrippingIsRefused() {
        bringUp()
        say(.gripper(.close))
        report(ik: "gripper_contact", jaw: 20)
        tick()
        answerJawStop()
        XCTAssertTrue(model.gripping)
        events = []
        say(.gripper(.close))
        XCTAssertEqual(refused(), "already_gripping")
        XCTAssertEqual(model.cueLog.last?.event, .limit(.alreadyGripping))
    }

    /// A finger ends a spoken jaw hold: `gripper_jog_stop` goes out once and the keepalives stop. STOP ends one too.
    func testAFingerOrStopEndsASpokenJawHold() {
        bringUp()
        say(.gripper(.open))
        run(ms: 300)
        model.keyEvent(.lower, down: true)
        XCTAssertEqual(ended()?["verdict"] as? String, "input")
        XCTAssertEqual(wire.count("gripper_jog_stop"), 1)
        let keepalives = wire.count("jog_keepalive")
        run(ms: 600)
        XCTAssertEqual(wire.count("jog_keepalive"), keepalives)
        model.keyEvent(.lower, down: false)
        answerJawStop()
        events = []
        say(.gripper(.close))
        run(ms: 300)
        model.send(.stop)
        XCTAssertEqual(ended()?["verdict"] as? String, "stop")
        XCTAssertNil(model.session.state.gripperMoving)
    }

    /// A spoken close gives the same grasp hint a pressed one does, the hint's hooks called once each.
    func testASpokenCloseGivesTheSameGraspHintAsAPressedOne() {
        func hints(_ close: (SpokenMoveTests) -> Void, _ release: (SpokenMoveTests) -> Void) -> [CueKey] {
            bringUp()
            // Far off the target across the table, jaws open.
            object = model.profile.frames.world(fromBase: pinch(arm: arm) + SIMD3(0.05, 0, 0))
            report(jaw: 90)
            tick()
            let mark = model.cueLog.count
            close(self)
            run(ms: 600)
            release(self)
            run(ms: 200)
            return model.cueLog.dropFirst(mark).map(\.event).filter { if case .grasp = $0 { true } else { false } }
        }
        let pressed = hints(
            {
                $0.model.setPrecisionPanelOpen(true)
                $0.model.buttonDown(.close)
            },
            { $0.model.buttonUp(.close) })
        let spoken = hints({ $0.say(.gripper(.close)) }, { $0.model.keyEvent(.lower, down: true) })
        XCTAssertFalse(pressed.isEmpty, "the scene gives a hint for a pressed close")
        XCTAssertEqual(spoken, pressed)
    }

    // MARK: Record

    /// The three record lines: accepted with the command and metres, refused with the reason, ended with the verdict,
    /// the commanded and measured millimetres, the duration and the readings; each also as telemetry.
    func testTheRecordLines() {
        bringUp()
        say(.again)
        XCTAssertEqual(events.last?.kind, "refused")
        XCTAssertEqual(events.last?.details["command"] as? String, VoiceCommand.again.code)
        followedMove(.forward)
        let kinds = events.map(\.kind)
        XCTAssertEqual(kinds, ["refused", "accepted", "ended"])
        let accepted = events[1].details
        XCTAssertEqual(accepted["command"] as? String, little(.forward).code)
        XCTAssertEqual(accepted["metres"] as? String, "0.0100")
        let ended = events[2].details
        XCTAssertEqual(ended["verdict"] as? String, "arrived")
        // The arm keeps pace with the command, so it arrives at 8 mm before the command has reached 10 mm.
        let commanded = Double(ended["commanded_mm"] as? String ?? "") ?? 0
        let measured = Double(ended["measured_mm"] as? String ?? "") ?? 0
        XCTAssertTrue((8...10).contains(commanded), "\(commanded)")
        XCTAssertTrue((8...10).contains(measured), "\(measured)")
        XCTAssertGreaterThan(ended["readings"] as? Int ?? 0, 3)
        XCTAssertGreaterThan(ended["duration_ms"] as? Int ?? 0, 700)
    }

    // MARK: Fix round 1: the door

    /// A close while the jaws grip is refused on either arm, also on one whose second pressed close goes out
    /// (`reclose_loosens_grip` false, bench arm B): the door reads the real grip, not the pad's view of it. The pad's
    /// rule stays the arm's.
    func testACloseWhileGrippingIsRefusedOnEitherArm() {
        for (name, profile) in [("SO-101", TestProfiles.so101), ("bench arm B", TestProfiles.benchB)] {
            bringUp(profile: profile)
            say(.gripper(.close))
            report(ik: "gripper_contact", jaw: 20)
            tick()
            XCTAssertEqual(ended()?["verdict"] as? String, "contact", name)
            answerJawStop()
            XCTAssertTrue(model.gripping, name)
            events = []
            let starts = wire.count("gripper_jog_start")
            say(.gripper(.close))
            XCTAssertEqual(refused(), "already_gripping", name)
            XCTAssertEqual(model.cueLog.last?.event, .limit(.alreadyGripping), name)
            XCTAssertEqual(wire.count("gripper_jog_start"), starts, "\(name): nothing on the wire")
            model.setPrecisionPanelOpen(true)
            model.buttonDown(.close)
            XCTAssertEqual(
                wire.count("gripper_jog_start"), starts + (profile.recloseLoosensGrip ? 0 : 1),
                "\(name): a pressed close follows the arm's rule")
        }
    }

    /// The server refuses a spoken jaw hold after it was taken as accepted, for a stopped robot: the alarm alone tells
    /// it, never "Stopped here." with the refusal words. A watchdog's ending of one is told as the hold's own ending.
    func testAJawHoldTheServerEndsIsToldOnce() {
        for aids in [false, true] {
            bringUp(aids: aids)
            say(.gripper(.close))
            run(ms: 400)
            XCTAssertTrue(model.cueLog.contains { $0.event == .holdLive }, "aids \(aids): accepted")
            var mark = model.cueLog.count
            var start = wire.messages("gripper_jog_start").last!["seq"] as! Int
            wire.server("ack", seq: start, ["seq": start, "status": "rejected", "reason": "estop_active"])
            XCTAssertEqual(ended()?["verdict"] as? String, "ended_by_link", "aids \(aids)")
            XCTAssertFalse(model.controller.spokenHoldLive)
            wire.server("state", ["estop": true, "gripper": "closed"])
            XCTAssertEqual(
                model.cueLog.dropFirst(mark).map(\.event), [.emergencyStop(.other, takeDiscarded: false)],
                "aids \(aids): the alarm and nothing else")

            bringUp(aids: aids)
            say(.gripper(.open))
            run(ms: 400)
            mark = model.cueLog.count
            start = wire.messages("gripper_jog_start").last!["seq"] as! Int
            wire.server("ack", seq: start, ["seq": start, "status": "rejected", "reason": "gripper_watchdog_timeout"])
            XCTAssertEqual(ended()?["verdict"] as? String, "ended_by_link", "aids \(aids)")
            let told = model.cueLog.dropFirst(mark).map(\.event)
            XCTAssertEqual(told, [.drive(.ended(.linkHiccup))], "aids \(aids): the hold's own ending, once")
            XCTAssertEqual(wire.count("gripper_jog_stop"), 0, "aids \(aids): the server ended it")
        }
    }

    /// Only a spoken jaw hold is told by the other cue alone. A pressed jaw hold the server ends for a stopped robot is
    /// told as it always was, also while the link's mark for a hold nobody holds is set, as a latched follow or a move
    /// to a tapped point sets it. Through the inputs the two never overlap (the session stops the jaws before an arm
    /// hold and refuses the jaws while one runs), so the test sets the mark itself.
    func testOnlyASpokenJawHoldIsToldByTheOtherCueAlone() {
        var told: [[CueKey]] = []
        for going in [false, true] {
            bringUp(aids: true, lock: .pressPress)
            model.setPrecisionPanelOpen(true)
            model.buttonDown(.close)
            run(ms: 400)
            XCTAssertNotNil(model.session.state.gripperMoving)
            model.link.holdIsLoose = true
            model.link.holdIsGoing = going
            let mark = model.cueLog.count
            let start = wire.messages("gripper_jog_start").last!["seq"] as! Int
            wire.server("ack", seq: start, ["seq": start, "status": "rejected", "reason": "estop_active"])
            told.append(model.cueLog.dropFirst(mark).map(\.event))
            XCTAssertEqual(told.last?.count, 1, "going \(going): the late rejection told, \(told.last ?? [])")
        }
        XCTAssertEqual(told[0], told[1])
        XCTAssertEqual(told[0], [.drive(.ended(.serverRefused))])
    }

    /// Check 2 counts a finger resting on the top band or the gear, and a pending ask to open the panel, as the panel
    /// does: each refuses `engaged`, and once it is gone the command is accepted.
    func testTheDoorRefusesWhileAFingerRestsOnABandOrThePanelIsAsked() {
        let layout = { (test: SpokenMoveTests) in test.model.operating.layout! }
        for (name, rect) in [("top band", { layout($0).topBand }), ("gear", { layout($0).gear })] {
            bringUp()
            touch(4, .began, at: centre(rect(self)))
            clock += 150
            say(little(.left))
            XCTAssertEqual(refused(), "engaged", name)
            XCTAssertEqual(wire.count("pose_start"), 0, name)
            touch(4, .cancelled, at: centre(rect(self)))
            say(little(.left))
            XCTAssertNotNil(accepted(), "\(name): lifted")
        }
        bringUp(aids: true, lock: .pressPress)
        clock += 100
        model.keyEvent(.upper, down: true)
        clock += 100
        model.keyEvent(.upper, down: false)
        XCTAssertTrue(model.link.holdIsLoose, "a latched follow")
        model.setPrecisionPanelOpen(true)
        XCTAssertTrue(model.controller.panelAsked, "the panel waits for the follow's stop")
        say(little(.left))
        XCTAssertEqual(refused(), "engaged", "a pending ask")
    }

    /// On a screen in two halves a thumb that comes down on the half for looking ends a spoken hold, as any finger does.
    /// While it rests there the door stays shut; the Fine controls panel stays open and works.
    func testAThumbOnTheHalfForLookingEndsASpokenHoldAndShutsTheDoor() {
        bringUp()
        model.surfaceChanged(width: 951, height: 669, safeTop: 0, safeBottom: 34)
        model.setPrecisionPanelOpen(true)
        say(little(.left))
        run(ms: 300)
        XCTAssertTrue(model.controller.spokenHoldLive)
        let thumb = SIMD2(200.0, 350.0)
        touch(1, .began, at: thumb)
        XCTAssertEqual(ended()?["verdict"] as? String, "input")
        XCTAssertFalse(model.controller.spokenHoldLive)
        XCTAssertEqual(wire.count("pose_stop"), 1)
        answerStop()
        clock += 150
        say(little(.left))
        XCTAssertEqual(refused(), "engaged", "the thumb still rests")
        XCTAssertTrue(model.controller.precisionPanelOpen)
        touch(1, .ended, at: thumb)
        say(little(.left))
        XCTAssertTrue(model.controller.spokenHoldLive, "lifted: \(refused() ?? "no refusal")")
    }

    /// The screen going away closes the panel as no finger: a spoken hold does not end as an input then; leaving the
    /// operating routes ends it for that.
    func testTheScreenLeavingIsNotAnInput() {
        bringUp()
        model.setPrecisionPanelOpen(true)
        say(little(.left))
        run(ms: 300)
        model.operatingScreenLeft()
        XCTAssertFalse(model.controller.precisionPanelOpen)
        XCTAssertTrue(model.controller.spokenHoldLive, "not ended by the panel's close")
        XCTAssertNil(ended())
        model.send(.openSettings)
        XCTAssertEqual(ended()?["verdict"] as? String, "left_screen")
    }

    /// A finger resting on the gear and one on the top band when the operating screen goes away, with no touch end:
    /// the end may never come, so the door must not keep them. Back on the screen, a spoken command is accepted.
    func testFingersLeftOnTheBandAndGearWhenTheScreenGoesDoNotBlockTheDoor() {
        bringUp()
        let layout = model.operating.layout!
        touch(1, .began, at: centre(layout.gear))
        touch(2, .began, at: centre(layout.topBand))
        clock += 150
        say(little(.left))
        XCTAssertEqual(refused(), "engaged", "the fingers rest")
        model.send(.openSettings)
        model.operatingScreenLeft()
        model.send(.settingsDone)
        clock += 150
        say(little(.left))
        XCTAssertNotNil(accepted(), "back on the screen: \(refused() ?? "no refusal")")
        XCTAssertEqual(wire.count("pose_start"), 1)
    }

    /// A server that reports the tool point without the gripper link: the near-target gate works from `tool_pos`.
    func testTheNearTargetGateFromTheToolPointAlone() {
        bringUp()
        object = model.profile.frames.world(fromBase: tool + SIMD3(0.08, 0.08, 0))
        report(ee: false)
        say(little(.left))
        XCTAssertEqual(refused(), "too_far_from_target", "11.3 cm across from the tool point")
        object = model.profile.frames.world(fromBase: tool + SIMD3(0.05, 0, 0.2))
        report(ee: false)
        say(little(.left))
        XCTAssertNotNil(accepted(), "5 cm across")
    }

    /// A newer state without positions (and so without a pinch point) does not hide the newest one that has them:
    /// the gate still judges on the full state, refusing when it is beyond the distance and accepting when within.
    func testTheNearTargetGateJudgesTheNewestStateWithPositions() {
        bringUp()
        let bare: [String: Any] = ["estop": false, "ik": "ok", "gripper": "open"]
        object = model.profile.frames.world(fromBase: pinch(arm: arm) + SIMD3(0.08, 0.08, 0))
        report()
        clock += 50
        observer?.server("state", bare)
        say(little(.left))
        XCTAssertEqual(refused(), "too_far_from_target", "11.3 cm across in the newest state with positions")
        XCTAssertEqual(wire.count("pose_start"), 0)
        object = model.profile.frames.world(fromBase: pinch(arm: arm) + SIMD3(0.05, 0, 0))
        report()
        clock += 50
        observer?.server("state", bare)
        events = []
        say(little(.left))
        XCTAssertNotNil(accepted(), "5 cm across in the newest state with positions")
    }

    // MARK: Fix round 1: refusals

    /// Check 1: the app inactive, and a route that is not an operating one, refuse `not_operating`, with the aids off
    /// and on (the door reads neither).
    func testNotOperatingWhenInactiveOrOffTheOperatingRoutes() {
        for aids in [false, true] {
            bringUp(aids: aids)
            model.activeChanged(false)
            say(little(.left))
            XCTAssertEqual(refused(), "not_operating", "aids \(aids): inactive")
            model.activeChanged(true)
            model.send(.openSettings)
            XCTAssertEqual(model.session.route, .s6)
            say(.gripper(.close))
            XCTAssertEqual(refused(), "not_operating", "aids \(aids): Settings")
            XCTAssertEqual(wire.count("pose_start") + wire.count("gripper_jog_start"), 0, "aids \(aids)")
        }
    }

    /// No link: a lost link leaves the operating screen, so the door refuses `not_operating`; a link being replaced,
    /// which the session still reads as connected, is the link's own refusal of the start, `not_started_noLink`, told
    /// as for a pad hold. Check 3, the input rules' reasons: a scene reset waiting for its answer and a success on
    /// show (sim busy; also right after a success ended a move, in `testATaskSuccessEndsTheMove`), with the pad's
    /// words. Nothing on the wire for any of them.
    func testNoLinkResetPendingAndSimBusy() {
        for aids in [false, true] {
            bringUp(aids: aids)
            wire.onClose?()
            say(little(.left))
            XCTAssertEqual(refused(), "not_operating", "aids \(aids): the link lost")
            XCTAssertNotEqual(model.session.route, .p4, "aids \(aids)")

            bringUp(aids: aids)
            model.connect()
            XCTAssertTrue(model.session.state.connected, "aids \(aids)")
            let sent = wire.sent.count
            say(little(.left))
            XCTAssertEqual(refused(), "not_started_noLink", "aids \(aids): a link being replaced")
            XCTAssertEqual(model.cueLog.last?.event, .refused(.noLink), "aids \(aids)")
            XCTAssertFalse(wire.sent.dropFirst(sent).contains { $0["type"] as? String == "pose_start" }, "aids \(aids)")

            bringUp(aids: aids)
            XCTAssertTrue(model.link.resetScene())
            XCTAssertTrue(model.link.resetPending)
            say(little(.left))
            XCTAssertEqual(refused(), "input_wait", "aids \(aids): a reset waiting")
            XCTAssertEqual(model.cueLog.last?.event, .refused(.notReady), "aids \(aids)")
            XCTAssertEqual(wire.count("pose_start"), 0, "aids \(aids)")

            bringUp(aids: aids)
            report(extra: ["task_success": true])
            wire.server("state", statePayload(extra: ["task_success": true]))
            say(.gripper(.open))
            XCTAssertEqual(refused(), "input_wait", "aids \(aids): a success on show")
            XCTAssertEqual(wire.count("gripper_jog_start"), 0, "aids \(aids)")
        }
    }

    /// Check 2 against each other owner of the arm: another spoken hold, a wrist button's hold, the reset countdown,
    /// a latched follow and a move to a tapped point. Each refuses `engaged` with nothing new on the wire.
    func testEngagedByEachOtherOwner() {
        bringUp()
        say(little(.left))
        let starts = wire.count("pose_start")
        say(little(.right))
        XCTAssertEqual(refused(), "engaged", "another spoken move")
        say(.gripper(.close))
        XCTAssertEqual(refused(), "engaged", "a jaw phrase during a spoken move")
        XCTAssertEqual(wire.count("pose_start"), starts)
        XCTAssertEqual(wire.count("gripper_jog_start"), 0)

        bringUp()
        model.setPrecisionPanelOpen(true)
        model.setPanelPage(.wrist)
        model.wristButtonDown(.turnLeft)
        XCTAssertTrue(model.session.state.wristMoving)
        say(little(.left))
        XCTAssertEqual(refused(), "engaged", "a wrist button")
        model.wristButtonUp(.turnLeft)

        bringUp()
        let band = centre(model.operating.layout!.topBand)
        touch(5, .began, at: band)
        for _ in 0..<10 { tick() }
        XCTAssertNotNil(model.controller.resetCountdown, "the countdown runs")
        say(little(.left))
        XCTAssertEqual(refused(), "engaged", "the countdown")
        touch(5, .cancelled, at: band)

        bringUp(aids: true, lock: .pressPress)
        clock += 100
        model.keyEvent(.upper, down: true)
        clock += 100
        model.keyEvent(.upper, down: false)
        guard case .latched? = model.controller.arbiter.engagement else { return XCTFail("no latched follow") }
        say(little(.left))
        XCTAssertEqual(refused(), "engaged", "a latched follow")

        bringUp(aids: true)
        model.taskAid = true
        let rect = SurfaceLayout.Rect(x: 118, y: 262, width: 166, height: 166)
        model.surfaceChanged(width: 402, height: 874, safeTop: 62, safeBottom: 34)
        model.guidePanelChanged(rect)
        guard let panel = model.inputFacts().goPanel else { return XCTFail("no panel reaches the rules") }
        let point = panel.point(over: pinch(arm: arm) + SIMD3(0.06, 0, 0))
        clock += 50
        touch(6, .began, at: point)
        clock += 50
        touch(6, .ended, at: point)
        tick()
        guard case .going? = model.controller.arbiter.engagement else {
            return XCTFail("no move: \(String(describing: model.controller.arbiter.engagement))")
        }
        let goStarts = wire.count("pose_start")
        say(little(.left))
        XCTAssertEqual(refused(), "engaged", "a move to a tapped point")
        XCTAssertEqual(wire.count("pose_start"), goStarts)
    }

    /// Check 7, the link's own refusals of a start come back as `not_started_<refusal>`: a calibrated server whose
    /// newest state is stale (no arm data) or still says it runs a hold (busy), and a simulator that stopped running,
    /// for a move and for a jaw hold, which no finger will release. Nothing stays held, and nothing is on the wire.
    func testTheLinksOwnStartRefusals() {
        for aids in [false, true] {
            bringUp(aids: aids, tool: true)
            clock += 500
            say(little(.left))
            XCTAssertEqual(refused(), "not_started_noArmData", "aids \(aids)")
            XCTAssertFalse(model.session.state.armMoving, "aids \(aids)")
            XCTAssertFalse(model.controller.spokenHoldLive, "aids \(aids)")

            bringUp(aids: aids, tool: true)
            wire.server("state", statePayload(ik: "pose_tracking"))
            say(little(.left))
            XCTAssertEqual(refused(), "not_started_busy", "aids \(aids)")
            XCTAssertEqual(wire.count("pose_start"), 0, "aids \(aids)")

            bringUp(aids: aids)
            for _ in 0..<3 {
                clock += 200
                wire.server("state", statePayload(extra: ["sim_stalled": true, "loop_age_ms": 5_000]))
                tick()
            }
            XCTAssertTrue(model.link.simulatorStalled, "aids \(aids)")
            say(little(.left))
            XCTAssertEqual(refused(), "not_started_simulatorStalled", "aids \(aids): a move")
            say(.gripper(.close))
            XCTAssertEqual(refused(), "not_started_simulatorStalled", "aids \(aids): a jaw hold")
            XCTAssertNil(model.session.state.gripperMoving, "aids \(aids): the door ended the press the session kept")
            XCTAssertFalse(model.controller.spokenHoldLive, "aids \(aids)")
            XCTAssertEqual(wire.count("pose_start") + wire.count("gripper_jog_start"), 0, "aids \(aids)")
        }
    }

    /// The barrier for spoken jaws on a link that has never reported a position: the answered stop alone.
    func testTheJawBarrierOnALinkWithoutPositions() {
        bringUp(positions: false)
        say(.gripper(.open))
        XCTAssertNotNil(accepted())
        idle(ms: 5_000)
        XCTAssertEqual(ended()?["verdict"] as? String, "time_limit")
        events = []
        say(.gripper(.close))
        XCTAssertEqual(refused(), "wait", "the jaw stop is not answered")
        let start = wire.messages("gripper_jog_start").last!["seq"] as! Int
        wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "gripper_jog_stopped"])
        say(.gripper(.close))
        XCTAssertNotNil(accepted(), "no position will ever come: the answer is enough")
    }

    /// The hidden axis control's launch argument (`-voiceEntry YES`) refuses `input_wait`, axis chosen or not; it is
    /// read when the model is made, from the launch's argument domain.
    func testTheVoiceEntryLaunchArgumentRefuses() {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var launched = saved
        launched["voiceEntry"] = "YES"
        defaults.setVolatileDomain(launched, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        bringUp()
        XCTAssertTrue(model.voiceEntryShown)
        say(little(.left))
        XCTAssertEqual(refused(), "input_wait")
        say(.gripper(.close))
        XCTAssertEqual(refused(), "input_wait")
        XCTAssertEqual(wire.count("pose_start") + wire.count("gripper_jog_start"), 0)
        defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain)
        bringUp()
        XCTAssertFalse(model.voiceEntryShown)
        say(little(.left))
        XCTAssertNotNil(accepted(), "without the argument")
    }

    /// When two checks fail the earlier refuses: no voice section before buttons mode; buttons mode before an
    /// inactive app; an inactive app before a finger on the top band; that finger before a stopped robot; the target
    /// before an unanswered stop; a close while gripping before an unanswered stop.
    func testTheOrderWhenTwoChecksFail() {
        var profile = TestProfiles.so101
        profile.voice = nil
        bringUp(.buttons, profile: profile)
        say(little(.left))
        XCTAssertEqual(refused(), "not_available")

        bringUp(.buttons)
        model.activeChanged(false)
        say(little(.left))
        XCTAssertEqual(refused(), "not_in_this_mode")

        bringUp()
        let band = centre(model.operating.layout!.topBand)
        touch(7, .began, at: band)
        model.activeChanged(false)
        say(little(.left))
        XCTAssertEqual(refused(), "not_operating", "inactive before engaged")
        model.activeChanged(true)
        touch(7, .cancelled, at: band)

        bringUp()
        model.send(.stop)
        touch(8, .began, at: band)
        say(little(.left))
        XCTAssertEqual(refused(), "engaged", "engaged before stopped")
        touch(8, .cancelled, at: band)

        bringUp()
        followedMove(.left)
        events = []
        object = model.profile.frames.world(fromBase: pinch(arm: arm) + SIMD3(0.08, 0.08, 0))
        report()
        say(little(.left))
        XCTAssertEqual(refused(), "too_far_from_target", "the target before the unanswered stop")

        bringUp()
        say(.gripper(.close))
        report(ik: "gripper_contact", jaw: 20)
        tick()
        XCTAssertEqual(ended()?["verdict"] as? String, "contact")
        events = []
        say(.gripper(.close))
        XCTAssertEqual(refused(), "already_gripping", "gripping before the unanswered jaw stop")
    }

    // MARK: Fix round 1: endings

    /// The server ends a spoken move with a success: `ended_by_link`, told by the success's own narration alone (no
    /// "Stopped here.", no let-go words), and the next phrase waits while the success shows. With the aids off and on.
    func testATaskSuccessEndsTheMove() {
        for aids in [false, true] {
            bringUp(aids: aids)
            say(little(.left))
            run(ms: 400)
            let mark = model.cueLog.count
            let start = wire.messages("pose_start").last!["seq"] as! Int
            wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "task_success"])
            XCTAssertEqual(ended()?["verdict"] as? String, "ended_by_link", "aids \(aids)")
            XCTAssertFalse(model.session.state.armMoving, "aids \(aids)")
            XCTAssertEqual(wire.count("pose_stop"), 0, "aids \(aids): the server ended it")
            let told = model.cueLog.dropFirst(mark).map(\.event)
            XCTAssertFalse(told.contains { if case .drive = $0 { true } else { false } }, "aids \(aids): \(told)")
            XCTAssertFalse(told.contains { if case .letGo = $0 { true } else { false } }, "aids \(aids): \(told)")
            wire.server("state", statePayload(extra: ["task_success": true]))
            events = []
            say(little(.left))
            XCTAssertEqual(refused(), "input_wait", "aids \(aids): after a success")
        }
    }

    /// The simulator stops while a spoken move runs and the server answers it `sim_stalled`: `ended_by_link`, told as
    /// the server's ending of a move nobody holds, never as a let-go. With the aids off and on.
    func testASimulatorStallEndsTheMove() {
        for aids in [false, true] {
            bringUp(aids: aids)
            say(little(.left))
            run(ms: 400)
            let mark = model.cueLog.count
            let start = wire.messages("pose_start").last!["seq"] as! Int
            wire.server("ack", seq: start, ["seq": start, "status": "rejected", "reason": "sim_stalled"])
            XCTAssertEqual(ended()?["verdict"] as? String, "ended_by_link", "aids \(aids)")
            let told = model.cueLog.dropFirst(mark).map(\.event)
            XCTAssertEqual(told, [.drive(.endedByServer(.simulatorStalled))], "aids \(aids)")
        }
    }

    /// On the tool point's path the link pauses the move to learn where the arm is; a server that never finishes the
    /// paused hold makes the link end it at the resync's timeout: `ended_by_link`, told "Stopped here." with why.
    func testAResyncTimeoutEndsTheMove() {
        for aids in [false, true] {
            bringUp(aids: aids, tool: true)
            say(.move(.forward, .centimetres(2)))
            let along = model.profile.frames.baseVector(.forward)
            var stops = 0
            var mark = model.cueLog.count
            let end = clock + 6_000
            var nextReport = clock + 200
            while clock < end, model.controller.spokenHoldLive {
                if stops == 0 { mark = model.cueLog.count }
                tick()
                stops = wire.count("pose_stop")
                if clock >= nextReport {
                    nextReport += 200
                    if stops == 0 {
                        tool += along * 0.001
                        arm += along * 0.001
                    }
                    report()
                }
            }
            XCTAssertEqual(stops, 1, "aids \(aids): the resync's stop, never answered")
            XCTAssertEqual(ended()?["verdict"] as? String, "ended_by_link", "aids \(aids)")
            XCTAssertEqual(
                model.cueLog.dropFirst(mark).map(\.event), [.drive(.ended(.noAnswer))], "aids \(aids): once")
        }
    }

    /// The endings the app and the link cause end a spoken jaw hold as they end a move: the verdict, the jaw stop sent
    /// once by the app where the link is still up, and never the let-go words. With the aids off and on.
    func testEachNonInputEndingOfASpokenJawHold() {
        let cases: [(String, (SpokenMoveTests) -> Void)] = [
            ("app_inactive", { $0.model.activeChanged(false) }),
            ("camera_stopped", { $0.model.controller.cameraInterrupted(true) }),
            ("scene_reset", { $0.model.controller.sceneReset() }),
            ("left_screen", { $0.model.send(.openSettings) }),
            (
                "slow_link",
                {
                    $0.model.send(.linkLatency(ms: 450))
                    $0.model.send(.linkLatency(ms: 450))
                }
            ),
            ("link_lost", { $0.wire.onClose?() }),
        ]
        for aids in [false, true] {
            for (verdict, end) in cases {
                bringUp(aids: aids)
                say(.gripper(.close))
                run(ms: 300)
                let mark = model.cueLog.count
                // The connection the hold ran on: a lost link's reconnect makes a new one.
                let held: SpokenWire = wire
                XCTAssertGreaterThan(held.count("jog_keepalive"), 0, "the hold's keepalive runs")
                XCTAssertEqual(held.count("gripper_jog_stop"), 0)
                end(self)
                let name = "aids \(aids), \(verdict)"
                XCTAssertEqual(ended()?["verdict"] as? String, verdict, name)
                XCTAssertFalse(model.controller.spokenHoldLive, name)
                XCTAssertNil(model.session.state.gripperMoving, name)
                // Exactly one stop for every ending, a lost link's included: the app hands it to the connection the
                // hold ran on.
                XCTAssertEqual(held.count("gripper_jog_stop"), 1, name)
                let keepalives = held.count("jog_keepalive")
                idle(ms: 1_000)
                XCTAssertEqual(held.count("jog_keepalive"), keepalives, "\(name): the keepalive stops")
                XCTAssertEqual(held.count("gripper_jog_stop"), 1, "\(name): once")
                let told = model.cueLog.dropFirst(mark).map(\.event)
                XCTAssertFalse(told.contains { if case .letGo = $0 { true } else { false } }, "\(name): \(told)")
                XCTAssertFalse(told.contains { if case .drive = $0 { true } else { false } }, "\(name): \(told)")
            }
        }
    }

    /// The jaw start the link cannot send (the simulator stopped running): no finger will release the press the
    /// session keeps, so the door ends it, records `not_started_simulatorStalled`, and the operator hears the pad's
    /// refusal; a later phrase is taken once the simulator runs again.
    func testAJawStartTheLinkCannotSend() {
        bringUp()
        for _ in 0..<3 {
            clock += 200
            wire.server("state", statePayload(extra: ["sim_stalled": true, "loop_age_ms": 5_000]))
            tick()
        }
        XCTAssertTrue(model.link.simulatorStalled)
        say(.gripper(.open))
        XCTAssertEqual(refused(), "not_started_simulatorStalled")
        XCTAssertEqual(model.cueLog.last?.event, .refused(.simulatorStalled))
        XCTAssertNil(model.session.state.gripperMoving)
        XCTAssertFalse(model.controller.spokenHoldLive)
        XCTAssertEqual(wire.count("gripper_jog_start"), 0)
        XCTAssertNil(accepted())
    }

    /// A resync re-sends the start from where the arm then stands; the move's origin stays where its first start
    /// went out. The scripted arm lags until the first resync and then makes 13.5 of the 18.5 mm it travels: judged
    /// from the restart point it would never arrive, judged from the origin it does. With the aids off and on (they
    /// change where the link takes a start point).
    func testTheOriginIsKeptAcrossAResync() {
        for aids in [false, true] {
            bringUp(aids: aids, tool: true)
            say(.move(.forward, .centimetres(2)))
            let along = model.profile.frames.baseVector(.forward)
            let from = tool
            var resynced = false
            var travelAtResync = 0.0
            let end = clock + 8_000
            var nextReport = clock + 200
            while clock < end, model.controller.spokenHoldLive {
                let stops = wire.count("pose_stop")
                tick()
                if wire.count("pose_stop") > stops, model.session.state.armMoving {
                    if !resynced { travelAtResync = simd_dot(tool - from, along) }
                    resynced = true
                    answerStop()
                }
                if clock >= nextReport {
                    nextReport += 200
                    let travel = simd_dot(tool - from, along)
                    let step = resynced ? min(0.002, 0.0185 - travel) : 0.001
                    if step > 0 {
                        tool += along * step
                        arm += along * step
                    }
                    report()
                }
            }
            XCTAssertTrue(resynced, "aids \(aids): the link paused the hold")
            XCTAssertLessThan(travelAtResync, 0.006, "aids \(aids): the resync came early")
            XCTAssertGreaterThan(0.0185 - travelAtResync, 0, "aids \(aids)")
            XCTAssertLessThan(0.0185 - travelAtResync, 0.018, "aids \(aids): from the restart point it falls short")
            XCTAssertEqual(ended()?["verdict"] as? String, "arrived", "aids \(aids)")
            XCTAssertEqual(Double(ended()?["measured_mm"] as? String ?? "") ?? 0, 18.5, accuracy: 0.6, "aids \(aids)")
        }
    }

    /// The lowest-point limit reaches the spoken move through the link: with the aids on, an arm that stands against a
    /// spoken "down" is told "Can't go lower." and the move ends `blocked` on that event. With the aids off that rule
    /// does not exist, and the monitor's other blocked rule ends it.
    func testTheLowestLimitThroughTheLinkWithTheAidsOnAndTheOtherRuleOff() {
        for aids in [true, false] {
            bringUp(aids: aids)
            say(.move(.down, .centimetres(3)))
            run(ms: 7_000, until: { !self.model.controller.spokenHoldLive })
            XCTAssertEqual(ended()?["verdict"] as? String, "blocked", "aids \(aids)")
            let limits = model.cueLog.map(\.event).filter { [.limit(.lowest), .limit(.blocked)].contains($0) }
            XCTAssertEqual(limits, [aids ? .limit(.lowest) : .limit(.blocked)], "aids \(aids)")
            XCTAssertEqual(wire.count("pose_stop"), 1, "aids \(aids)")
        }
    }

    // MARK: Fix round 1: the next press, the record, the hooks

    /// Each kind of input that ends a spoken move, once lifted and the stop answered, works again the next time that
    /// same control is pressed: the upper key starts a hold, a control-surface touch reaches the input rules, the
    /// gear's tap opens Settings, the top band starts the countdown, the panel's button opens the panel.
    func testAfterEachInputEndedAMoveThatSameControlWorksAgain() {
        let layout = { (test: SpokenMoveTests) in test.model.operating.layout! }
        let cases: [(String, (SpokenMoveTests) -> Void, (SpokenMoveTests) -> Void, (SpokenMoveTests) -> Bool)] = [
            (
                "upper key", { $0.model.keyEvent(.upper, down: true) }, { $0.model.keyEvent(.upper, down: false) },
                { $0.model.session.state.armMoving }
            ),
            (
                "control surface", { $0.touch(1, .began, at: $0.centre(layout($0).controlSurface)) },
                { $0.touch(1, .ended, at: $0.centre(layout($0).controlSurface)) },
                { $0.model.controller.arbiter.isHoldingAnInput }
            ),
            (
                "gear", { $0.touch(2, .began, at: $0.centre(layout($0).gear)) },
                { $0.touch(2, .ended, at: $0.centre(layout($0).gear)) },
                { $0.model.session.route == .s6 }
            ),
            (
                "top band", { $0.touch(3, .began, at: $0.centre(layout($0).topBand)) },
                { $0.touch(3, .ended, at: $0.centre(layout($0).topBand)) },
                { test in
                    for _ in 0..<10 { test.tick() }
                    return test.model.controller.resetCountdown != nil
                }
            ),
            (
                "panel button", { $0.model.setPrecisionPanelOpen(true) }, { _ in },
                { $0.model.controller.precisionPanelOpen }
            ),
        ]
        for (name, down, up, works) in cases {
            bringUp()
            say(little(.left))
            run(ms: 300)
            down(self)
            XCTAssertEqual(ended()?["verdict"] as? String, "input", name)
            XCTAssertFalse(works(self), "\(name): the press that ended the move did nothing else")
            clock += 100
            up(self)
            answerStop()
            clock += 100
            down(self)
            if name == "gear" { up(self) }
            XCTAssertTrue(works(self), "\(name): the next press works")
        }
    }

    /// With the panel open: after a pad button, the Close button, the page switch, the panel's close and a wrist button
    /// ended a spoken move, the same control pressed again acts; a second wrist press turns the wrist.
    func testWithThePanelOpenThatSameControlWorksAgain() {
        let cases: [(String, (SpokenMoveTests) -> Void, (SpokenMoveTests) -> Void, (SpokenMoveTests) -> Bool)] = [
            (
                "pad button", { $0.model.buttonDown(.forward) }, { $0.model.buttonUp(.forward) },
                { $0.model.session.state.armMoving }
            ),
            (
                "close button", { $0.model.buttonDown(.close) }, { $0.model.buttonUp(.close) },
                { $0.model.session.state.gripperMoving == .closed }
            ),
            ("page", { $0.model.setPanelPage(.wrist) }, { _ in }, { $0.model.controller.panelPage == .wrist }),
            (
                "panel close", { $0.model.setPrecisionPanelOpen(false) }, { _ in },
                { !$0.model.controller.precisionPanelOpen }
            ),
        ]
        for (name, press, release, works) in cases {
            bringUp()
            model.setPrecisionPanelOpen(true)
            say(little(.left))
            run(ms: 300)
            press(self)
            XCTAssertEqual(ended()?["verdict"] as? String, "input", name)
            XCTAssertFalse(works(self), "\(name): the press that ended the move did nothing else")
            release(self)
            answerStop()
            press(self)
            XCTAssertTrue(works(self), "\(name): the next press works")
        }
        bringUp()
        model.setPrecisionPanelOpen(true)
        model.setPanelPage(.wrist)
        say(little(.left))
        run(ms: 300)
        model.wristButtonDown(.turnLeft)
        XCTAssertEqual(ended()?["verdict"] as? String, "input", "wrist button")
        XCTAssertFalse(model.session.state.wristMoving)
        model.wristButtonUp(.turnLeft)
        answerStop()
        model.wristButtonDown(.turnLeft)
        XCTAssertTrue(model.session.state.wristMoving, "a second wrist press turns the wrist")
        XCTAssertEqual(wire.count("orient_start"), 1)
    }

    /// The record as it is written: the `session.log` lines and the telemetry envelopes on the link, kind and fields,
    /// for a refusal, an acceptance and an ending.
    func testTheRecordLinesAsWrittenAndSent() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Spoken-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.log")
        let record = SessionRecord(url: url)
        bringUp(record: record, telemetry: true)
        let before = wire.sent.count
        say(.again)
        followedMove(.forward)
        let ended = ended() ?? [:]
        record.flush()
        let log = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let refusedLine = "voice_move refused command=\(VoiceCommand.again.code) reason=say_direction_first"
        XCTAssertTrue(log.contains(refusedLine), log)
        let code = little(.forward).code
        XCTAssertTrue(log.contains("voice_move accepted command=\(code) hold=move metres=0.0100"), log)
        let endedLine =
            "voice_move ended command=\(code) commanded_mm=\(ended["commanded_mm"] as? String ?? "?") "
            + "duration_ms=\(ended["duration_ms"] as? Int ?? -1) hold=move "
            + "measured_mm=\(ended["measured_mm"] as? String ?? "?") readings=\(ended["readings"] as? Int ?? -1) "
            + "verdict=arrived"
        XCTAssertTrue(log.contains(endedLine), "\(endedLine)\n\(log)")
        let telemetry = wire.sent.dropFirst(before).filter { $0["type"] as? String == "telemetry" }
            .compactMap { $0["payload"] as? [String: Any] }
            .filter { ($0["kind"] as? String)?.hasPrefix("voice_move") == true }
        XCTAssertEqual(
            telemetry.map { $0["kind"] as? String }, ["voice_move_refused", "voice_move_accepted", "voice_move_ended"])
        let details = telemetry.map { $0["details"] as? [String: Any] ?? [:] }
        XCTAssertEqual(details.first?["reason"] as? String, "say_direction_first")
        XCTAssertEqual(details.first?["command"] as? String, VoiceCommand.again.code)
        XCTAssertEqual(details.dropFirst().first?["metres"] as? String, "0.0100")
        XCTAssertEqual(details.dropFirst().first?["hold"] as? String, "move")
        let last = details.last ?? [:]
        for key in ["verdict", "commanded_mm", "measured_mm", "hold", "command"] {
            XCTAssertEqual(last[key] as? String, ended[key] as? String, key)
        }
        for key in ["duration_ms", "readings"] { XCTAssertEqual(last[key] as? Int, ended[key] as? Int, key) }
    }

    /// The step's own verdicts, arrived, time limit and unmeasured, say nothing new: no cue at all is raised from the
    /// tick that ends the move through the stop's answer. With the aids off and on.
    func testTheStepsOwnVerdictsSayNothingNew() {
        for aids in [false, true] {
            for verdict in ["arrived", "time_limit", "unmeasured"] {
                bringUp(aids: aids, listening: verdict != "unmeasured")
                say(little(.left))
                let along = model.profile.frames.baseVector(.left)
                let step = verdict == "arrived" ? 0.002 : 0.0004
                var mark = model.cueLog.count
                let end = clock + 4_000
                var nextReport = clock + 200
                while clock < end, model.controller.spokenHoldLive {
                    mark = model.cueLog.count
                    tick()
                    if clock >= nextReport, model.controller.spokenHoldLive {
                        nextReport += 200
                        arm += along * step
                        tool += along * step
                        report()
                    }
                }
                let name = "aids \(aids), \(verdict)"
                XCTAssertEqual(ended()?["verdict"] as? String, verdict, name)
                answerStop()
                run(ms: 400)
                XCTAssertEqual(model.cueLog.dropFirst(mark).map(\.event), [], name)
            }
        }
    }

    /// The grasp hints' hooks run exactly once each for a spoken close, one press and one release, as for a pressed
    /// close.
    func testTheGraspHooksRunOnceEachForASpokenClose() {
        func calls(_ close: (SpokenMoveTests) -> Void, _ release: (SpokenMoveTests) -> Void) -> [String] {
            bringUp()
            var calls: [String] = []
            model.onGraspHook = { calls.append($0) }
            close(self)
            run(ms: 600)
            release(self)
            run(ms: 200)
            return calls
        }
        let pressed = calls(
            {
                $0.model.setPrecisionPanelOpen(true)
                $0.model.buttonDown(.close)
            },
            { $0.model.buttonUp(.close) })
        let spoken = calls({ $0.say(.gripper(.close)) }, { $0.model.keyEvent(.lower, down: true) })
        XCTAssertEqual(pressed, ["press", "release"])
        XCTAssertEqual(spoken, ["press", "release"])
        let ended = calls({ $0.say(.gripper(.close)) }, { $0.report(ik: "gripper_contact", jaw: 20) })
        XCTAssertEqual(ended, ["press", "release"], "ended by contact")
    }

    // MARK: The lift after a refused move

    /// The server ends the running hold with `reason`, as an answer to its start.
    private func refuseHold(_ reason: String) {
        let start = wire.messages("pose_start").last!["seq"] as! Int
        wire.server("ack", seq: start, ["seq": start, "status": "rejected", "reason": reason])
    }

    /// The server's stop of the hold, then the next state of the arm on both connections, as the server sends them.
    private func refuseHoldAndReport(_ reason: String) {
        refuseHold(reason)
        wire.server("state", statePayload())
        report()
    }

    private func controlPoint(of start: [String: Any]?) -> String? {
        (start?["payload"] as? [String: Any])?["control_point"] as? String
    }

    private func liftEvents(_ kind: String) -> [[String: Any]] {
        events.filter { $0.kind == kind && $0.details["command"] as? String == "lift_after_refusal" }.map(\.details)
    }

    private func told(since mark: Int) -> [CueKey] { model.cueLog.dropFirst(mark).map(\.event) }

    private func trying(_ events: [CueKey]) -> Int { events.filter { $0 == .voiceControl(.tryAnotherWay) }.count }

    /// A spoken move the server stops for a contact or a joint limit is followed by 1 cm up on the body's path, said as
    /// "Trying another way." before it goes; it ends as a spoken step does, and one sentence lifts once.
    func testAMoveStoppedForAContactOrAJointLimitIsFollowedByAOneCentimetreLift() {
        let reasons = [
            "tool_measured_corridor", "tool_wrist_unsettled", "tool_joint_step", "tool_joint_limit",
            "tool_actuator_joint_limit",
        ]
        let arms = [("SO-101", TestProfiles.so101), ("bench arm B", TestProfiles.benchB)]
        for (arm, profile) in arms {
            for server in reasons {
                let reason = "\(arm) \(server)"
                bringUp(tool: true, profile: profile)
                say(little(.left))
                XCTAssertNotNil(accepted(), reason)
                run(ms: 600)
                XCTAssertEqual(controlPoint(of: wire.messages("pose_start").last), "tool", reason)
                let mark = model.cueLog.count
                refuseHoldAndReport(server)
                XCTAssertEqual(ended()?["verdict"] as? String, "ended_by_link", reason)
                XCTAssertEqual(wire.count("pose_start"), 1, "\(reason): nothing goes out before the next tick")
                tick()
                XCTAssertTrue(model.controller.spokenHoldLive, reason)
                XCTAssertEqual(wire.count("pose_start"), 2, reason)
                XCTAssertNil(controlPoint(of: wire.messages("pose_start").last), "\(reason): the body's path")
                XCTAssertNil(
                    (wire.messages("pose_start").last?["payload"] as? [String: Any])?["tool_motion"], "\(reason)")
                XCTAssertEqual(liftEvents("accepted").count, 1, reason)
                XCTAssertEqual(liftEvents("accepted").first?["metres"] as? String, "0.0100", reason)
                XCTAssertEqual(liftEvents("accepted").first?["trigger"] as? String, server)
                XCTAssertEqual(trying(told(since: mark)), 1, "\(reason): said once, as it starts")
                XCTAssertEqual(
                    model.controller.rememberedDirection, .left, "\(reason): 'a little more' still goes left")
                let up = model.profile.frames.baseVector(.up)
                let link = model.profile.frames.linkVector(.up)
                run(ms: 3_000, follow: up, step: 0.002, until: { !self.model.controller.spokenHoldLive })
                let lift = liftEvents("ended").last
                XCTAssertEqual(lift?["verdict"] as? String, "arrived", reason)
                XCTAssertEqual(lift?["trigger"] as? String, server)
                let commanded = Double(lift?["commanded_mm"] as? String ?? "") ?? 0
                XCTAssertTrue(
                    (8.0...10.0).contains(commanded), "\(reason): ended on the measured arm near 1 cm: \(commanded)")
                XCTAssertNotEqual(lift?["measured_mm"] as? String, "none", reason)
                XCTAssertTrue(offsets().suffix(5).allSatisfy { simd_length($0) <= 0.01 + 1e-6 }, reason)
                XCTAssertGreaterThan(simd_dot(offsets().last ?? .zero, link), 0.008, "\(reason): up, about 1 cm")
                XCTAssertEqual(model.controller.rememberedDirection, .left, reason)
                answerStop()
                idle(ms: 3_000)
                XCTAssertEqual(wire.count("pose_start"), 2, "\(reason): one lift for one sentence")
                XCTAssertEqual(liftEvents("accepted").count, 1, reason)
            }
        }
    }

    /// A path out of reach, a refusal the lift does not answer, a stop, a finger, a button hold and a move that arrives
    /// start no lift.
    func testNothingElseLifts() {
        for reason in ["tool_no_converged_path", "tool_path_corridor", "tool_target_lead", "pose_watchdog_timeout"] {
            bringUp(tool: true)
            say(little(.left))
            run(ms: 600)
            let mark = model.cueLog.count
            refuseHoldAndReport(reason)
            XCTAssertEqual(ended()?["verdict"] as? String, "ended_by_link", reason)
            idle(ms: 3_000)
            XCTAssertEqual(wire.count("pose_start"), 1, reason)
            XCTAssertEqual(trying(told(since: mark)), 0, reason)
            XCTAssertTrue(liftEvents("accepted").isEmpty && liftEvents("abandoned").isEmpty, reason)
        }
        bringUp(tool: true)
        say(little(.left))
        run(ms: 600)
        model.send(.stop)
        XCTAssertEqual(ended()?["verdict"] as? String, "stop")
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 1, "stop")
        bringUp(tool: true)
        say(little(.left))
        run(ms: 600)
        model.keyEvent(.lower, down: true)
        XCTAssertEqual(ended()?["verdict"] as? String, "input")
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 1, "a finger")
        bringUp(tool: true)
        say(little(.left))
        run(ms: 600)
        wire.onClose?()
        XCTAssertEqual(ended()?["verdict"] as? String, "link_lost")
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 1, "link lost")
        bringUp(tool: true)
        say(little(.left))
        run(
            ms: 4_000, follow: model.profile.frames.baseVector(.left), step: 0.002,
            until: { !self.model.controller.spokenHoldLive })
        XCTAssertEqual(ended()?["verdict"] as? String, "arrived")
        answerStop()
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 1, "arrived")
        bringUp(tool: true)
        model.setPrecisionPanelOpen(true)
        model.buttonDown(.left)
        run(ms: 600)
        XCTAssertEqual(wire.count("pose_start"), 1)
        refuseHoldAndReport("tool_measured_corridor")
        model.buttonUp(.left)
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 1, "a button hold")
        XCTAssertTrue(liftEvents("accepted").isEmpty)
    }

    /// The lift itself stopped by the server is not lifted again, and says nothing more.
    func testARefusedLiftIsNotLiftedAgain() {
        bringUp(tool: true)
        say(little(.left))
        run(ms: 600)
        refuseHoldAndReport("tool_measured_corridor")
        tick()
        XCTAssertEqual(wire.count("pose_start"), 2)
        let mark = model.cueLog.count
        refuseHold("tool_joint_limit")
        XCTAssertEqual(liftEvents("ended").last?["verdict"] as? String, "ended_by_link")
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 2, "no second lift")
        XCTAssertEqual(trying(told(since: mark)), 0)
        XCTAssertEqual(liftEvents("accepted").count, 1)
    }

    /// The server's stop of the hold is not answered and no new position is heard: the lift waits two seconds, is given
    /// up with `wait` on record, and says nothing. Positions heard afterwards do not bring it back.
    func testTheLiftIsGivenUpWhenTheStopIsNotAnsweredInTwoSeconds() {
        bringUp(tool: true)
        say(little(.left))
        run(ms: 600)
        let mark = model.cueLog.count
        refuseHold("tool_measured_corridor")
        idle(ms: 1_900)
        XCTAssertTrue(liftEvents("abandoned").isEmpty, "still waiting")
        idle(ms: 300)
        XCTAssertEqual(liftEvents("abandoned").count, 1)
        XCTAssertEqual(liftEvents("abandoned").first?["reason"] as? String, "timeout")
        XCTAssertEqual(liftEvents("abandoned").first?["blocked_by"] as? String, SpokenRefusal.wait.code)
        XCTAssertEqual(liftEvents("abandoned").first?["trigger"] as? String, "tool_measured_corridor")
        wire.server("state", statePayload())
        report()
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 1, "given up for good")
        XCTAssertEqual(trying(told(since: mark)), 0, "nothing said")
        XCTAssertTrue(liftEvents("accepted").isEmpty)
    }

    /// The lift starts when the conditions come back inside the two seconds.
    func testTheLiftStartsWhenTheConditionsComeBackInTime() {
        bringUp(tool: true)
        say(little(.left))
        run(ms: 600)
        refuseHoldAndReport("tool_joint_limit")
        wire.server("state", statePayload(extra: ["task_success": true]))
        report(extra: ["task_success": true])
        idle(ms: 1_000)
        XCTAssertEqual(wire.count("pose_start"), 1)
        wire.server("state", statePayload())
        report()
        idle(ms: 100)
        XCTAssertEqual(wire.count("pose_start"), 2)
        XCTAssertEqual(liftEvents("accepted").count, 1)
    }

    // MARK: The lift and what the operator says around it

    /// A move the server stops for a contact, then the lift's start: both connections report after the stop, one tick
    /// starts the lift.
    private func startTheLift(_ reason: String = "tool_measured_corridor") {
        say(little(.left))
        XCTAssertNotNil(accepted(), reason)
        run(ms: 600)
        refuseHoldAndReport(reason)
        tick()
        XCTAssertTrue(model.controller.spokenHoldLive, "the lift runs")
        XCTAssertEqual(liftEvents("accepted").count, 1, reason)
    }

    private func cues(since mark: Int, _ cue: CueKey) -> Int { told(since: mark).filter { $0 == cue }.count }

    /// A command that reaches the door while the lift runs is told to wait: nothing is in the operator's hand, so
    /// "Let go first." is the wrong sentence. The record says wait, nothing starts, and the lift goes on to its end.
    /// The operator's own spoken move keeps its answer of 1.9.0 for the same command.
    func testACommandWhileTheLiftRunsIsToldToWaitNotToLetGo() {
        bringUp(tool: true)
        startTheLift()
        var mark = model.cueLog.count
        events = []
        say(little(.right))
        XCTAssertEqual(refused(), "wait")
        XCTAssertEqual(cues(since: mark, .refused(.notReady)), 1, "told as a command before a stop's answer is")
        XCTAssertEqual(cues(since: mark, .refused(.letGoFirst)), 0, "never the words for a hand on a control")
        XCTAssertEqual(wire.count("pose_start"), 2, "nothing new started")
        XCTAssertTrue(model.controller.spokenHoldLive, "the lift goes on")
        run(
            ms: 3_000, follow: model.profile.frames.baseVector(.up), step: 0.002,
            until: { !self.model.controller.spokenHoldLive })
        XCTAssertEqual(liftEvents("ended").last?["verdict"] as? String, "arrived")

        bringUp(tool: true)
        say(little(.left))
        run(ms: 600)
        mark = model.cueLog.count
        events = []
        say(little(.right))
        XCTAssertEqual(refused(), "engaged", "the operator's own move: unchanged")
        XCTAssertEqual(cues(since: mark, .refused(.letGoFirst)), 1)
    }

    /// A command that is accepted before the owed lift has started replaces it: the lift is dropped, it never starts
    /// and says nothing.
    func testACommandBeforeTheLiftStartsRunsAndTheLiftIsDropped() {
        bringUp(tool: true)
        say(little(.left))
        run(ms: 600)
        refuseHold("tool_measured_corridor")
        wire.server("state", statePayload())
        report()
        let mark = model.cueLog.count
        events = []
        say(little(.right))
        XCTAssertNotNil(accepted(), "the door is open: the new command runs")
        XCTAssertEqual(accepted()?["command"] as? String, "move_right_little")
        run(
            ms: 3_000, follow: model.profile.frames.baseVector(.right), step: 0.002,
            until: { !self.model.controller.spokenHoldLive })
        XCTAssertEqual(ended()?["verdict"] as? String, "arrived")
        answerStop()
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 2, "the new move and no lift")
        XCTAssertTrue(liftEvents("accepted").isEmpty && liftEvents("abandoned").isEmpty)
        XCTAssertEqual(trying(told(since: mark)), 0)
        XCTAssertEqual(model.controller.rememberedDirection, .right)
    }

    /// A session listens as it does around any spoken move: nothing listens while the lift runs, the pause is recorded
    /// once, the line shows paused (drawn as ready) and nothing from an earlier listen reaches the door; after the lift
    /// ends, however it ends, the session listens again once the stop is answered and a position heard.
    func testASessionPausesWhileTheLiftRunsAndListensAgainAfterEachEnding() {
        for ending in ["arrived", "blocked", "time_limit"] {
            bringUp(tool: true, voice: true, continuous: true)
            var kinds: [String] = []
            model.onVoiceSessionEvent = { kind, _ in kinds.append(kind) }
            model.voiceControlDown()
            model.voiceControlLift()
            ears!.hear("往左一點", final: true)
            XCTAssertNotNil(accepted(), ending)
            run(ms: 600)
            refuseHoldAndReport("tool_joint_limit")
            if !sentences!.waiting.isEmpty { sentences!.startNext() }
            sentences!.finishSpeaking()
            tick()
            XCTAssertEqual(liftEvents("accepted").count, 1, ending)
            XCTAssertFalse(model.voiceControl.listening, "\(ending): not while the lift runs")
            XCTAssertEqual(model.voiceControl.blocker(), .held, ending)
            XCTAssertEqual(model.voiceControl.result.outcome, .paused, "\(ending): drawn as ready")
            ears!.hear("往右一點", final: true)
            XCTAssertNil(refused(), "\(ending): a late text of the old listen reaches no door")
            switch ending {
            case "arrived":
                run(
                    ms: 3_000, follow: model.profile.frames.baseVector(.up), step: 0.002,
                    until: { !self.model.controller.spokenHoldLive })
            case "blocked":
                run(ms: 5_000, until: { !self.model.controller.spokenHoldLive })
            default:
                let up = model.profile.frames.baseVector(.up)
                let from = arm
                run(
                    ms: 6_000, follow: up, step: 0.001, moving: { simd_dot(self.arm - from, up) < 0.0065 },
                    until: { !self.model.controller.spokenHoldLive })
            }
            XCTAssertEqual(liftEvents("ended").last?["verdict"] as? String, ending)
            XCTAssertFalse(model.voiceControl.listening, ending)
            let starts = ears!.starts.count
            tickInRealTime(1.0)
            XCTAssertEqual(ears!.starts.count, starts, "\(ending): the stop is not answered")
            answerStop()
            tickInRealTime(1.5)
            XCTAssertEqual(ears!.starts.count, starts + 1, "\(ending): listening again")
            XCTAssertTrue(model.voiceControl.listening, ending)
            XCTAssertEqual(kinds.filter { $0 == "paused" }.count, 1, "\(ending): the pause is recorded once")
            XCTAssertEqual(kinds.filter { $0 == "resumed" }.count, 1, "\(ending): and the resume once")
        }
    }

    /// A listen the operator started while the lift still waited, one press or a session's first, is cancelled as the
    /// lift starts, as for any spoken move: what it hears afterwards is not told as a refusal. A session is paused, not
    /// ended, and listens again after the lift.
    func testAListenStartedWhileTheLiftWaitsIsCancelledWhenItStarts() {
        for continuous in [false, true] {
            let what = continuous ? "session" : "one press"
            bringUp(tool: true, voice: true, continuous: continuous)
            say(little(.left))
            run(ms: 600)
            refuseHold("tool_measured_corridor")
            model.voiceControlDown()
            model.voiceControlLift()
            XCTAssertTrue(model.voiceControl.listening, "\(what): the barrier is the door's, not the microphone's")
            XCTAssertEqual(wire.count("pose_start"), 1, what)
            let mark = model.cueLog.count
            events = []
            wire.server("state", statePayload())
            report()
            tick()
            XCTAssertEqual(liftEvents("accepted").count, 1, what)
            XCTAssertFalse(model.voiceControl.listening, what)
            XCTAssertNil(ears!.listening, what)
            XCTAssertEqual(model.voiceControl.sessionOn, continuous, "\(what): paused, not ended")
            ears!.hear("往右一點", final: true)
            XCTAssertNil(refused(), what)
            XCTAssertEqual(cues(since: mark, .refused(.letGoFirst)), 0, what)
            XCTAssertEqual(cues(since: mark, .refused(.notReady)), 0, what)
            run(
                ms: 3_000, follow: model.profile.frames.baseVector(.up), step: 0.002,
                until: { !self.model.controller.spokenHoldLive })
            XCTAssertEqual(liftEvents("ended").last?["verdict"] as? String, "arrived", what)
            if continuous {
                let starts = ears!.starts.count
                answerStop()
                tickInRealTime(1.5)
                XCTAssertEqual(ears!.starts.count, starts + 1, "\(what): listening again")
            }
        }
    }

    /// An arm with no tool calibration lifts on the body's path as a pad hold would, with the same gate the pad has.
    func testAnArmWithoutAToolCalibrationLiftsOnTheBodysPathLikeAPadHold() {
        for (arm, profile) in [("SO-101", TestProfiles.so101), ("bench arm B", TestProfiles.benchB)] {
            bringUp(tool: false, profile: profile)
            say(little(.left))
            XCTAssertNil(
                controlPoint(of: wire.messages("pose_start").last), "\(arm): its own move is on the body's path too")
            run(ms: 600)
            refuseHoldAndReport("tool_measured_corridor")
            tick()
            XCTAssertEqual(wire.count("pose_start"), 2, arm)
            XCTAssertNil(controlPoint(of: wire.messages("pose_start").last), arm)
            XCTAssertEqual(liftEvents("accepted").count, 1, arm)
            run(
                ms: 3_000, follow: model.profile.frames.baseVector(.up), step: 0.002,
                until: { !self.model.controller.spokenHoldLive })
            XCTAssertEqual(liftEvents("ended").last?["verdict"] as? String, "arrived", arm)
        }
    }

    /// With a tool calibration the link refuses a pad hold for its own reasons (the server still runs a control, no
    /// fresh arm data). The lift waits for them to pass, quietly, like for the door's; it starts when they do and is
    /// given up with the reason on record when they last. It never starts into the refusal, which the pad's cue would
    /// tell as if a finger had pressed.
    func testTheLiftWaitsForTheLinksOwnRefusalOfTheStartAndSaysNothingOfIt() {
        bringUp(tool: true)
        say(little(.left))
        run(ms: 600)
        var mark = model.cueLog.count
        refuseHold("tool_measured_corridor")
        wire.server("state", statePayload(ik: "pose_tracking"))
        report(ik: "pose_tracking")
        idle(ms: 500)
        XCTAssertEqual(wire.count("pose_start"), 1, "the server still runs a control")
        XCTAssertTrue(liftEvents("abandoned").isEmpty, "waiting")
        XCTAssertEqual(cues(since: mark, .refused(.busy)), 0, "no refusal told")
        report()
        idle(ms: 100)
        XCTAssertEqual(wire.count("pose_start"), 2, "it starts when the refusal passes")
        XCTAssertEqual(liftEvents("accepted").count, 1)

        bringUp(tool: true)
        say(little(.left))
        run(ms: 600)
        mark = model.cueLog.count
        refuseHold("tool_measured_corridor")
        wire.server("state", statePayload(ik: "pose_tracking"))
        report(ik: "pose_tracking")
        for _ in 0..<12 {
            idle(ms: 200)
            report(ik: "pose_tracking")
        }
        XCTAssertEqual(wire.count("pose_start"), 1)
        XCTAssertEqual(liftEvents("abandoned").count, 1)
        XCTAssertEqual(liftEvents("abandoned").first?["reason"] as? String, "timeout")
        XCTAssertEqual(liftEvents("abandoned").first?["blocked_by"] as? String, "link_" + Refusal.busy.rawValue)
        XCTAssertEqual(cues(since: mark, .refused(.busy)), 0, "and nothing told")
        XCTAssertEqual(trying(told(since: mark)), 0)
    }

    // MARK: What the owed lift does not outlive

    /// A move the server stopped for a contact, its stop answered, the lift owed and not yet started.
    private func owedLift(profile: RobotProfile = TestProfiles.so101) {
        bringUp(tool: true, profile: profile)
        say(little(.left))
        run(ms: 600)
        refuseHoldAndReport("tool_measured_corridor")
        XCTAssertEqual(wire.count("pose_start"), 1)
    }

    /// Nothing lifts after `why` ended what the lift was owed for: the record says it was given up for that reason, and
    /// no hold starts once everything is back as it was.
    private func assertGivenUp(_ why: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(liftEvents("abandoned").count, 1, why, file: file, line: line)
        XCTAssertEqual(liftEvents("abandoned").first?["reason"] as? String, why, file: file, line: line)
        wire.server("state", statePayload())
        report()
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 1, "\(why): no lift in the new situation", file: file, line: line)
        XCTAssertTrue(liftEvents("accepted").isEmpty, why, file: file, line: line)
    }

    /// A scene reset, a change of mode, the app going to the background and a camera stop each end the lift that was
    /// owed: it is not carried into the new scene, mode or session.
    func testAnOwedLiftDoesNotOutliveASceneResetAModeChangeTheBackgroundOrACameraStop() {
        let cases: [(String, (SpokenMoveTests) -> Void, (SpokenMoveTests) -> Void)] = [
            ("scene_reset", { $0.model.controller.sceneReset() }, { _ in }),
            ("mode_changed", { $0.model.controlMode = .keyTurns }, { _ in }),
            (
                "app_inactive", { $0.model.controller.activeChanged(false) },
                { $0.model.controller.activeChanged(true) }
            ),
            (
                "camera_stopped", { $0.model.controller.cameraInterrupted(true) },
                { $0.model.controller.cameraInterrupted(false) }
            ),
        ]
        for (why, happen, recover) in cases {
            owedLift()
            let mark = model.cueLog.count
            happen(self)
            recover(self)
            assertGivenUp(why)
            XCTAssertEqual(trying(told(since: mark)), 0, "\(why): nothing said")
        }
    }

    /// The screen changing size ends the owed lift: nothing lifts on the new screen.
    func testASizeChangeEndsTheOwedLift() {
        owedLift()
        let mark = model.cueLog.count
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        assertGivenUp("surface_resized")
        XCTAssertEqual(trying(told(since: mark)), 0, "nothing said")
    }

    /// The operator starting a hold of their own while the lift waits ends it: a key, a button, a tap, the jaws, the
    /// wrist or a spoken jaw hold. When it is over nothing lifts, however soon.
    func testTheOperatorTakingOverEndsTheOwedLift() {
        owedLift()
        model.setPrecisionPanelOpen(true)
        model.buttonDown(.right)
        XCTAssertEqual(wire.count("pose_start"), 2, "their own hold starts")
        run(ms: 300)
        model.buttonUp(.right)
        XCTAssertEqual(liftEvents("abandoned").first?["reason"] as? String, "operator_input", "a button")
        answerStop()
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 2, "a button: no lift after it")
        XCTAssertTrue(liftEvents("accepted").isEmpty)

        owedLift()
        events = []
        say(.gripper(.close))
        XCTAssertEqual(accepted()?["command"] as? String, "close")
        XCTAssertEqual(liftEvents("abandoned").first?["reason"] as? String, "operator_input", "a spoken jaw hold")
        run(
            ms: 6_000, until: { !self.model.controller.spokenHoldLive && self.model.session.state.gripperMoving == nil }
        )
        answerStop()
        idle(ms: 3_000)
        XCTAssertEqual(wire.count("pose_start"), 1, "a spoken jaw hold: no lift after it")
        XCTAssertTrue(liftEvents("accepted").isEmpty)
        XCTAssertEqual(liftEvents("abandoned").count, 1)
    }

    /// STOP, a lost link and leaving the screen end the owed lift at once, and clearing the STOP does not start it.
    func testStopALostLinkAndLeavingEndTheOwedLiftAtOnce() {
        let cases: [(String, (SpokenMoveTests) -> Void)] = [
            ("stop", { $0.model.send(.stop) }),
            ("link_lost", { $0.wire.onClose?() }),
            ("left_screen", { $0.model.send(.openSettings) }),
        ]
        for (why, happen) in cases {
            owedLift()
            happen(self)
            XCTAssertEqual(liftEvents("abandoned").count, 1, why)
            XCTAssertEqual(liftEvents("abandoned").first?["reason"] as? String, why)
            if why == "stop" { model.send(.releaseStop) }
            idle(ms: 3_000)
            XCTAssertEqual(wire.count("pose_start"), 1, "\(why): nothing lifts afterwards")
            XCTAssertTrue(liftEvents("accepted").isEmpty, why)
        }
    }

    /// A lift whose hold the link cannot start is recorded as not started and is not told as a refused button.
    func testALiftTheLinkCannotStartSaysNothingAndIsRecordedAsNotStarted() {
        bringUp(tool: false)
        say(little(.left))
        run(ms: 600)
        refuseHoldAndReport("tool_measured_corridor")
        let mark = model.cueLog.count
        wire.server("state", statePayload(extra: ["sim_stalled": true, "loop_age_ms": 5_000.0]))
        XCTAssertTrue(model.link.simulatorStalled, "the loop has stopped: no start goes on the wire")
        tick()
        XCTAssertEqual(wire.count("pose_start"), 1)
        XCTAssertEqual(liftEvents("abandoned").first?["reason"] as? String, "not_started")
        XCTAssertEqual(cues(since: mark, .refused(.busy)), 0)
        XCTAssertTrue(told(since: mark).allSatisfy { if case .refused = $0 { false } else { true } }, "no refusal told")
        XCTAssertEqual(trying(told(since: mark)), 0)
    }

    /// An arm whose largest spoken step is under a centimetre is not lifted further than that.
    func testTheLiftIsNoLongerThanTheArmsLargestSpokenStep() {
        var profile = TestProfiles.so101
        profile.voice?.littleM = 0.004
        profile.voice?.againM = 0.004
        profile.voice?.maxStepM = 0.005
        bringUp(tool: true, profile: profile)
        say(little(.left))
        run(ms: 600)
        refuseHoldAndReport("tool_measured_corridor")
        tick()
        XCTAssertEqual(liftEvents("accepted").first?["metres"] as? String, "0.0050")
        run(
            ms: 3_000, follow: model.profile.frames.baseVector(.up), step: 0.001,
            until: { !self.model.controller.spokenHoldLive })
        XCTAssertTrue(offsets().suffix(5).allSatisfy { simd_length($0) <= 0.005 + 1e-6 })
    }
}
