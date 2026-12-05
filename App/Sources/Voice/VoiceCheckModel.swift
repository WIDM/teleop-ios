import Foundation
import Observation
import TeleopCore

/// The voice check: Settings' test switch, and the operating screen's mic button with its prompt and result lines.
/// Each tap listens once, through the shared `VoiceListener`, on the device, for one phrase of the table; every listen
/// that ends is a try, counted, recorded and, when it parsed to a command, said back.
/// The audio session's category is chosen once, at launch, by the listener: recording when either voice switch was
/// stored on, playback otherwise. Nothing here changes it later. Nothing here moves the arm. Main queue only.
@Observable
final class VoiceCheckModel {
    static let key = "voiceCheck"

    enum Notice: Equatable {
        /// A tap while input is held, something moves, or the app is speaking.
        case notNow
        /// The listen was stopped by an input or a cue before it ended; nothing was counted.
        case stopped
        /// Listening failed before any audio was taken (why, as `AxisSpeechFailure`); not a try, counted on its own.
        case couldNotStart(String)
    }

    /// The switch in Settings, kept across launches.
    private(set) var on: Bool
    private(set) var check: VoiceCheck
    /// The newest try, for the result line; nil before the first or after a redo or restart.
    private(set) var lastTry: VoiceCheck.Try?
    /// The summary of the last check finished in this run of the app, for the Voice page. Kept through a restart and
    /// leaving the operating screen; not stored.
    private(set) var lastSummary: VoiceCheck.Summary?
    private(set) var notice: Notice?

    /// Says the repeat-back sentence through the app's speech.
    @ObservationIgnored var speak: (String) -> Void = { _ in }
    /// Cuts off a repeat-back at any stage, also one the synthesiser holds and has not started; with why.
    @ObservationIgnored var stopRepeatBack: (String) -> Void = { _ in }
    /// The phone's diagnostic record and, when on, telemetry: an event name and its details.
    @ObservationIgnored var record: (String, [String: Any]) -> Void = { _, _ in }

    @ObservationIgnored private let listener: VoiceListener

    /// - Parameter voice: the arm's spoken-move numbers (`RobotProfile.voice`): which amounts count as the same
    ///   distance, and the distances the repeat-back says.
    /// - Parameter listener: the one listen the check shares with the voice control; it holds the launch's audio
    ///   category and the readiness.
    init(on: Bool, voice: VoiceProfile?, listener: VoiceListener) {
        self.on = on
        check = VoiceCheck(voice: voice)
        self.listener = listener
        if on { listener.switched(.check, on: true) }
    }

    /// Nil while the switch is off or a permission prompt is open.
    var readiness: VoiceCheckReadiness? { on ? listener.readiness : nil }

    /// Whether the launch set the recording category: nil when it did not ask (both switches stored off), or until
    /// the session answers.
    var recordingAtLaunch: Bool? { listener.recordingAtLaunch }

    var listening: Bool { listener.isListening(for: .check) }

    /// Whether listening may start or go on: input idle and no cue audio (the listener's gate, set by the app model).
    var mayListen: () -> Bool { listener.mayListen }

    var now: () -> TimeInterval {
        get { listener.now }
        set { listener.now = newValue }
    }

    /// Why the check waits for the app to be opened again, while the switch is on.
    enum Reopen: Equatable {
        /// Neither voice switch was on when the app was opened, so the launch set playback.
        case turnedOnAfterOpening
        /// The launch could not set the recording category (the microphone was busy, as during a call).
        case microphoneUnavailable
    }

    /// Nil while the switch is off, or when the launch set the recording category.
    var reopen: Reopen? { listener.reopen(on: on) }

    /// The mic button shows, and a listen can start, only while all four hold: the switch is on now, the launch asked
    /// for the recording category (either switch was stored on), it set it, and the phone is ready. Turning the switch
    /// off hides it at once.
    var showsMic: Bool { on && listener.ready }

