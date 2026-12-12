import Foundation
import Observation
import TeleopCore

/// What voice fine control's control shows: one outcome and the text heard, from which both of its lines and its
/// VoiceOver label and value come (`VoiceControlWords`).
struct VoiceControlResult: Equatable {
    enum Outcome: Equatable {
        /// Nothing to show: tap to speak.
        case ready
        case listening
        /// The door accepted the command; the line says it back.
        case accepted(VoiceCommand)
        /// The door refused the command.
        case refused(SpokenRefusal)
        /// The audio ran to the limit, or the text is no phrase of the table.
        case notUnderstood
        case nothingHeard
        /// The listen broke off: a system cancel or a failure after the audio started.
        case brokeOff
        /// Listening failed before any audio was taken; nil when another listen held the listener.
        case couldNotStart(AxisSpeechFailure?)
        /// Something was held at the press: let go first.
        case held
        /// The gate did not hold at the press, or no longer held when the listen would start.
        case notNow
        /// The accepted move ended short of its distance: its time limit, or the arm blocked.
        case stoppedShort
        /// A continuous-listening session is on and may not listen now; it listens again by itself. Drawn as ready.
        case paused
        /// In a session, a phrase not understood or a listen that broke off, shown while the app listens again. Drawn
        /// as listening.
        case listeningAfterMiss
    }

    var outcome: Outcome
    /// The text the listen heard, for the line under the outcome; nil when there is none to show.
    var heard: String?

    static let ready = VoiceControlResult(outcome: .ready, heard: nil)
}

/// Voice fine control: Settings' switch "Voice fine control" (語音微調), kept as `voiceControl`, off by default. With
/// it on and the phone ready, a press of the operating screen's microphone listens once through the shared
/// `VoiceListener`; the phrase heard goes to the spoken door, and a move it accepts is said back as it starts.
/// This model holds the switch, the control's result, the listen and the hand-over to the door; it uses the listener's
/// readiness and the launch's audio category, and changes neither. On a profile with no `voice` section the feature is
/// not offered and a stored switch counts as off. Main queue only.
@Observable
final class VoiceControlModel {
    static let key = "voiceControl"
    /// Settings' 「連續聆聽」 under the switch, kept as `voiceContinuous`, on by default: a press starts a session that
    /// listens again by itself until it ends. Off: each press listens once, as in 1.8.0.
    static let continuousKey = "voiceContinuous"

    /// Whether the robot profile has a `voice` section; without one the door refuses every phrase, so there is no row
    /// and no control.
    let available: Bool
    /// The switch in Settings, kept across launches; always false when the feature is not available.
    private(set) var on: Bool
    /// The continuous setting, kept across launches; it counts only while the switch is on and the feature available.
    private(set) var continuous: Bool
    /// What the control shows. A result that says to let go first returns to ready once nothing is held
    /// (`nothingHeld`). Every other result stays until the next listen starts, a hold that is not a spoken one
    /// starts, the mode changes, the screen is left, the control stops being drawn, or the switch goes off (`clear`).
    private(set) var result = VoiceControlResult.ready

    /// The phone's diagnostic record of the switch: an event name and its details (`voice_control <event>`).
    @ObservationIgnored var record: (String, [String: Any]) -> Void = { _, _ in }
    /// The record of this feature's listens: an event name and its details (`voice_listen <event>`).
    @ObservationIgnored var listenRecord: (String, [String: Any]) -> Void = { _, _ in }
    /// Hands a command to the spoken door (`OperatingController.spoken`); the door answers through `doorSaid` before
    /// this returns, as long as no controller step is running (`insideAStep`).
    @ObservationIgnored var handOver: (VoiceCommand) -> Void = { _ in }
    /// Whether a controller step is running (`OperatingController.runningAStep`). Inside one the door would queue the
    /// command and answer after the hand-over returned, so the hand-over checks that none runs.
    @ObservationIgnored var insideAStep: () -> Bool = { false }
    /// A precondition of the hand-over that did not hold: a debug build stops, as the cue table does for a key with no
    /// row; a release build goes on, and nothing is handed over. Tests replace it.
    @ObservationIgnored var preconditionFailed: (String) -> Void = { assertionFailure($0) }
    /// Says the repeat-back sentence on the second speech player.
    @ObservationIgnored var speak: (String) -> Void = { _ in }
    /// Cuts off the repeat-back at any stage, also one the synthesiser holds and has not started; with why.
    @ObservationIgnored var stopRepeatBack: (String) -> Void = { _ in }
    /// Plays one of the feature's own cues.
    @ObservationIgnored var raise: (VoiceFeedback) -> Void = { _ in }
    /// A listen line written to the phone's record only, never sent as telemetry: a session's listen that heard
    /// nothing.
    @ObservationIgnored var listenRecordLocal: (String, [String: Any]) -> Void = { _, _ in }
    /// The record of the sessions: an event name and its details (`voice_session <event>`).
    @ObservationIgnored var sessionRecord: (String, [String: Any]) -> Void = { _, _ in }
    /// The app model's clock, which tests move: the spacing, how long a listen lasted, the idle limit.
    @ObservationIgnored var clockMs: () -> Int = { 0 }
    /// Runs `work` after a delay in seconds, on a later turn of the main queue; returns its cancel.
    @ObservationIgnored var later: (TimeInterval, @escaping () -> Void) -> () -> Void = { _, _ in {} }
    /// What keeps a session from listening now, asked in order; nil when nothing does (`AppModel`).
    @ObservationIgnored var blocker: () -> Blocker? = { .gone }
    /// Forgets the waiting tick (`CuePlayer.dropListenAgain`).
    @ObservationIgnored var dropListenAgain: () -> Void = {}
    /// Forgets the direction "a little more" repeats (`OperatingController.forgetSpokenDirection`).
    @ObservationIgnored var forgetSpokenDirection: () -> Void = {}

