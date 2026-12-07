import Foundation
import Observation
import TeleopCore

/// Who a listen is for: the voice check behind the test switch, or the voice control behind "Voice fine control".
enum VoiceListenUser: String {
    case check
    case control
}

/// What a listen hands back beside its result, for every ending but one that could not start: the latency from the
/// last change of the partial text to the final result (nil with no final, no partial before it, or audio that ran to
/// the limit), whether the audio ran to the limit, how the recogniser said the listen ended (nil for a failure), and
/// the failure (nil for none; `cancelled` for a system cancel).
struct VoiceListenFacts: Equatable {
    var latencyMs: Int?
    var reachedLimit: Bool
    var ended: AxisSpeechEnd?
    var failure: String?
}

/// The one result of a listen that was not cancelled by the app.
enum VoiceListenResult: Equatable {
    /// The final result, or with none the last partial text, for the endings `finalResult`, `phraseEnd` and `limit`.
    /// The text may be empty.
    case heard(String, VoiceListenFacts)
    /// The recogniser heard no speech, whatever partial came before.
    case nothingHeard(VoiceListenFacts)
    /// The system cancelled the recognition, or it failed after audio was taken; with the last partial text.
    case brokeOff(partial: String, VoiceListenFacts)
    /// Listening failed before any audio was taken.
    case couldNotStart(AxisSpeechFailure)
}

/// One listen for one user at a time, shared by the voice check and the voice control. It owns the one recogniser for
/// the table's phrases, the phone's readiness, the launch's choice of audio category with the one registration
/// `CueAudioSession` allows, and the listen number, which only grows, whoever listens.
///
/// The audio session's category is chosen once, at launch: recording when either switch was stored on (the caller
/// decides, `recordsAtLaunch`), playback otherwise. Nothing here changes it later.
///
/// Readiness is asked when a switch is turned on and it is unknown, read again when the app becomes active, set refused
/// when a listen fails for a permission, and forgotten when both switches are off once a change is complete. Handing
/// over from one switch to the other inside `change` is one change: readiness is kept and nothing is asked twice. A
/// permission answer lands here, never on the user that asked. Main queue only.
@Observable
final class VoiceListener {
    /// Whether the launch asked for the recording category: either switch was stored on.
    let recordingAsked: Bool
    /// Whether the launch set the recording category: nil when it did not ask, or until the session answers.
    private(set) var recordingAtLaunch: Bool?
    /// Whether the launch let haptics play while recording: nil when it did not ask for recording, or until the
    /// session answers.
    @ObservationIgnored private(set) var hapticsWhileRecording: Bool?
    @ObservationIgnored private var hapticsAnswered: ((Bool) -> Void)?
    /// Nil while both switches are off or a permission prompt is open.
    private(set) var readiness: VoiceCheckReadiness?
    /// The user whose listen is in progress; nil when none is.
    private(set) var user: VoiceListenUser?
    /// The newest listen's number; it only grows.
    @ObservationIgnored private(set) var number = 0

    /// Whether listening may start or go on: input idle, no cue audio, the app in front, an operating route (set by
    /// the app model).
    @ObservationIgnored var mayListen: () -> Bool = { false }
    @ObservationIgnored var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// A permission answer or a reading on return to the app changed readiness: for the record of the switch that is
    /// on.
    @ObservationIgnored var onReadiness: (VoiceCheckReadiness) -> Void = { _ in }

    @ObservationIgnored private let recognizer: AxisSpeechRecognizing
    @ObservationIgnored private let access: VoiceCheckAccessing
    @ObservationIgnored private var handBack: ((Int, VoiceListenResult) -> Void)?
    @ObservationIgnored private var switchedOn: Set<VoiceListenUser> = []
    @ObservationIgnored private var changing = 0
    @ObservationIgnored private var asking = false
    @ObservationIgnored private var heard: String?
    /// When the newest partial text changed; the final result never moves it.
    @ObservationIgnored private var changedAt: TimeInterval?
    /// The final result and its latency, kept until the recogniser says how the listen ended.
    @ObservationIgnored private var final: (text: String, latencyMs: Int?)?
    /// The listen's audio ran to the limit; kept apart from how the recognition then ended.
    @ObservationIgnored private var reachedLimit = false
    /// The recogniser said it is listening: audio is being taken. A failure before that is `couldNotStart`.
    @ObservationIgnored private var started = false

    /// - Parameter recordsAtLaunch: either switch stored on; the audio session is then told at once to set the
    ///   recording category at launch. Made before the players, whose first `activate` sets it.
    init(
        recordsAtLaunch: Bool, recognizer: AxisSpeechRecognizing, access: VoiceCheckAccessing,
        audio: VoiceCheckAudioSession
    ) {
        recordingAsked = recordsAtLaunch
        self.recognizer = recognizer
        self.access = access
        if recordsAtLaunch {
            audio.recordAtLaunch { [weak self] answer in
                guard let self else { return }
                recordingAtLaunch = answer.recording
                hapticsWhileRecording = answer.hapticsWhileRecording
                hapticsAnswered?(answer.hapticsWhileRecording)
                hapticsAnswered = nil
            }
        }
        recognizer.onEvent = { [weak self] epoch, event in self?.recognition(epoch: epoch, event: event) }
    }

    deinit { recognizer.stop() }

    /// `record` gets whether the launch let haptics play while recording, once the session has answered: at once if it
    /// has, else when it does. Never when the launch did not ask for recording.
    func whenHapticsAnswered(_ record: @escaping (Bool) -> Void) {
        if let hapticsWhileRecording { return record(hapticsWhileRecording) }
        hapticsAnswered = record
    }

