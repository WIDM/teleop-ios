import simd
import TeleopCore
import TeleopServerHost
import TeleopServerModel
import XCTest
@testable import Teleop

/// The pick-and-place done with each mode's own raw inputs (`ScriptedOperator`) through the app's model and link,
/// against the server model on a local socket. It runs in every default test run; `OperatorLiveTests` runs the same
/// scripts against the lab simulator.
final class LocalPickAndPlaceTests: XCTestCase {
    private var server: LocalTeleopServer!
    private var hand: ScriptedOperator!
    private var savedTaskAid: Any?

    override func tearDown() {
        hand?.finish()
        if hand != nil, let server {
            XCTAssertTrue(server.waitForTheAppsSocketsToClose(), "the server still holds \(server.openSockets) sockets")
        }
        hand = nil
        server?.stop()
        server = nil
        UserDefaults.standard.set(savedTaskAid, forKey: AppModel.taskAidKey)
    }

    /// - Parameters:
    ///   - path: the network path under both of the app's sockets; none when nil.
    ///   - voice: voice fine control's stand-ins; with them the app is told the server has a tool calibration
    ///     (`ToolCalibratedTransport`), so spoken moves drive the tool point, the path the lab's simulator runs.
    private func start(
        _ mode: ControlMode, recorder: ServerModelConfig.Recorder? = nil, toolPoint: Bool = true,
        path: StallingPath? = nil, voice: VoiceStandIns? = nil
    ) throws {
        // Three and a half times the lab server's pace, so the script's waits shrink by about as much.
        server = LocalTeleopServer(
            config: try .s4Simulator(stepsPerSecond: 60, recorder: recorder, reportsToolPoint: toolPoint).settingFrames(
                from: TestProfiles.so101.frames))
        try server.start()
        let toolCalibrated: ((URL) -> LinkTransport)? = voice.map { _ in { ToolCalibratedTransport(url: $0) } }
        hand = ScriptedOperator(
            address: server.address, mode: mode, smoothing: 0.3, pace: 0.3,
            makeTransport: path.map { $0.transport } ?? toolCalibrated, voice: voice)
        // The guide, and with it the on-target cue, shows only with the task aid on, its default.
        savedTaskAid = UserDefaults.standard.object(forKey: AppModel.taskAidKey)
        hand.model.taskAid = true
        XCTAssertTrue(hand.connect(within: TestWaits.linkUp), "could not connect to the local server")
        // The script skips without these, which suits the live server; against the local one it is a failure.
        _ = try XCTUnwrap(hand.model.link.objectPosition, "the local server reported no task object")
        _ = try XCTUnwrap(hand.model.link.goalPosition, "the local server reported no goal")
        _ = try XCTUnwrap(hand.model.link.armPosition, "the local server reported no arm position")
    }

    private func finishedTheTask() {
        // A new episode alone is no success: the server also resets when the object falls off the table.
        XCTAssertTrue(hand.successSeen, "the server reported a success after the jaws let go")
        XCTAssertEqual(server.inspect { $0.episode }, 1, "the scene reset once, after the success")
        XCTAssertEqual(server.inspect { $0.state["estop"] }, false)
    }

    /// One scheme's script against a server that reports its tool point (`toolPoint`) or one that does not. Either way
    /// the guide's pinch point comes from where it should, and the guide says "On target" at the grasp before the
    /// jaws close: the script grasps where the profile's offset was measured, with the wrist untouched, where the
    /// estimate is exact. Elsewhere the estimate is approximate.
    ///
    /// ON TARGET is felt exactly once on the approach to the grasp, never while the jaws hold the object, and not when
    /// letting go on the goal leaves the open jaws on the object they carried there.
    private func pickAndPlace(_ mode: ControlMode, toolPoint: Bool) throws {
        try start(mode, toolPoint: toolPoint)
        let model = hand.model!
        var reported = false, estimated = false, approximate = false
        var onTargetBeforeTheClose = false
        var cues = OnTargetCueTally()
        hand.watch = {
            cues.update(model)
            guard let arm = model.operating.arm else { return }
            switch arm.pinchSource {
            case .reported: reported = true
            case .estimated(let rough):
                estimated = true
                approximate = approximate || rough
            }
            if !arm.gripping, model.session.state.gripperMoving != .closed,
                GuidePicture(reading: arm, profile: model.profile).onTarget
            {
                onTargetBeforeTheClose = true
            }
        }
        try hand.pickAndPlace(warmUpHolds: 0)
        hand.watch = nil
        finishedTheTask()
        XCTAssertEqual(reported, toolPoint, "\(mode)")
        XCTAssertEqual(estimated, !toolPoint, "\(mode)")
        XCTAssertEqual(approximate, !toolPoint, "\(mode): the estimate is approximate away from the grasp")
        XCTAssertTrue(onTargetBeforeTheClose, "\(mode): the guide never said On target at the grasp")
        cues.assertOnceOnTheApproach(model, mode: mode)
        // A clean run is not told it missed, and its lift is told held when the pinch point is known well enough, with
        // the master switch on or off.
        let grasp = Self.graspCues(model)
        XCTAssertFalse(grasp.contains { if case .grasp(.offTarget) = $0 { true } else { false } }, "\(mode): \(grasp)")
        XCTAssertFalse(grasp.contains(.grasp(.notLifted)) || grasp.contains(.grasp(.dropped)), "\(mode): \(grasp)")
        if toolPoint { XCTAssertEqual(grasp, [.grasp(.held)], "\(mode): told held once and nothing else") }
        print("GRASP HINTS (\(mode.rawValue), tool point \(toolPoint)): \(grasp)")
        print(
            "ON TARGET (\(mode.rawValue), tool point \(toolPoint)): \(cues.beforeTheGrasp.count) on the approach, "
                + "\(cues.afterTheRelease) after letting go")
    }

