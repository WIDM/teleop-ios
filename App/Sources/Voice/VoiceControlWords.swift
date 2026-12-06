import Foundation
import TeleopCore

/// The words of voice fine control in Settings. A sentence that is word for word the voice check's uses the check's
/// key; one that would name the test has its own.
enum VoiceControlWords {
    /// The Settings row's line under the switch: what it does while off; once on, whether the phone is ready, and
    /// while the feature waits for the app to be opened again, that line in place of the ready text, or under the
    /// readiness line.
    static func status(on: Bool, readiness: VoiceCheckReadiness?, reopen: VoiceCheckModel.Reopen? = nil) -> String {
        guard on else { return L10n.string("voice_control.status.off") }
        let line: String
        switch readiness {
        case nil: line = L10n.string("voice_check.status.asking")
        case .ready: line = L10n.string("voice_control.status.ready")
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
    /// The control's first line: what the app does or wants. A command's is the repeat-back sentence, with the
    /// distance from the arm's profile, never the amount word heard; a refusal's comes from the typed refusal.
    static func line1(_ result: VoiceControlResult, voice: VoiceProfile?) -> String {
        switch result.outcome {
        case .ready: return L10n.string("voice_control.ready")
        case .listening: return L10n.string("voice_control.listening")
        case .accepted(let command): return VoiceCheckWords.repeatBack(command, voice: voice)
        case .refused(let refusal): return refusalLine(refusal, largestStepM: voice?.maxStepM)
        case .notUnderstood, .listeningAfterMiss: return L10n.string("voice_control.not_understood")
        case .paused: return L10n.string("voice_control.paused")
        case .nothingHeard: return L10n.string("voice_control.nothing_heard")
        case .brokeOff: return L10n.string("voice_control.say_again")
        case .couldNotStart: return L10n.string("voice_control.could_not_start")
        case .held: return OperatingWords.reason(.letGoFirst)
        case .notNow: return L10n.string("voice_control.not_now")
        case .stoppedShort: return L10n.string("voice_control.stopped_short")
        }
    }

    /// The control's second line: what it heard, or an example of what to say.
    static func line2(_ result: VoiceControlResult) -> String {
        switch result.outcome {
        case .ready, .nothingHeard: return L10n.string("voice_control.example")
        case .accepted, .refused, .notUnderstood, .stoppedShort:
            return String(format: L10n.string("voice_control.heard"), result.heard ?? "")
        case .listeningAfterMiss:
            // A listen that broke off has no text to show.
            return result.heard.map { String(format: L10n.string("voice_control.heard"), $0) } ?? ""
        case .couldNotStart(let failure):
            return failure == .unavailable ? L10n.string("voice_control.siri_dictation") : ""
        case .listening, .brokeOff, .held, .notNow, .paused: return ""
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
