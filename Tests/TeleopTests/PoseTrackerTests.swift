import ARKit
import simd
import XCTest
@testable import Teleop

/// A camera session that records what the tracker asks of it, in one list with what the tracker reports, so the order
/// of the two shows. Running it moves the test's clock on, as a real run takes time.
private final class FakeCameraSession: CameraSession {
    var events: [String] = []
    var clock = 100.0

    func runResettingTracking() {
        events.append("run with tracking reset")
        clock += 0.25
    }

    func pause() { events.append("pause") }
}

/// The tracker through its seam: what it asks of the camera session for each change of what the screen wants, and what
/// it reports of each run, interruption and frame. ARKit does not run in the iPhone simulator, so the session is a
/// stand-in and the frames are the tracker's own entry points that ARKit's callbacks call.
final class PoseTrackerTests: XCTestCase {
    private var session: FakeCameraSession!
    private var supported = true
    private var granted = true
    private var tracker: PoseTracker!
    private var runs: [TimeInterval] = []
    private var interruptions: [Bool] = []
    private var frames: [(pose: simd_float4x4?, stamp: TimeInterval)] = []

    func testTheRecordNamesEveryRunPauseAndInterruption() {
        var record: [String] = []
        tracker.onRecord = { record.append($0) }
        tracker.setActive(true)
        tracker.interrupted()
        tracker.interruptionEnded()
        tracker.setActive(false)
        tracker.setActive(false)
        XCTAssertEqual(
            record, ["tracker run stamp=100.0", "tracker interrupted", "tracker interruption ended", "tracker pause"])
    }

    // MARK: How long each tracking state lasted

    private func recording() -> () -> [String] {
        final class Lines { var all: [String] = [] }
        let lines = Lines()
        tracker.onRecord = { lines.all.append($0) }
        return { lines.all }
    }

    private let view = CameraView(points: 3, light: 41.2, exposureMs: 33.33)

    /// Frames 1/64 s apart, a step a clock adds up without error, each offering a view; the first comes at once.
    /// `reads` counts the frames whose view was read.
    private func frames(for seconds: Int, reads: inout Int) {
        for frame in 0...(seconds * 64) {
            if frame > 0 { session.clock += 1.0 / 64 }
            tracker.viewIfDue {
                reads += 1
                return view
            }
        }
    }

    func testEachTrackingChangeSaysWhatEndedAndHowLongItLasted() {
        let record = recording()
        tracker.setActive(true)
        session.clock = 100.21
        tracker.trackingChanged(to: .limited(.initializing))
        session.clock = 101.5
        tracker.trackingChanged(to: .normal)
        session.clock = 113.808
        tracker.trackingChanged(to: .limited(.insufficientFeatures))
        session.clock = 115.468
        tracker.trackingChanged(to: .normal)
        session.clock = 142.773
        tracker.interrupted()
        tracker.interruptionEnded()
        session.clock = 143.051
        tracker.trackingChanged(to: .notAvailable)
        session.clock = 144.051
        tracker.trackingChanged(to: .limited(.excessiveMotion))
        session.clock = 165.199
        tracker.setActive(false)
        let expected = [
            "tracker run stamp=100.0",
            "tracker tracking limited initializing was=run for_s=0.210",
            "tracker tracking normal was=limited(initializing) for_s=1.290",
            "tracker tracking limited insufficientFeatures was=normal for_s=12.308",
            "tracker tracking normal was=limited(insufficientFeatures) for_s=1.660",
            "tracker interrupted was=normal for_s=27.305",
            "tracker interruption ended",
            "tracker tracking not available was=interrupted for_s=0.278",
            "tracker tracking limited excessiveMotion was=not_available for_s=1.000",
            "tracker pause was=limited(excessiveMotion) for_s=21.148",
        ]
        XCTAssertEqual(record(), expected)
        XCTAssertEqual(expected.map(SessionRecord.withoutAddresses), expected, "nothing reads as an address")
    }

    func testAPauseBeforeAnyTrackingReportSaysNothingMore() {
        let record = recording()
        tracker.setActive(true)
        session.clock = 105
        tracker.setActive(false)
        tracker.setActive(true)
        XCTAssertEqual(record(), ["tracker run stamp=100.0", "tracker pause", "tracker run stamp=105.0"])
    }

    func testARunCountsFromItselfNotFromTheStateBeforeThePause() {
        let record = recording()
        tracker.setActive(true)
        tracker.trackingChanged(to: .normal)
        tracker.setActive(false)
        session.clock = 200
        tracker.setActive(true)
        session.clock = 200.5
        tracker.trackingChanged(to: .limited(.initializing))
        XCTAssertEqual(record().last, "tracker tracking limited initializing was=run for_s=0.500")
    }

