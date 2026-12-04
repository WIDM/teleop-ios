/// One spoken jaw hold, 夾緊 or 張開, and when it ends. Nobody holds it: a close ends on the feedback monitor's contact
/// event, when distinct jaw readings have stayed still after the jaws moved, or at `voice.close_limit_s`; an open
/// ends on the monitor's fully-open event or at `voice.open_limit_s`, never on stillness. A close does not end on a
/// reading passing `robot.gripper.empty_at`: contact can come below it. Pure: time and readings are passed in, in
/// milliseconds; the events are told from outside.
public struct SpokenJaw: Equatable, Sendable {
    public enum Ending: String, Equatable, Sendable {
        /// The monitor's contact event, during a close.
        case contact
        /// Jaw readings within `voice.jaw_still` of one another for `voice.jaw_still_s`, after the jaws moved, during
        /// a close.
        case still
        /// The monitor's fully-open event (a reading at or above `robot.gripper.fully_open_at`), during an open.
        case fullyOpen = "fully_open"
        /// The close or open limit.
        case timeLimit = "time_limit"
    }

    /// The newest jaw reading the link holds, in `robot.gripper.unit`, dated by when its state arrived. The same state
    /// seen on many ticks is one reading.
    public struct Reading: Equatable, Sendable {
        public let arrivedAtMs: Int
        public let value: Double

        public init(arrivedAtMs: Int, value: Double) {
            self.arrivedAtMs = arrivedAtMs
            self.value = value
        }
    }

    public let jaws: VoiceJaws
    public let startMs: Int
    public let voice: VoiceProfile
    public private(set) var ending: Ending?
    /// How many distinct readings have arrived after the start (a close only: an open does not read the jaws).
    public private(set) var readings = 0
    /// The reading the jaws are judged to have moved from: the one at the start when given, else the first after it.
    private var baseline: Double?
    private var moved = false
    /// The distinct readings since the jaws moved, back to the oldest that is still within `jaw_still` of all later
    /// ones.
    private var stillRun: [Reading] = []
    private var lastArrivedAtMs: Int?
    private var contactTold = false
    private var fullyOpenTold = false

    /// - Parameter startReading: the jaw reading when the hold started, if the link had one.
    public init(jaws: VoiceJaws, startMs: Int, voice: VoiceProfile, startReading: Double?) {
        self.jaws = jaws
        self.startMs = startMs
        self.voice = voice
        baseline = startReading
    }

    /// The monitor's contact event. It ends a close; an open ignores it.
    public mutating func contact() { contactTold = true }

    /// The monitor's fully-open event. It ends an open; a close ignores it.
    public mutating func fullyOpen() { fullyOpenTold = true }

    /// Counts the newest reading if it is a new one that arrived after the start, then gives the first ending that
    /// applies (for a close: contact, then stillness, then the limit; for an open: fully open, then the limit), or nil
    /// while the hold goes on. Once given, the ending stays.
    @discardableResult
    public mutating func judge(atMs nowMs: Int, newest: Reading?) -> Ending? {
        if let ending { return ending }
        switch jaws {
        case .close:
            count(newest)
            if contactTold {
                ending = .contact
            } else if let first = stillRun.first, let last = stillRun.last,
                last.arrivedAtMs - first.arrivedAtMs >= Self.ms(voice.jawStillS)
            {
                ending = .still
            } else if nowMs - startMs >= Self.ms(voice.closeLimitS) {
                ending = .timeLimit
            }
        case .open:
            if fullyOpenTold {
                ending = .fullyOpen
            } else if nowMs - startMs >= Self.ms(voice.openLimitS) {
                ending = .timeLimit
            }
        }
        return ending
    }

    private mutating func count(_ reading: Reading?) {
        guard let reading, reading.arrivedAtMs > startMs, reading.arrivedAtMs > (lastArrivedAtMs ?? Int.min) else {
            return
        }
        lastArrivedAtMs = reading.arrivedAtMs
        readings += 1
        guard let baseline else {
            baseline = reading.value
            return
        }
        if !moved {
            guard abs(reading.value - baseline) > voice.jawStill else { return }
            moved = true
        }
        stillRun.append(reading)
        while let low = stillRun.map(\.value).min(), let high = stillRun.map(\.value).max(),
            high - low > voice.jawStill
        {
            stillRun.removeFirst()
        }
    }

    private static func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
}
