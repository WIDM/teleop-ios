import Foundation
import UIKit

/// A small record kept on the phone: one line per event, in `Documents/session.log` in the app's container, appended
/// across launches. Each line starts with the wall-clock time to the millisecond and the seconds since the record
/// started in this process. Nothing the app decides, sends, shows or plays reads it. The one reader is Settings' Share
/// log: when the tester presses it, the record first gets the line `share log`, then `session.1.log` and `session.log`
/// are joined, oldest first, into one copy in a folder of its own in the temporary folder, and that copy goes to the
/// system share sheet. The copy is removed at the next share and when the app next starts.
///
/// The file rotates around `limit`: when a launch finds it at the limit, or a batch would take it past, it is
/// renamed `session.1.log`, replacing an older one. A single large batch may exceed the limit.
///
/// Nothing private is written: a server's address (a ws:// or wss:// address, an IPv4 address, an IPv6 address in
/// brackets, or a host with a port) is written as `<server>`.
///
/// Any thread may add a line, at the cost of one append under a lock. A background queue writes what has gathered a
/// fifth of a second after the first line of a batch, and at once when the app leaves the active state, so the main
/// thread never waits for the file while the operator can still press anything. The copy for sharing is made on the
/// same queue, so no line and no rename comes between the last write and the join. While the tester can still press
/// anything the main thread does not wait for it either; only the flush on leaving the active state waits for a copy
/// being made, and by then nothing can be pressed.
final class SessionRecord: @unchecked Sendable {
    static let shared = SessionRecord(url: defaultURL())

    /// Two megabytes.
    static let defaultLimit = 2 * 1024 * 1024