    // MARK: What the camera saw

    func testTheCameraViewIsSampledOnceASecondThenEveryTenSeconds() {
        let record = recording()
        tracker.setActive(true)
        tracker.trackingChanged(to: .limited(.insufficientFeatures))
        var reads = 0
        frames(for: 61, reads: &reads)
        let seconds = Array(0...10) + [20, 30, 40, 50, 60]
        let views = record().filter { $0.hasPrefix("tracker view ") }
        XCTAssertEqual(
            views,
            seconds.map {
                "tracker view points=3 light=41 exposure_ms=33.3 state=limited(insufficientFeatures) for_s=\($0).000"
            })
        XCTAssertEqual(reads, 16, "a frame is read only when its line is written")
        XCTAssertEqual(views.map(SessionRecord.withoutAddresses), views)
    }

    func testTheCameraViewIsSampledOnceWhenTrackingIsNormal() {
        let record = recording()
        tracker.setActive(true)
        tracker.trackingChanged(to: .normal)
        var reads = 0
        frames(for: 30, reads: &reads)
        XCTAssertEqual(
            record().filter { $0.hasPrefix("tracker view ") },
            ["tracker view points=3 light=41 exposure_ms=33.3 state=normal for_s=0.000"])
        XCTAssertEqual(reads, 1)
    }

    func testStatesThatChangeFastAreStillSampledOnceASecond() {
        tracker.setActive(true)
        let record = recording()
        for change in 0..<64 {
            tracker.trackingChanged(to: change.isMultiple(of: 2) ? .limited(.excessiveMotion) : .normal)
            tracker.viewIfDue { view }
            session.clock += 1.0 / 16
        }
        XCTAssertEqual(record().filter { $0.hasPrefix("tracker view ") }.count, 4, "64 changes in 4 s")
    }

    func testNothingIsSampledWithoutAStateOrAfterAPauseOrAnInterruption() {
        let record = recording()
        var reads = 0
        tracker.setActive(true)
        frames(for: 2, reads: &reads)
        tracker.trackingChanged(to: .limited(.initializing))
        tracker.interrupted()
        frames(for: 2, reads: &reads)
        tracker.trackingChanged(to: .limited(.relocalizing))
        tracker.setActive(false)
        frames(for: 2, reads: &reads)
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(record().filter { $0.hasPrefix("tracker view ") }, [])
    }

    func testACameraViewWithoutPointsOrLightSaysNone() {
        XCTAssertEqual(
            CameraView(points: nil, light: nil, exposureMs: 8).words, "points=none light=none exposure_ms=8.0")
    }

    override func setUp() {
        super.setUp()
        let session = FakeCameraSession()
        self.session = session
        supported = true
        granted = true
        runs = []
        interruptions = []
        frames = []
        tracker = PoseTracker(
            session: session, isSupported: { [unowned self] in self.supported },
            cameraGranted: { [unowned self] in self.granted }, clock: { session.clock })
        tracker.onRun = { [unowned self] in
            self.runs.append($0)
            session.events.append("reported a run")
        }
        tracker.onInterruption = { [unowned self] in self.interruptions.append($0) }
        tracker.onFrame = { [unowned self] in self.frames.append(($0, $1)) }
    }

    private let pose = simd_float4x4(simd_quatf(angle: 0.4, axis: SIMD3(0, 1, 0)))

    func testTheFirstActivationRunsWithTrackingResetAndReportsTheRunWithTheTimeBeforeIt() {
        tracker.setActive(true)
        XCTAssertEqual(session.events, ["run with tracking reset", "reported a run"])
        XCTAssertEqual(runs, [100], "the uptime read just before the run, not after it")
    }

    func testActivatingAgainDoesNothing() {
        tracker.setActive(true)
        tracker.setActive(true)
        XCTAssertEqual(session.events, ["run with tracking reset", "reported a run"])
        XCTAssertEqual(runs.count, 1)
    }

    func testDeactivatingPausesReportsNothingAndForgetsThePose() {
        tracker.setActive(true)
        tracker.frameArrived(pose, tracked: true, stampedAt: 101)
        XCTAssertEqual(tracker.current, pose)
        tracker.setActive(false)
        XCTAssertEqual(session.events, ["run with tracking reset", "reported a run", "pause"])
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(interruptions, [])
        XCTAssertNil(tracker.current)
        tracker.setActive(false)
        XCTAssertEqual(session.events.count, 3, "a second deactivation asks nothing more")
    }