    @ObservationIgnored private let listener: VoiceListener
    /// The arm's spoken-move numbers: the repeat-back's distances and the largest step.
    @ObservationIgnored let voice: VoiceProfile?
    /// The command being handed to the door, with the listen and the text it came from, during the call.
    @ObservationIgnored private var handing: (listen: Int, heard: String, command: VoiceCommand)?
    /// The hold the door accepted from this feature, until it ends.
    @ObservationIgnored private var ownHold: (heard: String, kind: SpokenHoldKind)?
    /// UI tests only (`-voiceControlShows`): the result the control shows in place of ready.
    @ObservationIgnored private var pinned: VoiceControlResult?

    /// The examples the control's second line names in turn, as commands: their wording is the phrase table's.
    static let examples: [VoiceCommand] = [
        .move(.forward, .little), .move(.left, .centimetres(2)), .again, .gripper(.close), .gripper(.open),
    ]
    /// One example is shown this long before the next, on the app model's clock.
    static let exampleShownMs = 4000
    /// Which example the second line names now.
    private(set) var exampleIndex = 0
    /// UI tests (`-voiceControlExample`) and unit tests: the example stays where it was put.
    @ObservationIgnored private var examplePinned = false
    /// When the control began to show the current example; nil while it shows none.
    @ObservationIgnored private var exampleSinceMs: Int?

    /// - Parameter on: the stored switch; counts as off when `available` is false.
    /// - Parameter continuous: the stored continuous setting.
    /// - Parameter voice: the arm's spoken-move numbers, for the repeat-back and the largest step.
    init(on: Bool, continuous: Bool, available: Bool, voice: VoiceProfile?, listener: VoiceListener) {
        self.available = available
        self.on = on && available
        self.continuous = continuous
        self.voice = voice
        self.listener = listener
        if self.on { listener.switched(.control, on: true) }
    }

    /// The example the control's second line names now.
    var example: VoiceCommand { Self.examples[exampleIndex] }

    /// The example stays at `index` (taken round the list) and never moves on.
    func pinExample(_ index: Int) {
        let count = Self.examples.count
        exampleIndex = (index % count + count) % count
        examplePinned = true
    }

    /// Asked at every refresh: once the control has shown one example for `exampleShownMs`, the next.
    func rotateExample() {
        guard VoiceControlWords.showsExample(result.outcome) else {
            exampleSinceMs = nil
            return
        }
        guard let since = exampleSinceMs else {
            exampleSinceMs = clockMs()
            return
        }
        if clockMs() - since >= Self.exampleShownMs { nextExample() }
    }

    /// The next example, at a listen's start and when one has been shown long enough.
    private func nextExample() {
        exampleSinceMs = clockMs()
        guard !examplePinned else { return }
        exampleIndex = (exampleIndex + 1) % Self.examples.count
    }

    /// Nil while the switch is off or a permission prompt is open.
    var readiness: VoiceCheckReadiness? { on ? listener.readiness : nil }

    /// Why the feature waits for the app to be opened again, while the switch is on: it was turned on in a run whose
    /// launch did not ask for the recording category, or the launch asked and did not get it.
    var reopen: VoiceCheckModel.Reopen? { listener.reopen(on: on) }

