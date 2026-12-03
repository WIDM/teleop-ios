import Foundation
import TeleopCore

/// Plays feedback events on the device: the scheduler decides, the haptic, sound and speech players play.
/// Main queue only.
final class CuePlayer {
    /// The operator's hold engaged now, for "GO only for its own hold".
    var currentHold: () -> Int? = { nil }
    var isReady: () -> Bool = { false }
    var onLog: ((String) -> Void)?
    var onSpeechLog: ((String) -> Void)?
    var onAudioWillPlay: (() -> Void)?
    var onAudioSettled: (() -> Void)?
    var onSpeechEvent: ((String, Int, UInt64) -> Void)?
    var onDecision: ((FeedbackEvent, UInt64) -> Void)?
    private var activeSpeechIDs: Set<Int> = []
    private var voiceAxisSpeechIDs: Set<Int> = []
    /// The voice check's repeat-backs being said; any cue that plays cuts them off.
    private var voiceCheckSpeechIDs: Set<Int> = []
    private var soundUntil: TimeInterval = 0
    /// Plays the app's audio once it may: at once, or, while the voice check changes the audio session's category,
    /// once that change is over (`VoiceCheckModel.whenAudioMayPlay`). The cue's own bookkeeping is done before, so it
    /// counts as playing while it waits.
    var whenAudioMayPlay: (@escaping () -> Void) -> Void = { $0() }
    var hasAudio: Bool { !activeSpeechIDs.isEmpty || ProcessInfo.processInfo.systemUptime < soundUntil }

    func cancelVoiceAxisConfirmation() {
        for id in voiceAxisSpeechIDs {
            activeSpeechIDs.remove(id)
            awaitingSpeechStart[id] = nil
            speech.stop(id: id)
            run(scheduler.speechFinished(id: id, at: nowMs()))
            onSpeechEvent?("cancel", id, DispatchTime.now().uptimeNanoseconds)
        }
        voiceAxisSpeechIDs.removeAll()
    }
    private var awaitingSpeechStart: [Int: [Phrase]] = [:]

    private var scheduler = CueScheduler()
    private let haptics: HapticsPlaying
    private let sounds: SoundPlaying
    private let speech: SpeechPlaying
    private let makeRepeatBackSpeech: () -> SpeechPlaying
    /// Nil until the first repeat-back is said.
    private var repeatBackSpeech: SpeechPlaying?
    private let nowMs: () -> Int
    private var timer: Timer?

    /// - Parameter makeRepeatBackSpeech: makes the voice check's own speech player, the first time a repeat-back is
    ///   said; with the switch off it is never made. Cutting a repeat-back stops only that player, so it never cuts a
    ///   cue sentence handed to the cues' synthesiser.
    init(
        haptics: HapticsPlaying, sounds: SoundPlaying, speech: SpeechPlaying, nowMs: @escaping () -> Int,
        makeRepeatBackSpeech: @escaping () -> SpeechPlaying = { NoSpeech() }
    ) {
        self.haptics = haptics
        self.sounds = sounds
        self.speech = speech
        self.nowMs = nowMs
        self.makeRepeatBackSpeech = makeRepeatBackSpeech
        attach(speech)
    }

    /// Follows a speech player's starts and ends: the cues' player, and the repeat-backs' once it is made.
    private func attach(_ player: SpeechPlaying) {
        // The device's player logs its own ends, with whether they were cut.
        let logsEnd = !(player is SpeechPlayer)
        player.onFinished = { [weak self] id in
            guard let self else { return }
            activeSpeechIDs.remove(id)
            voiceAxisSpeechIDs.remove(id)
            voiceCheckSpeechIDs.remove(id)
            onSpeechEvent?("end", id, DispatchTime.now().uptimeNanoseconds)
            onAudioSettled?()
            if logsEnd { onSpeechLog?("speech end id=\(id) finished") }
            refreshReadiness()
            run(scheduler.speechFinished(id: id, at: self.nowMs()))
        }
        player.onStarted = { [weak self] id in _ = self?.speechStarted(id) }
        if let player = player as? SpeechPlayer {
            player.onEnded = { [weak self] id, cut in
                self?.awaitingSpeechStart[id] = nil
                self?.onSpeechLog?("speech end id=\(id) \(cut ? "cut" : "finished")")
            }
        }
    }

    /// The repeat-backs' own speech player, made the first time one is said.
    private func repeatBackPlayer() -> SpeechPlaying {
        if let repeatBackSpeech { return repeatBackSpeech }
        let player = makeRepeatBackSpeech()
        attach(player)
        repeatBackSpeech = player
        return player
    }

    /// Every cue decided so far, newest last.
    var log: [CueLogEntry] { scheduler.log }

    func raise(_ event: FeedbackEvent) {
        onDecision?(event, DispatchTime.now().uptimeNanoseconds)
        refreshReadiness()
        run(scheduler.raise(event, at: nowMs(), currentHold: currentHold()))
        if let entry = scheduler.log.last { onLog?(Self.describe(entry)) }
        keepTicking()
    }

