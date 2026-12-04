import Foundation

/// The voice check's script: which command each try asks for, how each try counts, and the summary at the end.
/// Round 1 reads the 21 canonical phrases off the screen three times each, in a fixed shuffled order; round 2 asks for
/// each of the 21 meanings once, in the operator's own words. Nothing here listens or moves anything.
public struct VoiceCheck: Equatable, Sendable {
    public enum Round: Int, CaseIterable, Equatable, Sendable {
        /// Read the phrase shown.
        case read = 1
        /// Say the meaning shown in your own words.
        case ownWords = 2
    }

    public enum Outcome: String, Equatable, Sendable {
        /// Parsed to a command that does what the one meant does: the same direction and distance, whatever amount word
        /// was said (`VoiceCommand.sameMeaning`).
        case right
        /// Parsed to another command: the case that must never happen.
        case wrongCommand = "wrong_command"
        /// Parsed to nothing.
        case notUnderstood = "not_understood"
        /// The listen ended with no text at all, or the recogniser said it heard no speech: a phrase that was said and
        /// not heard is the miss the check looks for.
        case nothingHeard = "nothing_heard"
        /// The recogniser failed, or was cancelled by the system, before it gave a result. A miss like the others.
        case listeningFailed = "listening_failed"
    }

    /// What the screen asks for now.
    public struct Prompt: Equatable, Sendable {
        public let round: Round
        /// From 0.
        public let index: Int
        public let count: Int
        public let meant: VoiceCommand

        public init(round: Round, index: Int, count: Int, meant: VoiceCommand) {
            self.round = round
            self.index = index
            self.count = count
            self.meant = meant
        }
    }