    /// The feature may listen: the profile has a `voice` section, the switch is on, the launch asked for the recording
    /// category and got it, and the phone is ready. The operating screen draws its control only while this holds and
    /// the screen's own conditions do (`AppModel.voiceControlDrawn`).
    var readyToListen: Bool { available && on && listener.ready }

    var listening: Bool { listener.isListening(for: .control) }

    /// Turns the switch; on asks for the permissions not yet answered. `save` false only for tests. Turning the other
    /// voice switch off first is the app model's (`AppModel.setVoiceSwitch`). Off cancels a listen and a repeat-back
    /// still to be said or being said, and the control shows nothing.
    func setOn(_ value: Bool, save: Bool = true) {
        guard value != on, available || !value else { return }
        on = value
        if save { UserDefaults.standard.set(value, forKey: Self.key) }
        record("switch", ["on": value])
        if !value {
            cancel(reason: .switchOff)
            stopRepeatBack("switch_off")
            ownHold = nil
            clear()
        }
        listener.switched(.control, on: value)
    }

    /// Turns the continuous setting. `save` false only for tests.
    func setContinuous(_ value: Bool, save: Bool = true) {
        guard value != continuous else { return }
        continuous = value
        if save { UserDefaults.standard.set(value, forKey: Self.continuousKey) }
        record("continuous", ["on": value])
        if !value { endSession(.settingOff) }
    }

    /// The listener found the readiness changed while this switch is on: a permission answer, or a reading on return
    /// to the app.
    func readinessFound(_ found: VoiceCheckReadiness) {
        record("readiness", ["readiness": found.rawValue])
    }

    /// Ends a listen of this feature in progress, handing back nothing: a cue, a volume key, an input, the screen or
    /// the app left, a scene reset, the camera stopped, the switch, a second press, the control gone.
    ///
    /// With a session on the same reasons, with or without a listen to cancel, pause it or end it
    /// (`CancelReason.inSession`).
    func cancel(reason: CancelReason) {
        let listen = listener.number
        if listener.cancel(.control) {
            show(pinned ?? .ready)
            listenRecord("cancelled", ["n": listen, "reason": reason.rawValue])
        }
        guard sessionOn else { return }
        switch reason.inSession {
        case .pauses(let pause): markPause(pause)
        case .ends(let end): endSession(end)
        }
    }

    /// The control shows nothing again, unless a listen is in progress.
    func clear() {
        guard !listening else { return }
        let cleared = pinned ?? .ready
        show(cleared)
    }

    /// Nothing is held any more: a result that says to let go first (the press with something held, the door's
    /// `engaged`) would be stale, and the control is ready again. Other results stay.
    func nothingHeld() {
        switch result.outcome {
        case .held, .refused(.engaged): show(pinned ?? .ready)
        default: break
        }
    }

    /// Why a press started nothing.
    enum PressRefusal: String {
        /// Something was held.
        case held
        /// The gate did not hold.
        case gate
        /// The control was gone before its deferred start: nothing on screen to refuse.
        case controlGone = "control_gone"
    }

    /// A press that started nothing, recorded as `voice_listen not_now why=<refusal>`. Something held or the gate is
    /// shown and felt, never spoken; the control gone shows and plays nothing.
    func refusePress(_ refusal: PressRefusal) {
        switch refusal {
        case .held:
            show(VoiceControlResult(outcome: .held, heard: nil))
            raise(.notNow)
        case .gate:
            show(VoiceControlResult(outcome: .notNow, heard: nil))
            raise(.notNow)
        case .controlGone:
            break
        }
        listenRecord("not_now", ["why": refusal.rawValue])
    }

    /// A press starts listening. The app model calls it right after the controller's queue has drained, once it has
    /// asked again whether the control is drawn, nothing is held and the gate holds. With the continuous setting on it
    /// starts a session and its first listen; off, one listen.
    func listen() {
        if continuous, !sessionOn { beginSession() }
        startListen()
    }

    private func startListen() {
        let session = sessionOn
        let listen = listener.start(
            for: .control, language: SystemVoiceCheckAccess.language, timing: session ? .session : .tap,
            onStart: { [weak self] number in self?.started(number, session: session) },
            handBack: { [weak self] number, result in self?.ended(number, result) })
        // Another user's listen holds the listener: this one could not start.
        if listen == nil {
            show(VoiceControlResult(outcome: .couldNotStart(nil), heard: nil))
            listenRecord("not_started", ["n": NSNull(), "failure": VoiceCheckModel.listenerBusy])
            raise(.notNow)
            endSession(.couldNotStart, shows: result)
        }
    }

