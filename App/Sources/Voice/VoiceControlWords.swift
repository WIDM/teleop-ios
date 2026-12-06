import Foundation
import TeleopCore

/// The words of voice fine control in Settings. A sentence that is word for word the voice check's uses the check's
/// key; one that would name the test has its own.
enum VoiceControlWords {
    /// The Settings row's line under the switch: what it does while off; once on, whether the phone is ready (ready in
    /// the words of the continuous setting: one press listens on, or one press listens once), and while the feature
    /// waits for the app to be opened again, that line in place of the ready text, or under the readiness line.
    static func status(
        on: Bool, readiness: VoiceCheckReadiness?, reopen: VoiceCheckModel.Reopen? = nil, continuous: Bool = true
    ) -> String {
        guard on else { return L10n.string("voice_control.status.off") }
        let line: String
        switch readiness {
        case nil: line = L10n.string("voice_check.status.asking")
        case .ready:
            line = L10n.string(continuous ? "voice_control.status.ready_continuous" : "voice_control.status.ready_tap")
        case .refused: line = L10n.string("voice_check.status.refused")
        case .unsupported: line = L10n.string("voice_control.status.unsupported")
        }
        guard let reopen else { return line }
        let again = L10n.string(
            reopen == .turnedOnAfterOpening
                ? "voice_check.status.reopen_turned_on" : "voice_check.status.reopen_microphone")
        return readiness == .ready ? again : line + "\n" + again
    }
}

extension VoiceControlWords {
    /// The words of one row of the Voice page's 「可以說的話」: its phrases, each quoted; what they do on this arm, with
    /// the profile's distances; and the other words that mean the same, nil when there are none.
    static func phraseRow(_ row: VoicePhraseRow, voice: VoiceProfile) -> (
        phrases: String, meaning: String, others: String?
    ) {
        let separator = L10n.string("settings.voice_phrases.separator")
        let phrases = row.phrases.map { String(format: L10n.string("settings.voice_phrases.phrase"), $0.text) }
            .joined(separator: separator)
        let meaning: String
        switch row.meaning {
        case .moveLittle:
            meaning = String(
                format: L10n.string("settings.voice_phrases.move_little"), VoiceCheckWords.centimetres(voice.littleM))
        case .moveCentimetres: meaning = L10n.string("settings.voice_phrases.move_centimetres")
        case .again:
            meaning = String(
                format: L10n.string("settings.voice_phrases.again"), VoiceCheckWords.centimetres(voice.againM))
        case .jaws: meaning = L10n.string("settings.voice_phrases.jaws")
        }
        let others =
            row.otherWords.isEmpty
            ? nil
            : String(format: L10n.string("settings.voice_phrases.others"), row.otherWords.joined(separator: separator))
        return (phrases, meaning, others)
    }

    /// The control's first line: what the app does or wants. A command's is the repeat-back sentence, with the
    /// distance from the arm's profile, never the amount word heard; a refusal's comes from the typed refusal.
    static func line1(_ result: VoiceControlResult, voice: VoiceProfile?) -> String {
        switch result.outcome {
        case .ready: return L10n.string("voice_control.ready")
        case .listening: return L10n.string("voice_control.listening")
        case .accepted(let command): return VoiceCheckWords.repeatBack(command, voice: voice)
        case .refused(let refusal): return refusalLine(refusal, largestStepM: voice?.maxStepM)
        case .notUnderstood, .listeningAfterMiss: return notUnderstood(heard: result.heard)
        case .paused: return L10n.string("voice_control.paused")
        case .nothingHeard: return L10n.string("voice_control.nothing_heard")
        case .brokeOff: return L10n.string("voice_control.say_again")
        case .couldNotStart: return L10n.string("voice_control.could_not_start")
        case .held: return OperatingWords.reason(.letGoFirst)
        case .notNow: return L10n.string("voice_control.not_now")
        case .stoppedShort: return L10n.string("voice_control.stopped_short")
        }
    }

    /// The most characters of a text heard that the not-understood line shows; a longer one is cut and ends in 「…」.
    static let heardShownMax = 8

    /// 「沒聽懂「<heard>」」, the text cut to `heardShownMax` characters and 「…」; 「沒聽懂」 alone with no text heard.
    static func notUnderstood(heard: String?) -> String {
        guard let heard, !heard.isEmpty else { return L10n.string("voice_control.not_understood") }
        let shown = heard.count > heardShownMax ? String(heard.prefix(heardShownMax)) + "…" : heard
        return String(format: L10n.string("voice_control.not_understood_heard"), shown)
    }

    /// The control's second line: what it heard, or `example`, the phrase to try, while the control waits for one.
    static func line2(_ result: VoiceControlResult, example: VoiceCommand) -> String {
        switch result.outcome {
        case .ready, .nothingHeard, .listening, .notUnderstood, .listeningAfterMiss:
            return String(format: L10n.string("voice_control.example"), example.canonicalPhrase)
        case .accepted, .refused, .stoppedShort:
            return String(format: L10n.string("voice_control.heard"), result.heard ?? "")
        case .couldNotStart(let failure):
            return failure == .unavailable ? L10n.string("voice_control.siri_dictation") : ""
        case .brokeOff, .held, .notNow, .paused: return ""
        }
    }

    /// Whether the second line names an example for this outcome: what the example's rotation counts.
    static func showsExample(_ outcome: VoiceControlResult.Outcome) -> Bool {
        switch outcome {
        case .ready, .nothingHeard, .listening, .notUnderstood, .listeningAfterMiss: return true
        case .accepted, .refused, .stoppedShort, .couldNotStart, .brokeOff, .held, .notNow, .paused: return false
        }
    }

    /// Why the door refused, from the typed refusal: a switch with no default, never what the screen shows now.
    static func refusalLine(_ refusal: SpokenRefusal, largestStepM: Double?) -> String {
        switch refusal {
        case .voice(.sayDirectionFirst): return L10n.string("voice_control.direction_first")
        case .voice(.longerThanLargestStep):
            guard let largestStepM else { return L10n.string("voice_control.not_now") }
            return String(format: L10n.string("voice_control.at_most"), VoiceCheckWords.centimetres(largestStepM))
        case .tooFarFromTarget: return L10n.string("voice_control.too_far")
        case .input(let reason): return OperatingWords.reason(OperatingController.refusal(reason))
        case .wait: return OperatingWords.reason(.notReady)
        case .alreadyGripping: return L10n.string("voice_control.already_gripping")
        case .notStarted(let reason):
            return reason.map(OperatingWords.reason) ?? L10n.string("voice_control.not_now")
        case .engaged: return OperatingWords.reason(.letGoFirst)
        case .notOperating: return L10n.string("voice_control.not_now")
        case .voice(.noDistance), .voice(.notAvailable), .notAvailable, .notInThisMode:
            return L10n.string("voice_control.not_now")
        }
    }
}
