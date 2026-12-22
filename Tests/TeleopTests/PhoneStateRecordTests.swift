import AVKit
import simd
import TeleopCore
import UIKit
import XCTest
@testable import Teleop

/// A server that keeps what the app sends.
private final class KeepingTransport: LinkTransport {
    var onText: ((String) -> Void)?
    var onClose: (() -> Void)?
    private(set) var sent: [[String: Any]] = []
    func open() {}
    func close() {}
    func send(_ text: String) {
        sent.append(try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any])
    }

    func server(_ type: String, _ payload: [String: Any]) {
        let message: [String: Any] = ["v": 1, "type": type, "ts": 0, "seq": 0, "payload": payload]
        onText?(String(data: try! JSONSerialization.data(withJSONObject: message), encoding: .utf8)!)
    }

    var types: [String] { sent.compactMap { $0["type"] as? String } }
    /// The payloads of the timing telemetry of one kind.
    func events(_ kind: String) -> [[String: Any]] {
        sent.filter { $0["type"] as? String == "telemetry" }.compactMap { $0["payload"] as? [String: Any] }
            .filter { $0["kind"] as? String == kind }
    }
}

/// The lines the phone's record keeps about the phone itself: how it is folded, what its screen is and how it is
/// held. They are written to the file only.
final class PhoneStateRecordTests: XCTestCase {
    private var folder: URL!
    private var record: SessionRecord!
    private var time: TimeInterval = 100
    private var camera: simd_float4x4? = TestPose.portrait
    private var savedMode: String?
    private var savedAddress: Any?

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhoneStateRecordTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        record = SessionRecord(url: logURL)
        time = 100
        camera = TestPose.portrait
        savedMode = UserDefaults.standard.string(forKey: AppModel.controlModeKey)
        savedAddress = UserDefaults.standard.object(forKey: AppModel.serverAddressKey)
    }

    override func tearDown() {
        UserDefaults.standard.set(savedMode, forKey: AppModel.controlModeKey)
        UserDefaults.standard.set(savedAddress, forKey: AppModel.serverAddressKey)
        record = nil
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private var logURL: URL { folder.appendingPathComponent("session.log") }

    /// The words of each line that starts with `prefix`, without the two times in front.
    private func lines(_ prefix: String) -> [String] {
        record.flush()
        let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        return text.split(separator: "\n")
            .map { $0.split(separator: " ", maxSplits: 3).last.map(String.init) ?? "" }
            .filter { $0.hasPrefix(prefix) }
    }

    private func makeModel() -> AppModel {
        let model = AppModel(
            start: .p4, speech: NoSpeech(), liveLink: false, inputClock: { [unowned self] in time },
            sessionRecord: record)
        model.interfaceOrientation = { .portrait }
        return model
    }

    func testAFoldIsRecordedOncePerStatusNotPerAngle() {
        let model = makeModel()
        model.hingeChanged(.state("fully_open", degrees: 180))
        model.surfaceChanged(width: 951, height: 669, safeTop: 0, safeBottom: 34)
        time = 101
        model.hingeChanged(.state("fully_open", degrees: 175))
        time = 112.34
        model.hingeChanged(.state("partially_open", degrees: 170))
        time = 112.5
        model.hingeChanged(.state("partially_open", degrees: 120))
        time = 112.75
        model.hingeChanged(.state("partially_open", degrees: 90))
        time = 113.34
        model.interfaceOrientation = { .landscapeLeft }
        model.hingeChanged(.state("closed", degrees: 0))
        XCTAssertEqual(
            lines("hinge "),
            [
                "hinge status=fully_open deg=180.0 was=unknown for_s=none screen=none interface=portrait skipped=0",
                "hinge status=partially_open deg=170.0 was=fully_open for_s=12.340 screen=951.0x669.0"
                    + " interface=portrait skipped=0",
                "hinge status=closed deg=0.0 was=partially_open for_s=1.000 screen=951.0x669.0"
                    + " interface=landscape_left skipped=0",
            ])
    }

    func testAPhoneWithoutAHingeIsRecordedOnce() {
        let model = makeModel()
        model.hingeChanged(.absent)
        model.hingeChanged(.absent)
        XCTAssertEqual(
            lines("hinge "),
            ["hinge status=none deg=none was=unknown for_s=none screen=none interface=portrait skipped=0"])
    }

    func testAFirstReportOfAnUnknownStatusIsStillRecorded() {
        let model = makeModel()
        model.hingeChanged(.state("unknown", degrees: 0))
        model.hingeChanged(.state("unknown", degrees: 0))
        XCTAssertEqual(lines("hinge ").count, 1)
    }

    func testAStreamOfFoldChangesIsHeldToTwentyLinesAMinute() {
        let model = makeModel()
        for step in 0..<100 {
            time = 100 + Double(step) * 0.01
            model.hingeChanged(.state(step.isMultiple(of: 2) ? "closed" : "partially_open", degrees: 0))
        }
        XCTAssertEqual(lines("hinge ").count, 20)
        time = 162
        model.hingeChanged(.state("fully_open", degrees: 180))
        XCTAssertEqual(lines("hinge ").count, 21)
        XCTAssertTrue(lines("hinge ").last?.hasSuffix(" skipped=80") == true)
    }

    func testAFoldWithoutARecordReadsNoOrientation() {
        let model = AppModel(start: .p4, speech: NoSpeech(), liveLink: false, sessionRecord: SessionRecord(url: nil))
        model.interfaceOrientation = {
            XCTFail("nothing is written, so nothing is read")
            return .unknown
        }
        model.hingeChanged(.state("closed", degrees: 0))
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
    }

    func testTheFirstSurfaceAndEachNewOneAreRecorded() {
        let model = makeModel()
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        model.hingeChanged(.state("fully_open", degrees: 180))
        let corner = SurfaceLayout.Rect(x: 867, y: 0, width: 84, height: 124)
        for _ in 0..<2 {
            model.surfaceChanged(width: 951, height: 669, safeTop: 0, safeBottom: 34, corner: corner)
        }
        XCTAssertEqual(
            lines("surface "),
            [
                "surface size=466.0x678.0 was=none safe_top=0.0 safe_bottom=34.0 corner=none interface=portrait"
                    + " hinge=unknown hinge_deg=none skipped=0",
                "surface size=951.0x669.0 was=466.0x678.0 safe_top=0.0 safe_bottom=34.0"
                    + " corner=867.0,0.0,84.0,124.0 interface=portrait hinge=fully_open hinge_deg=180.0 skipped=0",
                "surface resized: every move ends",
            ])
    }

    func testANewCornerAloneIsRecordedAndEndsNoMove() {
        let model = makeModel()
        let corner = SurfaceLayout.Rect(x: 382, y: 0, width: 84, height: 174)
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34, corner: corner)
        XCTAssertEqual(lines("surface size=").count, 2)
        XCTAssertTrue(
            lines("surface size=").last?.hasPrefix(
                "surface size=466.0x678.0 was=466.0x678.0 safe_top=0.0 safe_bottom=34.0 corner=382.0,0.0,84.0,174.0")
                == true)
        XCTAssertEqual(lines("surface resized"), [])
    }

    func testAStreamOfSurfaceSizesIsHeldToTwentyLinesAMinute() {
        let model = makeModel()
        for step in 0..<100 {
            time = 100 + Double(step) * 0.01
            model.surfaceChanged(width: 500 + Double(step), height: 678, safeTop: 0, safeBottom: 34)
        }
        XCTAssertEqual(lines("surface size=").count, 20)
        time = 162
        model.surfaceChanged(width: 951, height: 669, safeTop: 0, safeBottom: 34)
        XCTAssertEqual(lines("surface size=").count, 21)
        XCTAssertTrue(
            lines("surface size=").last?.hasPrefix("surface size=951.0x669.0 was=599.0x678.0 ") == true,
            "the size before is the last one the screen had, written or not")
        XCTAssertTrue(lines("surface size=").last?.hasSuffix(" skipped=80") == true)
    }

    // MARK: Refused for how the phone is held

    /// In the scheme where the upper key moves the arm, in practice, or on a server that never answers when `linked` is
    /// false; `lock` is given, never saved.
    private func makeOperatingModel(lock: LockChoice = .off, linked: Bool = true) -> AppModel {
        let model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: NoSpeech(),
            pose: { [unowned self] in camera }, liveLink: !linked,
            makeTransport: { _ in SilentTransport() }, makeObserverTransport: { _ in SilentTransport() },
            nowMs: { [unowned self] in Int((time * 1000).rounded()) }, inputClock: { [unowned self] in time },
            assistOn: true, lockChoice: lock, sessionRecord: record)
        model.interfaceOrientation = { .landscapeLeft }
        model.controlMode = .screenTurns
        if linked { model.connect() }
        return model
    }

    private func turnedAboutTheView(_ degrees: Float) -> simd_float4x4 {
        TestPose.portrait(turned: degrees, about: SIMD3(0, 0, 1))
    }

    func testARefusalForPostureRecordsWhatTheRuleRead() {
        let model = makeOperatingModel()
        model.surfaceChanged(width: 951, height: 669, safeTop: 0, safeBottom: 34)
        model.hingeChanged(.state("partially_open", degrees: 93.4))
        camera = turnedAboutTheView(90)
        model.poseFrame(camera, at: time)
        time += 0.012
        model.keyEvent(.upper, down: true)
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(
            lines("posture "),
            [
                "posture source=refused right_y=1.000 view_y=0.000 top_y=0.000 sideways=true face_down=false"
                    + " upside_down=false frame_age_ms=12 screen=951.0x669.0 interface=landscape_left"
                    + " hinge=partially_open hinge_deg=93.4"
            ])
        let all = lines("")
        let posture = all.firstIndex { $0.hasPrefix("posture ") }
        let cue = all.firstIndex { $0.hasPrefix("~ ") && $0.contains("refused") }
        XCTAssertNotNil(cue)
        XCTAssertLessThan(posture ?? .max, cue ?? .min, "the reading comes just before the cue it explains")
    }

    func testEachRefusalForPostureIsRecorded() {
        let model = makeOperatingModel()
        camera = turnedAboutTheView(-90)
        for _ in 0..<3 {
            time += 1
            model.keyEvent(.upper, down: true)
            time += 0.1
            model.keyEvent(.upper, down: false)
        }
        XCTAssertEqual(lines("posture source=refused right_y=-1.000 ").count, 3)
    }

    func testAFollowEndedForPostureRecordsWhatTheRuleRead() {
        let model = makeOperatingModel(lock: .pressPress)
        time += 0.1
        model.keyEvent(.upper, down: true)
        time += 0.1
        model.keyEvent(.upper, down: false)
        XCTAssertTrue(model.session.state.armMoving, "the follow runs with no key held")
        camera = turnedAboutTheView(60)
        time += 0.1
        model.controller.tick()
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(lines("posture ").count, 1)
        XCTAssertTrue(
            lines("posture ").first?.hasPrefix(
                "posture source=ended right_y=0.866 view_y=0.000 top_y=0.500 sideways=true face_down=false"
                    + " upside_down=false ") == true)
    }

    func testARefusalForAnotherReasonRecordsNoPosture() {
        let unlinked = makeOperatingModel(linked: false)
        camera = turnedAboutTheView(90)
        unlinked.keyEvent(.upper, down: true)
        XCTAssertFalse(unlinked.session.state.armMoving)
        let untracked = makeOperatingModel()
        camera = nil
        time += 1
        untracked.keyEvent(.upper, down: true)
        XCTAssertFalse(untracked.session.state.armMoving)
        XCTAssertEqual(lines("posture "), [])
        XCTAssertEqual(lines("~ ").filter { $0.contains("refused") }.count, 2, "both were refused")
    }

    func testWithoutAHingeReportTheFoldIsUnknown() {
        let model = makeOperatingModel()
        camera = turnedAboutTheView(90)
        model.keyEvent(.upper, down: true)
        XCTAssertEqual(lines("posture ").count, 1)
        XCTAssertTrue(
            lines("posture ").first?.hasSuffix(
                " frame_age_ms=none screen=none interface=landscape_left hinge=unknown hinge_deg=none") == true,
            "no frame, no size and no fold have been reported")
    }

    func testARefusalForPostureWithNoPoseLeftSaysNone() {
        let model = makeOperatingModel()
        camera = nil
        model.raise(.refused(.posture))
        XCTAssertTrue(
            lines("posture ").first?.hasPrefix(
                "posture source=refused right_y=none view_y=none top_y=none sideways=none face_down=none"
                    + " upside_down=none ") == true)
    }

    // MARK: The volume keys

    /// On a server that asks for timing telemetry, in the scheme where the upper key moves the arm.
    private func makeLinkedModel(_ transport: KeepingTransport, record: SessionRecord) -> AppModel {
        var events = 0
        let timing = ExperimentTiming(
            clientClockID: "phone-clock", now: { 7_000_000_000 },
            makeID: {
                events += 1
                return "event-\(events)"
            })
        let model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: NoSpeech(),
            pose: { [unowned self] in camera }, liveLink: true,
            makeTransport: { _ in transport }, makeObserverTransport: { _ in SilentTransport() },
            nowMs: { [unowned self] in Int((time * 1000).rounded()) }, inputClock: { [unowned self] in time },
            assistOn: true, lockChoice: .off, sessionRecord: record, experimentTiming: timing)
        model.interfaceOrientation = { .landscapeLeft }
        model.controlMode = .screenTurns
        model.session.state.serverAddress = "100.64.0.1:8765"
        model.connect()
        transport.server("welcome", ["telemetry_version": 1, "server_clock_id": "s", "connection_id": "c"])
        transport.server("state", ["estop": false, "ik": "ok", "gripper": "open"])
        return model
    }

    func testAVolumeKeyRecordsHowLongAndHowItEnded() {
        let model = makeOperatingModel()
        model.keyEvent(.lower, down: true)
        time += 0.013
        model.keyEvent(.lower, down: false)
        time += 1
        model.keyEvent(.upper, down: true)
        time += 0.219
        model.keyEvent(.upper, down: false, cancelled: true)
        model.keyEvent(.upper, down: false)
        XCTAssertEqual(
            lines("key "),
            [
                "key lower down",
                "key lower up held_ms=13 end=released",
                "key upper down",
                "key upper up held_ms=219 end=cancelled",
                "key upper up held_ms=none end=released",
            ])
    }

    func testEachKeyIsTimedOnItsOwn() {
        let model = makeOperatingModel()
        model.keyEvent(.upper, down: true)
        time += 0.5
        model.keyEvent(.lower, down: true)
        time += 0.25
        model.keyEvent(.upper, down: false)
        time += 0.25
        model.keyEvent(.lower, down: false)
        XCTAssertEqual(
            lines("key ").filter { $0.contains(" up ") },
            ["key upper up held_ms=750 end=released", "key lower up held_ms=500 end=released"])
    }

    func testACancelledKeyStillEndsTheHoldAsAReleaseDoes() {
        for cancelled in [false, true] {
            let transport = KeepingTransport()
            let model = makeLinkedModel(transport, record: record)
            time += 0.1
            model.keyEvent(.upper, down: true)
            XCTAssertTrue(model.session.state.armMoving)
            XCTAssertEqual(transport.types.last { $0.hasPrefix("pose_") }, "pose_start")
            time += 0.5
            model.keyEvent(.upper, down: false, cancelled: cancelled)
            XCTAssertFalse(model.session.state.armMoving)
            XCTAssertEqual(transport.types.last { $0.hasPrefix("pose_") }, "pose_stop")
            let edges = transport.events("key_edge").compactMap { $0["details"] as? NSDictionary }
            XCTAssertEqual(
                edges, [["key": "upper", "down": true], ["key": "upper", "down": false]],
                "the server is told what it was told before")
            model.link.closeQuietly()
        }
        XCTAssertEqual(lines("key upper up ").map { $0.hasSuffix("end=cancelled") }, [false, true])
    }

    func testTheCaptureEventsPhases() throws {
        guard #available(iOS 17.2, *) else { throw XCTSkip("the system has no capture events before iOS 17.2") }
        XCTAssertTrue(VolumeKeyEdge.of(.began) == (down: true, cancelled: false))
        XCTAssertTrue(VolumeKeyEdge.of(.ended) == (down: false, cancelled: false))
        XCTAssertTrue(VolumeKeyEdge.of(.cancelled) == (down: false, cancelled: true))
    }

    func testTheHingesWords() {
        XCTAssertEqual(HingeReading.unknown.words, "hinge=unknown hinge_deg=none", "no report has come")
        XCTAssertEqual(HingeReading.absent.words, "hinge=none hinge_deg=none")
        XCTAssertEqual(
            HingeReading.state("partially_open", degrees: 93.44).words, "hinge=partially_open hinge_deg=93.4")
        XCTAssertEqual(HingeReading.state("closed", degrees: -0.01).words, "hinge=closed hinge_deg=0.0")
    }

    func testTheHingesStatusNames() throws {
        #if compiler(>=6.4)
        guard #available(iOS 27.1, *) else { throw XCTSkip("the system has no hinge report before iOS 27.1") }
        XCTAssertEqual(HingeReader.name(.closed), "closed")
        XCTAssertEqual(HingeReader.name(.partiallyOpen), "partially_open")
        XCTAssertEqual(HingeReader.name(.fullyOpen), "fully_open")
        XCTAssertEqual(HingeReader.name(.unknown), "unknown")
        #else
        throw XCTSkip("the SDK has no hinge report")
        #endif
    }
}
