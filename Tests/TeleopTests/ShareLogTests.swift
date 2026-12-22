import TeleopCore
import XCTest
@testable import Teleop

/// Share log: a copy of the record, made for the share sheet, ends with the line that says it was shared, holds the
/// set-aside file before the current one, holds no server address, lives in a folder of its own and is replaced at
/// the next share or launch; and the button works only while the arm cannot move, a copy being made or shown never
/// outlives that, and a failed copy says so.
final class ShareLogTests: XCTestCase {
    private var folder: URL!
    private var shareFolder: URL!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory
        folder = root.appendingPathComponent("ShareLogTests-record-\(UUID().uuidString)")
        shareFolder = root.appendingPathComponent("ShareLogTests-share-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: shareFolder)
        super.tearDown()
    }

    private var logURL: URL { folder.appendingPathComponent("session.log") }

    private func makeRecord(
        delay: TimeInterval = 60, limit: Int = SessionRecord.defaultLimit
    ) -> SessionRecord {
        SessionRecord(url: logURL, delay: delay, limit: limit, shareFolder: shareFolder)
    }

    private func contents(_ url: URL?) -> String {
        url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    /// The words of each line, without the two times in front.
    private func words(_ text: String) -> [String] {
        text.split(separator: "\n").map { $0.split(separator: " ", maxSplits: 3).last.map(String.init) ?? "" }
    }

    /// Makes a copy and waits for `done`; the copy, and whether `done` came on the main thread.
    private func share(
        _ record: SessionRecord, name: String = "copy.txt", file: StaticString = #filePath, line: UInt = #line
    ) -> (copy: URL?, onMain: Bool) {
        let finished = expectation(description: "done")
        var result: (copy: URL?, onMain: Bool) = (nil, false)
        var calls = 0
        record.copyForSharing(line: "share log", name: name) { copy in
            calls += 1
            result = (copy, Thread.isMainThread)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(calls, 1, file: file, line: line)
        return result
    }

    private func long(_ word: String) -> String { word + " " + String(repeating: "x", count: 30) }

    // MARK: The copy

    func testTheCopyEndsWithTheShareLineAfterTheLastLine() throws {
        let record = makeRecord()
        record.note("tapped share")
        let made = share(record)
        let copy = try XCTUnwrap(made.copy)
        XCTAssertTrue(made.onMain, "done comes on the main queue")
        XCTAssertEqual(words(contents(copy)), ["tapped share", "share log"])
        XCTAssertEqual(words(contents(logURL)), ["tapped share", "share log"], "the line is in the record, too")
    }

    func testTheCopyJoinsTheSetAsideFileFirst() throws {
        // Each of these lines is about 66 bytes with its two times.
        let record = makeRecord(limit: 150)
        record.note(long("one"))
        record.flush()
        record.note(long("two"))
        record.flush()
        record.note(long("three"))
        record.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("session.1.log").path))
        let copy = try XCTUnwrap(share(record).copy)
        XCTAssertEqual(words(contents(copy)), [long("one"), long("two"), long("three"), "share log"])
    }

    func testAShareLineThatCrossesTheLimitStillEndsTheCopy() throws {
        let record = makeRecord(limit: 150)
        record.note(long("one"))
        record.flush()
        record.note(long("two"))
        record.flush()
        record.note(long("three"))
        let copy = try XCTUnwrap(share(record).copy)
        XCTAssertEqual(words(contents(copy)), [long("one"), long("two"), long("three"), "share log"])
        XCTAssertEqual(
            words(contents(folder.appendingPathComponent("session.1.log"))), [long("one"), long("two")],
            "the batch crossed the limit, so the full file was set aside first")
    }

    func testTheCopyHoldsNoServerAddress() throws {
        let record = makeRecord()
        record.note("link: connecting ws://192.168.1.20:8765")
        record.note("saved server 10.0.0.5:8765")
        record.note("saved server [fd7a:115c::5]:8765")
        let text = contents(try XCTUnwrap(share(record).copy))
        for address in ["192.168", "10.0.0.5", "fd7a", "8765", "ws://"] {
            XCTAssertFalse(text.contains(address), "\(address) was copied: \(text)")
        }
        XCTAssertTrue(text.contains("<server>"))
    }