    private static func graspCues(_ model: AppModel) -> [CueKey] {
        model.cueLog.map(\.event).filter { if case .grasp = $0 { true } else { false } }
    }

    /// A close 4 cm behind the object is told which way to go, the lift that follows it is told not lifted, and the
    /// grasp after it is told held, in that order, with each mode's own inputs.
    private func missThenGrasp(_ mode: ControlMode) throws {
        try start(mode)
        XCTAssertTrue(hand.missThenGrasp())
        let grasp = Self.graspCues(hand.model)
        print("GRASP HINTS, miss then grasp (\(mode.rawValue)): \(grasp)")
        let told = grasp.filter { $0 != .grasp(.noContactYet) }
        XCTAssertEqual(told, [.grasp(.offTarget(.forward, nil)), .grasp(.notLifted), .grasp(.held)], "\(mode)")
        XCTAssertTrue(
            hand.model.cueLog.contains { $0.event == .grasp(.offTarget(.forward, nil)) }, "\(mode): 4 cm forward")
    }

    func testAMissAndAGraspAreToldSchemeA() throws {
        try missThenGrasp(.screenTurns)
    }

    func testAMissAndAGraspAreToldButtons() throws {
        try missThenGrasp(.buttons)
    }

    func testPickAndPlaceSchemeA() throws {
        try pickAndPlace(.screenTurns, toolPoint: true)
    }

    func testPickAndPlaceSchemeB() throws {
        try pickAndPlace(.keyTurns, toolPoint: true)
    }

    func testPickAndPlaceButtons() throws {
        try pickAndPlace(.buttons, toolPoint: true)
    }

    /// Voice fine control in one listening session: the approach by hand, one press of the microphone, the alignment,
    /// the descent and the close spoken, the lift and the carry by hand, the last lowering and the open spoken, to the
    /// server's success (`ScriptedOperator.spokenPickAndPlace`).
    private func spokenPickAndPlace(_ mode: ControlMode) throws {
        try start(mode, voice: ScriptedOperator.speakingStandIns())
        XCTAssertNotNil(hand.model.link.toolCalibrationID, "the app drives the tool point")
        try hand.spokenPickAndPlace()
        finishedTheTask()
    }

    func testSpokenPickAndPlaceInOneSessionSchemeA() throws {
        try spokenPickAndPlace(.screenTurns)
    }

    func testSpokenPickAndPlaceInOneSessionSchemeB() throws {
        try spokenPickAndPlace(.keyTurns)
    }

    func testPickAndPlaceSchemeAWithNoToolPoint() throws {
        try pickAndPlace(.screenTurns, toolPoint: false)
    }

    func testPickAndPlaceSchemeBWithNoToolPoint() throws {
        try pickAndPlace(.keyTurns, toolPoint: false)
    }

    func testPickAndPlaceButtonsWithNoToolPoint() throws {
        try pickAndPlace(.buttons, toolPoint: false)
    }