    private func started(_ number: Int, session: Bool) {
        nextExample()
        if session, sessionOn {
            if pauseReason != nil { sessionRecord("resumed", ["after_ms": clockMs() - pausedAtMs]) }
            pauseReason = nil
            pausedSinceListen = false
            lastListenStartMs = clockMs()
            sessionListens += 1
            if result.outcome != .listeningAfterMiss { show(VoiceControlResult(outcome: .listening, heard: nil)) }
        } else {
            show(VoiceControlResult(outcome: .listening, heard: nil))
        }
        listenRecord("started", ["n": number, "session": session])
    }

    /// The listen's one result. Only a text heard can become a command, and not one whose audio ran to the limit.
    private func ended(_ listen: Int, _ handed: VoiceListenResult) {
        guard !sessionOn else {
            endedInSession(listen, handed)
            return resumeIfDue()
        }
        switch handed {
        case .couldNotStart(let failure):
            result = VoiceControlResult(outcome: .couldNotStart(failure), heard: nil)
            listenRecord("not_started", ["n": listen, "failure": failure.rawValue])
            raise(.notNow)
        case .nothingHeard(let facts):
            recordEnded(listen, heard: "", parsed: nil, facts)
            finish(listen, .nothingHeard, heard: nil, says: .nothingHeard)
        case .brokeOff(let partial, let facts):
            recordEnded(listen, heard: partial, parsed: nil, facts)
            finish(listen, .brokeOff, heard: nil, says: .sayAgain)
        case .heard(let text, let facts):
            if text.isEmpty {
                recordEnded(listen, heard: "", parsed: nil, facts)
                return finish(listen, .nothingHeard, heard: nil, says: .nothingHeard)
            }
            guard !facts.reachedLimit, let command = VoiceCommand.parse(text) else {
                recordEnded(listen, heard: text, parsed: nil, facts)
                return finish(listen, .notUnderstood, heard: text, says: .notUnderstood)
            }
            recordEnded(listen, heard: text, parsed: command, facts)
            // Results arrive on later turns of the main queue, never inside a step. Were one handed over inside a step,
            // the door would answer after `handing` is gone and the move would run with no line and no sentence.
            guard !insideAStep() else {
                preconditionFailed("voice fine control: a command handed over inside a controller step")
                show(VoiceControlResult(outcome: .notNow, heard: text))
                listenRecord("outcome", ["n": listen, "result": Self.code(.notNow), "reason": "inside_a_step"])
                return raise(.notNow)
            }
            show(VoiceControlResult.ready)
            handing = (listen, text, command)
            handOver(command)
            handing = nil
        }
    }

    /// An outcome that leaves the arm still and is spoken: the person who spoke is looking at the arm.
    private func finish(
        _ listen: Int, _ outcome: VoiceControlResult.Outcome, heard: String?, says feedback: VoiceFeedback
    ) {
        show(VoiceControlResult(outcome: outcome, heard: heard))
        listenRecord("outcome", ["n": listen, "result": Self.code(outcome), "reason": "none"])
        raise(feedback)
    }

    /// `session`: a listen of a session, whether its text was handed to the door (only then is it kept) and whether
    /// the line may go out as telemetry; nil outside a session, as in 1.8.0.
    private func recordEnded(
        _ listen: Int, heard: String, parsed: VoiceCommand?, _ facts: VoiceListenFacts,
        session: (handed: Bool, telemetry: Bool)? = nil
    ) {
        var details: [String: Any] = [
            "n": listen, "ended_by": facts.ended?.rawValue ?? "failure", "heard": heard,
            "parsed": parsed?.code ?? "none", "latency_ms": facts.latencyMs ?? NSNull(),
            "reached_limit": facts.reachedLimit, "failure": facts.failure ?? NSNull(),
        ]
        guard let session else { return listenRecord("ended", details) }
        details["matched"] = VoiceCommand.parse(heard)?.code ?? "none"
        if !session.handed {
            details["heard"] = ""
            details["heard_chars"] = heard.count
        }
        if session.telemetry { listenRecord("ended", details) } else { listenRecordLocal("ended", details) }
    }

