/// What the players do next.
public enum CueOutput: Equatable, Sendable {
    /// Play this pattern now, stopping whatever pattern plays.
    case haptic(Haptic)
    case stopHaptics
    case stopSpeech(id: Int)
    case sound(Sound)
    /// Speak these phrases as one utterance, named `id` so its end can be reported. `interrupt`: stop current
    /// speech first.
    case speak([Phrase], interrupt: Bool, id: Int)
    /// What became of voice fine control's "you can speak" tick (`.voiceControl(.listenAgain)`): played, right after
    /// its GO, or forgotten by `stopHaptics`.
    case listenAgainSettled(played: Bool)
}

/// One cue as it was decided, for the developer log and for tests (§5.9).
public struct CueLogEntry: Equatable, Sendable {
    public let atMs: Int
    public let event: CueKey
    public let haptic: Haptic?
    public let sound: Sound?
    public let speech: [SpeechKey]
    /// The haptic lost to a higher cue or to its own repeat, or the speech was dropped.
    public let dropped: Bool
}

/// Decides which cue plays when two coincide (§5.4). Pure: time is passed in, nothing is played here.
///
/// Haptics are one channel, ALARM > LETGO > NO > GRIP > END > ON TARGET > GO. A higher cue pre-empts a lower one
/// that plays; a lower one arriving while a higher one plays is dropped. The same pattern never starts twice within
/// `repeatMs`. GO is never dropped for either reason: it waits until the channel is free and its own repeat gap has
/// passed (at most `goWaitMaxMs`) and plays then, if its own hold is still the one engaged. Speech follows its
/// level; sounds always play at once.
public struct CueScheduler {
    public static let goWaitMaxMs = 400
    public static let repeatMs = 300
    /// A refusal's reason is spoken at most this often, whether the app or the server refused.
    public static let refusalRepeatMs = 3000
    /// An utterance whose end was never reported counts as finished after this long.
    static let speechTimeoutMs = 15_000
    public static let readinessMaxAgeMs = 2000
    static let logLength = 200

    private var playing: (haptic: Haptic, startedMs: Int)?
    private var lastStarted: [Haptic: Int] = [:]
    private var waitingGo: (hold: Int, sinceMs: Int)?
    /// Voice fine control's tick waiting for the channel, since when. It has no hold, and it never takes the path that
    /// drops a lower pattern: like GO, it plays when the channel is free or after `goWaitMaxMs`.
    private var waitingListenAgain: Int?
    private struct PendingSpeech {
        let event: CueKey
        let phrases: [Phrase]
        let decidedAtMs: Int
    }

    private var speaking: (id: Int, sinceMs: Int, event: CueKey, decidedAtMs: Int, phrases: [Phrase])?
    private var queued: [PendingSpeech] = []
    private var ready = true
    private var nextUtterance = 1
    /// What a refusal is held back by: the app's own reason, or the class of the server's.
    private enum RepeatKey: Hashable {
        case app(Refusal)
        case server(ServerRefusalClass)
    }

    private var refusalSpoken: [RepeatKey: Int] = [:]
    public private(set) var log: [CueLogEntry] = []

    public init() {}

    /// True while time alone can still produce output, so the owner should keep calling `tick`.
    public var needsTicks: Bool {
        waitingGo != nil || waitingListenAgain != nil || speaking != nil || !queued.isEmpty
    }

    public mutating func updateReadiness(_ ready: Bool, at now: Int) -> [CueOutput] {
        self.ready = ready
        guard !ready else { return [] }
        discardExpiredReadiness(at: now)
        guard let current = speaking, current.event == .ready else { return [] }
        speaking = nil
        record(CueLogEntry(atMs: now, event: .ready, haptic: nil, sound: nil, speech: [], dropped: true))
        return [.stopSpeech(id: current.id)]
    }

