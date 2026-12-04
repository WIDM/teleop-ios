import simd

/// One spoken move of the arm: the command it streams and when it ends. Nobody holds it: it ends on the measured arm
/// (`arrived`), on the feedback monitor's word that the arm has stopped following or is held at an edge (`blocked`,
/// told from outside), at its time limit, or when the arm's position has not been measured for a while
/// (`unmeasured`). Pure: time is passed in, in milliseconds, and so is the newest reading the link holds.
public struct SpokenStep: Equatable, Sendable {
    public enum Verdict: String, Equatable, Sendable {
        /// A fresh reading shows travel of at least the distance less `voice.arrive_tolerance_m`.
        case arrived
        /// The feedback monitor said the arm stopped following, or that it is held at an edge of the work area.
        case blocked
        /// Now is past the start plus the distance over the speed, times `voice.time_factor`.
        case timeLimit = "time_limit"
        /// The command has been at its end for `voice.unmeasured_wait_s` and no reading has counted in that time.
        case unmeasured
    }

    /// The newest arm state the link holds, as the move sees it. A state carries no time of measurement and no
    /// sequence number, so it is dated by when it arrived at the phone; the same state seen on many ticks has the same
    /// arrival and is one reading.
    public struct Reading: Equatable, Sendable {
        /// When the state arrived, on the clock the move is judged by.
        public let arrivedAtMs: Int
        /// The steered point (tool point or gripper link) in the robot base frame, metres; nil when the state does not
        /// report it, which makes it no reading.
        public let point: SIMD3<Double>?

        public init(arrivedAtMs: Int, point: SIMD3<Double>?) {
            self.arrivedAtMs = arrivedAtMs
            self.point = point
        }
    }

    public let direction: OperatorDirection
    /// How far the move goes, metres, as resolved from the phrase (`VoiceCommand.resolved`).
    public let distanceM: Double
    /// How fast the command grows, metres a second: the profile's fine speed.
    public let speedMps: Double
    /// Which way the direction goes in the base frame (travel) and in the link's frame (the offsets sent).
    public let frames: Frames
    public let voice: VoiceProfile
    /// A reading older than this says nothing about now, milliseconds (the link's blocked-rule freshness).
    public let freshMs: Int

    /// When the first start of the move went on the wire (in practice, when the session accepted the hold); nil
    /// before.
    public private(set) var startMs: Int?
    /// Where the steered point was in the newest state when the move started, base frame; nil when there was no such
    /// state (practice, a server that reports no position). Without it no reading can count.
    public private(set) var origin: SIMD3<Double>?
    /// False on the coordinated-height path, which ends the hold itself without a fresh reading: `unmeasured` does not
    /// apply there.
    public private(set) var judgesUnmeasured = true
    /// How many readings have counted.
    public private(set) var readings = 0
    /// The travel the newest counted reading showed, metres along the direction; nil before the first.
    public private(set) var measuredM: Double?
    /// When the newest counted reading arrived.
    public private(set) var lastReadingAtMs: Int?
    public private(set) var verdict: Verdict?
    private var blockedTold = false

    public init(
        direction: OperatorDirection, distanceM: Double, speedMps: Double, frames: Frames, voice: VoiceProfile,
        freshMs: Int
    ) {
        self.direction = direction
        self.distanceM = distanceM
        self.speedMps = speedMps
        self.frames = frames
        self.voice = voice
        self.freshMs = freshMs
    }

    /// The first start went on the wire at `nowMs` (in practice: the session accepted the hold), with the steered
    /// point where `origin` says. Later calls change nothing: neither the start nor the origin moves for the rest of
    /// the move.
    public mutating func started(atMs nowMs: Int, origin: SIMD3<Double>?, coordinatedHeight: Bool) {
        guard startMs == nil else { return }
        startMs = nowMs
        self.origin = origin
        judgesUnmeasured = !coordinatedHeight
    }

    /// When the command reaches the distance; nil before the start.
    public var rampEndMs: Int? { startMs.map { $0 + Self.ms(distanceM / speedMps) } }
    /// When the move runs out of time; nil before the start.
    public var deadlineMs: Int? { startMs.map { $0 + Self.ms(distanceM / speedMps * voice.timeFactor) } }

    /// How far the command has gone along the direction at `nowMs`, metres: zero before the start, the distance
    /// exactly from the ramp's end on, never more.
    public func commandedM(atMs nowMs: Int) -> Double {
        guard let startMs, let rampEndMs else { return 0 }
        if nowMs >= rampEndMs { return distanceM }
        return min(distanceM, speedMps * Double(max(0, nowMs - startMs)) / 1000)
    }

    /// The offset to send at `nowMs`, in the link's frame, as a pad button of the same direction sends it.
    public func offset(atMs nowMs: Int) -> SIMD3<Double> {
        frames.linkVector(direction) * commandedM(atMs: nowMs)
    }

    /// The feedback monitor said the arm stopped following or is held at an edge: the move ends `blocked` at the next
    /// judgement, unless a fresh reading shows it arrived.
    public mutating func blocked() {
        blockedTold = true
    }

    /// Counts the newest reading if it is a new one, then gives the first verdict that applies, or nil while the move
    /// goes on. Once given, the verdict stays.
    @discardableResult
    public mutating func judge(atMs nowMs: Int, newest: Reading?) -> Verdict? {
        if let verdict { return verdict }
        count(newest, atMs: nowMs)
        verdict = firstVerdict(atMs: nowMs)
        return verdict
    }

    private mutating func count(_ reading: Reading?, atMs nowMs: Int) {
        guard let reading, let point = reading.point, let origin, let startMs else { return }
        guard reading.arrivedAtMs > startMs, reading.arrivedAtMs > (lastReadingAtMs ?? Int.min) else { return }
        guard nowMs - reading.arrivedAtMs <= freshMs else { return }
        readings += 1
        lastReadingAtMs = reading.arrivedAtMs
        measuredM = simd_dot(point - origin, frames.baseVector(direction))
    }

    private func firstVerdict(atMs nowMs: Int) -> Verdict? {
        if let measuredM, let last = lastReadingAtMs, nowMs - last <= freshMs,
            measuredM >= distanceM - voice.arriveToleranceM - Self.slackM
        {
            return .arrived
        }
        if blockedTold { return .blocked }
        guard let rampEndMs, let deadlineMs else { return nil }
        if nowMs > deadlineMs { return .timeLimit }
        let waitMs = Self.ms(voice.unmeasuredWaitS)
        if judgesUnmeasured, nowMs - rampEndMs >= waitMs, lastReadingAtMs.map({ nowMs - $0 >= waitMs }) ?? true {
            return .unmeasured
        }
        return nil
    }

    /// Travel exactly at the tolerance projects a few attometres short in floating point (0.108 - 0.1 < 0.008).
    private static let slackM = 1e-9

    private static func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
}

extension OperatorDirection {
    /// The operator's direction a spoken direction names.
    public init(_ spoken: VoiceDirection) {
        switch spoken {
        case .forward: self = .forward
        case .back: self = .back
        case .left: self = .left
        case .right: self = .right
        case .up: self = .up
        case .down: self = .down
        }
    }
}
