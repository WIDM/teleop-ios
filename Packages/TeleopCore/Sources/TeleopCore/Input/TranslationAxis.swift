import Foundation

public enum TranslationAxis: String, CaseIterable, Equatable, Sendable {
    case height, foreAft, leftRight

    private var commands: (zh: [String], en: String) {
        switch self {
        case .height: return (["只調高度", "只調整高度", "只调高度", "只调整高度"], "height only")
        case .foreAft: return (["只調前後", "只調整前後", "只调前后", "只调整前后"], "forward back only")
        case .leftRight: return (["只調左右", "只調整左右", "只调左右", "只调整左右"], "left right only")
        }
    }

    public static func speechContext(for language: String) -> [String] {
        if language.hasPrefix("zh") { return allCases.flatMap { $0.commands.zh.prefix(2) } }
        return allCases.map { $0.commands.en }
    }

    public static func recognized(_ text: String) -> Self? {
        let (chinese, english) = voiceCommandForms(text)
        return allCases.first { axis in
            axis.commands.en == english || axis.commands.zh.contains(chinese)
        }
    }

    public func project(right: Double, forward: Double, up: Double, frames: Frames) -> SIMD3<Double> {
        switch self {
        case .height: return frames.linkOffset(right: 0, forward: 0, up: up)
        case .foreAft: return frames.linkOffset(right: 0, forward: forward, up: 0)
        case .leftRight: return frames.linkOffset(right: right, forward: 0, up: 0)
        }
    }
}

public enum VoiceAction: String, CaseIterable, Equatable, Sendable {
    case forward, up, open, close

    private var commands: (zh: [String], en: [String]) {
        switch self {
        case .forward:
            return (["往前一點", "向前一點", "往前一点", "向前一点"], ["forward a little", "move forward a little"])
        case .up:
            return (["往上一點", "向上一點", "往上一点", "向上一点"], ["up a little", "move up a little"])
        case .open:
            return (["開爪", "打開夾爪", "开爪", "打开夹爪"], ["open gripper", "open the gripper"])
        case .close:
            return (["關爪", "關閉夾爪", "关爪", "关闭夹爪"], ["close gripper", "close the gripper"])
        }
    }

    public static func speechContext(for language: String) -> [String] {
        if language.hasPrefix("zh") { return allCases.flatMap { $0.commands.zh.prefix(2) } }
        return allCases.flatMap { $0.commands.en }
    }

    public static func recognized(_ text: String) -> Self? {
        let (chinese, english) = voiceCommandForms(text)
        return allCases.first { $0.commands.zh.contains(chinese) || $0.commands.en.contains(english) }
    }
}

private func voiceCommandForms(_ text: String) -> (chinese: String, english: String) {
    let words = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".。!?！？")))
        .lowercased()
        .split(whereSeparator: \.isWhitespace)
    return (words.joined(), words.joined(separator: " "))
}

public struct VoiceAxisSession: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case off
        case ready(TranslationAxis?)
        case listening(epoch: Int, axis: TranslationAxis?)
    }
    public private(set) var phase: Phase = .off
    private var generation = 0
    public init() {}
    public var axis: TranslationAxis? {
        switch phase {
        case .off: return nil
        case .ready(let axis), .listening(_, let axis): return axis
        }
    }
    public var enabled: Bool { phase != .off }
    public var listeningEpoch: Int? {
        if case .listening(let epoch, _) = phase { return epoch }
        return nil
    }
    public mutating func enable() { phase = .ready(nil) }
    public mutating func beginListening() -> Int? {
        guard case .ready(let axis) = phase else { return nil }
        generation += 1
        phase = .listening(epoch: generation, axis: axis)
        return generation
    }
    public mutating func suspend() {
        guard enabled else { return }
        phase = .ready(axis)
    }
    public mutating func disable() { phase = .off }
    public mutating func accept(
        _ text: String, final: Bool, epoch: Int, capturedAt: TimeInterval, now: TimeInterval, inputIdle: Bool
    ) -> TranslationAxis? {
        guard canAccept(final: final, epoch: epoch, capturedAt: capturedAt, now: now, inputIdle: inputIdle),
            let chosen = TranslationAxis.recognized(text)
        else { return nil }
        phase = .ready(chosen)
        return chosen
    }

    private func canAccept(
        final: Bool, epoch: Int, capturedAt: TimeInterval, now: TimeInterval, inputIdle: Bool
    ) -> Bool {
        final && inputIdle && listeningEpoch == epoch && capturedAt.isFinite && now.isFinite
            && now >= capturedAt && now - capturedAt <= 3
    }
}

