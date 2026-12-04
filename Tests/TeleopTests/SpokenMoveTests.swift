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
        listening: Bool = true, positions: Bool = true, lock: LockChoice = .off
    ) {
        clock = 10_000
        events = []
        observer = nil
        arm = SIMD3(0.02, -0.14, 0.16)
        tool = SIMD3(0.03, -0.18, 0.07)
        UserDefaults.standard.set(false, forKey: AppModel.taskAidKey)
        model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
            pose: { TestPose.portrait }, liveLink: live,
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
            profile: profile, assistOn: aids, lockChoice: lock)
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

    /// The phone need not be tracked, and the aids switch does not change the verdict.
    func testAcceptedUntrackedAndWithTheAidsEitherWay() {
        for aids in [false, true] {
            bringUp(aids: aids)
            model.controller.cameraInterrupted(true)
            say(little(.up))
            XCTAssertNotNil(accepted(), "aids \(aids)")
            XCTAssertEqual(ended()?["verdict"] as? String, nil)
            let up = model.profile.frames.baseVector(.up)
            run(ms: 3_000, follow: up, step: 0.002, until: { !self.model.controller.spokenHoldLive })
            XCTAssertEqual(ended()?["verdict"] as? String, "arrived", "aids \(aids)")
        }
    }

    // MARK: Refusals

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

    /// Each ending the app causes besides the move's own: the stop goes out once and the hold is forgotten.
    func testEachNonInputEndingStopsOnce() {
        let cases: [(String, (SpokenMoveTests) -> Void)] = [
            ("app_inactive", { $0.model.activeChanged(false) }),
            ("camera_stopped", { $0.model.controller.cameraInterrupted(true) }),
            ("scene_reset", { $0.model.controller.sceneReset() }),
            ("left_screen", { $0.model.send(.openSettings) }),
            ("stop", { $0.model.send(.stop) }),
        ]
        for (verdict, end) in cases {
            bringUp()
            say(little(.left))
            run(ms: 300)
            end(self)
            XCTAssertEqual(ended()?["verdict"] as? String, verdict)
            XCTAssertFalse(model.controller.spokenHoldLive, verdict)
            XCTAssertFalse(model.session.state.armMoving, verdict)
            XCTAssertLessThanOrEqual(wire.count("pose_stop"), 1, verdict)
            if verdict == "stop" {
                XCTAssertEqual(wire.count("estop"), 1)
            } else {
                XCTAssertEqual(wire.count("pose_stop"), 1, verdict)
            }
        }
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
    /// never with the let-go words.
    func testAnEndingTheServerCausesIsNotToldAsALetGo() {
        bringUp()
        say(little(.left))
        run(ms: 600)
        let mark = model.cueLog.count
        let start = wire.messages("pose_start").last!["seq"] as! Int
        wire.server("ack", seq: start, ["seq": start, "status": "rejected", "reason": "pose_watchdog_timeout"])
        XCTAssertEqual(ended()?["verdict"] as? String, "ended_by_link")
        let told = model.cueLog.dropFirst(mark).map(\.event)
        XCTAssertFalse(told.contains { if case .letGo = $0 { true } else { false } }, "\(told)")
        XCTAssertEqual(wire.count("pose_stop"), 0, "the server ended it: no stop of ours")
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
}
