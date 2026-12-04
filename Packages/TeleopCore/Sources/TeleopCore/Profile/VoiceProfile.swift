/// The numbers of spoken moves on one arm: how far the amount words go, how a spoken move is judged to have ended, and
/// how long spoken jaw holds may run. A file's `voice` section; `null` there means the arm takes no spoken moves.
/// Metres and seconds; the jaw's stillness is in the unit `robot.gripper.unit` names.
public struct VoiceProfile: Equatable, Sendable {
    /// What "a little" (一點) moves, metres.
    public var littleM: Double
    /// What "a little more" (再一點) moves, metres.
    public var againM: Double
    /// No spoken move is longer; a phrase that asks for more is refused. Metres.
    public var maxStepM: Double
    /// How far short of the distance a fresh reading may be and still count as arrived, metres. Less than the
    /// smallest distance a phrase can ask for.
    public var arriveToleranceM: Double
    /// The time limit of a spoken move, as a multiple of its distance over the fine speed.
    public var timeFactor: Double
    /// With no reading counted, how long the command waits at its end before the move ends, seconds.
    public var unmeasuredWaitS: Double
    /// A move phrase needs the pinch point this close to the reported target, across the table, metres.
    public var nearTargetM: Double
    /// A spoken close ends by then, seconds.
    public var closeLimitS: Double
    /// A spoken open ends by then, seconds.
    public var openLimitS: Double
    /// Jaw readings within this of one another, in the jaw's unit, for `jawStillS` seconds: the jaws have stopped
    /// closing.
    public var jawStill: Double
    public var jawStillS: Double

    public init(
        littleM: Double, againM: Double, maxStepM: Double, arriveToleranceM: Double, timeFactor: Double,
        unmeasuredWaitS: Double, nearTargetM: Double, closeLimitS: Double, openLimitS: Double, jawStill: Double,
        jawStillS: Double
    ) {
        self.littleM = littleM
        self.againM = againM
        self.maxStepM = maxStepM
        self.arriveToleranceM = arriveToleranceM
        self.timeFactor = timeFactor
        self.unmeasuredWaitS = unmeasuredWaitS
        self.nearTargetM = nearTargetM
        self.closeLimitS = closeLimitS
        self.openLimitS = openLimitS
        self.jawStill = jawStill
        self.jawStillS = jawStillS
    }

    /// The distance an amount word stands for on this arm, metres: "a little" is `littleM`, n centimetres is n cm.
    public func metres(for amount: VoiceAmount) -> Double {
        switch amount {
        case .little: return littleM
        case .centimetres(let n): return Double(n) / 100
        }
    }
}