    /// Plays `event`. `currentHold` is the operator's hold engaged now, if any.
    public mutating func raise(_ event: FeedbackEvent, at now: Int, currentHold: Int?) -> [CueOutput] {
        let row = CueTable.row(for: event.key)
        var outputs: [CueOutput] = []
        switch event {
        case .emergencyStop, .linkLost: outputs += updateReadiness(false, at: now)
        default: break
        }
        var dropped = false
        // An emergency stop the phone announces makes a "No link. Not stopped." still waiting for the voice untrue. One
        // dropped here was never said, so the next one is no repeat.
        if case .emergencyStop = event {
            let waiting = queued.count
            queued.removeAll { $0.phrases.contains { $0.key == .notStopped } }
            if queued.count < waiting { refusalSpoken[.app(.notStopped)] = nil }
        }
        // A "Locked on." still waiting for the voice would follow the alarm or "Link lost." about a follow that has
        // ended. The latch was felt at its moment, and a waiting ending is still said, so nothing goes untold.
        switch event {
        case .emergencyStop, .linkLost:
            outputs += invalidateLatch(at: now)
            outputs += dropGraspHints(at: now)
        case .drive(let drive) where drive != .latched:
            outputs += invalidateLatch(at: now)
        // A newer grasp hint replaces one still waiting for the voice: the older one is about a press already past.
        case .grasp:
            outputs += dropGraspHints(at: now, stopSpeaking: false)
        // Contact makes a waiting "No grip reported yet." untrue.
        case .contact:
            outputs += dropGraspHints(at: now, only: .grasp(.noContactYet))
        default: break
        }
        if let haptic = row.haptic {
            let (played, lost) = startHaptic(haptic, for: event, at: now, currentHold: currentHold)
            outputs += played
            dropped = lost
        }
        if let sound = row.sound { outputs.append(.sound(sound)) }
        var spoken = row.speech
        let repeatsAs: RepeatKey?
        let heldBack: RepeatKey?
        switch event {
        case .refused(let refusal): (repeatsAs, heldBack) = (.app(refusal), .app(refusal))
        case .letGo(.slowLink): (repeatsAs, heldBack) = (.app(.slowLink), nil)
        // A server that refuses every press in a row (one hold after another into a joint limit) would otherwise have
        // its reason queued once per press and said for many seconds after the presses stopped (hand test of 1.9.0).
        case .serverRefusal(let refusalClass, _): (repeatsAs, heldBack) = (.server(refusalClass), .server(refusalClass))
        default: (repeatsAs, heldBack) = (nil, nil)
        }
        let phrases = CueTable.phrases(for: event)
        if let level = row.level {
            if event.key == .ready, !ready {
                spoken = []
                dropped = true
            } else if let heldBack, let last = refusalSpoken[heldBack], now - last < Self.refusalRepeatMs {
                spoken = []
            } else if level == .p2, isSaidOrWaiting(phrases) {
                // The same sentence is being said or already waits: saying it twice in a row tells nothing new.
                spoken = []
                dropped = true
            } else if let speech = speak(
                PendingSpeech(event: event.key, phrases: phrases, decidedAtMs: now), level: level,
                at: now)
            {
                outputs.append(speech)
                if let repeatsAs { refusalSpoken[repeatsAs] = now }
            } else if level == .p4 {
                spoken = []
                dropped = true
            } else if let repeatsAs {
                refusalSpoken[repeatsAs] = now
            }
        }
        record(
            CueLogEntry(
                atMs: now, event: event.key, haptic: row.haptic, sound: row.sound, speech: spoken, dropped: dropped))
        return outputs
    }

    /// Plays a waiting GO when it is due, and the next queued phrase once the voice is free.
    public mutating func tick(at now: Int, currentHold: Int?) -> [CueOutput] {
        expire(at: now)
        var outputs: [CueOutput] = []
        if let waiting = waitingGo {
            if waiting.hold != currentHold {
                waitingGo = nil
                record(CueLogEntry(atMs: now, event: .holdLive, haptic: .go, sound: nil, speech: [], dropped: true))
            } else if goIsFree(at: now) || now - waiting.sinceMs >= Self.goWaitMaxMs {
                waitingGo = nil
                outputs.append(play(.go, at: now))
            }
        }
        if let since = waitingListenAgain, goIsFree(at: now) || now - since >= Self.goWaitMaxMs {
            waitingListenAgain = nil
            outputs += [play(.go, at: now), .listenAgainSettled(played: true)]
        }
        if let current = speaking, now - current.sinceMs >= Self.speechTimeoutMs {
            speaking = nil
            outputs.append(.stopSpeech(id: current.id))
        }
        discardExpiredReadiness(at: now)
        if speaking == nil, !queued.isEmpty {
            let next = queued.removeFirst()
            outputs.append(startSpeaking(next, interrupt: false, at: now))
        }
        return outputs
    }

    public mutating func speechWillStart(id: Int, at now: Int) -> [CueOutput] {
        guard let current = speaking, current.id == id, current.event == .ready,
            !ready || now - current.decidedAtMs >= Self.readinessMaxAgeMs
        else { return [] }
        speaking = nil
        record(CueLogEntry(atMs: now, event: .ready, haptic: nil, sound: nil, speech: [], dropped: true))
        return [.stopSpeech(id: id)]
    }

    /// The utterance `id` ended, spoken through or cut off.
    public mutating func speechFinished(id: Int, at now: Int) -> [CueOutput] {
        guard speaking?.id == id else { return [] }
        speaking = nil
        discardExpiredReadiness(at: now)
        guard !queued.isEmpty else { return [] }
        return [startSpeaking(queued.removeFirst(), interrupt: false, at: now)]
    }

    /// Stops the pattern that plays and forgets a waiting GO, as releasing an emergency stop does.
    public mutating func stopHaptics() -> [CueOutput] {
        playing = nil
        waitingGo = nil
        let forgotten = waitingListenAgain != nil
        waitingListenAgain = nil
        return forgotten ? [.stopHaptics, .listenAgainSettled(played: false)] : [.stopHaptics]
    }

    /// Forgets a waiting `.voiceControl(.listenAgain)` with no output: the session it was for ended or paused.
    public mutating func dropListenAgain() {
        waitingListenAgain = nil
    }

