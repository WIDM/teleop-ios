import ARKit
import simd
import TeleopCore
import XCTest
@testable import Teleop

/// A camera session that records what the tracker asks of it. Running it moves the test's clock on, as a real run takes
/// time.
private final class FailingCameraSession: CameraSession {
    var events: [String] = []
    var clock = 100.0

    func runResettingTracking() {
        events.append("run")
        clock += 0.25
    }

    func pause() { events.append("pause") }

    var runs: Int { events.filter { $0 == "run" }.count }
}

/// Keeps the work the tracker puts off until the test lets the time pass.
private final class HeldRestarts {
    final class Item {
        let seconds: TimeInterval
        let work: () -> Void
        var cancelled = false
        var done = false
        init(seconds: TimeInterval, work: @escaping () -> Void) {
            self.seconds = seconds
            self.work = work
        }
    }

    private(set) var items: [Item] = []
    var waits: [TimeInterval] { items.map(\.seconds) }
    var waiting: [Item] { items.filter { !$0.cancelled && !$0.done } }

    func add(_ seconds: TimeInterval, _ work: @escaping () -> Void) -> () -> Void {
        let item = Item(seconds: seconds, work: work)
        items.append(item)
        return { item.cancelled = true }
    }

    /// The one piece of work that waits comes due on `session`'s clock.
    func fire(_ session: FailingCameraSession, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(waiting.count, 1, "one restart waits", file: file, line: line)
        guard let item = waiting.last else { return }
        item.done = true
        session.clock += item.seconds
        item.work()
    }
}

private func cameraError(_ code: ARError.Code) -> NSError {
    NSError(
        domain: ARErrorDomain, code: code.rawValue,
        userInfo: [
            NSLocalizedDescriptionKey: "Required\nsensor failed.",
            NSUnderlyingErrorKey: NSError(domain: "AVFoundationErrorDomain", code: -11819),
        ])
}

/// A camera session that fails outright, which ARKit reports with an error and then stops for good. The tracker forgets
/// the pose, reports the failure and runs the session again by itself, a few times at most. ARKit does not run in the
/// iPhone simulator, so the session is a stand-in and the failures and frames are given as ARKit's callbacks would.
final class CameraFailureTests: XCTestCase {
    private var session: FailingCameraSession!
    private var later: HeldRestarts!
    private var granted = true
    private var appActive = true
    private var tracker: PoseTracker!
    private var record: [String] = []
    private var failures = 0
    private var changes: [CameraFailure?] = []
    private var runs: [TimeInterval] = []
    private var interruptions: [Bool] = []
    private var frames: [simd_float4x4?] = []
    private let pose = TestPose.portrait

    override func setUp() {
        super.setUp()
        makeTracker()
    }

    private func makeTracker() {
        let session = FailingCameraSession()
        let later = HeldRestarts()
        self.session = session
        self.later = later
        granted = true
        appActive = true
        record = []
        failures = 0
        changes = []
        runs = []
        interruptions = []
        frames = []
        tracker = PoseTracker(
            session: session, isSupported: { true }, cameraGranted: { [unowned self] in granted },
            clock: { session.clock }, appActive: { [unowned self] in appActive }, later: later.add)
        tracker.onRecord = { [unowned self] in record.append($0) }
        tracker.onFailed = { [unowned self] in failures += 1 }
        tracker.onFailureChanged = { [unowned self] in changes.append($0) }
        tracker.onRun = { [unowned self] in runs.append($0) }
        tracker.onInterruption = { [unowned self] in interruptions.append($0) }
        tracker.onFrame = { [unowned self] camera, _ in frames.append(camera) }
    }

    private func normalFrame() {
        session.clock += 0.1
        tracker.frameArrived(pose, tracked: true, stampedAt: session.clock)
    }

    /// Fails and restarts until the tracker gives up.
    private func giveUp() {
        for _ in 0..<3 {
            tracker.failed(cameraError(.sensorFailed))
            later.fire(session)
        }
        tracker.failed(cameraError(.sensorFailed))
        XCTAssertEqual(tracker.failure, .gaveUp)
    }

