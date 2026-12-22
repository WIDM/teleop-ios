import TeleopCore
import UIKit
import XCTest
@testable import Teleop

/// The lines the phone's record keeps about the phone itself: how it is folded and what its screen is. They are
/// written to the file only.
final class PhoneStateRecordTests: XCTestCase {
    private var folder: URL!
    private var record: SessionRecord!
    private var time: TimeInterval = 100

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhoneStateRecordTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        record = SessionRecord(url: logURL)
        time = 100
    }

    override func tearDown() {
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