    // MARK: Haptics

    private mutating func startHaptic(_ haptic: Haptic, for event: FeedbackEvent, at now: Int, currentHold: Int?) -> (
        [CueOutput], Bool
    ) {
        expire(at: now)
        if case .holdLive(let hold) = event {
            guard hold == currentHold else { return ([], true) }
            guard goIsFree(at: now) else {
                waitingGo = (hold, now)
                return ([], false)
            }
            return ([play(.go, at: now)], false)
        }
        if case .voiceControl(.listenAgain) = event {
            guard goIsFree(at: now) else {
                waitingListenAgain = now
                return ([], false)
            }
            return ([play(.go, at: now), .listenAgainSettled(played: true)], false)
        }
        if let last = lastStarted[haptic], now - last < Self.repeatMs { return ([], true) }
        if let current = playing, haptic.priority <= current.haptic.priority { return ([], true) }
        return ([play(haptic, at: now)], false)
    }

    /// Nothing plays (GO is the lowest cue) and the last GO started at least `repeatMs` ago.
    private func goIsFree(at now: Int) -> Bool {
        guard playing == nil else { return false }
        guard let last = lastStarted[.go] else { return true }
        return now - last >= Self.repeatMs
    }

    private mutating func play(_ haptic: Haptic, at now: Int) -> CueOutput {
        playing = (haptic, now)
        lastStarted[haptic] = now
        return .haptic(haptic)
    }

    private mutating func expire(at now: Int) {
        if let current = playing, now - current.startedMs >= current.haptic.durationMs { playing = nil }
    }

    // MARK: Speech

    private mutating func speak(_ pending: PendingSpeech, level: SpeechLevel, at now: Int) -> CueOutput? {
        switch level {
        case .p1:
            return startSpeaking(pending, interrupt: true, at: now)
        case .p2:
            guard speaking == nil else {
                queued.append(pending)
                return nil
            }
            return startSpeaking(pending, interrupt: false, at: now)
        case .p4:
            guard speaking == nil else { return nil }
            return startSpeaking(pending, interrupt: false, at: now)
        }
    }

    private func isSaidOrWaiting(_ phrases: [Phrase]) -> Bool {
        speaking?.phrases == phrases || queued.contains { $0.phrases == phrases }
    }

    private mutating func startSpeaking(_ pending: PendingSpeech, interrupt: Bool, at now: Int) -> CueOutput {
        let id = nextUtterance
        nextUtterance += 1
        speaking = (id, now, pending.event, pending.decidedAtMs, pending.phrases)
        return .speak(pending.phrases, interrupt: interrupt, id: id)
    }

    /// Drops the grasp hints still waiting for the voice, and stops one being spoken when `stopSpeaking`: after a stop,
    /// a lost link, a reset, an open of the jaws or the hints turned off, a hint about the attempt before is untrue.
    /// `only`: drop just this hint. `keepOffTarget`: an off-target hint stays, waiting or spoken: after an open of the
    /// jaws the pinch point has not moved, so the way to the target it names is still true.
    public mutating func dropGraspHints(
        at now: Int, stopSpeaking: Bool = true, only: CueKey? = nil, keepOffTarget: Bool = false
    ) -> [CueOutput] {
        func matches(_ key: CueKey) -> Bool {
            if let only { return key == only }
            if case .grasp(let hint) = key {
                if keepOffTarget, case .offTarget = hint { return false }
                return true
            }
            return false
        }
        let dropped = queued.filter { matches($0.event) }
        queued.removeAll { matches($0.event) }
        for entry in dropped {
            record(CueLogEntry(atMs: now, event: entry.event, haptic: nil, sound: nil, speech: [], dropped: true))
        }
        guard stopSpeaking, let current = speaking, matches(current.event) else { return [] }
        speaking = nil
        return [.stopSpeech(id: current.id)]
    }

    private mutating func invalidateLatch(at now: Int) -> [CueOutput] {
        let count = queued.count
        queued.removeAll { $0.event == .drive(.latched) }
        if count != queued.count {
            record(CueLogEntry(atMs: now, event: .drive(.latched), haptic: nil, sound: nil, speech: [], dropped: true))
        }
        guard let current = speaking, current.event == .drive(.latched) else { return [] }
        speaking = nil
        return [.stopSpeech(id: current.id)]
    }

    private mutating func discardExpiredReadiness(at now: Int) {
        let dropped = queued.filter { $0.event == .ready && (!ready || now - $0.decidedAtMs >= Self.readinessMaxAgeMs) }
        queued.removeAll { $0.event == .ready && (!ready || now - $0.decidedAtMs >= Self.readinessMaxAgeMs) }
        for entry in dropped {
            record(CueLogEntry(atMs: now, event: entry.event, haptic: nil, sound: nil, speech: [], dropped: true))
        }
    }

    private mutating func record(_ entry: CueLogEntry) {
        log.append(entry)
        if log.count > Self.logLength { log.removeFirst(log.count - Self.logLength) }
    }
}
