import simd
import TeleopCore
import XCTest
@testable import Teleop

private final class GraspTransport: LinkTransport {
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
    func messages(_ type: String) -> [[String: Any]] { sent.filter { $0["type"] as? String == type } }
}

/// The grasp hints through the app, from the pad's gripper buttons to what is spoken and shown, against a server
/// that reports the pinch point (`tool_pos`, base frame) and the cube (`object_pos`, world frame). On the SO-101 the
/// operator's right is base −x and forward is base −y; the base sits 5 cm above the world's zero.
final class GraspHintsModelTests: XCTestCase {
    private var model: AppModel!
    private var wire: GraspTransport!
    private var speech: SpySpeech!
    private var clock = 10_000
    private var saved: [String: Any] = [:]
    private var savedLanguage = L10n.language
    private let keys = [AppModel.controlModeKey, AppModel.taskAidKey, AppModel.assistKey, AppModel.lockChoiceKey]

    /// The cube's centre in the base frame, resting on the table.
    private let cube = SIMD3<Double>(0, -0.20, 0.0125)

    override func setUp() {
        super.setUp()
        savedLanguage = L10n.language
        L10n.language = .en
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
    }

    override func tearDown() {
        model = nil
        for key in keys { UserDefaults.standard.set(saved[key], forKey: key) }
        L10n.language = savedLanguage
        super.tearDown()
    }

