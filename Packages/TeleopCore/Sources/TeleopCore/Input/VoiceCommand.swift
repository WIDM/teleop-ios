import Foundation

/// A direction a spoken move names, in the operator's terms.
public enum VoiceDirection: String, CaseIterable, Equatable, Sendable {
    case forward, back, left, right, up, down
}

/// What a move's amount word means. The distances behind `little` and `again` are not decided here: they belong to
/// the robot's profile.
public enum VoiceAmount: Equatable, Hashable, Sendable {
    case little
    case centimetres(Int)

    /// "A little" in this build, in centimetres; the next step reads it from the robot's profile.
    public static let littleCentimetres = 1.0

    /// The distance the amount resolves to, in centimetres.
    public var resolvedCentimetres: Double {
        switch self {
        case .little: return Self.littleCentimetres
        case .centimetres(let n): return Double(n)
        }
    }
}

public enum VoiceJaws: String, Equatable, Sendable {
    case close, open
}

/// One spoken command of the fixed Taiwan Mandarin phrase table. Parsing yields the meaning of the words only;
/// nothing here moves anything.
public enum VoiceCommand: Equatable, Hashable, Sendable {
    case move(VoiceDirection, VoiceAmount)
    /// A little more in the same direction as the last move.
    case again
    case gripper(VoiceJaws)

    // MARK: The phrase table

    /// The words for each direction, the first one shown in prompts.
    static let directionWords: [(VoiceDirection, [String])] = [
        (.forward, ["前進", "往前", "向前"]),
        (.back, ["後退", "往後", "向後"]),
        (.left, ["往左", "向左"]),
        (.right, ["往右", "向右"]),
        (.up, ["往上", "向上"]),
        (.down, ["往下", "向下"]),
    ]

    /// The words for each amount, the first one shown in prompts.
    static let amountWords: [(VoiceAmount, [String])] = [
        (.little, ["一點", "一點點"]),
        (.centimetres(2), ["兩公分", "二公分", "2公分"]),
        (.centimetres(3), ["三公分", "3公分"]),
    ]

    /// Amounts the table accepts that are not among the 21 canonical phrases: one centimetre is its own amount, not
    /// "a little".
    static let extraAmountWords: [(VoiceAmount, [String])] = [
        (.centimetres(1), ["一公分", "1公分"])
    ]

    /// The fewest centimetres an amount word of the table names: the shortest move a phrase with a number asks for.
    public static let fewestCentimetres: Int =
        (amountWords + extraAmountWords).compactMap { amount, _ -> Int? in
            if case .centimetres(let n) = amount { return n }
            return nil
        }.min()!

    static let againWords = ["再一點", "再一點點"]
    static let jawWords: [(VoiceJaws, [String])] = [
        (.close, ["夾緊", "夾住"]),
        (.open, ["張開", "打開"]),
    ]

    /// Every accepted wording with its command: each direction word followed by each amount word (the extra ones
    /// included), the again words and the jaw words.
    public static let variants: [(phrase: String, command: VoiceCommand)] = {
        var all: [(String, VoiceCommand)] = []
        for (direction, directions) in directionWords {
            for (amount, amounts) in amountWords + extraAmountWords {
                for d in directions { for a in amounts { all.append((d + a, .move(direction, amount))) } }
            }
        }
        all += againWords.map { ($0, .again) }
        for (jaws, words) in jawWords { all += words.map { ($0, .gripper(jaws)) } }
        return all
    }()

    private static let table: [String: VoiceCommand] = Dictionary(
        variants.map { (normalised($0.phrase), $0.command) }, uniquingKeysWith: { first, _ in first })

    /// The 21 commands in table order: six directions times three amounts, then again, close and open.
    public static let canonical: [VoiceCommand] =
        directionWords.flatMap { direction, _ in amountWords.map { amount, _ in .move(direction, amount) } }
        + [.again, .gripper(.close), .gripper(.open)]

    /// The command's first wording, as a prompt shows it: 前進一點, 往左兩公分, 再一點, 夾緊.
    public var canonicalPhrase: String {
        switch self {
        case .move(let direction, let amount):
            return Self.words(for: direction)[0] + Self.words(for: amount)[0]
        case .again: return Self.againWords[0]
        case .gripper(let jaws): return Self.jawWords.first { $0.0 == jaws }!.1[0]
        }
    }

    /// A stable name for records and telemetry: move_forward_little, move_left_2cm, again, close, open.
    public var code: String {
        switch self {
        case .move(let direction, .little): return "move_\(direction.rawValue)_little"
        case .move(let direction, .centimetres(let n)): return "move_\(direction.rawValue)_\(n)cm"
        case .again: return "again"
        case .gripper(let jaws): return jaws.rawValue
        }
    }

    /// Whether the two commands do the same: moves in the same direction whose amounts resolve to the same distance
    /// (in this build "a little" and one centimetre are both 1 cm), or the same other command. The amount words stay
    /// distinct: `self == other` still tells them apart.
    public func sameMeaning(as other: VoiceCommand) -> Bool {
        if case .move(let direction, let amount) = self, case .move(let otherDirection, let otherAmount) = other {
            return direction == otherDirection && amount.resolvedCentimetres == otherAmount.resolvedCentimetres
        }
        return self == other
    }

    /// The command named by the whole of `text`, or nil. The text must be exactly one wording of the table once
    /// spaces and punctuation are dropped, full-width digits are read as digits and centimetres as 公分; a phrase
    /// inside longer speech is not a command.
    public static func parse(_ text: String) -> VoiceCommand? {
        table[normalised(text)]
    }

    /// The phrases handed to the recogniser as hints: the canonical phrases and every single word of the table, each
    /// once. Apple takes at most 100.
    public static let contextualStrings: [String] = {
        var seen = Set<String>()
        let words =
            canonical.map(\.canonicalPhrase) + directionWords.flatMap(\.1) + amountWords.flatMap(\.1)
            + extraAmountWords.flatMap(\.1) + againWords + jawWords.flatMap(\.1)
        return words.filter { seen.insert($0).inserted }
    }()

    static func words(for direction: VoiceDirection) -> [String] {
        directionWords.first { $0.0 == direction }!.1
    }

    static func words(for amount: VoiceAmount) -> [String] {
        if let words = (amountWords + extraAmountWords).first(where: { $0.0 == amount })?.1 { return words }
        switch amount {
        case .little: return ["一點"]
        case .centimetres(let n): return ["\(n)公分"]
        }
    }

    /// Spaces, punctuation and symbols dropped; full-width digits and letters made half-width; `cm` in any case and
    /// `㎝` read as 公分.
    static func normalised(_ text: String) -> String {
        let halfWidth = (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text)
            .replacingOccurrences(of: "㎝", with: "公分")
            .replacingOccurrences(of: "cm", with: "公分", options: .caseInsensitive)
        let dropped = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
        return String(String.UnicodeScalarView(halfWidth.unicodeScalars.filter { !dropped.contains($0) }))
    }
}
