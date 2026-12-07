import AVFoundation
import TeleopCore
import XCTest
@testable import Teleop

// Stand-ins shared by the suites of the voice check and voice fine control: the recogniser the test speaks for, the
// speech player that starts nothing until told, the launch's choice of audio category, the audio session as
// `CueAudioSession` sets it, and the permissions.

/// A recogniser the test speaks for: it records each start and stop, and the test sends the results. It stays
/// listening until told. `laterTurn` sends what the test says on a later turn of the main queue, as the device's does;
/// `failsOnStart` fails inside the call that starts a listen, before any audio, as the device's can.
final class VoiceCheckEars: AxisSpeechRecognizing {
    var onEvent: ((Int, AxisSpeechEvent) -> Void)?
    var starts: [(epoch: Int, language: String, timing: VoiceAxisEndpoint.Timing)] = []
    var stops = 0
    var listening: Int?
    /// False: a start does not report that it is listening, as when it fails before taking any audio.
    var startsListening = true
    /// Sends each event on a later turn of the main queue in place of at once.
    var laterTurn = false
    /// Fails each start with this, inside `start`, before it reports listening.
    var failsOnStart: AxisSpeechFailure?
    /// Runs at the start of each `start`, so a test can see where it was called from.
    var onStartCall: (() -> Void)?
    func start(epoch: Int, language: String, timing: VoiceAxisEndpoint.Timing) {
        onStartCall?()
        starts.append((epoch, language, timing))
        listening = epoch
        if let failure = failsOnStart {
            onEvent?(epoch, .failed(failure))
            return
        }
        if startsListening { emit(epoch, .listening) }
    }
    func stop() {
        stops += 1
        listening = nil
    }
    /// A partial text, or the final result followed, as from the device's recogniser, by how the listen ended.
    func hear(_ text: String, final: Bool = false, endedBy end: AxisSpeechEnd = .finalResult) {
        let epoch = starts.last!.epoch
        emit(epoch, .transcript(text, final: final, capturedAt: 0))
        if final {
            if laterTurn {
                DispatchQueue.main.async { [weak self] in self?.onEvent?(epoch, .ended(end)) }
            } else if listening == epoch {
                onEvent?(epoch, .ended(end))
            }
        }
    }
    func send(_ event: AxisSpeechEvent) { emit(starts.last!.epoch, event) }
    /// An event of the listen numbered `epoch`, also one the app has stopped.
    func send(_ event: AxisSpeechEvent, epoch: Int) { emit(epoch, event) }
    private func emit(_ epoch: Int, _ event: AxisSpeechEvent) {
        if laterTurn {
            DispatchQueue.main.async { [weak self] in self?.onEvent?(epoch, event) }
        } else {
            onEvent?(epoch, event)
        }
    }
}

/// A speech synthesiser that takes each utterance and starts none until the test says: the stage between handing a
/// sentence over and its start. Once started, an utterance is being said until the test ends it (`finishSpeaking`) or
/// it is stopped; a report of its end can also come late (`reportLate`).
final class QueuedSpeech: SpeechPlaying {
    var onStarted: ((Int) -> Void)?
    var onFinished: ((Int) -> Void)?
    /// Handed over and not started, oldest first, with their text.
    var waiting: [(id: Int, text: String)] = []
    var started: [Int] = []
    var stopped: [Int] = []
    /// Every text handed over, in order.
    var handed: [String] = []
    /// The utterance being said, started and neither finished nor stopped.
    var speaking: Int?
    var finished: [Int] = []
    func speak(_ text: String, language: String, interrupt: Bool, id: Int) {
        waiting.append((id, text))
        handed.append(text)
    }
    func stop(id: Int) {
        if let index = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: index)
        } else if speaking == id {
            speaking = nil
        } else {
            return
        }
        stopped.append(id)
        onFinished?(id)
    }
    /// Starts the oldest utterance waiting, if any.
    func startNext() {
        guard !waiting.isEmpty else { return }
        let id = waiting.removeFirst().id
        started.append(id)
        speaking = id
        onStarted?(id)
    }
    /// The utterance being said reaches its end.
    func finishSpeaking() {
        guard let id = speaking else { return }
        speaking = nil
        finished.append(id)
        onFinished?(id)
    }
    /// A report of the end of `id` that comes late, after it was stopped.
    func reportLate(_ id: Int) { onFinished?(id) }
}

/// The launch's choice of category for the voice check: counts the asks for recording and answers at once, or, with
/// `answersLate`, keeps the answer until the test gives it (`answer`).
final class VoiceCheckCategory: VoiceCheckAudioSession {
    var asked = 0
    /// What the launch answers: whether recording was set.
    var sets = true
    var answersLate = false
    private var pending: ((LaunchAudio) -> Void)?
    func recordAtLaunch(_ answer: @escaping (LaunchAudio) -> Void) {
        asked += 1
        if answersLate { pending = answer } else { answer(LaunchAudio(recording: sets, hapticsWhileRecording: sets)) }
    }
    /// The late answer: whether recording was set.
    func answer(_ set: Bool) {
        pending?(LaunchAudio(recording: set, hapticsWhileRecording: set))
        pending = nil
    }
}

/// The audio session as `CueAudioSession` sets it, scripted: keeps each call, with playback's options, and can fail the
/// recording category's `setCategory` or its `setActive`, as during a call. The haptics option is noted apart from
/// `calls` (`hapticsCalls`), and can throw (`hapticsFails`). Used on the session's queue; read on the main queue after
/// `CueAudioSession.afterPendingChanges`.
final class ScriptedAudioSession: CueSessionSetting {
    enum Failure { case category, active }
    var calls: [String] = []
    var fails: Failure?
    /// Each call of the haptics option, with the category set when it came.
    var hapticsCalls: [(allow: Bool, recording: Bool)] = []
    var hapticsFails = false
    private var recording = false
    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws {
        calls.append(category == .playAndRecord ? "record" : category == .playback ? "playback" : category.rawValue)
        if category == .playback { XCTAssertEqual(options, [.mixWithOthers], "playback as on main") }
        recording = category == .playAndRecord
        if recording, fails == .category { throw NSError(domain: "test", code: 1) }
    }
    func setActive(_ active: Bool) throws {
        calls.append("active")
        if recording, fails == .active { throw NSError(domain: "test", code: 2) }
    }
    func setAllowHapticsAndSystemSoundsDuringRecording(_ allow: Bool) throws {
        hapticsCalls.append((allow, recording))
        if hapticsFails { throw NSError(domain: "test", code: 3) }
    }
}

/// The permissions: what they are now, and what a request answers, at once or, with `answersLate`, when the test
/// gives it (`giveAnswer`).
final class VoiceCheckGate: VoiceCheckAccessing {
    var now: VoiceCheckReadiness?
    var answer: VoiceCheckReadiness
    var asked = 0
    var answersLate = false
    private var pending: ((VoiceCheckReadiness) -> Void)?
    init(now: VoiceCheckReadiness?, answer: VoiceCheckReadiness = .ready) {
        self.now = now
        self.answer = answer
    }
    func current() -> VoiceCheckReadiness? { now }
    func request(_ completion: @escaping (VoiceCheckReadiness) -> Void) {
        asked += 1
        if answersLate {
            pending = completion
            return
        }
        now = answer
        completion(answer)
    }
    /// The late answer to the pending request.
    func giveAnswer() {
        now = answer
        pending?(answer)
        pending = nil
    }
}
