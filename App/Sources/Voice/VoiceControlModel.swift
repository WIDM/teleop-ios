import Foundation
import Observation

/// Voice fine control: Settings' switch "Voice fine control" (語音微調), kept as `voiceControl`, off by default. With
/// it on and the phone ready, a tap on the operating screen's microphone listens once through the shared
/// `VoiceListener` and the phrase heard goes to the spoken door. This model holds the switch and whether the feature
/// is ready to listen; it uses the listener's readiness and the launch's audio category, and changes neither.
/// On a profile with no `voice` section the feature is not offered and a stored switch counts as off. Main queue only.
@Observable
final class VoiceControlModel {
    static let key = "voiceControl"

    /// Whether the robot profile has a `voice` section; without one the door refuses every phrase, so there is no row
    /// and no control.
    let available: Bool
    /// The switch in Settings, kept across launches; always false when the feature is not available.
    private(set) var on: Bool

    /// The phone's diagnostic record of the switch: an event name and its details (`voice_control <event>`).
    @ObservationIgnored var record: (String, [String: Any]) -> Void = { _, _ in }
    /// The record of this feature's listens: an event name and its details (`voice_listen <event>`).
    @ObservationIgnored var listenRecord: (String, [String: Any]) -> Void = { _, _ in }

    @ObservationIgnored private let listener: VoiceListener

    /// - Parameter on: the stored switch; counts as off when `available` is false.
    init(on: Bool, available: Bool, listener: VoiceListener) {
        self.available = available
        self.on = on && available
        self.listener = listener
        if self.on { listener.switched(.control, on: true) }
    }

    /// Nil while the switch is off or a permission prompt is open.
    var readiness: VoiceCheckReadiness? { on ? listener.readiness : nil }

    /// Why the feature waits for the app to be opened again, while the switch is on: it was turned on in a run whose
    /// launch did not ask for the recording category, or the launch asked and did not get it.
    var reopen: VoiceCheckModel.Reopen? { listener.reopen(on: on) }

    /// The feature may listen: the profile has a `voice` section, the switch is on, the launch asked for the recording
    /// category and got it, and the phone is ready. The operating screen draws its control only while this holds (and
    /// the screen's own conditions do).
    var readyToListen: Bool { available && on && listener.ready }

    var listening: Bool { listener.isListening(for: .control) }

    /// Turns the switch; on asks for the permissions not yet answered. `save` false only for tests. Turning the other
    /// voice switch off first is the app model's (`AppModel.setVoiceSwitch`).
    func setOn(_ value: Bool, save: Bool = true) {
        guard value != on, available || !value else { return }
        on = value
        if save { UserDefaults.standard.set(value, forKey: Self.key) }
        record("switch", ["on": value])
        if !value { cancel(reason: "switch_off") }
        listener.switched(.control, on: value)
    }

    /// The listener found the readiness changed while this switch is on: a permission answer, or a reading on return
    /// to the app.
    func readinessFound(_ found: VoiceCheckReadiness) {
        record("readiness", ["readiness": found.rawValue])
    }

    /// Ends a listen of this feature in progress, handing back nothing: a cue, a volume key, an input, the screen or
    /// the app left, a scene reset, the camera stopped, the switch.
    func cancel(reason: String) {
        let listen = listener.number
        guard listener.cancel(.control) else { return }
        listenRecord("cancelled", ["n": listen, "reason": reason])
    }
}