    /// What the spoken door said happened (`AppModel.spokenRecord`). Only the command this feature is handing over,
    /// and then the hold it started, change the control: a move accepted is said back as it starts, and its sentence
    /// is cut by every ending but `arrived` and `unmeasured`.
    func doorSaid(_ event: SpokenEvent) {
        switch event {
        case .accepted(let command, let kind, _):
            guard let handing, handing.command == command else { return resumeIfDue() }
            ownHold = (handing.heard, kind)
            if sessionOn {
                sessionCommands += 1
                lastActivityMs = clockMs()
            }
            show(VoiceControlResult(outcome: .accepted(command), heard: handing.heard))
            listenRecord("outcome", ["n": handing.listen, "result": "accepted", "reason": "none"])
            // The jaws are not said back: the grip haptic and the grasp hints say the rest.
            if kind == .move { speak(VoiceCheckWords.repeatBack(command, voice: voice)) }
        case .refused(let command, let refusal):
            guard let handing, handing.command == command else { return resumeIfDue() }
            show(VoiceControlResult(outcome: .refused(refusal), heard: handing.heard))
            listenRecord("outcome", ["n": handing.listen, "result": "refused", "reason": refusal.code])
            // The door reports a refusal before it raises the refusal's cue: wait for its NO.
            afterResult = Self.afterNo
        case .ended(_, let kind, let ending, _):
            guard let own = ownHold else { return resumeIfDue() }
            ownHold = nil
            switch Self.afterEnding(ending) {
            case .keep:
                break
            case .stoppedShort:
                stopRepeatBack("move_" + ending.code)
                show(VoiceControlResult(outcome: .stoppedShort, heard: own.heard))
            case .ready:
                if kind == .move { stopRepeatBack("move_" + ending.code) }
                show(pinned ?? .ready)
            }
        }
        resumeIfDue()
    }

    /// What an ending of an accepted hold does to the control.
    enum AfterEnding: Equatable {
        /// The line stays, and a move's sentence is left to finish.
        case keep
        /// The line says the move did not get there, and its sentence is cut.
        case stoppedShort
        /// The control is ready again, and a move's sentence is cut: the state words and cues of that event say what
        /// happened.
        case ready
    }

    /// A switch with no default, so a new ending does not compile without its place here.
    static func afterEnding(_ ending: SpokenEnding) -> AfterEnding {
        switch ending {
        case .move(.arrived), .move(.unmeasured): return .keep
        case .jaws(.contact), .jaws(.still), .jaws(.fullyOpen), .jaws(.timeLimit): return .keep
        case .move(.timeLimit), .move(.blocked): return .stoppedShort
        case .input, .stop, .linkLost, .slowLink, .leftScreen, .appInactive, .cameraStopped, .sceneReset,
            .surfaceResized, .endedByLink:
            return .ready
        }
    }

    // MARK: Continuous listening

    /// What keeps a session from listening now, in the order asked; the first that holds is a pause's reason. `gone`,
    /// the control not drawn, is no pause: the app model's refresh ends the session for it.
    enum Blocker: String {
        case gone, held, audio, gate, press
        case stopUnanswered = "stop_unanswered"

        var pause: Pause? {
            switch self {
            case .gone: return nil
            case .held: return .held
            case .audio: return .audio
            case .gate: return .gate
            case .press: return .press
            case .stopUnanswered: return .stopUnanswered
            }
        }
    }

    /// Why a session is paused, as recorded: what kept it from listening (`Blocker`), or the cancel of its listen.
    enum Pause: String {
        case held, audio, gate, press, input
        case stopUnanswered = "stop_unanswered"
        case cueAudio = "cue_audio"
        case volumeKey = "volume_key"
    }

    /// Why a listen of this feature is cancelled, as recorded. Each reason says what it does to a session, so a reason
    /// added later cannot leave the microphone on by default.
    enum CancelReason: String {
        case cueAudio = "cue_audio"
        case volumeKey = "volume_key"
        case input, press
        case tappedAgain = "tapped_again"
        case controlGone = "control_gone"
        case leftScreen = "left_screen"
        case appInactive = "app_inactive"
        case sceneReset = "scene_reset"
        case cameraStopped = "camera_stopped"
        case surfaceResized = "surface_resized"
        case switchOff = "switch_off"

        enum InSession {
            case pauses(Pause)
            case ends(SessionEnd)
        }