    /// `Documents/session.log`. Nil in the host process of the unit tests, so they never write into the app's own
    /// record (tests give a record a file of their own), and nil if the system names no documents folder.
    static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        guard AppModel.opensSavedServerAtLaunch(environment: environment) else { return nil }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("session.log")
    }

    /// Copies made for sharing: a folder of their own in the system's temporary folder, never beside the record.
    static let defaultShareFolder = FileManager.default.temporaryDirectory.appendingPathComponent("shared-log")

    /// The file the lines are appended to; nil keeps no file.
    let url: URL?
    /// Where the copies made for sharing go.
    let shareFolder: URL
    /// Where a full file is set aside: `session.1.log` beside `session.log`.
    let asideURL: URL?
    private let delay: TimeInterval
    private let limit: Int
    private let started = ProcessInfo.processInfo.systemUptime
    private let lock = NSLock()
    private var pending: [Line] = []
    private var writeScheduled = false
    private var launchNoted = false
    private var observers: [NSObjectProtocol] = []
    private let queue = DispatchQueue(label: "session.record.writer", qos: .utility)
    /// The open file and how many bytes it holds. Used on `queue` only.
    private var handle: FileHandle?
    private var size = 0
    /// Used on `queue` only.
    private let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    private struct Line {
        let date: Date
        let uptime: TimeInterval
        /// Builds the line's words; called on the writer's queue.
        let words: @Sendable () -> String
    }

    /// - Parameters:
    ///   - url: the file the lines are appended to; nil keeps no file.
    ///   - delay: how long after the first line of a batch the batch is written.
    ///   - limit: the size in bytes the file never grows past.
    ///   - shareFolder: where the copies made for sharing go.
    init(
        url: URL?, delay: TimeInterval = 0.2, limit: Int = SessionRecord.defaultLimit,
        shareFolder: URL = SessionRecord.defaultShareFolder
    ) {
        self.url = url
        self.shareFolder = shareFolder
        self.delay = delay
        self.limit = limit
        asideURL = url.map { url in
            let name = url.deletingPathExtension().lastPathComponent + ".1." + url.pathExtension
            return url.deletingLastPathComponent().appendingPathComponent(name)
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Adds one line, stamped now.
    func note(_ text: String) {
        noteLater { text }
    }

    /// Adds one line, stamped now, whose words are built later on the writer's queue: for lines on the path of a
    /// touch, so that the main thread only keeps the values.
    func noteLater(_ words: @escaping @Sendable () -> String) {
        guard url != nil else { return }
        let line = Line(date: Date(), uptime: ProcessInfo.processInfo.systemUptime, words: words)
        lock.lock()
        pending.append(line)
        let schedule = !writeScheduled
        writeScheduled = true
        lock.unlock()
        if schedule { queue.asyncAfter(deadline: .now() + delay) { [self] in writePending() } }
    }

    /// Writes every line added so far before returning.
    func flush() {
        queue.sync { writePending() }
    }

    /// Once per process: the launch line (version, build, device model, system version), then a line each time the
    /// app becomes active, will resign active or enters the background, and every line written before it goes.
    func launched() {
        guard url != nil else { return }
        lock.lock()
        let first = !launchNoted
        launchNoted = true
        lock.unlock()
        guard first else { return }
        queue.async { [shareFolder] in try? FileManager.default.removeItem(at: shareFolder) }
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let device = UIDevice.current
        note(
            "launch version=\(version) build=\(build) device=\(Self.deviceModel())"
                + " system=\(device.systemName) \(device.systemVersion)")
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) {
                [weak self] _ in self?.note("app became active")
            },
            // Leaving the active state ends every hold, so the main thread does not wait for the file here: the
            // lines go out at once on the writer's queue. Once in the background it waits.
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) {
                [weak self] _ in self?.left("app will resign active", waiting: false)
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) {
                [weak self] _ in self?.left("app entered the background", waiting: true)
            },
        ]
    }

    /// Adds `line` as the record's newest line and, on the writer's queue, writes every line added so far with it
    /// last, then joins `session.1.log` and `session.log`, oldest first, into a new file `name` in `shareFolder`,
    /// after removing every copy made before. Calls `done` on the main queue with the copy, or nil when the record
    /// keeps no file, the line could not be written or the copy could not be made. Returns at once: the calling
    /// thread never waits (a `flush()` that comes while the copy is being made, as on entering the background, does).
    func copyForSharing(line: String, name: String, done: @escaping (URL?) -> Void) {
        queue.async { [self] in
            let copy = makeCopy(line: line, name: name)
            DispatchQueue.main.async { done(copy) }
        }
    }

    /// Used on `queue` only.
    private func makeCopy(line: String, name: String) -> URL? {
        guard let url, let asideURL else { return nil }
        let last = Line(date: Date(), uptime: ProcessInfo.processInfo.systemUptime, words: { line })
        guard write(takePending(adding: last)) else { return nil }
        let manager = FileManager.default
        try? manager.removeItem(at: shareFolder)
        do {
            try manager.createDirectory(at: shareFolder, withIntermediateDirectories: true)
            var joined = Data()
            if manager.fileExists(atPath: asideURL.path) { joined.append(try Data(contentsOf: asideURL)) }
            joined.append(try Data(contentsOf: url))
            let copy = shareFolder.appendingPathComponent(name)
            try joined.write(to: copy, options: .atomic)
            return copy
        } catch {
            return nil
        }
    }

    /// teleop-log-<yyyy-MM-dd>-<version>.txt, the date in the phone's time zone.
    static func shareName(date: Date, version: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "teleop-log-" + formatter.string(from: date) + "-" + version + ".txt"
    }

    private func left(_ words: String, waiting: Bool) {
        note(words)
        if waiting {
            flush()
        } else {
            queue.async { [self] in writePending() }
        }
    }

    private func writePending() {
        write(takePending())
    }

    /// Takes every line added so far and lets the next line schedule a write again.
    private func takePending(adding last: Line? = nil) -> [Line] {
        lock.lock()
        if let last { pending.append(last) }
        let batch = pending
        pending = []
        writeScheduled = false
        lock.unlock()
        return batch
    }

    /// Writes `batch` to the file, setting the file aside first when the batch would take it past the limit. False
    /// when a line that should have gone to the file did not; true when it was written or the batch was empty.
    @discardableResult
    private func write(_ batch: [Line]) -> Bool {
        guard !batch.isEmpty, url != nil else { return true }
        var text = ""
        for line in batch {
            let words = Self.withoutAddresses(line.words())
            text += clock.string(from: line.date) + " +" + Self.seconds(line.uptime - started) + " " + words + "\n"
        }
        let data = Data(text.utf8)
        guard var file = openFile() else { return false }
        if size > 0, size + data.count > limit {
            guard let fresh = setAside() else { return false }
            file = fresh
        }
        do {
            try file.write(contentsOf: data)
            size += data.count
            return true
        } catch {
            return false
        }
    }

    /// Opens the file the first time this process writes, and sets it aside first when it is already at the limit.
    private func openFile() -> FileHandle? {
        if let handle { return handle }
        guard let url else { return nil }
        let existing = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if existing >= limit { return setAside() }
        return open(url)
    }

    /// Renames the file `session.1.log`, replacing an older one, and opens a new empty file in its place.
    private func setAside() -> FileHandle? {
        guard let url, let asideURL else { return nil }
        try? handle?.close()
        handle = nil
        size = 0
        try? FileManager.default.removeItem(at: asideURL)
        try? FileManager.default.moveItem(at: url, to: asideURL)
        return open(url)
    }

    private func open(_ url: URL) -> FileHandle? {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        guard let opened = try? FileHandle(forWritingTo: url) else { return nil }
        size = Int((try? opened.seekToEnd()) ?? 0)
        handle = opened
        return opened
    }

    private static let addressPatterns: [NSRegularExpression] = [
        // A full address with its scheme, path and all.
        #"(?i)\bwss?://[^\s"'<>]+"#,
        // An IPv6 address in brackets, with or without its port.
        #"\[[0-9A-Fa-f:.]*:[0-9A-Fa-f:.]*\](?::\d{1,5})?"#,
        // An IPv4 address, with or without its port.
        #"\b\d{1,3}(?:\.\d{1,3}){3}(?::\d{1,5})?\b"#,
        // A host name with a port. The name must hold a letter, so a time such as 14:38 stays.
        #"\b(?=[A-Za-z0-9.-]*[A-Za-z])[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?:\d{1,5}\b"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    /// The words with every server address written as `<server>`.
    static func withoutAddresses(_ words: String) -> String {
        var text = words
        for pattern in addressPatterns {
            text = pattern.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "<server>")
        }
        return text
    }

    /// The model identifier, such as iPhone17,1; in the iPhone simulator, the one it simulates.
    static func deviceModel() -> String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated + " (simulator)"
        }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    private static func seconds(_ value: TimeInterval) -> String { String(format: "%.3f", value) }
}