    // MARK: The failure

    func testAFailureForgetsThePoseBeforeItIsReportedAndSchedulesARestart() {
        tracker.setActive(true)
        normalFrame()
        XCTAssertNotNil(tracker.current)
        var poseWhenReported: simd_float4x4? = pose
        tracker.onFailed = { [unowned self] in
            failures += 1
            poseWhenReported = tracker.current
        }
        tracker.failed(cameraError(.sensorFailed))
        XCTAssertEqual(failures, 1)
        XCTAssertNil(poseWhenReported, "the pose is gone before anyone hears of the failure")
        XCTAssertEqual(tracker.failure, .restarting)
        XCTAssertEqual(later.waits, [1])
        XCTAssertEqual(session.events, ["run"], "ARKit has paused the session itself")
        XCTAssertEqual(interruptions, [])
    }

    func testTheSystemsCallbackReportsTheFailure() {
        tracker.setActive(true)
        tracker.session(ARSession(), didFailWithError: ARError(.sensorFailed))
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(tracker.failure, .restarting)
    }

    func testTheRestartRunsWithTrackingResetAndReportsTheRun() {
        tracker.setActive(true)
        session.clock = 110
        tracker.failed(cameraError(.sensorFailed))
        later.fire(session)
        XCTAssertEqual(session.events, ["run", "run"])
        XCTAssertEqual(runs, [100, 111], "the time read just before the run")
        XCTAssertEqual(tracker.failure, .restarting, "a run proves nothing until a frame from it arrives")
        XCTAssertEqual(later.waiting.count, 0)
    }

    func testTheFirstFrameOfTheRestartClearsTheFailure() {
        tracker.setActive(true)
        tracker.failed(cameraError(.sensorFailed))
        later.fire(session)
        let ranAt = runs[1]
        for stamp in [ranAt - 0.5, ranAt] { tracker.frameArrived(pose, tracked: true, stampedAt: stamp) }
        XCTAssertEqual(tracker.failure, .restarting)
        XCTAssertNil(tracker.current, "a pose from before the restart must not come back")
        XCTAssertEqual(frames.count, 0)
        tracker.frameArrived(pose, tracked: false, stampedAt: ranAt + 0.3)
        XCTAssertNil(tracker.failure)
        XCTAssertEqual(changes, [.restarting, nil])
        XCTAssertNil(tracker.current)
        XCTAssertEqual(frames.count, 1)
        normalFrame()
        XCTAssertEqual(tracker.current, pose)
    }

    func testAFrameHandedOverAfterTheFailureBringsNoPoseBack() {
        tracker.setActive(true)
        tracker.failed(cameraError(.sensorFailed))
        tracker.frameArrived(pose, tracked: true, stampedAt: session.clock + 0.1)
        XCTAssertNil(tracker.current)
        XCTAssertEqual(frames.count, 0)
        XCTAssertEqual(tracker.failure, .restarting)
    }

    // MARK: How often it restarts

    func testAFourthFailureWithinTheWindowGivesUp() {
        for code in [ARError.Code.sensorUnavailable, .sensorFailed, .worldTrackingFailed] {
            makeTracker()
            tracker.setActive(true)
            for _ in 0..<3 {
                tracker.failed(cameraError(code))
                XCTAssertEqual(tracker.failure, .restarting)
                later.fire(session)
            }
            tracker.failed(cameraError(code))
            XCTAssertEqual(tracker.failure, .gaveUp)
            XCTAssertEqual(later.waits, [1, 2, 4])
            XCTAssertEqual(later.waiting.count, 0)
            XCTAssertEqual(session.runs, 4)
            XCTAssertEqual(failures, 4)
            XCTAssertEqual(changes, [.restarting, .gaveUp], "the screen's reason does not flicker between restarts")
        }
    }

