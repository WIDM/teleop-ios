import AVFoundation
import Foundation
import Speech
import TeleopCore

/// Whether the voice check can listen on this phone.
enum VoiceCheckReadiness: String, Equatable {
    case ready
    /// The microphone or speech recognition was refused.
    case refused
    /// This phone cannot recognise Taiwan Mandarin on the device. The check never falls back to the network.
    case unsupported
}

/// The microphone and speech permissions and the on-device recogniser, behind a protocol so tests decide them.
protocol VoiceCheckAccessing: AnyObject {
    /// Nil while a permission has not been answered yet.
    func current() -> VoiceCheckReadiness?
    /// Asks for what has not been answered yet; `completion` runs on the main queue.
    func request(_ completion: @escaping (VoiceCheckReadiness) -> Void)
}

final class SystemVoiceCheckAccess: VoiceCheckAccessing {
    static let language = "zh-TW"

    private var recognisesOnDevice: Bool {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: Self.language)) else { return false }
        return recognizer.supportsOnDeviceRecognition
    }

    func current() -> VoiceCheckReadiness? {
        guard recognisesOnDevice else { return .unsupported }
        let speech = SFSpeechRecognizer.authorizationStatus()
        let microphone = AVAudioApplication.shared.recordPermission
        if speech == .denied || speech == .restricted || microphone == .denied { return .refused }
        if speech == .notDetermined || microphone == .undetermined { return nil }
        return .ready
    }

    func request(_ completion: @escaping (VoiceCheckReadiness) -> Void) {
        if let known = current() {
            completion(known)
            return
        }
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized else {
                DispatchQueue.main.async { completion(.refused) }
                return
            }
            AVAudioApplication.requestRecordPermission { allowed in
                DispatchQueue.main.async {
                    completion(allowed ? (self?.current() ?? .refused) : .refused)
                }
            }
        }
    }
}

/// UI tests only: `-voiceCheckReadiness ready|refused|unsupported` decides the access without a system prompt.
final class FixedVoiceCheckAccess: VoiceCheckAccessing {
    let readiness: VoiceCheckReadiness

    init(_ readiness: VoiceCheckReadiness) { self.readiness = readiness }

    func current() -> VoiceCheckReadiness? { readiness }

    func request(_ completion: @escaping (VoiceCheckReadiness) -> Void) { completion(readiness) }
}

/// UI tests only: `-voiceCheckHears <text>` stands in for the microphone. Each listen reports the text as a partial
/// result and then as the final one, a tenth of a second apart. Silent (`-voiceControlSilent YES`, text nil), each
/// listen reports that it listens and nothing else until it is stopped, so a session stays listening.
final class ScriptedVoiceRecognizer: AxisSpeechRecognizing {
    var onEvent: ((Int, AxisSpeechEvent) -> Void)?
    private let text: String?
    private var epoch: Int?

    init(hears text: String?) { self.text = text }

    func start(epoch: Int, language: String, timing: VoiceAxisEndpoint.Timing) {
        self.epoch = epoch
        onEvent?(epoch, .listening)
        guard let text else { return }
        let now = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.epoch == epoch else { return }
            onEvent?(epoch, .transcript(text, final: false, capturedAt: now))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self, self.epoch == epoch else { return }
                self.epoch = nil
                onEvent?(epoch, .transcript(text, final: true, capturedAt: now))
                onEvent?(epoch, .ended(.finalResult))
            }
        }
    }

    func stop() { epoch = nil }
}