    private func bringUp(
        aids: Bool = true, taskAid: Bool = true, mode: ControlMode = .screenTurns, episodes: Bool = true
    ) {
        clock = 10_000
        countsEpisodes = episodes
        UserDefaults.standard.set(taskAid, forKey: AppModel.taskAidKey)
        wire = GraspTransport()
        wire.now = { [unowned self] in clock }
        speech = SpySpeech()
        model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: speech,
            pose: { TestPose.portrait }, liveLink: true,
            makeTransport: { [unowned self] _ in wire }, makeObserverTransport: { _ in GraspTransport() },
            nowMs: { [unowned self] in clock }, inputClock: { [unowned self] in Double(clock) / 1000 },
            assistOn: aids, lockChoice: .off)
        model.controlMode = mode
        model.session.state.setSmoothing(0)
        model.session.state.serverAddress = "127.0.0.1:8765"
        model.connect()
        wire.receive("welcome", ["control_points": ["link_origin"]])
        model.surfaceChanged(width: 375, height: 667, safeTop: 20, safeBottom: 0)
        state(pinch: cube + SIMD3(0, 0, 0.03), jaws: "open", degrees: 90)
        if mode != .buttons { model.setPrecisionPanelOpen(true) }
        XCTAssertTrue(mode == .buttons || model.operating.precisionPanelOpen, "the pad's gripper buttons are reachable")
    }

    /// One state: the pinch point and the cube in the base frame (the cube is sent in the world frame).
    /// The server counts episodes unless `countsEpisodes` is false.
    private var countsEpisodes = true

    private func state(
        pinch: SIMD3<Double>, object: SIMD3<Double>? = nil, jaws: String, degrees: Double, ik: String = "ok",
        estop: Bool = false, extra: [String: Any] = [:]
    ) {
        clock += 50
        let thing = object ?? cube
        var payload: [String: Any] = [
            "estop": estop, "ik": ik, "gripper": jaws, "gripper_deg": degrees,
            "ee_pos": [pinch.x, pinch.y, pinch.z + 0.09], "tool_pos": [pinch.x, pinch.y, pinch.z],
            "object_pos": [thing.x, thing.y, thing.z + 0.05], "goal_pos": [0.075, -0.2, 0.1035],
        ]
        if countsEpisodes { payload["episode"] = 1 }
        payload.merge(extra) { $1 }
        wire.receive("state", payload)
    }

    /// The close button pressed and released with the pinch point at `pinch`, then the state the close ends with.
    private func close(at pinch: SIMD3<Double>, endingWith ik: String = "ok", degrees: Double = 20) {
        model.buttonDown(.close)
        state(pinch: pinch, jaws: "close", degrees: 60, ik: "gripper_jogging")
        model.buttonUp(.close)
        if let seq = wire.messages("gripper_jog_start").last?["seq"] as? Int {
            wire.receive("ack", ["seq": seq, "status": "ok", "reason": "gripper_jog_stopped"])
        }
        state(pinch: pinch, jaws: "close", degrees: degrees, ik: ik)
    }

    private func open(at pinch: SIMD3<Double>) {
        model.buttonDown(.open)
        state(pinch: pinch, jaws: "open", degrees: 60, ik: "gripper_jogging")
        model.buttonUp(.open)
        if let seq = wire.messages("gripper_jog_start").last?["seq"] as? Int {
            wire.receive("ack", ["seq": seq, "status": "ok", "reason": "gripper_jog_stopped"])
        }
        state(pinch: pinch, jaws: "open", degrees: 90)
    }

    private var graspCues: [CueKey] {
        model.cueLog.map(\.event).filter { if case .grasp = $0 { return true } else { return false } }
    }

    func testACloseBesideTheCubeSaysWhichWayAndShowsIt() {
        bringUp()
        // 2 cm left of the cube (base +x) and 1 cm behind it (base +y, toward the base).
        let beside = cube + SIMD3(0.02, 0.01, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        model.buttonDown(.close)
        XCTAssertEqual(graspCues, [.grasp(.offTarget(.right, .forward))])
        XCTAssertTrue(speech.spoken.contains("Off target. 2 cm to the right. 1 cm forward."), "\(speech.spoken)")
        XCTAssertEqual(model.operating.graspAim, GraspAim(first: .right, firstCm: 2, second: .forward, secondCm: 1))
        XCTAssertTrue(
            OperatingWords.look(model.operating).details.contains("Off target. 2 cm to the right. 1 cm forward."))
        L10n.language = .zhHant
        XCTAssertTrue(OperatingWords.look(model.operating).details.contains("偏了。往右 2 公分。往前 1 公分。"))
        model.buttonUp(.close)
        clock += OperatingRules.graspAimShownMs
        state(pinch: beside, jaws: "close", degrees: 30)
        XCTAssertNil(model.operating.graspAim, "shown for a while")
    }

    func testACloseOnTheCubeThatEndsWithoutContactSaysToHoldOnce() {
        bringUp()
        let on = cube + SIMD3(0.004, 0, 0)
        state(pinch: on, jaws: "open", degrees: 90)
        close(at: on)
        XCTAssertEqual(graspCues, [.grasp(.noContactYet)])
        XCTAssertTrue(speech.spoken.contains("No grip reported yet. Hold until two strong pulses."))
        close(at: on)
        XCTAssertEqual(graspCues, [.grasp(.noContactYet)], "once per attempt")
        XCTAssertNil(model.operating.graspAim, "only the off-target hint is written")
    }

    func testACloseThatEndsInContactSaysNothingNew() {
        bringUp()
        state(pinch: cube, jaws: "open", degrees: 90)
        close(at: cube, endingWith: "gripper_contact", degrees: 14)
        XCTAssertEqual(graspCues, [])
        XCTAssertTrue(model.cueLog.contains { $0.event == .contact })
    }

    func testLiftingTellsHeldThenDropped() {
        bringUp()
        state(pinch: cube, jaws: "open", degrees: 90)
        close(at: cube, endingWith: "gripper_contact", degrees: 14)
        state(pinch: cube + SIMD3(0, 0, 0.006), object: cube + SIMD3(0, 0, 0.005), jaws: "close", degrees: 14)
        XCTAssertEqual(graspCues, [], "not yet 1 cm up")
        state(pinch: cube + SIMD3(0, 0, 0.012), object: cube + SIMD3(0, 0, 0.011), jaws: "close", degrees: 14)
        XCTAssertEqual(graspCues, [.grasp(.held)])
        XCTAssertTrue(speech.spoken.contains("Held."))
        state(pinch: cube + SIMD3(0, 0, 0.05), jaws: "close", degrees: 14)
        XCTAssertEqual(graspCues, [.grasp(.held), .grasp(.dropped)])
        XCTAssertTrue(speech.spoken.contains("Dropped."))
    }

    func testLiftingWithoutTheCubeTellsNotLifted() {
        bringUp()
        state(pinch: cube, jaws: "open", degrees: 90)
        close(at: cube, endingWith: "gripper_contact", degrees: 20)
        state(pinch: cube + SIMD3(0, 0, 0.013), object: cube + SIMD3(0, 0, 0.002), jaws: "close", degrees: 20)
        XCTAssertEqual(graspCues, [.grasp(.notLifted)])
        XCTAssertTrue(speech.spoken.contains("Not lifted."))
    }

    /// The server reports contact as soon as one jaw lags the close. Before the lift a second close is refused, since on
    /// this arm it loosens a real grip; once the lift leaves the cube behind, the contact was no grip and the next close
    /// goes out: by the pad's button, and in the phone mode by the volume key, with the pad closed.
    func testNotLiftedEndsTheGripSoTheNextCloseGoesOut() {
        closeGoesOutAfter([.grasp(.notLifted)]) {
            state(pinch: cube + SIMD3(0, 0, 0.013), object: cube, jaws: "close", degrees: 14, ik: "gripper_contact")
        }
    }

    /// A cube that falls out after "Held." leaves the jaws holding nothing: the next close goes out.
    func testDroppedEndsTheGripSoTheNextCloseGoesOut() {
        closeGoesOutAfter([.grasp(.held), .grasp(.dropped)]) {
            state(pinch: cube + SIMD3(0, 0, 0.012), object: cube + SIMD3(0, 0, 0.011), jaws: "close", degrees: 14)
            XCTAssertTrue(model.gripping, "held")
            state(pinch: cube + SIMD3(0, 0, 0.05), jaws: "close", degrees: 14)
        }
    }

    /// In buttons mode and in the phone mode, by the volume key and by voice: a close that ends in contact grips and
    /// holds the object, a second close before `verdict` is refused, and after it the jaws hold nothing and the next
    /// close goes out. The voice pass grips with the volume key and says the later closes.
    private func closeGoesOutAfter(_ verdict: [CueKey], lift: () -> Void) {
        for (mode, voice) in [(ControlMode.buttons, false), (.screenTurns, false), (.screenTurns, true)] {
            let name = voice ? "voice" : "\(mode)"
            bringUp(mode: mode)
            if mode != .buttons { model.setPrecisionPanelOpen(false) }
            func pressClose(saying: Bool = false) {
                if saying {
                    model.controller.spoken(.gripper(.close))
                } else if mode == .buttons {
                    model.buttonDown(.close)
                } else {
                    model.keyEvent(.lower, down: true)
                }
            }
            func releaseClose(saying: Bool = false) {
                if !saying {
                    if mode == .buttons { model.buttonUp(.close) } else { model.keyEvent(.lower, down: false) }
                }
                if let seq = wire.messages("gripper_jog_start").last?["seq"] as? Int {
                    wire.receive("ack", ["seq": seq, "status": "ok", "reason": "gripper_jog_stopped"])
                }
            }
            func refusals() -> Int { model.cueLog.filter { $0.event == .limit(.alreadyGripping) }.count }
            state(pinch: cube, jaws: "open", degrees: 90)
            pressClose()
            state(pinch: cube, jaws: "close", degrees: 30, ik: "gripper_contact")
            releaseClose()
            state(pinch: cube, jaws: "close", degrees: 14, ik: "gripper_contact")
            XCTAssertTrue(model.gripping, name)
            XCTAssertTrue(model.link.holdingObject, name)
            var starts = wire.messages("gripper_jog_start").count
            pressClose(saying: voice)
            releaseClose(saying: voice)
            XCTAssertEqual(wire.messages("gripper_jog_start").count, starts, "\(name): refused before the verdict")
            XCTAssertEqual(model.cueLog.last?.event, .limit(.alreadyGripping), name)

            lift()
            XCTAssertEqual(graspCues, verdict, name)
            XCTAssertFalse(model.gripping, name)
            XCTAssertFalse(model.link.holdingObject, "\(name): a pad hold takes the path for empty jaws")
            starts = wire.messages("gripper_jog_start").count
            let refused = refusals()
            pressClose(saying: voice)
            XCTAssertEqual(wire.messages("gripper_jog_start").count, starts + 1, "\(name): the next close goes out")
            XCTAssertEqual(model.session.state.gripperMoving, .closed, name)
            XCTAssertEqual(refusals(), refused, name)
            releaseClose(saying: voice)
        }
    }

    func testOpeningBeginsANewAttempt() {
        bringUp()
        let beside = cube + SIMD3(-0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        close(at: beside)
        let starts = wire.messages("gripper_jog_start").count
        open(at: beside)
        XCTAssertEqual(wire.messages("gripper_jog_start").count, starts + 1, "the open went out")
        close(at: beside)
        XCTAssertEqual(wire.messages("gripper_jog_start").count, starts + 2, "the second close went out")
        XCTAssertEqual(graspCues, [.grasp(.offTarget(.left, nil)), .grasp(.offTarget(.left, nil))])
    }

    /// Opening to aim again keeps the way to the cube written: the pinch point has not moved, so it is still true.
    func testAnOpenAfterAnOffTargetCloseKeepsTheWayWritten() {
        bringUp()
        let beside = cube + SIMD3(-0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        close(at: beside)
        XCTAssertNotNil(model.operating.graspAim)
        open(at: beside)
        XCTAssertNotNil(model.operating.graspAim, "the way to the cube is still written once the jaws are open")
    }

    /// A server that counts no episodes resets the scene by itself after a success: the attempt is over, so the cube
    /// back at its start is not taken for one that fell out of the jaws.
    func testTheServersOwnResetAfterASuccessIsNotADrop() {
        bringUp(episodes: false)
        state(pinch: cube, jaws: "open", degrees: 90)
        close(at: cube, endingWith: "gripper_contact", degrees: 14)
        let up = SIMD3<Double>(0, 0, 0.012)
        state(pinch: cube + up, object: cube + up, jaws: "close", degrees: 14)
        XCTAssertEqual(graspCues, [.grasp(.held)])
        let goal = SIMD3<Double>(0.075, -0.2, 0.0535)
        state(pinch: goal, object: goal, jaws: "close", degrees: 14, ik: "task_success")
        state(pinch: goal, object: goal, jaws: "close", degrees: 14, ik: "resetting")
        state(pinch: cube + SIMD3(0, 0, 0.1), jaws: "close", degrees: 14)
        XCTAssertEqual(graspCues, [.grasp(.held)], "no drop after the server's own reset")
    }

    /// A close pressed and let go of with no state between: the jaws last seen open must not cancel the lift's watch.
    func testAReleaseBeforeAnyNewStateStillWatchesTheLift() {
        bringUp()
        state(pinch: cube, jaws: "open", degrees: 90)
        model.buttonDown(.close)
        model.buttonUp(.close)
        state(pinch: cube, jaws: "close", degrees: 20, ik: "gripper_contact")
        state(pinch: cube + SIMD3(0, 0, 0.012), object: cube + SIMD3(0, 0, 0.011), jaws: "close", degrees: 20)
        XCTAssertEqual(graspCues, [.grasp(.held)])
    }

    /// A server that counts no episodes says a reset only by its answer: the attempt before it is over.
    func testAResetOnAServerWithoutEpisodesEndsTheAttempt() throws {
        bringUp(episodes: false)
        let beside = cube + SIMD3(0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        close(at: beside)
        XCTAssertEqual(graspCues, [.grasp(.offTarget(.right, nil))])
        XCTAssertTrue(model.link.resetScene())
        let reset = try XCTUnwrap(wire.messages("reset_scene").last?["seq"] as? Int)
        wire.receive("ack", ["seq": reset, "status": "ok", "reason": "scene_reset"])
        state(pinch: beside, jaws: "open", degrees: 90)
        XCTAssertNil(model.operating.graspAim, "the words of the attempt before are taken down")
        model.setPrecisionPanelOpen(true)
        close(at: beside)
        XCTAssertEqual(graspCues, [.grasp(.offTarget(.right, nil)), .grasp(.offTarget(.right, nil))])
    }

    /// With the aids switch off, the task aid off (the target is not drawn), or both, the operator may be watching the
    /// simulator: every hint is said, and the way to the cube is written, as with both on.
    func testEveryHintIsSaidWhateverTheAidsSwitchAndTheTaskAidSay() {
        for (aids, taskAid) in [(true, true), (false, true), (true, false), (false, false)] {
            let switches = "aids \(aids), task aid \(taskAid)"
            bringUp(aids: aids, taskAid: taskAid)
            XCTAssertEqual(model.assistOn, aids, switches)
            XCTAssertEqual(model.taskAid, taskAid, switches)
            let beside = cube + SIMD3(0.03, 0, 0)
            state(pinch: beside, jaws: "open", degrees: 90)
            close(at: beside)
            XCTAssertEqual(graspCues, [.grasp(.offTarget(.right, nil))], switches)
            XCTAssertTrue(speech.spoken.contains("Off target. 3 cm to the right."), "\(switches): \(speech.spoken)")
            XCTAssertTrue(
                OperatingWords.look(model.operating).details.contains("Off target. 3 cm to the right."), switches)
            state(pinch: beside + SIMD3(0, 0, 0.02), jaws: "close", degrees: 20)
            XCTAssertEqual(graspCues, [.grasp(.offTarget(.right, nil)), .grasp(.notLifted)], switches)
            open(at: beside + SIMD3(0, 0, 0.02))
            state(pinch: cube, jaws: "open", degrees: 90)
            close(at: cube)
            XCTAssertEqual(graspCues.last, .grasp(.noContactYet), switches)
            close(at: cube, endingWith: "gripper_contact", degrees: 14)
            state(pinch: cube + SIMD3(0, 0, 0.012), object: cube + SIMD3(0, 0, 0.011), jaws: "close", degrees: 14)
            XCTAssertEqual(graspCues.last, .grasp(.held), switches)
            state(pinch: cube + SIMD3(0, 0, 0.05), jaws: "close", degrees: 14)
            XCTAssertEqual(
                graspCues,
                [
                    .grasp(.offTarget(.right, nil)), .grasp(.notLifted), .grasp(.noContactYet), .grasp(.held),
                    .grasp(.dropped),
                ],
                switches)
            for words in ["Off target. 3 cm to the right.", "Not lifted.", "Held.", "Dropped."] {
                XCTAssertTrue(speech.spoken.contains(words), "\(switches): \(words) in \(speech.spoken)")
            }
        }
    }

    /// Turning the task aid off during an attempt keeps it: the lift after the close is still judged.
    func testTurningTheTaskAidOffKeepsTheAttempt() {
        bringUp()
        state(pinch: cube, jaws: "open", degrees: 90)
        close(at: cube, endingWith: "gripper_contact", degrees: 14)
        model.taskAid = false
        state(pinch: cube + SIMD3(0, 0, 0.012), object: cube + SIMD3(0, 0, 0.011), jaws: "close", degrees: 14)
        XCTAssertEqual(graspCues, [.grasp(.held)])
    }

    /// The grasp hints are not under the aids switch: turning it off leaves the way to the cube written.
    func testTurningTheAidsOffKeepsTheWords() {
        bringUp()
        let beside = cube + SIMD3(0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        model.buttonDown(.close)
        XCTAssertNotNil(model.operating.graspAim)
        model.buttonUp(.close)
        state(pinch: beside, jaws: "close", degrees: 20)
        model.assistOn = false
        state(pinch: beside, jaws: "close", degrees: 20)
        XCTAssertEqual(model.operating.graspAim, GraspAim(first: .right, firstCm: 3))
    }

    /// After a reset's answer, a close before any state from after the reset takes nothing from the scene before it.
    func testAfterAResetOnlyAStateFromAfterItIsLookedAt() throws {
        bringUp(episodes: false)
        let beside = cube + SIMD3(0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        XCTAssertTrue(model.link.resetScene())
        let reset = try XCTUnwrap(wire.messages("reset_scene").last?["seq"] as? Int)
        wire.receive("ack", ["seq": reset, "status": "ok", "reason": "scene_reset"])
        model.setPrecisionPanelOpen(true)
        model.buttonDown(.close)
        model.buttonUp(.close)
        XCTAssertEqual(graspCues, [], "only the scene before the reset was seen")
    }

    /// A close pressed while the server has not answered the last stop waits; it is told once it goes out, and not at
    /// all when it is let go of first. Only buttons mode lets a press through before that answer; the panel waits.
    func testACloseThatWaitsIsToldOnlyOnceItGoesOut() throws {
        bringUp(mode: .buttons)
        let beside = cube + SIMD3(0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        let open = try stopAnOpenWithoutItsAnswer(at: beside)
        let starts = wire.messages("gripper_jog_start").count
        model.buttonDown(.close)
        XCTAssertTrue(model.link.startWaiting, "the close waits for the stop's answer")
        XCTAssertEqual(wire.messages("gripper_jog_start").count, starts)
        XCTAssertEqual(graspCues, [])
        model.buttonUp(.close)
        wire.receive("ack", ["seq": open, "status": "ok", "reason": "gripper_jog_stopped"])
        state(pinch: beside, jaws: "open", degrees: 90)
        XCTAssertEqual(wire.messages("gripper_jog_start").count, starts, "let go of before it went out")
        XCTAssertEqual(graspCues, [])
        let second = try stopAnOpenWithoutItsAnswer(at: beside)
        model.buttonDown(.close)
        XCTAssertTrue(model.link.startWaiting)
        XCTAssertEqual(graspCues, [])
        wire.receive("ack", ["seq": second, "status": "ok", "reason": "gripper_jog_stopped"])
        XCTAssertEqual(
            (wire.messages("gripper_jog_start").last?["payload"] as? [String: Any])?["action"] as? String, "close")
        state(pinch: beside, jaws: "open", degrees: 90)
        XCTAssertEqual(graspCues, [.grasp(.offTarget(.right, nil))], "told once it went out")
        model.buttonUp(.close)
    }

    /// A waiting close that goes out and is let go of before any state counts all the same: it is told, and its lift
    /// is watched.
    func testACloseLetGoOfRightAfterItWentOutStillCounts() throws {
        bringUp(mode: .buttons)
        let beside = cube + SIMD3(0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        let open = try stopAnOpenWithoutItsAnswer(at: beside)
        model.buttonDown(.close)
        XCTAssertTrue(model.link.startWaiting)
        wire.receive("ack", ["seq": open, "status": "ok", "reason": "gripper_jog_stopped"])
        model.buttonUp(.close)
        XCTAssertEqual(graspCues, [.grasp(.offTarget(.right, nil))], "told at the release")
        let close = try XCTUnwrap(wire.messages("gripper_jog_start").last?["seq"] as? Int)
        wire.receive("ack", ["seq": close, "status": "ok", "reason": "gripper_jog_stopped"])
        state(pinch: beside, jaws: "close", degrees: 20)
        state(pinch: beside + SIMD3(0, 0, 0.013), jaws: "close", degrees: 20)
        XCTAssertEqual(graspCues, [.grasp(.offTarget(.right, nil)), .grasp(.notLifted)], "the lift is watched")
    }

    /// A close that waits behind a stop and is then kept off the wire because the simulator stopped closed nothing: it
    /// is neither told nor watched.
    func testAWaitingCloseKeptOffTheWireIsNeitherToldNorWatched() throws {
        bringUp(mode: .buttons)
        let beside = cube + SIMD3(0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        let open = try stopAnOpenWithoutItsAnswer(at: beside)
        let starts = wire.messages("gripper_jog_start").count
        model.buttonDown(.close)
        XCTAssertTrue(model.link.startWaiting)
        state(pinch: beside, jaws: "open", degrees: 90, extra: ["sim_stalled": true])
        wire.receive("ack", ["seq": open, "status": "ok", "reason": "gripper_jog_stopped"])
        XCTAssertFalse(model.link.startWaiting)
        XCTAssertEqual(wire.messages("gripper_jog_start").count, starts, "kept off the wire")
        model.buttonUp(.close)
        state(pinch: beside, jaws: "open", degrees: 90, extra: ["sim_stalled": false])
        state(pinch: beside + SIMD3(0, 0, 0.013), jaws: "open", degrees: 90, extra: ["sim_stalled": false])
        XCTAssertEqual(graspCues, [], "nothing told, nothing watched")
    }

    /// An open pressed and let go of, then a state from after its stop, with the stop's answer not yet come: the seq of
    /// the open's start.
    private func stopAnOpenWithoutItsAnswer(at pinch: SIMD3<Double>) throws -> Int {
        model.buttonDown(.open)
        model.buttonUp(.open)
        let seq = try XCTUnwrap(wire.messages("gripper_jog_start").last?["seq"] as? Int)
        state(pinch: pinch, jaws: "open", degrees: 90)
        return seq
    }

    /// A new connection in the middle of an attempt: the next close is the first of a new one.
    func testAReconnectEndsTheAttempt() {
        bringUp()
        let beside = cube + SIMD3(0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        close(at: beside)
        model.link.closeQuietly()
        model.connect()
        wire.receive("welcome", ["control_points": ["link_origin"]])
        state(pinch: beside, jaws: "close", degrees: 20)
        XCTAssertNil(model.operating.graspAim)
        model.setPrecisionPanelOpen(true)
        close(at: beside)
        XCTAssertEqual(graspCues, [.grasp(.offTarget(.right, nil)), .grasp(.offTarget(.right, nil))])
    }

    /// A stop latched while the jaws rise: the lift is not told.
    func testAStopDuringTheLiftSaysNothing() {
        bringUp()
        state(pinch: cube, jaws: "open", degrees: 90)
        close(at: cube, endingWith: "gripper_contact", degrees: 14)
        state(
            pinch: cube + SIMD3(0, 0, 0.012), object: cube + SIMD3(0, 0, 0.011), jaws: "close", degrees: 14,
            estop: true)
        XCTAssertEqual(graspCues, [])
    }

    func testDuringAStopNothingIsSaid() {
        bringUp()
        let beside = cube + SIMD3(0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90, estop: true)
        model.buttonDown(.close)
        model.buttonUp(.close)
        XCTAssertEqual(graspCues, [])
    }

    func testInButtonsModeTheHintIsSpokenButNotWritten() {
        bringUp(mode: .buttons)
        // 3 cm left of the cube: go right.
        let beside = cube + SIMD3(0.03, 0, 0)
        state(pinch: beside, jaws: "open", degrees: 90)
        model.buttonDown(.close)
        XCTAssertEqual(graspCues, [.grasp(.offTarget(.right, nil))])
        XCTAssertFalse(OperatingWords.look(model.operating).details.contains { $0.contains("Off target") })
        model.buttonUp(.close)
    }

    /// The words are written under the states a close and what follows it leave on the screen, never over a stop,
    /// a stalled simulator or a refusal.
    func testTheWrittenHintNeverCoversAStopAStallOrARefusal() {
        var facts = OperatingFacts()
        facts.connected = true
        facts.lastGraspAim = (GraspAim(first: .right, firstCm: 2), 1000)
        facts.nowMs = 1100
        XCTAssertNotNil(OperatingRules.graspAim(facts))
        facts.engaged = .gripper(.closed)
        XCTAssertNotNil(OperatingRules.graspAim(facts))
        var stopped = facts
        stopped.emergencyStop = true
        XCTAssertNil(OperatingRules.graspAim(stopped))
        var stalled = facts
        stalled.simulatorStalled = true
        XCTAssertNil(OperatingRules.graspAim(stalled))
        var refused = facts
        refused.engaged = nil
        refused.lastRefusal = (.noLink, 1050)
        XCTAssertNil(OperatingRules.graspAim(refused))
        var late = facts
        late.nowMs = 1000 + OperatingRules.graspAimShownMs
        XCTAssertNil(OperatingRules.graspAim(late))
    }
}