    func testAFrameBetweenFailuresDoesNotResetTheCount() {
        tracker.setActive(true)
        for _ in 0..<3 {
            tracker.failed(cameraError(.sensorFailed))
            later.fire(session)
            normalFrame()
            XCTAssertNil(tracker.failure)
        }
        tracker.failed(cameraError(.sensorFailed))
        XCTAssertEqual(tracker.failure, .gaveUp)
        XCTAssertEqual(later.waits, [1, 2, 4])
    }

    func testRestartsOlderThanTheWindowNoLongerCount() {
        tracker.setActive(true)
        for _ in 0..<3 {
            tracker.failed(cameraError(.sensorFailed))
            later.fire(session)
        }
        normalFrame()
        session.clock += 61
        tracker.failed(cameraError(.sensorFailed))
        XCTAssertEqual(tracker.failure, .restarting)
        XCTAssertEqual(later.waits, [1, 2, 4, 1])
    }

    func testWithoutPermissionNothingRestartsUntilItIsGranted() {
        tracker.setActive(true)
        granted = false
        tracker.failed(cameraError(.cameraUnauthorized))
        XCTAssertEqual(tracker.failure, .notAllowed)
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(later.items.count, 0)
        tracker.setActive(true)
        XCTAssertEqual(session.runs, 1)
        XCTAssertEqual(tracker.failure, .notAllowed)
        granted = true
        tracker.setActive(true)
        XCTAssertEqual(session.events, ["run", "run"])
        XCTAssertEqual(tracker.failure, .restarting)
        normalFrame()
        XCTAssertNil(tracker.failure)
    }

    func testAnUnsupportedConfigurationIsNotTriedAgain() {
        tracker.setActive(true)
        tracker.failed(cameraError(.unsupportedConfiguration))
        XCTAssertEqual(tracker.failure, .gaveUp)
        XCTAssertEqual(later.items.count, 0)
    }

    func testAccessLostBeforeTheRestartStopsIt() {
        tracker.setActive(true)
        tracker.failed(cameraError(.sensorFailed))
        granted = false
        later.fire(session)
        XCTAssertEqual(session.runs, 1)
        XCTAssertEqual(tracker.failure, .notAllowed)
        XCTAssertEqual(later.waiting.count, 0)
        XCTAssertEqual(record.last, "tracker restart given up: no camera access")
    }

    // MARK: Leaving and coming back

    func testComingBackAfterGivingUpStartsAFreshCount() {
        for leavesTheScreen in [true, false] {
            makeTracker()
            tracker.setActive(true)
            giveUp()
            if leavesTheScreen {
                tracker.setActive(false)
                XCTAssertNil(tracker.failure)
            }
            tracker.setActive(true)
            XCTAssertEqual(session.runs, 5, "back on the screen or in the app: at once")
            tracker.failed(cameraError(.sensorFailed))
            XCTAssertEqual(tracker.failure, .restarting)
            XCTAssertEqual(later.waits, [1, 2, 4, 1])
        }
    }

    func testLeavingTheScreenCancelsTheRestart() throws {
        tracker.setActive(true)
        tracker.failed(cameraError(.sensorFailed))
        tracker.setActive(false)
        XCTAssertNil(tracker.failure)
        let item = try XCTUnwrap(later.items.first)
        XCTAssertTrue(item.cancelled)
        item.work()
        XCTAssertEqual(session.events, ["run"], "neither a pause of the stopped session nor a run")
    }

    func testComingBackWhileARestartWaitsRunsAtOnceAndOnlyOnce() throws {
        tracker.setActive(true)
        tracker.failed(cameraError(.sensorFailed))
        tracker.setActive(true)
        XCTAssertEqual(session.runs, 2)
        let item = try XCTUnwrap(later.items.first)
        XCTAssertTrue(item.cancelled)
        item.work()
        tracker.setActive(true)
        XCTAssertEqual(session.runs, 2)
    }