public struct VoiceAxisEndpoint: Equatable, Sendable {
    public struct Deadlines: Equatable, Sendable {
        public let endAudioAt: TimeInterval
        public let finishAt: TimeInterval
        /// What ending the audio at `endAudioAt` counts as.
        public let reason: EndReason
    }
    /// Why the audio ends: shortened after a partial text that is one of the vocabulary's phrases, or cut at a limit.
    /// Only a phrase end lets the text through as heard in full.
    public enum EndReason: Equatable, Sendable {
        case phraseEnd, limit
    }
    /// How long a listen may last: one tap's (`tap`, as in 1.8.0), or one started inside a continuous-listening
    /// session (`session`), which waits up to `sessionSilenceLimit` for a first text and then as long as a tap's after
    /// it.
    public enum Timing: Equatable, Sendable {
        case tap, session
    }
    /// Which phrases end listening early: the hidden axis control's, or the voice check's table (`VoiceCommand`).
    public enum Vocabulary: Equatable, Sendable {
        case axisSelection, voiceCommands

        func matches(_ text: String) -> Bool {
            switch self {
            case .axisSelection: return TranslationAxis.recognized(text) != nil || VoiceAction.recognized(text) != nil
            case .voiceCommands: return VoiceCommand.parse(text) != nil
            }
        }
    }
    /// How long listening goes on after a partial text that is one of the vocabulary's phrases, in seconds: the
    /// app's own end-of-phrase wait, part of any time measured from the end of a phrase to the final result.
    public static let phraseEndWait: TimeInterval = 0.5
    /// When the audio ends at the latest, in seconds after the start.
    public static let listenLimit: TimeInterval = 6
    /// When listening is given up at the latest, in seconds after the start.
    public static let finishLimit: TimeInterval = 9
    /// A session's listen: when the audio ends at the latest, in seconds after the start. Apple stops a recognition
    /// task that lasts longer than one minute.
    public static let sessionSilenceLimit: TimeInterval = 50
    /// A session's listen: when it is given up at the latest, in seconds after the start.
    public static let sessionFinishLimit: TimeInterval = 53
    public let startedAt: TimeInterval
    public let vocabulary: Vocabulary
    public let timing: Timing
    private var lastText: String?
    private var lastCapturedAt: TimeInterval?
    private var scheduled: Deadlines?
    /// A session's listen: when its first non-empty partial text arrived.
    private var firstTextAt: TimeInterval?
    public init(startedAt: TimeInterval, vocabulary: Vocabulary = .axisSelection, timing: Timing = .tap) {
        self.startedAt = startedAt
        self.vocabulary = vocabulary
        self.timing = timing
    }
    public var hardDeadlines: Deadlines {
        switch timing {
        case .tap:
            return Deadlines(
                endAudioAt: startedAt + Self.listenLimit, finishAt: startedAt + Self.finishLimit, reason: .limit)
        case .session:
            return Deadlines(
                endAudioAt: startedAt + Self.sessionSilenceLimit, finishAt: startedAt + Self.sessionFinishLimit,
                reason: .limit)
        }
    }
    public mutating func deadlines(for text: String, capturedAt: TimeInterval, now: TimeInterval) -> Deadlines {
        if timing == .session, firstTextAt == nil, !text.isEmpty, now.isFinite { firstTextAt = now }
        if lastText == text, lastCapturedAt == capturedAt, let scheduled { return scheduled }
        lastText = text
        lastCapturedAt = capturedAt
        let limit = limitDeadlines
        guard vocabulary.matches(text),
            startedAt.isFinite, capturedAt.isFinite, now.isFinite,
            capturedAt >= startedAt, now >= capturedAt
        else {
            scheduled = limit
            return limit
        }
        let finish = min(limit.finishAt, capturedAt + 3)
        let shortened = min(now + Self.phraseEndWait, finish)
        let endAudio = min(limit.endAudioAt, shortened)
        let reason: EndReason
        switch timing {
        // What 1.8.0 called a phrase end: any end earlier than the hard deadline.
        case .tap: reason = endAudio < hardDeadlines.endAudioAt ? .phraseEnd : .limit
        case .session: reason = shortened < limit.endAudioAt ? .phraseEnd : .limit
        }
        let deadlines = Deadlines(endAudioAt: endAudio, finishAt: finish, reason: reason)
        scheduled = deadlines
        return deadlines
    }

    /// The deadlines with no phrase heard: a tap's are the hard ones; a session's are the hard ones until a text is
    /// heard, then as long as a tap's from that text, never later than the hard ones.
    private var limitDeadlines: Deadlines {
        guard timing == .session, let firstTextAt else { return hardDeadlines }
        let hard = hardDeadlines
        return Deadlines(
            endAudioAt: min(hard.endAudioAt, firstTextAt + Self.listenLimit),
            finishAt: min(hard.finishAt, firstTextAt + Self.finishLimit), reason: .limit)
    }
}
