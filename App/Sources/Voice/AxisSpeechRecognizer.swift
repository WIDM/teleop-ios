import AVFoundation
import Foundation
import Speech
import TeleopCore

/// Errors are operator-visible; no remote speech fallback is used.
enum AxisSpeechFailure: String, Error {
    case permission, unavailable, audio, interrupted, unsupportedTool
}

/// How a listen ended, as the recogniser knows it.
enum AxisSpeechEnd: String {
    /// The recogniser gave its final result on its own.
    case finalResult = "final_result"
    /// The audio was ended after a partial text that is one of the vocabulary's phrases (`phraseEndWait`).
    case phraseEnd = "phrase_end"
    /// The audio was ended at the limit, `VoiceAxisEndpoint.listenLimit` after the start.
    case limit
    /// The recogniser reported that it heard no speech.
    case noSpeech = "no_speech"
    /// The system cancelled the recognition (the app's own stops are never reported).
    case cancelled
}

enum AxisSpeechEvent {
    case listening
    /// The voice check's vocabulary only: the audio ran to the limit and was ended there. How the recognition ended
    /// follows (`ended` or `failed`); the listen counts as having reached the limit whatever that is.
    case reachedLimit
    case transcript(String, final: Bool, capturedAt: TimeInterval)
    /// After the final result, if one came, and once a listen is over for any reason but a failure.
    case ended(AxisSpeechEnd)
    case failed(AxisSpeechFailure)
}

/// What a listen asks of the system: the on-device recogniser, the two permissions, and taking and recognising the
/// audio. The device's (`device`), or a test's stand-in.
struct AxisSpeechSystem {
    /// The recogniser for a language when it is available and runs on the device; nil otherwise.
    var recognizer: (String) -> SFSpeechRecognizer?
    /// Asks for speech recognition; true when authorised. Its answer may come on any queue.
    var authorize: (@escaping (Bool) -> Void) -> Void
    /// Asks for the microphone; true when allowed. Its answer may come on any queue.
    var recordPermission: (@escaping (Bool) -> Void) -> Void
    /// Tests: takes the audio in place of the device's microphone and recogniser, sending the listen's events on the
    /// main queue (`listening`, then texts, then how it ended). Nil: the device's.
    var takeAudio: ((_ send: @escaping (AxisSpeechEvent) -> Void) -> Void)?

    static let device = AxisSpeechSystem(
        recognizer: { language in
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
                recognizer.isAvailable, recognizer.supportsOnDeviceRecognition
            else { return nil }
            return recognizer
        },
        authorize: { done in SFSpeechRecognizer.requestAuthorization { done($0 == .authorized) } },
        recordPermission: { done in AVAudioSession.sharedInstance().requestRecordPermission(done) },
        takeAudio: nil)
}

protocol AxisSpeechRecognizing: AnyObject {
    var onEvent: ((Int, AxisSpeechEvent) -> Void)? { get set }
    /// `timing`: how long the listen may last; a session's listens ask for the session timing.
    func start(epoch: Int, language: String, timing: VoiceAxisEndpoint.Timing)
    func stop()
}

extension AxisSpeechRecognizing {
    /// A tap's listen, with 1.8.0's timing: the voice check and the hidden axis control.
    func start(epoch: Int, language: String) { start(epoch: epoch, language: language, timing: .tap) }
}

/// The on-device recogniser behind the hidden axis control and the voice check. Each instance listens for one
/// vocabulary: its phrases are the recogniser's hints and end listening early.
final class AxisSpeechRecognizer: AxisSpeechRecognizing {
    var onEvent: ((Int, AxisSpeechEvent) -> Void)?
    private let vocabulary: VoiceAxisEndpoint.Vocabulary
    /// Whether each listen sets the audio session to recording first (the hidden axis control). The voice check's
    /// listens change no category: the launch set recording when its switch was stored on, and the session is held so
    /// for the rest of the run, whatever the switch does after.
    private let preparesAudio: Bool
    private let system: AxisSpeechSystem
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var epoch: Int?
    private var tapInstalled = false
    private var endpoint: VoiceAxisEndpoint?
    /// The timing the newest listen asked for.
    private var timing = VoiceAxisEndpoint.Timing.tap
    private var ending: DispatchWorkItem?
    private var timeout: DispatchWorkItem?
    /// What ended the audio of this listen, once a deadline did.
    private var audioEndedBy: AxisSpeechEnd?
    private var interruption: NSObjectProtocol?