    func testTheRestartWaitsWhileTheAppIsNotActive() {
        tracker.setActive(true)
        tracker.failed(cameraError(.sensorFailed))
        appActive = false
        for _ in 0..<5 { later.fire(session) }
        XCTAssertEqual(session.runs, 1)
        XCTAssertEqual(record.filter { $0 == "tracker restart waits for the app to be active" }.count, 1)
        appActive = true
        later.fire(session)
        XCTAssertEqual(session.runs, 2)
        tracker.failed(cameraError(.sensorFailed))
        XCTAssertEqual(later.waits.last, 2, "waiting for the app is no restart")
    }

    func testAFailureAfterThePauseIsOnlyRecorded() {
        tracker.setActive(true)
        tracker.setActive(false)
        tracker.failed(cameraError(.sensorFailed))
        XCTAssertEqual(failures, 0)
        XCTAssertEqual(later.items.count, 0)
        XCTAssertNil(tracker.failure)
        XCTAssertTrue(record.last?.contains(" next=ignored ") == true, "\(record)")

        tracker.setActive(true)
        for _ in 0..<2 { tracker.failed(cameraError(.sensorFailed)) }
        XCTAssertEqual(failures, 1, "one failure reported twice")
        XCTAssertEqual(later.items.count, 1)
        XCTAssertTrue(record.last?.contains(" next=ignored ") == true, "\(record)")
    }

    func testAnInterruptionEndDuringAFailureIsNotReported() {
        tracker.setActive(true)
        tracker.interrupted()
        tracker.failed(cameraError(.sensorFailed))
        tracker.interruptionEnded()
        XCTAssertEqual(interruptions, [true])
        later.fire(session)
        tracker.interrupted()
        tracker.interruptionEnded()
        XCTAssertEqual(interruptions, [true, true, false])
    }

    // MARK: The record

    func testTheRecordNamesTheErrorAndWhatFollows() {
        tracker.setActive(true)
        session.clock = 101
        tracker.trackingChanged(to: .normal)
        session.clock = 103.5
        tracker.failed(cameraError(.sensorFailed))
        let expected =
            "tracker failed domain=com.apple.arkit.error code=102 next=restart in_s=1.0 attempt=1/3"
            + " underlying=AVFoundationErrorDomain/-11819 was=normal for_s=2.500 text=Required sensor failed."
        XCTAssertEqual(record.last, expected)
        XCTAssertEqual(SessionRecord.withoutAddresses(expected), expected, "nothing reads as an address")
        later.fire(session)
        session.clock = 105
        tracker.trackingChanged(to: .limited(.initializing))
        XCTAssertEqual(record.last, "tracker tracking limited initializing was=run for_s=0.500")
        for _ in 0..<2 {
            tracker.failed(cameraError(.sensorFailed))
            later.fire(session)
        }
        tracker.failed(cameraError(.sensorFailed))
        XCTAssertTrue(record.last?.contains(" next=gave_up ") == true, "\(record)")
        tracker.setActive(true)
        tracker.failed(cameraError(.cameraUnauthorized))
        XCTAssertTrue(record.last?.contains(" code=103 next=not_allowed ") == true, "\(record)")
    }

    func testAStoppedSessionIsNotSampledAndItsTimeIsNotTracking() {
        tracker.setActive(true)
        tracker.trackingChanged(to: .limited(.insufficientFeatures))
        tracker.failed(cameraError(.sensorFailed))
        session.clock += 5
        tracker.viewIfDue {
            XCTFail("a frame was read after the failure")
            return CameraView(points: nil, light: nil, exposureMs: 0)
        }
        tracker.trackingChanged(to: .notAvailable)
        XCTAssertEqual(record.last, "tracker tracking not available was=failed for_s=5.000")
    }
}

/// Keeps the types of the messages the app sends.
private final class FailureTestTransport: LinkTransport {
    var onText: ((String) -> Void)?
    var onClose: (() -> Void)?
    private(set) var sent: [[String: Any]] = []

