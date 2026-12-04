import Foundation
import Observation
import TeleopCore

/// The voice check: Settings' test switch, and the operating screen's mic button with its prompt and result lines.
/// Each tap listens once, on the device, for one phrase of the table; every listen that ends is a try, counted,
/// recorded and, when it parsed to a command, said back.
/// The audio session's category is chosen once, at launch, from the stored switch (`CueAudioSession.recordAtLaunch`):
/// recording when it is on, playback when it is off or recording could not be set. Nothing here changes it later.
/// Nothing here moves the arm. Main queue only.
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
    /// Nil while the switch is off or a permission prompt is open.
    private(set) var readiness: VoiceCheckReadiness?
    private(set) var check: VoiceCheck
    private(set) var listening = false
    /// The newest try, for the result line; nil before the first or after a redo or restart.
    private(set) var lastTry: VoiceCheck.Try?
    /// The summary of the last check finished in this run of the app, for the Aids page. Kept through a restart and
    /// leaving the operating screen; not stored.
    private(set) var lastSummary: VoiceCheck.Summary?
    private(set) var notice: Notice?

    /// Whether listening may start or go on: input idle and no cue audio (set by the app model).
    @ObservationIgnored var mayListen: () -> Bool = { false }
    @ObservationIgnored var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Says the repeat-back sentence through the app's speech.
    @ObservationIgnored var speak: (String) -> Void = { _ in }
    /// Cuts off a repeat-back at any stage, also one the synthesiser holds and has not started; with why.
    @ObservationIgnored var stopRepeatBack: (String) -> Void = { _ in }
    /// The phone's diagnostic record and, when on, telemetry: an event name and its details.
    @ObservationIgnored var record: (String, [String: Any]) -> Void = { _, _ in }

    @ObservationIgnored private let recognizer: AxisSpeechRecognizing
    @ObservationIgnored private let access: VoiceCheckAccessing
    /// The switch as stored when the app was opened.
    let openedOn: Bool
    /// Whether the launch set the recording category: nil with the switch stored off, or until the session answers.
    private(set) var recordingAtLaunch: Bool?
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var heard: String?
    /// When the newest partial text changed; the final result never moves it.
    @ObservationIgnored private var changedAt: TimeInterval?
    /// The final result and its latency, kept until the recogniser says how the listen ended.
    @ObservationIgnored private var final: (text: String, latencyMs: Int?)?
    /// The listen's audio ran to the limit; kept apart from how the recognition then ended.
    @ObservationIgnored private var reachedLimit = false
    /// The recogniser said it is listening: audio is being taken. A failure before that is not a try.
    @ObservationIgnored private var started = false

    /// - Parameter audio: told at once, with the switch stored on, to set the recording category at launch; made
    ///   before the players, whose first `activate` sets it.
    /// - Parameter voice: the arm's spoken-move numbers (`RobotProfile.voice`): which amounts count as the same
    ///   distance, and the distances the repeat-back says.
    init(
        on: Bool, voice: VoiceProfile?, recognizer: AxisSpeechRecognizing, access: VoiceCheckAccessing,
        audio: VoiceCheckAudioSession
    ) {
        self.on = on
        check = VoiceCheck(voice: voice)
        openedOn = on
        self.recognizer = recognizer
        self.access = access
        if on { audio.recordAtLaunch { [weak self] in self?.recordingAtLaunch = $0 } }
        recognizer.onEvent = { [weak self] epoch, event in self?.recognition(epoch: epoch, event: event) }
        if on { findReadiness() }
    }

    deinit { recognizer.stop() }

    /// Why the check waits for the app to be opened again, while the switch is on.
    enum Reopen: Equatable {
        /// The switch was off when the app was opened, so the launch set playback.
        case turnedOnAfterOpening
        /// The launch could not set the recording category (the microphone was busy, as during a call).
        case microphoneUnavailable
    }

    /// Nil while the switch is off, or when the launch set the recording category with it on.
    var reopen: Reopen? {
        guard on else { return nil }
        if !openedOn { return .turnedOnAfterOpening }
        return recordingAtLaunch == false ? .microphoneUnavailable : nil
    }

    /// The mic button shows, and a listen can start, only while all four hold: the switch is on now, it was on when
    /// the app was opened, the launch set the recording category, and the phone is ready. Turning the switch off hides
    /// it at once.
    var showsMic: Bool { on && openedOn && recordingAtLaunch == true && readiness == .ready }

    /// Turns the switch; on asks for the permissions not yet answered. `save` false only for tests.
    func setOn(_ value: Bool, save: Bool = true) {
        guard value != on else { return }
        on = value
        if save { UserDefaults.standard.set(value, forKey: Self.key) }
        record("switch", ["on": value])
        if value {
            findReadiness()
        } else {
            cancel(reason: "switch_off")
            stopRepeatBack("switch_off")
            readiness = nil
            notice = nil
        }
    }

    /// The app is in front again: the permissions are read again, so allowing them in the iPhone's Settings shows
    /// without turning the switch. A prompt still open is left to answer.
    func appBecameActive() {
        guard on, let found = access.current(), found != readiness else { return }
        readiness = found
        record("readiness", ["readiness": found.rawValue])
    }

    private func findReadiness() {
        readiness = access.current()
        guard readiness == nil else { return }
        access.request { [weak self] found in
            guard let self, self.on else { return }
            self.readiness = found
            self.record("readiness", ["readiness": found.rawValue])
        }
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
        epoch += 1
        heard = nil
        changedAt = nil
        final = nil
        reachedLimit = false
        started = false
        notice = nil
        listening = true
        record("listen_started", ["round": prompt.round.rawValue, "index": prompt.index + 1])
        recognizer.start(epoch: epoch, language: SystemVoiceCheckAccess.language)
    }

    /// Ends a listen in progress without counting it: an input, leaving the screen, the switch.
    func cancel(reason: String) {
        stopListening(reason: reason)
    }

    /// One of the app's cues is about to play: a listen in progress stops at once, uncounted.
    func cueStarting() {
        stopListening(reason: "cue_audio")
    }

    /// The operating screen went away or the app left the front: a listen ends uncounted and a repeat-back is not
    /// said, even one the synthesiser already holds.
    func leave(reason: String) {
        cancel(reason: reason)
        stopRepeatBack(reason)
    }

    private func stopListening(reason: String) {
        guard listening else { return }
        listening = false
        recognizer.stop()
        notice = .stopped
        record("listen_cancelled", ["reason": reason])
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

    private func recognition(epoch: Int, event: AxisSpeechEvent) {
        guard listening, epoch == self.epoch else { return }
        switch event {
        case .listening:
            started = true
        case .reachedLimit:
            reachedLimit = true
        case .transcript(let text, let final, _):
            let at = now()
            if final {
                // Only the partial texts before it start the time; the final result itself never does. The try is
                // counted once the recogniser says how the listen ended, which follows at once.
                self.final = (text, changedAt.map { Int(((at - $0) * 1000).rounded()) })
                return
            }
            if text != heard {
                heard = text
                changedAt = at
            }
        case .ended(let reason):
            switch reason {
            case .noSpeech:
                // Whatever partial came before, the recogniser heard no speech: nothing heard.
                finish(heard: "", latencyMs: nil, reason: reason)
            case .cancelled:
                finish(heard: heard ?? "", latencyMs: nil, reason: reason, failure: reason.rawValue)
            case .finalResult, .phraseEnd, .limit:
                // With no final result the last partial counts, untimed; with no text at all, nothing heard.
                finish(heard: final?.text ?? heard ?? "", latencyMs: final?.latencyMs, reason: reason)
            }
        case .failed(let failure):
            if failure == .permission { readiness = .refused }
            if started {
                finish(heard: heard ?? "", latencyMs: nil, reason: nil, failure: failure.rawValue)
            } else {
                couldNotStart(failure)
            }
        }
    }

    /// Listening failed before the recogniser took any audio (Siri and Dictation off, no recogniser, the audio engine
    /// would not start, a permission): not a try. The prompt stays, the gate counts nothing, the card says so, and the
    /// event is recorded and sent as its own kind, with its own count on the summary.
    private func couldNotStart(_ failure: AxisSpeechFailure) {
        listening = false
        recognizer.stop()
        check.listenDidNotStart()
        notice = .couldNotStart(failure.rawValue)
        record(
            "not_started",
            [
                "failure": failure.rawValue, "not_started": check.notStarted,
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

    /// Counts the listen that ended: how it ended comes from the recogniser (`reason`, nil for a failure); a failure
    /// counts as listening failed. A listen whose audio ran to the limit is counted as having reached it, and not
    /// timed, whatever the recogniser said afterwards (final result, no speech, failure).
    private func finish(heard text: String, latencyMs: Int?, reason: AxisSpeechEnd?, failure: String? = nil) {
        listening = false
        recognizer.stop()
        guard
            let one = check.record(
                heard: text, latencyMs: latencyMs, reachedLimit: reachedLimit || reason == .limit, failure: failure)
        else { return }
        lastTry = one
        notice = nil
        var details = Self.details(one)
        details["ended_by"] = reason?.rawValue ?? "failure"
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
