import Foundation
import TeleopCore

/// The voice check's words in the app's language. The phrases to read stay as the table writes them, in Chinese.
enum VoiceCheckWords {
    /// The app's own end-of-phrase wait, which every timed try includes, in milliseconds.
    static var endWaitMs: Int { Int((VoiceAxisEndpoint.phraseEndWait * 1000).rounded()) }
    /// The recogniser's limit, in seconds.
    static var limitSeconds: Int { Int(VoiceAxisEndpoint.listenLimit) }

    static func number(_ value: Double) -> String {
        String(format: "%g", value)
    }

    /// A distance in metres, written in centimetres.
    static func centimetres(_ metres: Double) -> String {
        number(metres * 100)
    }

    static func direction(_ direction: VoiceDirection) -> String {
        switch direction {
        case .forward: return L10n.string("voice_check.direction.forward")
        case .back: return L10n.string("voice_check.direction.back")
        case .left: return L10n.string("voice_check.direction.left")
        case .right: return L10n.string("voice_check.direction.right")
        case .up: return L10n.string("voice_check.direction.up")
        case .down: return L10n.string("voice_check.direction.down")
        }
    }

    /// What a command means, for round 2's prompt and the result line: 往前，一點 / forward, a little. In Chinese each
    /// meaning, said as it is written, is a wording the table accepts for that command, so round 2 never invites
    /// words the table refuses as if they were the expected ones.
    static func meaning(_ command: VoiceCommand) -> String {
        switch command {
        case .move(let to, .little):
            return String(format: L10n.string("voice_check.meaning.little"), direction(to))
        case .move(let to, .centimetres(let n)):
            return String(format: L10n.string("voice_check.meaning.move"), direction(to), number(Double(n)))
        case .again:
            return L10n.string("voice_check.meaning.again")
        case .gripper(.close): return L10n.string("voice_check.meaning.close")
        case .gripper(.open): return L10n.string("voice_check.meaning.open")
        }
    }

    /// The sentence the feature will say back before it moves: 前進 1 公分。 The distances of "a little" and "a little
    /// more" are the arm's (`voice`); with no `voice` section those two have no distance, and the sentence is the
    /// phrase's own meaning.
    static func repeatBack(_ command: VoiceCommand, voice: VoiceProfile?) -> String {
        switch command {
        case .move(let to, .centimetres(let n)):
            return String(format: sayMove(to), number(Double(n)))
        case .move(let to, .little):
            guard let voice else { return meaning(command) }
            return String(format: sayMove(to), centimetres(voice.littleM))
        case .again:
            guard let voice else { return meaning(command) }
            return String(format: L10n.string("voice_check.say.again"), centimetres(voice.againM))
        case .gripper(.close): return L10n.string("voice_check.say.close")
        case .gripper(.open): return L10n.string("voice_check.say.open")
        }
    }

    /// The repeat-back sentence of a move, with the distance left to fill in. The words are those of the phrases to
    /// read (前進, 後退), not of round 2's meanings (往前, 往後).
    private static func sayMove(_ direction: VoiceDirection) -> String {
        switch direction {
        case .forward: return L10n.string("voice_check.say.forward")
        case .back: return L10n.string("voice_check.say.back")
        case .left: return L10n.string("voice_check.say.left")
        case .right: return L10n.string("voice_check.say.right")
        case .up: return L10n.string("voice_check.say.up")
        case .down: return L10n.string("voice_check.say.down")
        }
    }

    static func prompt(_ prompt: VoiceCheck.Prompt) -> String {
        switch prompt.round {
        case .read:
            return String(
                format: L10n.string("voice_check.prompt.read"), prompt.meant.canonicalPhrase, prompt.index + 1,
                prompt.count)
        case .ownWords:
            return String(
                format: L10n.string("voice_check.prompt.own_words"), meaning(prompt.meant), prompt.index + 1,
                prompt.count)
        }
    }

    static func outcome(_ outcome: VoiceCheck.Outcome) -> String {
        switch outcome {
        case .right: return L10n.string("voice_check.outcome.right")
        case .wrongCommand: return L10n.string("voice_check.outcome.wrong_command")
        case .notUnderstood: return L10n.string("voice_check.outcome.not_understood")
        case .nothingHeard: return L10n.string("voice_check.outcome.nothing_heard")
        case .listeningFailed: return L10n.string("voice_check.outcome.listening_failed")
        }
    }