    func open() {}
    func close() {}
    func send(_ text: String) {
        sent.append(try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any])
    }

    func server(_ type: String, seq: Int = 0, _ payload: [String: Any] = [:]) {
        let message: [String: Any] = ["v": 1, "type": type, "ts": 0, "seq": seq, "payload": payload]
        onText?(String(data: try! JSONSerialization.data(withJSONObject: message), encoding: .utf8)!)
    }

    func count(_ type: String) -> Int { sent.filter { $0["type"] as? String == type }.count }
}

/// What the arm and the screen do when the camera session fails: the model follows a tracker of the test's own, whose
/// session is a stand-in, over a link to a server that is one too.
final class CameraFailureModelTests: XCTestCase {
    private var session: FailingCameraSession!
    private var later: HeldRestarts!
    private var tracker: PoseTracker!
    private var model: AppModel!
    private var wire: FailureTestTransport!
    private var saved: [String: Any] = [:]
    private var heardFrom = 0
    private let keys = [AppModel.controlModeKey, AppModel.taskAidKey, AppModel.assistKey, AppModel.lockChoiceKey]

    override func setUp() {
        super.setUp()
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
    }

    override func tearDown() {
        model = nil
        wire = nil
        tracker = nil
        for key in keys { UserDefaults.standard.set(saved[key], forKey: key) }
        super.tearDown()
    }