    /// A user whose switch is on may listen only when the launch asked for the recording category and got it, and the
    /// phone is ready.
    var ready: Bool { recordingAsked && recordingAtLaunch == true && readiness == .ready }

    /// Why a user whose switch is on waits for the app to be opened again; nil while it is off, or when the launch set
    /// the recording category.
    func reopen(on: Bool) -> VoiceCheckModel.Reopen? {
        guard on else { return nil }
        if !recordingAsked { return .turnedOnAfterOpening }
        return recordingAtLaunch == false ? .microphoneUnavailable : nil
    }

    func isListening(for user: VoiceListenUser) -> Bool { self.user == user }

    /// Runs `body`, in which switches are turned, as one change: readiness is settled once, at its end.
    func change(_ body: () -> Void) {
        changing += 1
        body()
        changing -= 1
        if changing == 0 { settle() }
    }

    /// A user's switch was turned; outside `change` this is a change of its own.
    func switched(_ user: VoiceListenUser, on: Bool) {
        if on { switchedOn.insert(user) } else { switchedOn.remove(user) }
        if changing == 0 { settle() }
    }

    private func settle() {
        if switchedOn.isEmpty {
            readiness = nil
        } else if readiness == nil {
            findReadiness()
        }
    }

    private func findReadiness() {
        readiness = access.current()
        guard readiness == nil, !asking else { return }
        asking = true
        access.request { [weak self] found in
            guard let self else { return }
            asking = false
            guard !switchedOn.isEmpty else { return }
            readiness = found
            onReadiness(found)
        }
    }

    /// The app is in front again: the permissions are read again while a switch is on, so allowing them in the
    /// iPhone's Settings shows without turning the switch. A prompt still open is left to answer.
    func appBecameActive() {
        guard !switchedOn.isEmpty, let found = access.current(), found != readiness else { return }
        readiness = found
        onReadiness(found)
    }

    /// Starts a listen for `user` and returns its number; nil while another listen is in progress, and then nothing
    /// is called. `onStart` runs once the listen is taken, before the recogniser starts, so a user's record of the
    /// start comes before anything the recogniser says, also a failure inside its start. `handBack` gets the one
    /// result, unless the listen is cancelled first (`cancel`), which hands back nothing.
    @discardableResult
    func start(
        for user: VoiceListenUser, language: String, timing: VoiceAxisEndpoint.Timing = .tap,
        onStart: (Int) -> Void = { _ in }, handBack: @escaping (Int, VoiceListenResult) -> Void
    ) -> Int? {
        guard self.user == nil else { return nil }
        number += 1
        heard = nil
        changedAt = nil
        final = nil
        reachedLimit = false
        started = false
        self.user = user
        self.handBack = handBack
        let listen = number
        onStart(listen)
        recognizer.start(epoch: listen, language: language, timing: timing)
        return listen
    }

    /// Ends `user`'s listen in progress, handing back nothing; false when it had none. An event of that listen that
    /// arrives later is dropped.
    @discardableResult
    func cancel(_ user: VoiceListenUser) -> Bool {
        guard self.user == user else { return false }
        self.user = nil
        handBack = nil
        recognizer.stop()
        return true
    }

    private func recognition(epoch: Int, event: AxisSpeechEvent) {
        guard user != nil, epoch == number else { return }
        switch event {
        case .listening:
            started = true
        case .reachedLimit:
            reachedLimit = true
        case .transcript(let text, let final, _):
            let at = now()
            if final {
                // Only the partial texts before it start the time; the final result itself never does. The result is
                // handed back once the recogniser says how the listen ended, which follows at once.
                self.final = (text, changedAt.map { Int(((at - $0) * 1000).rounded()) })
                return
            }
            if text != heard {
                heard = text
                changedAt = at
            }
        case .ended(let reason):
            switch reason {
            case .noSpeech:
                // Whatever partial came before, the recogniser heard no speech.
                finish(.nothingHeard(facts(latencyMs: nil, ended: reason)))
            case .cancelled:
                finish(.brokeOff(partial: heard ?? "", facts(latencyMs: nil, ended: reason, failure: reason.rawValue)))
            case .finalResult, .phraseEnd, .limit:
                // With no final result the last partial counts, untimed; with no text at all, an empty text.
                finish(.heard(final?.text ?? heard ?? "", facts(latencyMs: final?.latencyMs, ended: reason)))
            }
        case .failed(let failure):
            if failure == .permission { readiness = .refused }
            if started {
                finish(.brokeOff(partial: heard ?? "", facts(latencyMs: nil, ended: nil, failure: failure.rawValue)))
            } else {
                finish(.couldNotStart(failure))
            }
        }
    }

    /// A listen whose audio ran to the limit counts as having reached it, and is not timed, whatever the recogniser
    /// said afterwards (final result, no speech, failure).
    private func facts(latencyMs: Int?, ended: AxisSpeechEnd?, failure: String? = nil) -> VoiceListenFacts {
        let limited = reachedLimit || ended == .limit
        return VoiceListenFacts(
            latencyMs: limited ? nil : latencyMs, reachedLimit: limited, ended: ended, failure: failure)
    }

    /// The listen is over before its user hears of it: the recogniser stopped and no user listening.
    private func finish(_ result: VoiceListenResult) {
        let give = handBack
        let listen = number
        user = nil
        handBack = nil
        recognizer.stop()
        give?(listen, result)
    }
}