        var inSession: InSession {
            switch self {
            case .cueAudio: return .pauses(.cueAudio)
            case .volumeKey: return .pauses(.volumeKey)
            case .input: return .pauses(.input)
            case .press: return .pauses(.press)
            case .tappedAgain: return .ends(.tappedAgain)
            case .controlGone: return .ends(.controlGone)
            case .leftScreen: return .ends(.leftScreen)
            case .appInactive: return .ends(.appInactive)
            case .sceneReset: return .ends(.sceneReset)
            case .cameraStopped: return .ends(.cameraStopped)
            case .surfaceResized: return .ends(.surfaceResized)
            case .switchOff: return .ends(.switchOff)
            }
        }
    }

    /// Why a session ended, as recorded. The first eight are also the reasons of the cancel that ends it.
    enum SessionEnd: String {
        case tappedAgain = "tapped_again"
        case controlGone = "control_gone"
        case leftScreen = "left_screen"
        case appInactive = "app_inactive"
        case sceneReset = "scene_reset"
        case cameraStopped = "camera_stopped"
        case surfaceResized = "surface_resized"
        case switchOff = "switch_off"
        case settingOff = "setting_off"
        case idle
        case couldNotStart = "could_not_start"
        case brokeOff = "broke_off"
        case noAudio = "no_audio"
    }

    /// A session's listen starts no sooner than this after the session's previous listen started, in seconds.
    static let minStartSpacing: TimeInterval = 1
    /// The resume after a pause waits this long before its tick, in seconds.
    static let resumeAfterPause: TimeInterval = 0.3
    /// The listen starts this long after the tick has played, in seconds.
    static let listenAfterTick: TimeInterval = 0.1
    /// The resume after a miss or a refusal waits for its NO, and then this much more.
    static let afterNo = Double(Haptic.no.durationMs) / 1000 + 0.3
    /// A session ends by itself after this long with no accepted command and no hand on the controls.
    static let idleLimitMs = 120_000
    /// So many listens in a row that broke off end a session.
    static let brokeOffLimit = 3
    /// So many listens in a row that each heard nothing in under `quickNothingMs` end a session: a recogniser that is
    /// not taking audio.
    static let quickNothingLimit = 10
    static let quickNothingMs = 1000

    /// A continuous-listening session is on: from the press that starts it to whatever ends it.
    private(set) var sessionOn = false
    /// A press of the microphone is in progress: its touch went down and has not ended.
    @ObservationIgnored private(set) var pressInProgress = false
    /// Why the session is paused, its first reason, until the next listen starts; nil when it is not.
    @ObservationIgnored private(set) var pauseReason: Pause?
    @ObservationIgnored private var pausedAtMs = 0
    /// The session was paused since its last listen started: the resume plays the tick.
    @ObservationIgnored private var pausedSinceListen = false
    @ObservationIgnored private var lastActivityMs = 0
    @ObservationIgnored private var lastListenStartMs: Int?
    @ObservationIgnored private var brokeOffInRow = 0
    @ObservationIgnored private var quickNothingInRow = 0
    /// What the last result asks the resume to wait, in seconds: nothing after silence, the NO after a miss.
    @ObservationIgnored private var afterResult: TimeInterval = 0
    /// The cancel of the scheduled look: the second, after the delay, or the third, after the tick.
    @ObservationIgnored private var scheduledLook: (() -> Void)?
    /// The tick was raised and has not been heard of yet (`listenAgainSettled`).
    @ObservationIgnored private var waitingTick = false
    @ObservationIgnored private var sessionListens = 0
    @ObservationIgnored private var sessionCommands = 0

    private func beginSession() {
        sessionOn = true
        pauseReason = nil
        pausedSinceListen = false
        lastListenStartMs = nil
        brokeOffInRow = 0
        quickNothingInRow = 0
        afterResult = 0
        sessionListens = 0
        sessionCommands = 0
        lastActivityMs = clockMs()
        sessionRecord("started", [:])
    }

    /// Ends the session, for any reason: its listen is cancelled, a scheduled start and a waiting tick are dropped, the
    /// direction "a little more" repeats is forgotten, and the control shows `shows`, ready by default. The idle limit
    /// then says so.
    func endSession(_ why: SessionEnd, shows: VoiceControlResult? = nil) {
        guard sessionOn else { return }
        let listen = listener.number
        if listener.cancel(.control) { listenRecord("cancelled", ["n": listen, "reason": why.rawValue]) }
        sessionOn = false
        scheduledLook?()
        scheduledLook = nil
        if waitingTick {
            waitingTick = false
            dropListenAgain()
        }
        pauseReason = nil
        pausedSinceListen = false
        pressInProgress = false
        forgetSpokenDirection()
        sessionRecord("ended", ["why": why.rawValue, "listens": sessionListens, "commands": sessionCommands])
        show(shows ?? pinned ?? .ready)
        if why == .idle { raise(.sessionIdleEnded) }
    }

