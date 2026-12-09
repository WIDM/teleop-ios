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
}
