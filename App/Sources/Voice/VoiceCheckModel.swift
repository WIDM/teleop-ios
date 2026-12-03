import Foundation
import Observation
import TeleopCore

/// The voice check: Settings' test switch, and the operating screen's mic button with its prompt and result lines.
/// Each tap listens once, on the device, for one phrase of the table; every listen that ends is a try, counted,
/// recorded and, when it parsed to a command, said back.
/// Nothing here moves the arm. Main queue only.
@Observable
final class VoiceCheckModel {
    static let key = "voiceCheck"

    enum Notice: Equatable {
        /// A tap while input is held, something moves, or the app is speaking.
        case notNow
        /// The listen was stopped by an input or a cue before it ended; nothing was counted.
        case stopped
        case failed(AxisSpeechFailure)
    }

    /// The switch in Settings, kept across launches.
    private(set) var on: Bool
    /// Nil while the switch is off or a permission prompt is open.
    private(set) var readiness: VoiceCheckReadiness?
    private(set) var check = VoiceCheck()
    private(set) var listening = false
    /// The newest try, for the result line; nil before the first or after a redo or restart.
    private(set) var lastTry: VoiceCheck.Try?
    private(set) var notice: Notice?

    /// Whether listening may start or go on: input idle and no cue audio (set by the app model).
    @ObservationIgnored var mayListen: () -> Bool = { false }
    @ObservationIgnored var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Says the repeat-back sentence through the app's speech.
    @ObservationIgnored var speak: (String) -> Void = { _ in }
    /// The phone's diagnostic record and, when on, telemetry: an event name and its details.
    @ObservationIgnored var record: (String, [String: Any]) -> Void = { _, _ in }
    /// Puts the audio session back to playback, then calls back with nil, or with what failed.
    @ObservationIgnored var endRecording: (@escaping (String?) -> Void) -> Void = { $0(nil) }
    /// Drops a switch to recording that has not been applied yet.
    @ObservationIgnored var abandonRecording: () -> Void = {}
    /// Whether any of the app's cue audio plays now; the session is never switched back while it does.
    @ObservationIgnored var cueAudioPlaying: () -> Bool = { false }
    /// Runs the work on the main queue after the delay in seconds.
    @ObservationIgnored var later: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    @ObservationIgnored private let recognizer: AxisSpeechRecognizing
    @ObservationIgnored private let access: VoiceCheckAccessing
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var heard: String?
    /// When the newest partial text changed; the final result never moves it.
    @ObservationIgnored private var changedAt: TimeInterval?
    /// When the recogniser reported that it captures.
    @ObservationIgnored private var listeningAt: TimeInterval?
    /// A listen has ended and the session still has to go back to playback.
    @ObservationIgnored private var playbackPending = false
    /// The switch back to playback was asked for and has not answered yet.
    @ObservationIgnored private var playbackAsked = false
    /// A later look at the cue audio is already waiting.
    @ObservationIgnored private var lookingAgain = false
    /// The repeat-back of the try just counted, said once the session is back on playback.
    @ObservationIgnored private var repeatBack: String?

    /// How often a pending switch back to playback looks again while cue audio plays, in seconds.
    static let cueAudioLook: TimeInterval = 0.25

    init(on: Bool, recognizer: AxisSpeechRecognizing, access: VoiceCheckAccessing) {
        self.on = on
        self.recognizer = recognizer
        self.access = access
        recognizer.onEvent = { [weak self] epoch, event in self?.recognition(epoch: epoch, event: event) }
        if on { findReadiness() }
    }

    deinit { recognizer.stop() }