    /// The session may not listen now, for `reason`: recorded once, with its first reason, until the next listen
    /// starts. A start still scheduled and a tick still waiting are dropped, so the resume asks again from the first
    /// look and waits its `resumeAfterPause`.
    private func markPause(_ reason: Pause) {
        guard sessionOn else { return }
        if pauseReason == nil {
            pauseReason = reason
            pausedAtMs = clockMs()
            sessionRecord("paused", ["why": reason.rawValue])
        }
        pausedSinceListen = true
        scheduledLook?()
        scheduledLook = nil
        if waitingTick {
            waitingTick = false
            dropListenAgain()
        }
        show(result)
    }

    /// The first look, after every event that may let the session listen again: it marks a pause, or schedules the
    /// second look once. It may run inside a controller step: it starts nothing.
    func resumeIfDue() {
        guard sessionOn, !listening else { return }
        if let block = blocker() {
            if let pause = block.pause { markPause(pause) }
            return
        }
        guard scheduledLook == nil, !waitingTick else { return }
        var delay = pausedSinceListen ? Self.resumeAfterPause : afterResult
        if let last = lastListenStartMs {
            delay = max(delay, Double(last - clockMs()) / 1000 + Self.minStartSpacing)
        }
        scheduledLook = later(max(0, delay)) { [weak self] in self?.secondLook() }
    }

    /// The second look, on a later turn of the main queue: after a pause the tick, else the listen.
    private func secondLook() {
        scheduledLook = nil
        guard looks() else { return }
        guard pausedSinceListen else { return startListen() }
        // The tick may say it played while it is being raised.
        waitingTick = true
        raise(.listenAgain)
    }

    /// The same conditions again, and no controller step running.
    private func looks() -> Bool {
        guard sessionOn, !listening else { return false }
        if let block = blocker() {
            if let pause = block.pause { markPause(pause) }
            return false
        }
        return !insideAStep()
    }

    /// What became of the tick (`CuePlayer.onListenAgainSettled`). Played: the third look, a moment later, starts the
    /// listen. Forgotten: the next event asks again from the first look.
    func listenAgainSettled(played: Bool) {
        guard sessionOn, waitingTick else { return }
        waitingTick = false
        guard played else { return }
        scheduledLook = later(Self.listenAfterTick) { [weak self] in
            guard let self else { return }
            scheduledLook = nil
            if looks() { startListen() }
        }
    }

    /// Something is held or input is not idle, at a refresh: the idle limit starts again.
    func handActive() {
        if sessionOn { lastActivityMs = clockMs() }
    }

    /// The session has had no accepted command and no hand on the controls for the idle limit.
    var idleLimitReached: Bool { sessionOn && clockMs() - lastActivityMs >= Self.idleLimitMs }

    /// The touch went down on the microphone. In a session it cancels the listen that runs: that touch says stop
    /// listening, and its lift ends the session.
    func pressBegan() {
        pressInProgress = true
        if sessionOn { cancel(reason: .press) }
    }

    /// The touch of a press ended, however: lifted on the control, off it, cancelled by the system, or the control
    /// went away.
    func pressEnded() { pressInProgress = false }

