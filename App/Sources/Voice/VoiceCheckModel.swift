import Foundation
import Observation
import TeleopCore

/// The voice check: Settings' test switch, and the operating screen's mic button with its prompt and result lines.
/// Each tap listens once, on the device, for one phrase of the table; the try is counted, recorded and said back.
/// Nothing here moves the arm. Main queue only.
@Observable
final class VoiceCheckModel {
    static let key = "voiceCheck"

    enum Notice: Equatable {
        /// A tap while input is held, something moves, or the app is speaking.
        case notNow
        /// The listen ended with nothing heard; nothing was counted.
        case nothingHeard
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
    /// Puts the audio session back to playback, then calls back.
    @ObservationIgnored var endRecording: (@escaping () -> Void) -> Void = { $0() }

    @ObservationIgnored private let recognizer: AxisSpeechRecognizing
    @ObservationIgnored private let access: VoiceCheckAccessing
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var heard: String?
    @ObservationIgnored private var changedAt: TimeInterval?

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
            readiness = nil
            notice = nil
        }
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
        notice = nil
        listening = true
        record("listen_started", ["round": prompt.round.rawValue, "index": prompt.index + 1])
        recognizer.start(epoch: epoch, language: SystemVoiceCheckAccess.language)
    }

    /// Ends a listen in progress without counting it: an input, a cue, leaving the screen, the switch.
    func cancel(reason: String) {
        guard listening else { return }
        listening = false
        recognizer.stop()
        notice = .stopped
        record("listen_cancelled", ["reason": reason])
        endRecording {}
    }

    func redoLast() {
        guard !listening, !check.tries.isEmpty else { return }
        check.redoLast()
        lastTry = nil
        notice = nil
        record("redo", ["tries": check.tries.count])
    }

    func restart() {
        guard !listening else { return }
        check.restart()
        lastTry = nil
        notice = nil
        record("restart", [:])
    }

    private func recognition(epoch: Int, event: AxisSpeechEvent) {
        guard listening, epoch == self.epoch else { return }
        switch event {
        case .listening:
            break
        case .transcript(let text, let final, _):
            let at = now()
            if text != heard {
                heard = text
                changedAt = at
            }
            if final {
                let latency = changedAt.map { Int(((at - $0) * 1000).rounded()) }
                finish(heard: text, latencyMs: latency)
            }
        case .ended:
            if let heard, !heard.isEmpty {
                finish(heard: heard, latencyMs: nil)
            } else {
                listening = false
                recognizer.stop()
                notice = .nothingHeard
                record("listen_ended", ["heard": ""])
                endRecording {}
            }
        case .failed(let failure):
            listening = false
            recognizer.stop()
            notice = .failed(failure)
            if failure == .permission { readiness = .refused }
            record("listen_failed", ["reason": failure.rawValue])
            endRecording {}
        }
    }

    private func finish(heard text: String, latencyMs: Int?) {
        listening = false
        recognizer.stop()
        guard let one = check.record(heard: text, latencyMs: latencyMs) else { return }
        lastTry = one
        notice = nil
        var details: [String: Any] = [
            "round": one.round.rawValue,
            "index": one.index + 1,
            "meant": one.meant.code,
            "heard": one.heard,
            "parsed": one.parsed?.code ?? "none",
            "outcome": one.outcome.rawValue,
            // The request requires on-device recognition, and the recogniser does not start without it.
            "on_device": true,
        ]
        details["latency_ms"] = latencyMs ?? NSNull()
        record("try", details)
        if check.finished {
            let summary = check.summary
            record(
                "summary",
                [
                    "read_right": summary.read.right, "read_wrong_command": summary.read.wrongCommand,
                    "read_not_understood": summary.read.notUnderstood,
                    "own_right": summary.ownWords.right, "own_wrong_command": summary.ownWords.wrongCommand,
                    "own_not_understood": summary.ownWords.notUnderstood,
                    "median_latency_ms": summary.medianLatencyMs ?? NSNull(),
                    "worst_latency_ms": summary.worstLatencyMs ?? NSNull(), "gate_passed": summary.gatePassed,
                ])
        }
        let sentence = one.parsed.map(VoiceCheckWords.repeatBack)
        endRecording { [weak self] in
            if let sentence { self?.speak(sentence) }
        }
    }
}
