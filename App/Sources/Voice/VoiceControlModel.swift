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

    @ObservationIgnored private let listener: VoiceListener
    /// The arm's spoken-move numbers: the repeat-back's distances and the largest step.
    @ObservationIgnored let voice: VoiceProfile?
    /// The command being handed to the door, with the listen and the text it came from, during the call.
    @ObservationIgnored private var handing: (listen: Int, heard: String, command: VoiceCommand)?
    /// The hold the door accepted from this feature, until it ends.
    @ObservationIgnored private var ownHold: (heard: String, kind: SpokenHoldKind)?
    /// UI tests only (`-voiceControlShows`): the result the control shows in place of ready.
    @ObservationIgnored private var pinned: VoiceControlResult?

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
            cancel(reason: "switch_off")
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
    }

    /// The listener found the readiness changed while this switch is on: a permission answer, or a reading on return
    /// to the app.
    func readinessFound(_ found: VoiceCheckReadiness) {
        record("readiness", ["readiness": found.rawValue])
    }

    /// Ends a listen of this feature in progress, handing back nothing: a cue, a volume key, an input, the screen or
    /// the app left, a scene reset, the camera stopped, the switch, a second press, the control gone.
    func cancel(reason: String) {
        let listen = listener.number
        guard listener.cancel(.control) else { return }
        result = pinned ?? .ready
        listenRecord("cancelled", ["n": listen, "reason": reason])
    }

    /// The control shows nothing again, unless a listen is in progress.
    func clear() {
        guard !listening else { return }
        let cleared = pinned ?? .ready
        if result != cleared { result = cleared }
    }

    /// Nothing is held any more: a result that says to let go first (the press with something held, the door's
    /// `engaged`) would be stale, and the control is ready again. Other results stay.
    func nothingHeld() {
        switch result.outcome {
        case .held, .refused(.engaged): result = pinned ?? .ready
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
            result = VoiceControlResult(outcome: .held, heard: nil)
            raise(.notNow)
        case .gate:
            result = VoiceControlResult(outcome: .notNow, heard: nil)
            raise(.notNow)
        case .controlGone:
            break
        }
        listenRecord("not_now", ["why": refusal.rawValue])
    }

    /// Starts one listen. The app model calls it right after the controller's queue has drained, once it has asked
    /// again whether the control is drawn, nothing is held and the gate holds.
    func listen() {
        let listen = listener.start(
            for: .control, language: SystemVoiceCheckAccess.language,
            onStart: { [weak self] number in
                self?.result = VoiceControlResult(outcome: .listening, heard: nil)
                self?.listenRecord("started", ["n": number])
            },
            handBack: { [weak self] number, result in self?.ended(number, result) })
        // Another user's listen holds the listener: this one could not start.
        if listen == nil {
            result = VoiceControlResult(outcome: .couldNotStart(nil), heard: nil)
            listenRecord("not_started", ["n": NSNull(), "failure": VoiceCheckModel.listenerBusy])
            raise(.notNow)
        }
    }

    /// The listen's one result. Only a text heard can become a command, and not one whose audio ran to the limit.
    private func ended(_ listen: Int, _ handed: VoiceListenResult) {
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
                result = VoiceControlResult(outcome: .notNow, heard: text)
                listenRecord("outcome", ["n": listen, "result": Self.code(.notNow), "reason": "inside_a_step"])
                return raise(.notNow)
            }
            result = VoiceControlResult.ready
            handing = (listen, text, command)
            handOver(command)
            handing = nil
        }
    }

    /// An outcome that leaves the arm still and is spoken: the person who spoke is looking at the arm.
    private func finish(
        _ listen: Int, _ outcome: VoiceControlResult.Outcome, heard: String?, says feedback: VoiceFeedback
    ) {
        result = VoiceControlResult(outcome: outcome, heard: heard)
        listenRecord("outcome", ["n": listen, "result": Self.code(outcome), "reason": "none"])
        raise(feedback)
    }

    private func recordEnded(_ listen: Int, heard: String, parsed: VoiceCommand?, _ facts: VoiceListenFacts) {
        listenRecord(
            "ended",
            [
                "n": listen, "ended_by": facts.ended?.rawValue ?? "failure", "heard": heard,
                "parsed": parsed?.code ?? "none", "latency_ms": facts.latencyMs ?? NSNull(),
                "reached_limit": facts.reachedLimit, "failure": facts.failure ?? NSNull(),
            ])
    }

    /// What the spoken door said happened (`AppModel.spokenRecord`). Only the command this feature is handing over,
    /// and then the hold it started, change the control: a move accepted is said back as it starts, and its sentence
    /// is cut by every ending but `arrived` and `unmeasured`.
    func doorSaid(_ event: SpokenEvent) {
        switch event {
        case .accepted(let command, let kind, _):
            guard let handing, handing.command == command else { return }
            ownHold = (handing.heard, kind)
            result = VoiceControlResult(outcome: .accepted(command), heard: handing.heard)
            listenRecord("outcome", ["n": handing.listen, "result": "accepted", "reason": "none"])
            // The jaws are not said back: the grip haptic and the grasp hints say the rest.
            if kind == .move { speak(VoiceCheckWords.repeatBack(command, voice: voice)) }
        case .refused(let command, let refusal):
            guard let handing, handing.command == command else { return }
            result = VoiceControlResult(outcome: .refused(refusal), heard: handing.heard)
            listenRecord("outcome", ["n": handing.listen, "result": "refused", "reason": refusal.code])
        case .ended(_, let kind, let ending, _):
            guard let own = ownHold else { return }
            ownHold = nil
            switch Self.afterEnding(ending) {
            case .keep:
                break
            case .stoppedShort:
                stopRepeatBack("move_" + ending.code)
                result = VoiceControlResult(outcome: .stoppedShort, heard: own.heard)
            case .ready:
                if kind == .move { stopRepeatBack("move_" + ending.code) }
                result = pinned ?? .ready
            }
        }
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
            .endedByLink:
            return .ready
        }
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
        }
    }

    /// UI tests only (`-voiceControlShows <name>`): the control shows a named result in place of ready, as practice
    /// cannot be too far from a target and a real listen ends by itself: `ready`, `listening`, `accepted`, `refused`
    /// (too far from the target), `not_understood`. Nothing is recorded.
    func showForUITests(_ name: String) {
        let forward = VoiceCommand.move(.forward, .little)
        switch name {
        case "listening": pinned = VoiceControlResult(outcome: .listening, heard: nil)
        case "accepted": pinned = VoiceControlResult(outcome: .accepted(forward), heard: forward.canonicalPhrase)
        case "refused":
            pinned = VoiceControlResult(outcome: .refused(.tooFarFromTarget), heard: forward.canonicalPhrase)
        case "not_understood": pinned = VoiceControlResult(outcome: .notUnderstood, heard: "網上一點")
        default: pinned = nil
        }
        result = pinned ?? .ready
    }
}