    func testActivatingAfterAPauseRunsAndReportsAgain() {
        tracker.setActive(true)
        tracker.setActive(false)
        session.clock = 200
        tracker.setActive(true)
        XCTAssertEqual(
            session.events,
            ["run with tracking reset", "reported a run", "pause", "run with tracking reset", "reported a run"])
        XCTAssertEqual(runs, [100, 200])
    }

    func testWithoutWorldTrackingOrTheCameraNothingRuns() {
        supported = false
        tracker.setActive(true)
        supported = true
        granted = false
        tracker.setActive(true)
        XCTAssertEqual(session.events, [])
        XCTAssertEqual(runs, [])
        // Access granted later: the next activation runs.
        granted = true
        tracker.setActive(true)
        XCTAssertEqual(session.events, ["run with tracking reset", "reported a run"])
    }

    func testAnInterruptionIsReportedAndForgetsThePose() {
        tracker.setActive(true)
        tracker.frameArrived(pose, tracked: true, stampedAt: 101)
        tracker.interrupted()
        XCTAssertEqual(interruptions, [true])
        XCTAssertNil(tracker.current)
    }

    func testTheEndOfAnInterruptionIsReported() {
        tracker.setActive(true)
        tracker.interrupted()
        tracker.interruptionEnded()
        XCTAssertEqual(interruptions, [true, false])
        XCTAssertEqual(runs.count, 1, "the session resumes by itself; the tracker runs nothing")
    }

    func testEachFrameIsReportedWithItsStampAndAPoseOnlyWhileTracked() {
        tracker.setActive(true)
        tracker.frameArrived(pose, tracked: true, stampedAt: 101.5)
        tracker.frameArrived(pose, tracked: false, stampedAt: 101.6)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames.first?.pose, pose)
        XCTAssertEqual(frames.first?.stamp, 101.5)
        XCTAssertNil(frames.last?.pose ?? nil)
        XCTAssertEqual(frames.last?.stamp, 101.6)
        XCTAssertNil(tracker.current, "a frame without normal tracking leaves no pose")
    }

    // MARK: Why there is no pose

    private func troubles() -> () -> [TrackingTrouble?] {
        final class Reports { var all: [TrackingTrouble?] = [] }
        let reports = Reports()
        tracker.onTrouble = { reports.all.append($0) }
        return { reports.all }
    }

    func testEachTrackingStateHasItsTrouble() {
        XCTAssertNil(TrackingTrouble(ARCamera.TrackingState.normal))
        for (state, trouble) in [
            (.notAvailable, .starting), (.limited(.initializing), .starting), (.limited(.relocalizing), .starting),
            (.limited(.insufficientFeatures), .tooLittleToSee), (.limited(.excessiveMotion), .movingTooFast),
        ] as [(ARCamera.TrackingState, TrackingTrouble)] {
            XCTAssertEqual(TrackingTrouble(state), trouble, "\(state)")
        }
    }

    func testTheTroubleIsReportedOnlyWhenItChanges() {
        let reported = troubles()
        tracker.setActive(true)
        for stamp in [101.0, 101.1] {
            tracker.frameArrived(pose, tracked: false, trouble: .tooLittleToSee, stampedAt: stamp)
        }
        tracker.frameArrived(pose, tracked: true, stampedAt: 101.2)
        tracker.interrupted()
        tracker.interruptionEnded()
        tracker.setActive(false)
        XCTAssertEqual(reported(), [.starting, .tooLittleToSee, nil, .starting, nil])
    }

    func testTheTroubleIsKnownBeforeTheFrameIsHandedOn() {
        tracker.setActive(true)
        var seen: [TrackingTrouble?] = []
        tracker.onFrame = { [unowned self] _, _ in seen.append(tracker.trouble) }
        tracker.frameArrived(pose, tracked: false, trouble: .movingTooFast, stampedAt: 101)
        tracker.frameArrived(pose, tracked: true, stampedAt: 101.1)
        XCTAssertEqual(seen, [.movingTooFast, nil])
    }

    func testATrackerThatCannotRunReportsNoTrouble() {
        let reported = troubles()
        supported = false
        tracker.setActive(true)
        supported = true
        granted = false
        tracker.setActive(true)
        XCTAssertEqual(reported(), [])
        XCTAssertNil(tracker.trouble)
    }

    func testNothingAfterThePauseReportsATrouble() {
        tracker.setActive(true)
        tracker.setActive(false)
        let reported = troubles()
        tracker.frameArrived(pose, tracked: false, trouble: .tooLittleToSee, stampedAt: 101)
        tracker.interrupted()
        XCTAssertEqual(reported(), [])
        XCTAssertNil(tracker.trouble)
    }
}