    /// Turns the switch; on asks for the permissions not yet answered. `save` false only for tests. Turning the other
    /// voice switch off first is the app model's (`AppModel.setVoiceSwitch`).
    func setOn(_ value: Bool, save: Bool = true) {
        guard value != on else { return }
        on = value
        if save { UserDefaults.standard.set(value, forKey: Self.key) }
        record("switch", ["on": value])
        if !value {
            cancel(reason: "switch_off")
            stopRepeatBack("switch_off")
            notice = nil
        }
        listener.switched(.check, on: value)
    }

    /// The listener found the readiness changed while this switch is on: a permission answer, or a reading on return
    /// to the app.
    func readinessFound(_ found: VoiceCheckReadiness) {
        record("readiness", ["readiness": found.rawValue])
    }

    /// The mic button: listens once, or stops a listen in progress without counting it.
    func tap() {
        guard showsMic else { return }
        if listening {
            cancel(reason: "tapped_again")
            return
        }
        guard let prompt = check.prompt else { return }
        guard mayListen() else {
            notice = .notNow
            return
        }
        notice = nil
        let listen = listener.start(
            for: .check, language: SystemVoiceCheckAccess.language,
            onStart: { [weak self] _ in
                self?.record("listen_started", ["round": prompt.round.rawValue, "index": prompt.index + 1])
            },
            handBack: { [weak self] _, result in self?.ended(result) })
        // Another user's listen holds the listener: this one could not start.
        if listen == nil { couldNotStart(Self.listenerBusy) }
    }

    /// Why a listen could not start when another user's listen holds the listener.
    static let listenerBusy = "busy"

    /// Ends a listen in progress without counting it: an input, leaving the screen, the switch, a scene reset, the
    /// camera stopped.
    func cancel(reason: String) {
        guard listener.cancel(.check) else { return }
        notice = .stopped
        record("listen_cancelled", ["reason": reason])
    }

    /// One of the app's cues is about to play: a listen in progress stops at once, uncounted.
    func cueStarting() {
        cancel(reason: "cue_audio")
    }

    /// The operating screen went away or the app left the front: a listen ends uncounted and a repeat-back is not
    /// said, even one the synthesiser already holds.
    func leave(reason: String) {
        cancel(reason: reason)
        stopRepeatBack(reason)
    }

    func redoLast() {
        guard !listening, !check.tries.isEmpty else { return }
        guard let taken = check.redoLast() else { return }
        lastTry = nil
        notice = nil
        var details = Self.details(taken)
        details["redone"] = true
        details["tries"] = check.tries.count
        record("redo", details)
    }

    func restart() {
        guard !listening else { return }
        // What the restart drops, so a reader of the record or telemetry can tell it from a redo.
        let dropped: [String: Any] = [
            "tries_dropped": check.tries.count, "redone_dropped": check.redone.count,
            "round": check.prompt?.round.rawValue ?? NSNull(), "index": check.prompt.map { $0.index + 1 } ?? NSNull(),
        ]
        check.restart()
        stopRepeatBack("restart")
        lastTry = nil
        notice = nil
        record("restart", dropped)
    }

    /// The listen's one result: a try, or, when it could not start, a count of its own.
    private func ended(_ result: VoiceListenResult) {
        switch result {
        case .heard(let text, let facts): finish(heard: text, facts)
        case .nothingHeard(let facts): finish(heard: "", facts)
        case .brokeOff(let partial, let facts): finish(heard: partial, facts)
        case .couldNotStart(let failure): couldNotStart(failure.rawValue)
        }
    }

    /// Listening failed before the recogniser took any audio (Siri and Dictation off, no recogniser, the audio engine
    /// would not start, a permission, the listener busy): not a try. The prompt stays, the gate counts nothing, the
    /// card says so, and the event is recorded and sent as its own kind, with its own count on the summary.
    private func couldNotStart(_ failure: String) {
        check.listenDidNotStart()
        notice = .couldNotStart(failure)
        record(
            "not_started",
            [
                "failure": failure, "not_started": check.notStarted,
                "round": check.prompt?.round.rawValue ?? NSNull(),
                "index": check.prompt.map { $0.index + 1 } ?? NSNull(),
            ])
    }

