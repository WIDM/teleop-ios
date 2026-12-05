import Foundation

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
