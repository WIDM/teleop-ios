import simd

/// The robot's numbers for the grasp hints, the profile's `assist.grasp` section. Each hint has its own switch.
public struct GraspHintRules: Equatable, Sendable {
    /// At the first close of an attempt, a pinch point beside the target says which way and how far it is off.
    public var offTarget: Bool
    /// A close on the target that ended with neither contact nor empty jaws says to hold until contact.
    public var noContact: Bool
    /// Lifting after a close says whether the target came along, and later whether it fell out.
    public var liftCheck: Bool
    /// Farther than this across the table from the target, metres, a close is not taken as aimed at it.
    public var nearM: Double
    /// How far the pinch point rises after a close before the lift is judged, metres.
    public var liftRiseM: Double
    /// The share of the pinch point's rise the target must rise too to count as held.
    public var followShare: Double

    public init(
        offTarget: Bool, noContact: Bool, liftCheck: Bool, nearM: Double, liftRiseM: Double, followShare: Double
    ) {
        self.offTarget = offTarget
        self.noContact = noContact
        self.liftCheck = liftCheck
        self.nearM = nearM
        self.liftRiseM = liftRiseM
        self.followShare = followShare
    }

    /// The numbers the rule can trust: finite, the distances above zero, the share above zero and at most one.
    public var isUsable: Bool {
        nearM.isFinite && nearM > 0 && liftRiseM.isFinite && liftRiseM > 0 && followShare.isFinite
            && followShare > 0 && followShare <= 1
    }
}

/// Which way and how far the pinch point must go to reach the target, in whole centimetres across the table, the
/// larger first. A direction is told when it rounds to at least 1 cm.
public struct GraspAim: Equatable, Sendable {
    public var first: OperatorDirection
    public var firstCm: Int
    public var second: OperatorDirection?
    public var secondCm: Int?

    public init(first: OperatorDirection, firstCm: Int, second: OperatorDirection? = nil, secondCm: Int? = nil) {
        self.first = first
        self.firstCm = firstCm
        self.second = second
        self.secondCm = secondCm
    }

    /// From the pinch point to the target across the table, operator frame (right, forward), metres. Nil when neither
    /// direction rounds to 1 cm.
    public static func from(_ gap: SIMD2<Double>) -> GraspAim? {
        let across: (OperatorDirection, Double) = (gap.x >= 0 ? .right : .left, abs(gap.x))
        let along: (OperatorDirection, Double) = (gap.y >= 0 ? .forward : .back, abs(gap.y))
        // On a tie the left-right way is said first.
        let told = [across, along]
            .map { (direction: $0.0, cm: Int(($0.1 * 100).rounded()), size: $0.1) }
            .filter { $0.cm >= 1 }
        let ordered = told.count == 2 && told[1].size > told[0].size ? [told[1], told[0]] : told
        guard let first = ordered.first else { return nil }
        let second = ordered.count > 1 ? ordered[1] : nil
        return GraspAim(first: first.direction, firstCm: first.cm, second: second?.direction, secondCm: second?.cm)
    }
}

/// What the grasp hints tell the operator.
public enum GraspHint: Equatable, Sendable {
    /// The first close of an attempt began with the pinch point beside the target: which way to move.
    case offTarget(GraspAim)
    /// A close on the target ended with no contact reported and the jaws not shut: hold until the contact cue.
    case noContactYet
    /// The pinch point rose and the target came along.
    case held
    /// The pinch point rose and the target stayed.
    case notLifted
    /// After "held", the target left the closed jaws.
    case dropped
}

/// How a released close ended, as `FeedbackMonitor` judges it: contact reported (the GRIP cue), the jaws shut on
/// nothing (the empty cue), or neither.
public enum CloseOutcome: Equatable, Sendable {
    case contact
    case empty
    case unconfirmed
}

/// When the grasp hints play. Pure: it is told the gripper presses and releases, how each close ended, and what the
/// guide shows, and answers with the hint to play, if any.
///
/// An attempt is the closes from a close press with none running until the next open press, a scene reset or a new
/// connection.
/// - Off target: at an attempt's first close, the target reported, the pinch point not approximate, and the pinch
///   point across the table more than half the target's size from the target's centre but within `nearM`.
/// - No contact yet: once per attempt whose first close began within half the target's size, when one of its closes
///   ends `unconfirmed`.
/// - Held or not lifted: after each close is released, until the next gripper press, at the first look where the
///   pinch point is `liftRiseM` above where it was at the release: held when the target rose `followShare` of the
///   pinch point's rise, else not lifted. Only with the target reported, the pinch point not approximate and the jaws
///   not seen open. After held, no other verdict in the attempt.
/// - Dropped: once after held, while the jaws are not seen open, when the target is more than its size from the pinch
///   point.
public struct GraspHints: Equatable, Sendable {
    /// Room for rounding when a distance, a rise or a share is compared with its threshold, metres: the guide's
    /// positions pass through single precision, good to a few hundredths of a micrometre at arm's length.
    static let slack = 1e-7