    /// Heard 「前進一點」 → forward, a little · right · 420 ms
    /// Heard nothing → nothing heard, counted.
    /// Listening failed (audio) → listening failed, counted.
    static func result(_ one: VoiceCheck.Try) -> String {
        if one.outcome == .nothingHeard { return L10n.string("voice_check.result_nothing_heard") }
        if let failure = one.failure {
            return String(format: L10n.string("voice_check.result_listening_failed"), failure)
        }
        let parsed = one.parsed.map(meaning) ?? L10n.string("voice_check.parsed_nothing")
        let latency =
            one.reachedLimit
            ? String(format: L10n.string("voice_check.latency_limit"), limitSeconds)
            : one.latencyMs.map { String(format: L10n.string("voice_check.latency"), $0) }
                ?? L10n.string("voice_check.latency_none")
        return String(format: L10n.string("voice_check.result"), one.heard, parsed, outcome(one.outcome), latency)
    }

    static func counts(_ counts: VoiceCheck.Counts, round: VoiceCheck.Round) -> String {
        String(
            format: L10n.string(round == .read ? "voice_check.summary.read" : "voice_check.summary.own_words"),
            counts.right, counts.wrongCommand, counts.notUnderstood)
    }

    /// The lines of the summary at the end, as the operating screen's card shows them: round 2's misses as their
    /// number, with where the list is.
    static func summary(_ summary: VoiceCheck.Summary) -> [String] {
        [L10n.string("voice_check.summary.title")] + counts(summary) + misses(summary.ownWordsMisses)
    }

    /// The summary on the Voice page, under its own header: the same lines without the title and the misses' number;
    /// the misses follow there one per line (`quoted`).
    static func counts(_ summary: VoiceCheck.Summary) -> [String] {
        let latency =
            summary.medianLatencyMs.flatMap { median in
                summary.worstLatencyMs.map {
                    String(
                        format: L10n.string("voice_check.summary.latency"), median, $0, endWaitMs,
                        summary.reachedLimit, limitSeconds)
                }
            }
            ?? String(
                format: L10n.string("voice_check.summary.latency_none"), endWaitMs, summary.reachedLimit, limitSeconds)
        return [
            counts(summary.read, round: .read),
            counts(summary.ownWords, round: .ownWords),
            String(
                format: L10n.string("voice_check.summary.nothing_heard"), summary.read.nothingHeard,
                summary.ownWords.nothingHeard),
            String(
                format: L10n.string("voice_check.summary.listening_failed"), summary.read.listeningFailed,
                summary.ownWords.listeningFailed, summary.notStarted),
            latency,
            String(
                format: L10n.string(
                    summary.gatePassed ? "voice_check.summary.gate_passed" : "voice_check.summary.gate_failed"),
                summary.read.wrongCommand + summary.ownWords.wrongCommand, summary.redoneWrongCommand,
                summary.read.missed, summary.read.total),
        ]
    }

    /// How many of round 2's misses there are and where they are listed, on a line of its own when there are any.
    static func misses(_ heard: [String]) -> [String] {
        guard !heard.isEmpty else { return [] }
        return [String(format: L10n.string("voice_check.summary.own_words_misses"), heard.count)]
    }

    /// One of round 2's misses as heard, for its own line on the Voice page.
    static func quoted(_ heard: String) -> String {
        String(format: L10n.string("voice_check.summary.quoted"), heard)
    }

    static func notice(_ notice: VoiceCheckModel.Notice) -> String {
        switch notice {
        case .notNow: return L10n.string("voice_check.notice.not_now")
        case .stopped: return L10n.string("voice_check.notice.stopped")
        case .couldNotStart(let failure):
            // Only a recogniser that is not available points at Siri and Dictation.
            let key =
                failure == AxisSpeechFailure.unavailable.rawValue
                ? "voice_check.notice.could_not_start_siri" : "voice_check.notice.could_not_start"
            return String(format: L10n.string(key), failure)
        }
    }

    /// The Settings row's line under the switch; while the check waits for the app to be opened again, that line in
    /// place of the ready text, or under the readiness line.
    static func status(on: Bool, readiness: VoiceCheckReadiness?, reopen: VoiceCheckModel.Reopen? = nil) -> String {
        guard on else { return L10n.string("voice_check.status.off") }
        let line: String
        switch readiness {
        case nil: line = L10n.string("voice_check.status.asking")
        case .ready: line = L10n.string("voice_check.status.ready")
        case .refused: line = L10n.string("voice_check.status.refused")
        case .unsupported: line = L10n.string("voice_check.status.unsupported")
        }
        guard let reopen else { return line }
        let again = L10n.string(
            reopen == .turnedOnAfterOpening
                ? "voice_check.status.reopen_turned_on" : "voice_check.status.reopen_microphone")
        return readiness == .ready ? again : line + "\n" + again
    }
}