    private func endedInSession(_ listen: Int, _ handed: VoiceListenResult) {
        let quick = lastListenStartMs.map { clockMs() - $0 < Self.quickNothingMs } ?? false
        switch handed {
        case .couldNotStart(let failure):
            show(VoiceControlResult(outcome: .couldNotStart(failure), heard: nil))
            listenRecord("not_started", ["n": listen, "failure": failure.rawValue])
            raise(.notNow)
            endSession(.couldNotStart, shows: result)
        case .nothingHeard(let facts):
            heardNothing(listen, text: "", facts, quick: quick)
        case .heard(let text, let facts) where text.isEmpty:
            heardNothing(listen, text: text, facts, quick: quick)
        case .brokeOff(let partial, let facts):
            quickNothingInRow = 0
            brokeOffInRow += 1
            recordEnded(listen, heard: partial, parsed: nil, facts, session: (handed: false, telemetry: true))
            listenRecord("outcome", ["n": listen, "result": Self.code(.brokeOff), "reason": "none"])
            raise(.quietMiss)
            guard brokeOffInRow < Self.brokeOffLimit else {
                return endSession(.brokeOff, shows: VoiceControlResult(outcome: .brokeOff, heard: nil))
            }
            afterResult = Self.afterNo
            show(VoiceControlResult(outcome: .listeningAfterMiss, heard: nil))
        case .heard(let text, let facts):
            quickNothingInRow = 0
            brokeOffInRow = 0
            guard !facts.reachedLimit, let command = VoiceCommand.parse(text) else {
                recordEnded(listen, heard: text, parsed: nil, facts, session: (handed: false, telemetry: true))
                listenRecord("outcome", ["n": listen, "result": Self.code(.notUnderstood), "reason": "none"])
                raise(.quietMiss)
                afterResult = Self.afterNo
                return show(VoiceControlResult(outcome: .listeningAfterMiss, heard: text))
            }
            let insideAStep = insideAStep()
            recordEnded(listen, heard: text, parsed: command, facts, session: (handed: !insideAStep, telemetry: true))
            guard !insideAStep else {
                preconditionFailed("voice fine control: a command handed over inside a controller step")
                show(VoiceControlResult(outcome: .notNow, heard: text))
                listenRecord("outcome", ["n": listen, "result": Self.code(.notNow), "reason": "inside_a_step"])
                return raise(.notNow)
            }
            afterResult = 0
            show(VoiceControlResult.ready)
            handing = (listen, text, command)
            handOver(command)
            handing = nil
        }
    }

    /// A session's listen that heard nothing: no cue, the control stays listening, and it is not sent as telemetry.
    private func heardNothing(_ listen: Int, text: String, _ facts: VoiceListenFacts, quick: Bool) {
        brokeOffInRow = 0
        quickNothingInRow = quick ? quickNothingInRow + 1 : 0
        recordEnded(listen, heard: text, parsed: nil, facts, session: (handed: false, telemetry: false))
        listenRecordLocal("outcome", ["n": listen, "result": Self.code(.nothingHeard), "reason": "none"])
        guard quickNothingInRow < Self.quickNothingLimit else {
            raise(.notNow)
            return endSession(.noAudio, shows: VoiceControlResult(outcome: .couldNotStart(nil), heard: nil))
        }
        afterResult = 0
        show(VoiceControlResult(outcome: .listening, heard: nil))
    }

    /// The record's name of an outcome.
    static func code(_ outcome: VoiceControlResult.Outcome) -> String {
        switch outcome {
        case .ready: return "ready"
        case .listening: return "listening"
        case .accepted: return "accepted"
        case .refused: return "refused"
        case .notUnderstood: return "not_understood"
        case .nothingHeard: return "nothing_heard"
        case .brokeOff: return "broke_off"
        case .couldNotStart: return "could_not_start"
        case .held: return "held"
        case .notNow: return "not_now"
        case .stoppedShort: return "stopped_short"
        case .paused: return "paused"
        case .listeningAfterMiss: return "listening_after_miss"
        }
    }

    /// UI tests only (`-voiceControlShows <name>`): the control shows a named result in place of ready, as practice
    /// cannot be too far from a target and a real listen ends by itself: `ready`, `listening`, `accepted`, `refused`
    /// (too far from the target), `not_understood`, `paused`, `listening_after_miss`. Nothing is recorded.
    func showForUITests(_ name: String) {
        let forward = VoiceCommand.move(.forward, .little)
        switch name {
        case "listening": pinned = VoiceControlResult(outcome: .listening, heard: nil)
        case "accepted": pinned = VoiceControlResult(outcome: .accepted(forward), heard: forward.canonicalPhrase)
        case "refused":
            pinned = VoiceControlResult(outcome: .refused(.tooFarFromTarget), heard: forward.canonicalPhrase)
        case "not_understood": pinned = VoiceControlResult(outcome: .notUnderstood, heard: "網上一點")
        case "paused": pinned = VoiceControlResult(outcome: .paused, heard: nil)
        case "listening_after_miss": pinned = VoiceControlResult(outcome: .listeningAfterMiss, heard: "網上一點")
        default: pinned = nil
        }
        result = pinned ?? .ready
    }

    /// Every change of what the control shows. While a session is paused, `paused` replaces ready, listening and
    /// listening after a miss; a line that says what happened (a command, a refusal, a move that stopped short) stays.
    private func show(_ shown: VoiceControlResult) {
        var shown = shown
        if sessionOn, pauseReason != nil {
            switch shown.outcome {
            case .ready, .listening, .listeningAfterMiss: shown = VoiceControlResult(outcome: .paused, heard: nil)
            default: break
            }
        }
        if result != shown { result = shown }
    }
}