    /// UI tests only (`-voiceCheckFinished YES`): a check already done, whose summary has every line it can have: a
    /// redone wrong command, round 1 misses of every kind, and round 2 misses with text. Nothing is recorded.
    func finishForUITests() {
        if let first = check.prompt {
            check.record(heard: VoiceCommand.canonical.first { $0 != first.meant }!.canonicalPhrase, latencyMs: 600)
            check.redoLast()
        }
        while let prompt = check.prompt {
            let heard: String
            switch (prompt.round, prompt.index) {
            case (.read, 0): heard = ""
            case (.read, 1): heard = "網上一點"
            case (.ownWords, 0): heard = "再半公分"
            case (.ownWords, 1): heard = "把夾爪合起來"
            default: heard = prompt.meant.canonicalPhrase
            }
            check.record(
                heard: heard, latencyMs: heard == prompt.meant.canonicalPhrase ? 650 : nil,
                failure: (prompt.round, prompt.index) == (.read, 2) ? AxisSpeechFailure.unavailable.rawValue : nil)
        }
        lastSummary = check.summary
    }

    /// A try as the record and telemetry carry it.
    static func details(_ one: VoiceCheck.Try) -> [String: Any] {
        [
            "round": one.round.rawValue,
            "index": one.index + 1,
            "meant": one.meant.code,
            "heard": one.heard,
            "parsed": one.parsed?.code ?? "none",
            "outcome": one.outcome.rawValue,
            "failure": one.failure ?? NSNull(),
            "latency_ms": one.latencyMs ?? NSNull(),
            "reached_limit": one.reachedLimit,
            // The request requires on-device recognition, and the recogniser does not start without it.
            "on_device": true,
        ]
    }

    /// Counts the listen that ended: how it ended comes from the recogniser (`facts.ended`, nil for a failure); a
    /// failure counts as listening failed. A listen whose audio ran to the limit is counted as having reached it, and
    /// not timed, whatever the recogniser said afterwards (final result, no speech, failure).
    private func finish(heard text: String, _ facts: VoiceListenFacts) {
        guard
            let one = check.record(
                heard: text, latencyMs: facts.latencyMs, reachedLimit: facts.reachedLimit, failure: facts.failure)
        else { return }
        lastTry = one
        notice = nil
        var details = Self.details(one)
        details["ended_by"] = facts.ended?.rawValue ?? "failure"
        record("try", details)
        if check.finished {
            let summary = check.summary
            lastSummary = summary
            record(
                "summary",
                [
                    "read_right": summary.read.right, "read_wrong_command": summary.read.wrongCommand,
                    "read_not_understood": summary.read.notUnderstood,
                    "own_right": summary.ownWords.right, "own_wrong_command": summary.ownWords.wrongCommand,
                    "own_not_understood": summary.ownWords.notUnderstood,
                    "read_nothing_heard": summary.read.nothingHeard, "own_nothing_heard": summary.ownWords.nothingHeard,
                    "read_listening_failed": summary.read.listeningFailed,
                    "own_listening_failed": summary.ownWords.listeningFailed,
                    "median_latency_ms": summary.medianLatencyMs ?? NSNull(),
                    "worst_latency_ms": summary.worstLatencyMs ?? NSNull(), "reached_limit": summary.reachedLimit,
                    "end_wait_ms": VoiceCheckWords.endWaitMs, "redone_wrong_command": summary.redoneWrongCommand,
                    "own_missed_heard": summary.ownWordsMisses, "not_started": summary.notStarted,
                    "gate_passed": summary.gatePassed,
                ])
        }
        // Said at once, in the recording category set at launch, as the feature would say it.
        if let parsed = one.parsed { speak(VoiceCheckWords.repeatBack(parsed, voice: check.voice)) }
    }
}