    init(
        vocabulary: VoiceAxisEndpoint.Vocabulary = .axisSelection, preparesAudio: Bool = true,
        system: AxisSpeechSystem = .device
    ) {
        self.vocabulary = vocabulary
        self.preparesAudio = preparesAudio
        self.system = system
        interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let epoch = self.epoch,
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                AVAudioSession.InterruptionType(rawValue: raw) == .began
            else { return }
            self.finish(epoch, event: .failed(.interrupted))
        }
    }

    deinit {
        ending?.cancel()
        timeout?.cancel()
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        task?.cancel()
        engine.stop()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0) }
    }

    func start(epoch: Int, language: String, timing: VoiceAxisEndpoint.Timing) {
        stop()
        self.epoch = epoch
        self.timing = timing
        guard let recognizer = system.recognizer(language) else {
            finish(epoch, event: .failed(.unavailable))
            return
        }
        system.authorize { [weak self] authorized in
            DispatchQueue.main.async {
                guard let self, self.epoch == epoch else { return }
                guard authorized else { self.finish(epoch, event: .failed(.permission)); return }
                self.system.recordPermission { [weak self] allowed in
                    DispatchQueue.main.async {
                        guard let self, self.epoch == epoch else { return }
                        guard allowed else { self.finish(epoch, event: .failed(.permission)); return }
                        guard self.preparesAudio else {
                            self.begin(epoch: epoch, recognizer: recognizer)
                            return
                        }
                        CueAudioSession.prepareRecording { [weak self] ready in
                            guard let self, self.epoch == epoch else { return }
                            guard ready else { self.finish(epoch, event: .failed(.audio)); return }
                            self.begin(epoch: epoch, recognizer: recognizer)
                        }
                    }
                }
            }
        }
    }

    static func makeRequest(
        language: String, vocabulary: VoiceAxisEndpoint.Vocabulary = .axisSelection
    ) -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .confirmation
        switch vocabulary {
        case .axisSelection:
            request.contextualStrings =
                TranslationAxis.speechContext(for: language) + VoiceAction.speechContext(for: language)
        case .voiceCommands:
            request.contextualStrings = VoiceCommand.contextualStrings
        }
        return request
    }

    /// The errors of a recognition the system cancelled.
    static let cancelErrors: Set<String> = ["kLSRErrorDomain/301", "kAFAssistantErrorDomain/216"]

    static func completion(
        for error: Error, vocabulary: VoiceAxisEndpoint.Vocabulary = .axisSelection
    ) -> AxisSpeechEvent {
        let error = error as NSError
        // See the error codes documented on SFSpeechRecognitionTask.error. Only 1110 ("No speech detected") means
        // nothing was heard; 203 is a failed recognition, like any other error.
        switch (error.domain, error.code) {
        case ("kAFAssistantErrorDomain", 1110): return .ended(.noSpeech)
        case ("kAFAssistantErrorDomain", 1700): return .failed(.permission)
        default: break
        }
        // The hidden axis control keeps its own rule: anything else is a failure.
        guard vocabulary == .voiceCommands else { return .failed(.unavailable) }
        if cancelErrors.contains("\(error.domain)/\(error.code)") { return .ended(.cancelled) }
        return .failed(.unavailable)
    }

    /// Takes the audio: the device's microphone and recogniser, or the test's `takeAudio`, whose events of another
    /// listen are dropped and whose end finishes this one as the device's would.
    private func begin(epoch: Int, recognizer: SFSpeechRecognizer) {
        guard let takeAudio = system.takeAudio else { return capture(epoch: epoch, recognizer: recognizer) }
        takeAudio { [weak self] event in
            guard let self, self.epoch == epoch else { return }
            switch event {
            case .ended, .failed: self.finish(epoch, event: event)
            case .listening, .reachedLimit, .transcript: self.onEvent?(epoch, event)
            }
        }
    }

    private func capture(epoch: Int, recognizer: SFSpeechRecognizer) {
        let request = Self.makeRequest(language: recognizer.locale.identifier, vocabulary: vocabulary)
        self.request = request
        let started = ProcessInfo.processInfo.systemUptime
        let endpoint = VoiceAxisEndpoint(startedAt: started, vocabulary: vocabulary, timing: timing)
        self.endpoint = endpoint
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.epoch == epoch else { return }
                if let result {
                    let last = result.bestTranscription.segments.last
                    let captured = started + (last.map { $0.timestamp + $0.duration } ?? 0)
                    self.onEvent?(
                        epoch,
                        .transcript(
                            result.bestTranscription.formattedString,
                            final: result.isFinal, capturedAt: captured))
                    guard self.epoch == epoch else { return }
                    if result.isFinal {
                        self.finish(epoch, event: .ended(self.audioEndedBy ?? .finalResult))
                        return
                    }
                    if let deadlines = self.endpoint?.deadlines(
                        for: result.bestTranscription.formattedString, capturedAt: captured,
                        now: ProcessInfo.processInfo.systemUptime)
                    {
                        self.schedule(deadlines, epoch: epoch)
                    }
                }
                if let error {
                    self.finish(epoch, event: Self.completion(for: error, vocabulary: self.vocabulary))
                }
            }
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { finish(epoch, event: .failed(.audio)); return }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        tapInstalled = true
        engine.prepare()
        do { try engine.start() } catch { finish(epoch, event: .failed(.audio)); return }
        onEvent?(epoch, .listening)
        schedule(endpoint.hardDeadlines, epoch: epoch)
    }

    private func schedule(_ deadlines: VoiceAxisEndpoint.Deadlines, epoch: Int) {
        ending?.cancel()
        timeout?.cancel()
        let now = ProcessInfo.processInfo.systemUptime
        let reason: AxisSpeechEnd = deadlines.reason == .phraseEnd ? .phraseEnd : .limit
        if tapInstalled {
            let ending = DispatchWorkItem { [weak self] in
                guard let self, self.epoch == epoch else { return }
                self.audioEndedBy = reason
                self.endCapture()
                self.request?.endAudio()
                if reason == .limit, self.vocabulary == .voiceCommands { self.onEvent?(epoch, .reachedLimit) }
            }
            self.ending = ending
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadlines.endAudioAt - now), execute: ending)
        }
        let timeout = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.finish(epoch, event: .ended(self.audioEndedBy ?? .limit))
        }
        self.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadlines.finishAt - now), execute: timeout)
    }

    private func finish(_ epoch: Int, event: AxisSpeechEvent) {
        guard self.epoch == epoch else { return }
        stop()
        onEvent?(epoch, event)
    }

    private func endCapture() {
        engine.stop()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    func stop() {
        epoch = nil
        endpoint = nil
        audioEndedBy = nil
        ending?.cancel()
        timeout?.cancel()
        ending = nil
        timeout = nil
        endCapture()
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
    }
}