    /// What the guide shows at one moment, in the operator's frame (right, forward, up), metres.
    public struct Look: Equatable, Sendable {
        public var pinch: SIMD3<Double>
        /// Nil when the server reports no target.
        public var target: SIMD3<Double>?
        /// The pinch point is an estimate that may be off by more than half the grasp tolerance.
        public var approximate: Bool
        /// From the server's jaws label or reading; nil when unknown.
        public var jawsOpen: Bool?

        public init(pinch: SIMD3<Double>, target: SIMD3<Double>?, approximate: Bool, jawsOpen: Bool?) {
            self.pinch = pinch
            self.target = target
            self.approximate = approximate
            self.jawsOpen = jawsOpen
        }
    }

    private struct Attempt: Equatable, Sendable {
        /// The first close began with the pinch point within half the target's size.
        var onTarget: Bool
        var toldNoContact = false
        var toldHeld = false
    }

    /// Heights, metres, of the pinch point and the target at a close's release.
    private struct LiftBase: Equatable, Sendable {
        var pinch: Double
        var target: Double
    }

    public let rules: GraspHintRules
    /// The target's size across, metres (`RobotProfile.targetSize`).
    public let targetSize: Double
    private var attempt: Attempt?
    /// A close press went on the wire and its release has not come yet.
    private var closeHeld = false
    /// Where the pinch point and the target were at the last close's release, heights in metres.
    private var liftBase: LiftBase?
    /// "Held" was told and nothing has opened since.
    private var watchingDrop = false

    public init(rules: GraspHintRules, targetSize: Double) {
        self.rules = rules
        self.targetSize = targetSize
    }

    private static func usable(_ look: Look) -> SIMD3<Double>? {
        look.approximate ? nil : look.target
    }

    /// A close went on the wire. The hint to play now, if any.
    public mutating func closePressed(_ look: Look) -> GraspHint? {
        liftBase = nil
        closeHeld = true
        guard attempt == nil else { return nil }
        guard let target = Self.usable(look) else {
            attempt = Attempt(onTarget: false)
            return nil
        }
        let gap = SIMD2(target.x - look.pinch.x, target.y - look.pinch.y)
        let across = simd_length(gap)
        let beside = across > targetSize / 2 + Self.slack
        attempt = Attempt(onTarget: !beside)
        guard rules.offTarget, beside, across <= rules.nearM + Self.slack, let aim = GraspAim.from(gap) else {
            return nil
        }
        return .offTarget(aim)
    }

    /// The close key was let go: the lift is measured from here.
    public mutating func closeReleased(_ look: Look) {
        // A release with no close of its own (one refused, or a second release) changes nothing.
        guard closeHeld else { return }
        closeHeld = false
        guard let current = attempt, !current.toldHeld, let target = Self.usable(look) else {
            liftBase = nil
            return
        }
        liftBase = LiftBase(pinch: look.pinch.z, target: target.z)
    }

    /// How a released close ended. The hint to play now, if any.
    public mutating func closeEnded(_ outcome: CloseOutcome) -> GraspHint? {
        guard rules.noContact, outcome == .unconfirmed, var current = attempt, current.onTarget, !current.toldNoContact
        else { return nil }
        current.toldNoContact = true
        attempt = current
        return .noContactYet
    }

    /// The close key was let go before its start went on the wire: the jaws never closed.
    public mutating func closeCancelled() { closeHeld = false }

    /// An open went on the wire: the attempt is over.
    public mutating func openPressed() {
        attempt = nil
        closeHeld = false
        liftBase = nil
        watchingDrop = false
    }

    /// The scene was reset, or a new connection was welcomed.
    public mutating func reset() { openPressed() }

    /// One look at the guide. The hint to play now, if any.
    public mutating func observe(_ look: Look) -> GraspHint? {
        if look.jawsOpen == true {
            liftBase = nil
            watchingDrop = false
            return nil
        }
        guard let target = Self.usable(look) else { return nil }
        if watchingDrop, simd_distance(look.pinch, target) > targetSize + Self.slack {
            watchingDrop = false
            return rules.liftCheck ? .dropped : nil
        }
        guard let base = liftBase else { return nil }
        let pinchRise = look.pinch.z - base.pinch
        guard pinchRise >= rules.liftRiseM - Self.slack else { return nil }
        liftBase = nil
        let held = (target.z - base.target) >= rules.followShare * pinchRise - Self.slack
        if held {
            attempt?.toldHeld = true
            watchingDrop = true
        }
        guard rules.liftCheck else { return nil }
        return held ? .held : .notLifted
    }
}