    /// The voice check's repeat-back sentence, said as it is, outside the cue table, so its loudness can be heard after
    /// the microphone was used, on its own speech player. It counts as the app's own audio while it plays, and never
    /// holds back a cue: any cue that plays cuts it off. Its ids are negative, apart from the scheduler's.
    func sayVoiceCheck(_ text: String) {
        let id = nextVoiceCheckSpeechID
        nextVoiceCheckSpeechID -= 1
        onAudioWillPlay?()
        activeSpeechIDs.insert(id)
        voiceCheckSpeechIDs.insert(id)
        onSpeechEvent?("submit", id, DispatchTime.now().uptimeNanoseconds)
        onSpeechLog?("speech voice_check id=\(id)")
        whenAudioMayPlay { [weak self] in
            // Cut off while it waited: nothing is said.
            guard let self, voiceCheckSpeechIDs.contains(id) else { return }
            repeatBackPlayer().speak(text, language: SpeechText.voiceLanguage(), interrupt: false, id: id)
        }
    }
    private var nextVoiceCheckSpeechID = -1

    /// Cuts off the voice check's repeat-backs at every stage: waiting to be handed over, handed to the synthesiser
    /// and not started yet, or being said. Before a cue plays, and when the check is left. Only the repeat-backs'
    /// player is stopped; the cues' synthesiser and what it holds are left alone.
    func cancelVoiceCheckSpeech(reason: String) {
        let ids = voiceCheckSpeechIDs
        voiceCheckSpeechIDs.removeAll()
        for id in ids {
            activeSpeechIDs.remove(id)
            onSpeechEvent?("cancel", id, DispatchTime.now().uptimeNanoseconds)
            onSpeechLog?("speech voice_check id=\(id) cut, \(reason)")
            repeatBackSpeech?.stop(id: id)
        }
    }

    /// Grasp hints about an attempt that is over are not said (`CueScheduler.dropGraspHints`).
    func dropGraspHints(keepingOffTarget: Bool = false) {
        run(scheduler.dropGraspHints(at: nowMs(), keepOffTarget: keepingOffTarget))
    }

    func stopHaptics() {
        run(scheduler.stopHaptics())
    }

    /// Plays a waiting GO or the next queued phrase when due. Runs on its own timer while anything waits.
    func tick() {
        refreshReadiness()
        run(scheduler.tick(at: nowMs(), currentHold: currentHold()))
        keepTicking()
    }

    func refreshReadiness() {
        run(scheduler.updateReadiness(isReady(), at: nowMs()))
    }

    private func keepTicking() {
        if scheduler.needsTicks, timer == nil {
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !scheduler.needsTicks {
            timer?.invalidate()
            timer = nil
        }
    }

    private func run(_ outputs: [CueOutput]) {
        for output in outputs {
            switch output {
            case .haptic(let haptic): haptics.play(haptic)
            case .stopHaptics: haptics.stop()
            case .stopSpeech(let id):
                activeSpeechIDs.remove(id)
                voiceAxisSpeechIDs.remove(id)
                onSpeechEvent?("cancel", id, DispatchTime.now().uptimeNanoseconds)
                awaitingSpeechStart[id] = nil
                onSpeechLog?("speech invalidated id=\(id) reason=invalidated_or_timed_out")
                speech.stop(id: id)
            case .sound(let sound):
                cancelVoiceCheckSpeech(reason: "a cue")
                onAudioWillPlay?()
                soundUntil = ProcessInfo.processInfo.systemUptime + 1
                let sounds = sounds
                whenAudioMayPlay { sounds.play(sound) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.onAudioSettled?() }
            case .speak(let phrases, let interrupt, let id):
                cancelVoiceCheckSpeech(reason: "a cue")
                onAudioWillPlay?()
                activeSpeechIDs.insert(id)
                if phrases.contains(where: { [.voiceHeight, .voiceForeAft, .voiceLeftRight].contains($0.key) }) {
                    voiceAxisSpeechIDs.insert(id)
                }
                onSpeechEvent?("submit", id, DispatchTime.now().uptimeNanoseconds)
                awaitingSpeechStart[id] = phrases
                let text = SpeechText.string(phrases)
                let language = SpeechText.voiceLanguage()
                whenAudioMayPlay { [weak self] in
                    // Stopped while it waited: nothing is said.
                    guard let self, activeSpeechIDs.contains(id) else { return }
                    speech.speak(text, language: language, interrupt: interrupt, id: id)
                }
            }
        }
    }

    private func speechStarted(_ id: Int) -> Bool {
        onSpeechEvent?("start", id, DispatchTime.now().uptimeNanoseconds)
        refreshReadiness()
        run(scheduler.speechWillStart(id: id, at: nowMs()))
        guard let phrases = awaitingSpeechStart.removeValue(forKey: id) else { return false }
        onSpeechLog?("speech start id=\(id) keys=\(phrases.map { $0.key.rawValue }.joined(separator: ","))")
        return true
    }

    private static func describe(_ entry: CueLogEntry) -> String {
        let parts = [entry.haptic?.rawValue, entry.sound.map { "sound:\($0.rawValue)" }] + entry.speech.map(\.rawValue)
        return "cue \(entry.event): " + parts.compactMap { $0 }.joined(separator: " ")
            + (entry.dropped ? " (dropped)" : "")
    }
}
