/// Why a spoken command cannot become a move by its words and the arm's numbers alone. The checks of the app's state
/// (engaged, link, near the target) come on top of these.
public enum VoiceRefusal: String, Equatable, Sendable {
    /// The profile has no `voice` section: this arm takes no spoken commands.
    case notAvailable = "not_available"
    /// "A little more" with no spoken move to repeat.
    case sayDirectionFirst = "say_direction_first"
    /// The amount resolves to zero or less: the type lets such an amount be built, though no phrase says one.
    case noDistance = "no_distance"
    /// The amount resolves to more than `voice.max_step_m`.
    case longerThanLargestStep = "longer_than_largest_step"
}

/// What a spoken command asks of this arm: a move of so many metres along a direction, the jaws, or a refusal.
public enum VoiceResolution: Equatable, Sendable {
    case move(VoiceDirection, metres: Double)
    case gripper(VoiceJaws)
    case refused(VoiceRefusal)
}

extension VoiceCommand {
    /// The command in metres on the arm `voice` describes. `remembered` is the direction of the last accepted spoken
    /// move, which "a little more" repeats with `voice.againM`; nil when it has been forgotten or there was none.
    public func resolved(voice: VoiceProfile?, remembered: VoiceDirection?) -> VoiceResolution {
        guard let voice else { return .refused(.notAvailable) }
        let direction: VoiceDirection
        let metres: Double
        switch self {
        case .gripper(let jaws): return .gripper(jaws)
        case .move(let to, let amount):
            direction = to
            metres = voice.metres(for: amount)
        case .again:
            guard let remembered else { return .refused(.sayDirectionFirst) }
            direction = remembered
            metres = voice.againM
        }
        guard metres > 0 else { return .refused(.noDistance) }
        guard metres <= voice.maxStepM else { return .refused(.longerThanLargestStep) }
        return .move(direction, metres: metres)
    }
}
