import TeleopCore

/// A spoken move the door accepted (`OperatingController.spoken`), until its stop has gone out or the session dropped
/// it.
struct SpokenMoveRun {
    let command: VoiceCommand
    var step: SpokenStep
    /// When the door accepted it, on the link's clock.
    let acceptedAtMs: Int
}

/// A spoken jaw hold the door accepted, until its stop has gone out or the session dropped it.
struct SpokenJawRun {
    let command: VoiceCommand
    let target: GripperState
    var jaw: SpokenJaw
}

/// Why the door refused a spoken command, in the order it checks (docs/ARCHITECTURE.md, "The spoken door"). `code` is
/// what the record writes.
enum SpokenRefusal: Equatable {
    /// The profile has no `voice` section.
    case notAvailable
    /// Buttons mode: the volume keys that end a spoken move do not reach the app there.
    case notInThisMode
    /// The app is not active, or not on an operating route.
    case notOperating
    /// Something is engaged or held. The listen that hands the door a command needs idle input, so this is a race.
    case engaged
    /// The input rules' refusal of a start, as for a pad press.
    case input(InputRefusal)
    /// The phrase cannot become a move on this arm (`VoiceCommand.resolved`).
    case voice(VoiceRefusal)
    /// A close while the jaws already grip.
    case alreadyGripping
    /// The pinch point is farther than `voice.near_target_m` from the reported target, across the table.
    case tooFarFromTarget
    /// The last stop has not been answered, or no position has been heard since on a link that reports them.
    case wait
    /// The session or the link did not start the hold; the refusal the operator heard, when the link gave one.
    case notStarted(Refusal?)

    var code: String {
        switch self {
        case .notAvailable: return "not_available"
        case .notInThisMode: return "not_in_this_mode"
        case .notOperating: return "not_operating"
        case .engaged: return "engaged"
        case .input(let refusal): return "input_" + String(describing: refusal)
        case .voice(let refusal): return refusal.rawValue
        case .alreadyGripping: return "already_gripping"
        case .tooFarFromTarget: return "too_far_from_target"
        case .wait: return "wait"
        case .notStarted(let refusal): return "not_started" + (refusal.map { "_" + $0.rawValue } ?? "")
        }
    }
}

/// How a spoken hold ended. `code` is what the record writes as the verdict.
enum SpokenEnding: Equatable {
    /// The move's own verdict (`SpokenStep.Verdict`).
    case move(SpokenStep.Verdict)
    /// The jaw hold's own ending (`SpokenJaw.Ending`).
    case jaws(SpokenJaw.Ending)
    /// A finger: a touch, a volume key, a pad or wrist button, the panel or its page.
    case input
    case stop
    case linkLost
    case slowLink
    case leftScreen
    case appInactive
    case cameraStopped
    case sceneReset
    /// The link or the server ended the hold: a refusal, the watchdog, a success, a stopped simulator, a resync's
    /// timeout, the coordinated-height path without a fresh state.
    case endedByLink

    var code: String {
        switch self {
        case .move(let verdict): return verdict.rawValue
        case .jaws(let ending): return ending.rawValue
        case .input: return "input"
        case .stop: return "stop"
        case .linkLost: return "link_lost"
        case .slowLink: return "slow_link"
        case .leftScreen: return "left_screen"
        case .appInactive: return "app_inactive"
        case .cameraStopped: return "camera_stopped"
        case .sceneReset: return "scene_reset"
        case .endedByLink: return "ended_by_link"
        }
    }
}