    /// A link that goes down after the lift fails the run at that step. The script used to read a lost object position
    /// as the object back at its start, which it took for a scene reset after a success, and passed. The path is cut
    /// while the object is carried toward the goal, after the script has checked the lift, and never comes back.
    func testALinkCutAfterTheLiftFailsTheRun() throws {
        let path = StallingPath()
        try start(.screenTurns, path: path)
        let cubeStart = server.inspect { $0.world.cube }
        hand.watch = { [unowned self] in
            guard !path.stalled else { return }
            let cube = server.inspect { $0.world.cube }
            if cube.z > cubeStart.z + 0.015, cube.x > cubeStart.x + 0.01 { path.stall() }
        }
        let options = XCTExpectedFailure.Options()
        options.isStrict = true
        options.issueMatcher = { $0.compactDescription.contains("the link went down") }
        try XCTExpectFailure("the link is cut while the object is carried", options: options) {
            try hand.pickAndPlace(warmUpHolds: 0)
        }
        hand.watch = nil
        XCTAssertTrue(path.stalled, "the object was never carried, so the path was never cut")
        XCTAssertEqual(hand.linkLostDuring, "to the goal")
        XCTAssertEqual(server.inspect { $0.episode }, 0, "no success: the scene never reset")
    }

    /// What the operating screen draws follows the server in real use, not only in fixtures: through a whole
    /// pick-and-place with a recorder, the guide's arm reading is there with the target and the goal, its pinch point
    /// moves during a hold, the jaw opening changes, gripping turns true, and the saved and wait states come up.
    func testTheGuideFollowsTheServerThroughAPickAndPlace() throws {
        try start(.screenTurns, recorder: .init())
        let model = hand.model!
        let first = try XCTUnwrap(model.operating.arm, "no arm reading once connected")
        XCTAssertNotNil(first.target)
        XCTAssertNotNil(first.goal)
        XCTAssertFalse(first.gripping)

        var readings = 0, withoutTaskObjects = 0
        var pinchAtHoldStart: SIMD3<Float>?
        var movedDuringAHold: Float = 0
        var jaws: [Double] = []
        var gripping = false
        var saved = false, waited = false
        hand.watch = {
            if let arm = model.operating.arm {
                readings += 1
                if arm.target == nil || arm.goal == nil { withoutTaskObjects += 1 }
                if let opening = arm.jawOpening { jaws.append(opening) }
                gripping = gripping || arm.gripping
                if model.session.state.armMoving {
                    let start = pinchAtHoldStart ?? arm.pinchPoint
                    pinchAtHoldStart = start
                    movedDuringAHold = max(movedDuringAHold, simd_distance(start, arm.pinchPoint))
                } else {
                    pinchAtHoldStart = nil
                }
            }
            switch model.operating.state {
            case .saved: saved = true
            case .wait: waited = true
            default: break
            }
        }
        try hand.pickAndPlace(warmUpHolds: 0)
        hand.watch = nil
        finishedTheTask()

        XCTAssertGreaterThan(readings, 100)
        XCTAssertEqual(withoutTaskObjects, 0, "the target and the goal are always there")
        XCTAssertGreaterThan(
            movedDuringAHold, 0.01, "the pinch point moves during a hold, from the listening connection")
        XCTAssertGreaterThan((jaws.max() ?? 0) - (jaws.min() ?? 0), 0.5, "the jaw opening follows the jaws")
        XCTAssertTrue(gripping, "the guide says holding once the jaws grip")
        XCTAssertTrue(saved, "the saved take reaches the screen")
        XCTAssertTrue(waited, "the server's save and reset reach the screen as Wait")
    }
}

/// The script's own judgement of the server's report, without a server.
final class ScriptedOperatorGoalTests: XCTestCase {
    private let goal = SIMD3<Float>(0.075, -0.2, 0.1035)
    private let rest: Float = 0.1025

    private func inGoal(_ object: SIMD3<Float>) -> Bool {
        ScriptedOperator.restsInGoal(object, goal: goal, restingHeight: rest, halfWidth: 0.025)
    }

    /// Only an object resting in the goal counts: one still held above it, beside it, or fallen below the table under
    /// it, does not.
    func testOnlyAnObjectRestingInTheGoalCounts() {
        XCTAssertTrue(inGoal(SIMD3(0.08, -0.21, rest)))
        XCTAssertTrue(inGoal(SIMD3(0.075, -0.2, rest + 0.01)), "1 cm above where it rested at the start")
        XCTAssertFalse(inGoal(SIMD3(0.075, -0.2, rest + 0.03)), "held 3 cm above the goal")
        XCTAssertFalse(inGoal(SIMD3(0.105, -0.2, rest)), "3 cm beside the goal")
        XCTAssertFalse(inGoal(SIMD3(0.075, -0.2, rest - 0.08)), "fallen below the table")
    }
}