    /// The mic button shows only while the switch is on and the phone is ready.
    var showsMic: Bool { on && readiness == .ready }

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
            dropRepeatBack()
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
        dropRepeatBack()
        epoch += 1
        heard = nil
        changedAt = nil
        listeningAt = nil
        notice = nil
        listening = true
        // This listen sets the session to recording itself, and its end asks for playback again.
        playbackPending = false
        record("listen_started", ["round": prompt.round.rawValue, "index": prompt.index + 1])
        recognizer.start(epoch: epoch, language: SystemVoiceCheckAccess.language)
    }

    /// Ends a listen in progress without counting it: an input, leaving the screen, the switch.
    func cancel(reason: String) {
        guard stopListening(reason: reason) else { return }
        backToPlayback(after: 0)
    }

    /// One of the app's cues is about to play: a listen in progress stops at once, uncounted, and the session is left
    /// as it is until no cue audio plays.
    func cueStarting() {
        // A repeat-back still waiting would play after the cue, late; it is dropped.
        dropRepeatBack()
        guard stopListening(reason: "cue_audio") else { return }
        backToPlayback(after: Self.cueAudioLook)
    }

    /// The operating screen went away or the app left the front: a listen ends uncounted and a waiting repeat-back is
    /// not said.
    func leave(reason: String) {
        cancel(reason: reason)
        dropRepeatBack()
    }

    private func dropRepeatBack() {
        repeatBack = nil
    }

    private func stopListening(reason: String) -> Bool {
        guard listening else { return false }
        listening = false
        recognizer.stop()
        abandonRecording()
        notice = .stopped
        record("listen_cancelled", ["reason": reason])
        return true
    }

    /// Asks for playback once no cue audio plays, looking first after `delay` seconds (0: on the next turn of the
    /// main queue, so a cue raised by the same input has started by then).
    private func backToPlayback(after delay: TimeInterval) {
        playbackPending = true
        lookAgain(after: delay)
    }

    private func lookAgain(after delay: TimeInterval) {
        guard !lookingAgain else { return }
        lookingAgain = true
        later(delay) { [weak self] in
            self?.lookingAgain = false
            self?.playbackWhenQuiet()
        }
    }

    private func playbackWhenQuiet() {
        guard playbackPending, !playbackAsked, !listening else { return }
        if cueAudioPlaying() {
            lookAgain(after: Self.cueAudioLook)
            return
        }
        playbackPending = false
        playbackAsked = true
        endRecording { [weak self] failure in
            guard let self else { return }
            playbackAsked = false
            let sentence = repeatBack
            repeatBack = nil
            if let failure {
                record("playback_failed", ["error": failure])
                return
            }
            if let sentence, !listening { speak(sentence) }
        }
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
        check.restart()
        dropRepeatBack()
        lastTry = nil
        notice = nil
        record("restart", [:])
    }

    private func recognition(epoch: Int, event: AxisSpeechEvent) {
        guard listening, epoch == self.epoch else { return }
        switch event {
        case .listening:
            listeningAt = now()
        case .transcript(let text, let final, _):
            let at = now()
            if final {
                // Only the partial texts before it start the time; the final result itself never does.
                let latency = changedAt.map { Int(((at - $0) * 1000).rounded()) }
                finish(heard: text, latencyMs: latency, at: at)
                return
            }
            if text != heard {
                heard = text
                changedAt = at
            }
        case .ended:
            // With no text at all the try counts as nothing heard.
            finish(heard: heard ?? "", latencyMs: nil, at: now())
        case .failed(let failure):
            listening = false
            recognizer.stop()
            notice = .failed(failure)
            if failure == .permission { readiness = .refused }
            record("listen_failed", ["reason": failure.rawValue])
            backToPlayback(after: 0)
        }
    }

    /// UI tests only (`-voiceCheckFinished YES`): a check already done, whose summary has every line it can have: a
    /// redone wrong command, round 1 misses of both kinds, and round 2 misses with text. Nothing is recorded.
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
            check.record(heard: heard, latencyMs: heard == prompt.meant.canonicalPhrase ? 650 : nil)
        }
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
            "latency_ms": one.latencyMs ?? NSNull(),
            "reached_limit": one.reachedLimit,
            // The request requires on-device recognition, and the recogniser does not start without it.
            "on_device": true,
        ]
    }

    /// Whether a listen that began capturing at `start` ran to the recogniser's limit by `end`, where the audio is
    /// ended whatever was said; a little earlier counts, since the capture began just before it was reported.
    static func reachedLimit(start: TimeInterval?, end: TimeInterval) -> Bool {
        guard let start else { return false }
        return end - start >= VoiceAxisEndpoint.listenLimit - 0.05
    }

    private func finish(heard text: String, latencyMs: Int?, at end: TimeInterval) {
        listening = false
        recognizer.stop()
        let limit = Self.reachedLimit(start: listeningAt, end: end)
        guard let one = check.record(heard: text, latencyMs: latencyMs, reachedLimit: limit) else {
            backToPlayback(after: 0)
            return
        }
        lastTry = one
        notice = nil
        record("try", Self.details(one))
        if check.finished {
            let summary = check.summary
            record(
                "summary",
                [
                    "read_right": summary.read.right, "read_wrong_command": summary.read.wrongCommand,
                    "read_not_understood": summary.read.notUnderstood,
                    "own_right": summary.ownWords.right, "own_wrong_command": summary.ownWords.wrongCommand,
                    "own_not_understood": summary.ownWords.notUnderstood,
                    "read_nothing_heard": summary.read.nothingHeard, "own_nothing_heard": summary.ownWords.nothingHeard,
                    "median_latency_ms": summary.medianLatencyMs ?? NSNull(),
                    "worst_latency_ms": summary.worstLatencyMs ?? NSNull(), "reached_limit": summary.reachedLimit,
                    "end_wait_ms": VoiceCheckWords.endWaitMs, "redone_wrong_command": summary.redoneWrongCommand,
                    "own_missed_heard": summary.ownWordsMisses, "gate_passed": summary.gatePassed,
                ])
        }
        repeatBack = one.parsed.map(VoiceCheckWords.repeatBack)
        backToPlayback(after: 0)
    }
}