    public struct Try: Equatable, Sendable {
        public let round: Round
        public let index: Int
        public let meant: VoiceCommand
        public let heard: String
        public let parsed: VoiceCommand?
        /// Why the recogniser failed, for a listen that failed; nil otherwise.
        public let failure: String?
        /// From the last change of the partial text that came before the final result, to the final result; nil when
        /// no final result came, when no partial came before it, or when the listen ran to its limit.
        public let latencyMs: Int?
        /// The recogniser ended the listen at its limit (`VoiceAxisEndpoint.listenLimit`): counted, not timed.
        public let reachedLimit: Bool
        /// The arm's spoken-move numbers the try was counted with: they say which amounts go the same distance.
        public let voice: VoiceProfile?
        public var outcome: Outcome {
            if failure != nil { return .listeningFailed }
            if heard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .nothingHeard }
            guard let parsed else { return .notUnderstood }
            return parsed.sameMeaning(as: meant, voice: voice) ? .right : .wrongCommand
        }
    }

    public struct Counts: Equatable, Sendable {
        public var right = 0
        public var wrongCommand = 0
        public var notUnderstood = 0
        public var nothingHeard = 0
        public var listeningFailed = 0
        public var total: Int { right + wrongCommand + notUnderstood + nothingHeard + listeningFailed }
        /// The tries that gave no command: not understood, nothing heard and listening failed.
        public var missed: Int { notUnderstood + nothingHeard + listeningFailed }
    }

    public struct Summary: Equatable, Sendable {
        public let read: Counts
        public let ownWords: Counts
        /// Over the tries that parsed to a command and were timed.
        public let medianLatencyMs: Int?
        public let worstLatencyMs: Int?
        /// Tries whose listen ran to the limit, over both rounds.
        public let reachedLimit: Int
        /// Redone tries that had parsed to a wrong command: a pass reached by redoing them shows here.
        public let redoneWrongCommand: Int
        /// What round 2's misses (not understood, with text) heard, in order: the phrasings to consider adding.
        public let ownWordsMisses: [String]
        /// Listens that could not start, over both rounds: not tries, so in no other count and not in the gate.
        public let notStarted: Int
        /// Wrong command 0 over both rounds, and round 1's misses (not understood, nothing heard and listening failed)
        /// at most a tenth of round 1. Round 2 has no miss limit.
        public let gatePassed: Bool
    }

    /// Round 1's 63 tries: each canonical phrase three times, shuffled once with a fixed seed so every run asks in the
    /// same order.
    public static let readOrder: [VoiceCommand] = shuffled(
        VoiceCommand.canonical + VoiceCommand.canonical + VoiceCommand.canonical, seed: 0x7663_6865_636B_0001)
    /// Round 2's 21 tries: each meaning once.
    public static let ownWordsOrder: [VoiceCommand] = shuffled(VoiceCommand.canonical, seed: 0x7663_6865_636B_0002)

    public private(set) var tries: [Try] = []
    /// Tries taken back by `redoLast`, oldest first. They no longer count, and they are kept.
    public private(set) var redone: [Try] = []
    /// Listens that failed before any audio was taken. Not tries: the prompt stays and nothing else counts them.
    public private(set) var notStarted = 0
    /// The arm's spoken-move numbers, from its profile: "a little" counts as right for a number of centimetres when
    /// the two go the same distance there.
    public let voice: VoiceProfile?

    public init(voice: VoiceProfile?) {
        self.voice = voice
    }

    public static func order(_ round: Round) -> [VoiceCommand] {
        round == .read ? readOrder : ownWordsOrder
    }

    /// The next try's prompt; nil once both rounds are done.
    public var prompt: Prompt? {
        var done = tries.count
        for round in Round.allCases {
            let order = Self.order(round)
            if done < order.count { return Prompt(round: round, index: done, count: order.count, meant: order[done]) }
            done -= order.count
        }
        return nil
    }

    public var finished: Bool { prompt == nil }

    /// Counts what was heard against the prompt and moves on; empty `heard` counts as nothing heard, and a `failure`
    /// as listening failed. Nil, and nothing counted, once the check is finished.
    @discardableResult
    public mutating func record(
        heard: String, latencyMs: Int?, reachedLimit: Bool = false, failure: String? = nil
    ) -> Try? {
        guard let prompt else { return nil }
        let one = Try(
            round: prompt.round, index: prompt.index, meant: prompt.meant, heard: heard,
            parsed: failure == nil ? VoiceCommand.parse(heard) : nil, failure: failure,
            latencyMs: reachedLimit || failure != nil ? nil : latencyMs, reachedLimit: reachedLimit, voice: voice)
        tries.append(one)
        return one
    }

    /// A listen failed before any audio was taken: counted on its own, not as a try; the prompt does not advance.
    /// Nothing is counted once the check is finished.
    public mutating func listenDidNotStart() {
        guard prompt != nil else { return }
        notStarted += 1
    }

    /// Takes back the last try, so its prompt is asked again; the try is kept among the redone ones. Returns it.
    @discardableResult
    public mutating func redoLast() -> Try? {
        guard let last = tries.popLast() else { return nil }
        redone.append(last)
        return last
    }

    public mutating func restart() {
        tries = []
        redone = []
        notStarted = 0
    }

    public var summary: Summary {
        var counts: [Round: Counts] = [.read: Counts(), .ownWords: Counts()]
        for one in tries {
            switch one.outcome {
            case .right: counts[one.round]!.right += 1
            case .wrongCommand: counts[one.round]!.wrongCommand += 1
            case .notUnderstood: counts[one.round]!.notUnderstood += 1
            case .nothingHeard: counts[one.round]!.nothingHeard += 1
            case .listeningFailed: counts[one.round]!.listeningFailed += 1
            }
        }
        let latencies = tries.filter { $0.parsed != nil }.compactMap(\.latencyMs).sorted()
        let read = counts[.read]!, own = counts[.ownWords]!
        let wrong = read.wrongCommand + own.wrongCommand
        let readMissed = read.missed
        return Summary(
            read: read, ownWords: own, medianLatencyMs: Self.median(latencies), worstLatencyMs: latencies.last,
            reachedLimit: tries.filter(\.reachedLimit).count,
            redoneWrongCommand: redone.filter { $0.outcome == .wrongCommand }.count,
            ownWordsMisses: tries.filter { $0.round == .ownWords && $0.outcome == .notUnderstood }.map(\.heard),
            notStarted: notStarted,
            gatePassed: read.total > 0 && wrong == 0 && readMissed * 10 <= read.total)
    }

    static func median(_ sorted: [Int]) -> Int? {
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[middle] }
        return Int((Double(sorted[middle - 1] + sorted[middle]) / 2).rounded())
    }

    /// Fisher-Yates with a SplitMix64 stream.
    static func shuffled(_ items: [VoiceCommand], seed: UInt64) -> [VoiceCommand] {
        var items = items
        var state = seed
        func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        guard items.count > 1 else { return items }
        for i in stride(from: items.count - 1, to: 0, by: -1) {
            let j = Int(next() % UInt64(i + 1))
            items.swapAt(i, j)
        }
        return items
    }
}