    /// On the operating screen of a real server with the link up, the camera running and tracking normal.
    private func bringUp(lock: LockChoice = .off, mode: ControlMode = .screenTurns) {
        let session = FailingCameraSession()
        let later = HeldRestarts()
        let tracker = PoseTracker(
            session: session, isSupported: { true }, cameraGranted: { true }, clock: { session.clock },
            later: later.add)
        self.session = session
        self.later = later
        self.tracker = tracker
        model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
            pose: { tracker.current }, liveLink: true,
            makeTransport: { [unowned self] _ in
                let made = FailureTestTransport()
                wire = made
                return made
            },
            makeObserverTransport: { _ in FailureTestTransport() },
            nowMs: { Int((session.clock * 1000).rounded()) }, inputClock: { session.clock },
            assistOn: lock != .off, lockChoice: lock)
        model.follow(tracker)
        model.controlMode = mode
        model.surfaceChanged(width: 402, height: 874, safeTop: 59, safeBottom: 34)
        model.session.state.serverAddress = "100.64.0.1:8765"
        model.connect()
        wire.server("welcome")
        serverState()
        XCTAssertTrue(model.session.state.connected)
        tracker.setActive(true)
        pass(0.5)
        heardFrom = model.cueLog.count
    }

    private func serverState() {
        wire.server("state", ["estop": false, "gripper": "open", "ee_pos": [0.0, -0.14, 0.16]])
    }

    /// Time passes with the app's and the link's ticks; `frames`: with the camera's frames, tracked.
    private func pass(_ seconds: Double, frames: Bool = true, each: () -> Void = {}) {
        for _ in 0..<Int((seconds * 30).rounded()) {
            session.clock += 1.0 / 30
            if frames { tracker.frameArrived(TestPose.portrait, tracked: true, stampedAt: session.clock) }
            let before = wire.sent.count
            model.controller.tick()
            model.link.tick()
            for message in Array(wire.sent.dropFirst(before)) where message["type"] as? String == "test" {
                wire.server("test", seq: message["seq"] as! Int)
            }
            serverState()
            each()
        }
    }

    /// The server's answer to the newest move's stop, with the arm's place after it.
    private func acknowledgeStop() {
        let start = wire.sent.last { $0["type"] as? String == "pose_start" }?["seq"] as? Int ?? 0
        wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "pose_stopped"])
        serverState()
    }

    private func fail() { tracker.failed(cameraError(.sensorFailed)) }

    private var heard: [CueKey] { model.cueLog.dropFirst(heardFrom).map(\.event) }

    // MARK: The arm stops

    func testAFailureEndsAHeldMoveWithItsStop() {
        bringUp()
        model.keyEvent(.upper, down: true)
        XCTAssertTrue(model.session.state.armMoving)
        pass(0.2)
        XCTAssertEqual(wire.count("pose_stop"), 0)
        fail()
        XCTAssertFalse(model.session.state.armMoving, "in the same step, before any tick")
        XCTAssertEqual(wire.count("pose_stop"), 1)
        XCTAssertEqual(model.operating.state, .trackingLost)
        XCTAssertEqual(model.cameraFailure, .restarting)
        pass(0.5, frames: false)
        XCTAssertEqual(wire.count("pose_stop"), 1)
    }

    func testAFailureEndsAFollowNobodyHolds() {
        bringUp(lock: .pressPress)
        model.keyEvent(.upper, down: true)
        pass(0.1)
        model.keyEvent(.upper, down: false)
        pass(0.1)
        XCTAssertTrue(model.session.state.armMoving, "the follow runs with no key held")
        heardFrom = model.cueLog.count
        fail()
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(wire.count("pose_stop"), 1)
        XCTAssertEqual(heard.filter { $0 == .drive(.ended(.cameraStopped)) }.count, 1, "\(heard)")
    }

    func testAFailureEndsAPadHold() {
        bringUp()
        model.setPrecisionPanelOpen(true)
        XCTAssertTrue(model.operating.precisionPanelOpen)
        model.buttonDown(.up)
        XCTAssertTrue(model.session.state.armMoving)
        pass(0.2)
        fail()
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(wire.count("pose_stop"), 1)
    }

    func testAFailureInButtonsModeAfterThePauseMovesNothing() {
        bringUp(mode: .buttons)
        tracker.setActive(false)
        model.buttonDown(.up)
        XCTAssertTrue(model.session.state.armMoving)
        fail()
        XCTAssertTrue(model.session.state.armMoving, "the pad needs no camera")
        XCTAssertEqual(wire.count("pose_stop"), 0)
        XCTAssertNil(model.cameraFailure)
        XCTAssertFalse(model.controller.isCameraStopped)
        model.buttonUp(.up)
    }

    // MARK: Until the camera is back

    func testNothingStartsUntilTheRestartsFirstFrame() {
        bringUp()
        fail()
        func pressIsRefused(_ when: String) {
            heardFrom = model.cueLog.count
            model.keyEvent(.upper, down: true)
            XCTAssertFalse(model.session.state.armMoving, when)
            XCTAssertEqual(heard, [.refused(.notTracking)], when)
            pass(0.1, frames: false)
            model.keyEvent(.upper, down: false)
            pass(0.4, frames: false)
        }
        pressIsRefused("before the restart")
        later.fire(session)
        pressIsRefused("after the restart, before its first frame")
        XCTAssertTrue(model.controller.isCameraStopped)
        XCTAssertEqual(model.cameraFailure, .restarting)
        pass(0.1)
        XCTAssertFalse(model.controller.isCameraStopped)
        XCTAssertNil(model.cameraFailure)
        pass(1.5)
        XCTAssertEqual(model.operating.state, .ready)
        XCTAssertEqual(wire.count("pose_start"), 0)
        model.keyEvent(.upper, down: true)
        XCTAssertTrue(model.session.state.armMoving, "\(heard)")
    }

    func testGivingUpStaysOnTheScreen() {
        bringUp()
        for _ in 0..<3 {
            fail()
            later.fire(session)
        }
        fail()
        var states: Set<String> = []
        pass(5, frames: false) { [unowned self] in states.insert("\(model.operating.state)") }
        XCTAssertEqual(states, ["\(OperatingState.trackingLost)"])
        XCTAssertEqual(model.cameraFailure, .gaveUp)
        XCTAssertTrue(model.session.state.connected)
    }

    func testAKeyWhoseReleaseWasLostAnswersAfterTheRestart() {
        bringUp()
        model.keyEvent(.upper, down: true)
        XCTAssertTrue(model.session.state.armMoving)
        pass(0.2)
        fail()
        acknowledgeStop()
        later.fire(session)
        pass(0.5)
        heardFrom = model.cueLog.count
        model.keyEvent(.upper, down: true)
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(heard, [.refused(.deadInput)], "the press is answered, not swallowed")
        model.keyEvent(.upper, down: false)
        pass(0.5)
        model.keyEvent(.upper, down: true)
        XCTAssertTrue(model.session.state.armMoving, "\(heard)")
    }

    func testAJawHoldBegunDuringTheFailureEndsAtTheRestart() {
        bringUp()
        fail()
        model.keyEvent(.lower, down: true)
        XCTAssertEqual(model.session.state.gripperMoving, .closed, "the jaws need no camera")
        later.fire(session)
        XCTAssertNil(model.session.state.gripperMoving)
    }

    // MARK: A hold begun while the mark is set, and the next failure

    /// Three failures and their restarts, none with a frame: the mark is still set and the next failure is the last.
    private func restartThriceWithoutAFrame() {
        for _ in 0..<3 {
            fail()
            later.fire(session)
        }
        XCTAssertTrue(model.controller.isCameraStopped)
        XCTAssertEqual(model.cameraFailure, .restarting)
    }

    func testTheNextFailureEndsAJawHoldBegunByAKeySinceTheRestart() {
        bringUp()
        restartThriceWithoutAFrame()
        model.keyEvent(.lower, down: true)
        XCTAssertEqual(model.session.state.gripperMoving, .closed, "the jaws need no camera")
        XCTAssertEqual(wire.count("gripper_jog_start"), 1)
        pass(0.1, frames: false)
        XCTAssertEqual(wire.count("gripper_jog_stop"), 0)
        fail()
        XCTAssertEqual(model.cameraFailure, .gaveUp, "no restart follows that would end it")
        XCTAssertNil(model.session.state.gripperMoving, "in the same step, before any tick")
        XCTAssertEqual(wire.count("gripper_jog_stop"), 1)
        pass(0.5, frames: false)
        XCTAssertNil(model.session.state.gripperMoving, "the key still held starts nothing")
        XCTAssertEqual(wire.count("gripper_jog_start"), 1)
        XCTAssertEqual(wire.count("gripper_jog_stop"), 1)
    }

    func testTheNextFailureEndsAJawHoldBegunOnThePanelSinceTheRestart() {
        bringUp()
        restartThriceWithoutAFrame()
        model.setPrecisionPanelOpen(true)
        XCTAssertTrue(model.operating.precisionPanelOpen)
        model.buttonDown(.close)
        XCTAssertEqual(model.session.state.gripperMoving, .closed, "the jaws need no camera")
        XCTAssertEqual(wire.count("gripper_jog_start"), 1)
        pass(0.1, frames: false)
        XCTAssertEqual(wire.count("gripper_jog_stop"), 0)
        fail()
        XCTAssertEqual(model.cameraFailure, .gaveUp)
        XCTAssertNil(model.session.state.gripperMoving, "in the same step, before any tick")
        XCTAssertEqual(wire.count("gripper_jog_stop"), 1)
        pass(0.5, frames: false)
        XCTAssertNil(model.session.state.gripperMoving, "the finger still down starts nothing")
        XCTAssertEqual(wire.count("gripper_jog_start"), 1)
        XCTAssertEqual(wire.count("gripper_jog_stop"), 1)
    }

    // MARK: Every other kind of hold

    private func touch(_ id: Int, _ phase: TouchSample.Phase, x: Double, y: Double) {
        model.touch(TouchSample(id: id, phase: phase, x: x, y: y, majorRadius: 8), at: session.clock)
    }

    private func touchTopBand(_ id: Int, _ phase: TouchSample.Phase) throws {
        let band = try XCTUnwrap(model.operating.layout).topBand
        touch(id, phase, x: 200, y: band.maxY - 20)
    }

    func testAFailureEndsAWristTurnWithItsStop() {
        bringUp()
        touch(1, .began, x: 100, y: 600)
        for step in 1...10 {
            session.clock += 1.0 / 30
            let turned = TestPose.portrait(turned: Float(3 * step), about: SIMD3(0, 0, 1))
            tracker.frameArrived(turned, tracked: true, stampedAt: session.clock)
            model.controller.tick()
            model.link.tick()
        }
        XCTAssertTrue(model.session.state.wristMoving, "the thumb turns the wrist")
        XCTAssertEqual(wire.count("orient_start"), 1)
        XCTAssertEqual(wire.count("orient_stop"), 0)
        fail()
        XCTAssertFalse(model.session.state.wristMoving, "in the same step, before any tick")
        XCTAssertEqual(wire.count("orient_stop"), 1)
        pass(0.5, frames: false)
        XCTAssertFalse(model.session.state.wristMoving, "the thumb still down starts nothing")
        XCTAssertEqual(wire.count("orient_start"), 1)
        XCTAssertEqual(wire.count("orient_stop"), 1)
    }

    func testAFailureEndsASpokenMoveAndASpokenJawHoldWithTheirStops() {
        for (command, start, stop) in [
            (VoiceCommand.move(.up, .little), "pose_start", "pose_stop"),
            (.gripper(.close), "gripper_jog_start", "gripper_jog_stop"),
        ] {
            bringUp()
            model.controller.spoken(command)
            XCTAssertTrue(model.controller.spokenHoldLive, "\(command): \(heard)")
            XCTAssertEqual(wire.count(start), 1, "\(command)")
            pass(0.2)
            XCTAssertTrue(model.controller.spokenHoldLive, "\(command)")
            XCTAssertEqual(wire.count(stop), 0, "\(command)")
            fail()
            XCTAssertFalse(model.controller.spokenHoldLive, "\(command): in the same step, before any tick")
            XCTAssertFalse(model.session.state.armMoving, "\(command)")
            XCTAssertNil(model.session.state.gripperMoving, "\(command)")
            XCTAssertEqual(wire.count(stop), 1, "\(command)")
            pass(0.5, frames: false)
            XCTAssertEqual(wire.count(start), 1, "\(command)")
            XCTAssertEqual(wire.count(stop), 1, "\(command)")
        }
    }

    func testAFailureEndsAResetCountdown() throws {
        bringUp()
        try touchTopBand(1, .began)
        pass(1)
        XCTAssertNotNil(model.controller.resetCountdown, "the countdown runs")
        fail()
        XCTAssertNil(model.controller.resetCountdown, "in the same step, before any tick")
        pass(3, frames: false)
        XCTAssertNil(model.controller.resetCountdown, "the finger still down counts no further")
        XCTAssertEqual(wire.count("reset_scene"), 0)
    }

    /// By design: a restart ends every hold, since the end of one may never have reached the app.
    func testAResetCountdownBegunDuringTheFailureEndsAtTheRestartAndNeedsANewPress() throws {
        bringUp()
        fail()
        try touchTopBand(1, .began)
        // The restart takes the clock 1.25 s on: 1.75 s in all, less than the 2 s a reset takes.
        pass(0.5, frames: false)
        XCTAssertNotNil(model.controller.resetCountdown, "a reset needs no camera")
        later.fire(session)
        XCTAssertNil(model.controller.resetCountdown)
        pass(3)
        XCTAssertNil(model.controller.resetCountdown, "the finger still down counts no further")
        XCTAssertEqual(wire.count("reset_scene"), 0)
        try touchTopBand(1, .ended)
        pass(0.1)
        try touchTopBand(2, .began)
        pass(1)
        XCTAssertNotNil(model.controller.resetCountdown, "a new press counts from the start")
        XCTAssertEqual(wire.count("reset_scene"), 0)
        pass(1.5)
        XCTAssertEqual(wire.count("reset_scene"), 1)
    }
}