    func testTheCopyIsInTheShareFolderNotBesideTheRecord() throws {
        let record = makeRecord()
        record.note("something")
        let copy = try XCTUnwrap(share(record, name: "teleop-log.txt").copy)
        XCTAssertEqual(copy.deletingLastPathComponent().standardizedFileURL, shareFolder.standardizedFileURL)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: shareFolder.path), ["teleop-log.txt"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["session.log"])
    }

    func testTheCopyIsNamedForTheDayAndTheVersion() {
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 9
        parts.hour = 12
        let noon = Calendar.current.date(from: parts)!
        XCTAssertEqual(
            SessionRecord.shareName(date: noon, version: "1.11.0"), "teleop-log-2026-12-09-1.11.0.txt")
    }

    func testASecondShareRemovesTheFirstCopy() throws {
        let record = makeRecord()
        record.note("first")
        _ = try XCTUnwrap(share(record, name: "first.txt").copy)
        record.note("second")
        _ = try XCTUnwrap(share(record, name: "second.txt").copy)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: shareFolder.path), ["second.txt"])
    }

    func testALaunchRemovesCopiesFromBefore() throws {
        try FileManager.default.createDirectory(at: shareFolder, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: shareFolder.appendingPathComponent("old.txt"))
        let record = makeRecord()
        record.launched()
        record.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: shareFolder.path))
    }

    func testWithoutAFileThereIsNoCopy() {
        let record = SessionRecord(url: nil, delay: 0, shareFolder: shareFolder)
        let made = share(record)
        XCTAssertNil(made.copy)
        XCTAssertTrue(made.onMain)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shareFolder.path))
    }

    // MARK: When it can be pressed

    private func display(_ name: String) throws -> OperatingDisplay {
        try XCTUnwrap(OperatingFixtures.all[name], name)
    }

    private final class QuietTransport: LinkTransport {
        var onText: ((String) -> Void)?
        var onClose: (() -> Void)?
        func open() {}
        func close() {}
        func send(_ text: String) {}

        func server(_ type: String, _ payload: [String: Any] = [:]) {
            let message: [String: Any] = ["v": 1, "type": type, "ts": 0, "seq": 0, "payload": payload]
            onText?(String(data: try! JSONSerialization.data(withJSONObject: message), encoding: .utf8)!)
        }
    }

    private var transport = QuietTransport()

    /// A model on Settings with a record of its own and a share folder of its own, never the shared ones.
    private func makeModel(live: Bool = true, url: URL? = nil, record: SessionRecord? = nil) -> AppModel {
        transport = QuietTransport()
        let made = record ?? SessionRecord(url: url ?? logURL, delay: 60, shareFolder: shareFolder)
        let model = AppModel(
            start: .s6, speech: NoSpeech(), liveLink: live,
            makeTransport: { [unowned self] _ in transport }, sessionRecord: made)
        model.session.state.serverAddress = "100.64.0.1:8765"
        return model
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(10)
        while !condition(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(condition(), what)
    }

    /// Presses Share log and waits for the copy to be shown.
    private func shareToTheSheet(_ model: AppModel) throws -> URL {
        model.shareLog()
        waitUntil("the copy is shown") { model.logShare != .copying }
        guard case .showing(let url) = model.logShare else {
            XCTFail("expected the sheet, got \(model.logShare)")
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }

    /// The jaws, a tap on the guide and a spoken move still work then.
    func testShareLogIsRefusedWhileThePhoneIsNotTracked() throws {
        for name in ["not_tracking_no_view", "not_tracking_too_fast", "not_tracking_starting"] {
            XCTAssertFalse(AppModel.mayShareLog(try display(name)), name)
        }
    }

    func testShareLogIsAllowedOnlyWhileTheArmCannotMove() throws {
        let allowed = ["practice_ready", "stopped", "not_connected", "link_lost"]
        let refused = ["connecting", "ready", "moving", "slow_link"]
        for name in allowed { XCTAssertTrue(AppModel.mayShareLog(try display(name)), name) }
        for name in refused { XCTAssertFalse(AppModel.mayShareLog(try display(name)), name) }
        for stopped in [true, false] {
            var base = try display("stopped")
            base.state = .simulatorStalled(stopped: stopped)
            XCTAssertEqual(AppModel.mayShareLog(base), stopped, "simulator stalled, stopped \(stopped)")
            base.state = .simulatorPaused(stopped: stopped)
            XCTAssertEqual(AppModel.mayShareLog(base), stopped, "simulator paused, stopped \(stopped)")
        }

        let model = makeModel()
        XCTAssertTrue(model.mayShareLog, "live and not connected")
        model.connect()
        XCTAssertFalse(model.mayShareLog, "connecting")
        transport.server("welcome")
        XCTAssertFalse(model.mayShareLog, "welcome")
        transport.server("state", ["estop": false, "gripper": "closed", "ee_pos": [0.02, -0.14, 0.16]])
        XCTAssertFalse(model.mayShareLog, "connected, with the arm's state")
        model.send(.stop)
        XCTAssertTrue(model.mayShareLog, "stopped")
        transport.onClose?()
        XCTAssertTrue(model.mayShareLog, "the link went")
        XCTAssertTrue(makeModel(live: false).mayShareLog, "practice")
    }

    func testTheShareSheetClosesWhenTheArmCanMoveOrSettingsIsLeft() throws {
        let model = makeModel()
        let url = try shareToTheSheet(model)
        XCTAssertEqual(model.logShareShown, url)

        model.connect()
        XCTAssertNil(model.logShareShown, "connecting hides it")
        XCTAssertEqual(model.logShare, .idle, "the model settles by itself, no presenter in a unit test")

        let model2 = makeModel()
        let second = try shareToTheSheet(model2)
        XCTAssertEqual(model2.logShareShown, second)
        model2.send(.settingsDone)
        XCTAssertNil(model2.logShareShown, "leaving Settings hides it")
        XCTAssertEqual(model2.logShare, .idle)
        model2.send(.openSettings)
        XCTAssertNil(model2.logShareShown, "coming back does not bring it up again")

        let model3 = makeModel()
        let third = try shareToTheSheet(model3)
        model3.logShareEnded(third.appendingPathComponent("other"))
        XCTAssertEqual(model3.logShare, .showing(third), "a call for another copy changes nothing")
        model3.logShareEnded(third)
        XCTAssertEqual(model3.logShare, .idle)
    }

    func testAFailedCopySaysSoAndShowsNoSheet() {
        let model = makeModel(record: SessionRecord(url: nil, shareFolder: shareFolder))
        model.shareLog()
        waitUntil("the failure shows") { model.shareLogFailed }
        XCTAssertEqual(model.logShare, .idle)
        XCTAssertNil(model.logShareShown)
        model.shareLog()
        XCTAssertFalse(model.shareLogFailed, "cleared by the next tap")
        waitUntil("it fails again") { model.shareLogFailed }
    }

    func testShareLogIsRefusedWhileNotAllowedOrCopying() {
        let record = SessionRecord(url: logURL, delay: 60, shareFolder: shareFolder)
        let model = makeModel(record: record)
        model.connect()
        model.shareLog()
        XCTAssertEqual(model.logShare, .idle, "connecting")
        transport.onClose?()
        XCTAssertTrue(model.mayShareLog)
        model.shareLog()
        XCTAssertEqual(model.logShare, .copying)
        model.shareLog()
        waitUntil("the copy comes") { model.logShare != .copying }
        record.flush()
        let lines = words(contents(logURL)).filter { $0 == "share log" }
        XCTAssertEqual(lines.count, 1, "one tap written, the press while copying and the one while connecting not")
    }

    func testThePresenterPresentsOnlyWhatTheModelShowsAndClosesTheRest() {
        let one = URL(fileURLWithPath: "/tmp/one.txt")
        let two = URL(fileURLWithPath: "/tmp/two.txt")
        typealias Presenter = LogSharePresenter
        XCTAssertEqual(Presenter.step(shown: one, open: nil), .present(one))
        XCTAssertEqual(Presenter.step(shown: nil, open: one), .dismiss)
        XCTAssertEqual(Presenter.step(shown: two, open: one), .dismiss)
        XCTAssertEqual(Presenter.step(shown: one, open: one), .nothing)
        XCTAssertEqual(Presenter.step(shown: nil, open: nil), .nothing)
        // While the sheet is moving UIKit ignores a request, so nothing is asked; the end of the move asks again.
        XCTAssertEqual(Presenter.step(shown: nil, open: one, moving: true), .nothing)
        XCTAssertEqual(Presenter.step(shown: one, open: nil, moving: true), .nothing)
        XCTAssertEqual(Presenter.step(shown: two, open: one, moving: true), .nothing)
        XCTAssertEqual(Presenter.step(shown: nil, open: one, moving: false), .dismiss, "after the move it closes")
    }
}
