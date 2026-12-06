import Foundation

/// One wording an operator can say, with the command it parses to.
public struct VoicePhrase: Equatable, Sendable {
    public let text: String
    public let command: VoiceCommand
}

/// One row of what an operator can say, for the Voice page: the phrases the row shows, each with its command, and the
/// other words of the phrase table that mean the same as a word of those phrases.
public struct VoicePhraseRow: Equatable, Sendable {
    public enum Meaning: String, CaseIterable, Sendable {
        /// A move of "a little", in each direction; its distance is the arm's.
        case moveLittle = "move_little"
        /// A move of a number of centimetres, shown for the first direction; any direction takes them.
        case moveCentimetres = "move_centimetres"
        /// A little more in the same direction; its distance is the arm's.
        case again
        /// The jaws, closing and opening.
        case jaws
    }

    public let meaning: Meaning
    public let phrases: [VoicePhrase]
    public let otherWords: [String]
}

extension VoiceCommand {
    /// What an operator can say, made from the tables `parse` uses, so the page and the parser cannot disagree: the
    /// first wording of each direction with "a little", the first direction with each number of centimetres, again,
    /// and the jaws; under each, the table's other words for the same meaning.
    public static let phraseRows: [VoicePhraseRow] = {
        func rest(_ words: [String]) -> [String] { Array(words.dropFirst()) }
        let littleWords = amountWords.first { $0.0 == .little }!.1
        let centimetreAmounts = (amountWords + extraAmountWords).compactMap { amount, words -> (Int, [String])? in
            if case .centimetres(let n) = amount { return (n, words) }
            return nil
        }.sorted { $0.0 < $1.0 }
        let firstDirection = directionWords[0]
        let little = VoicePhraseRow(
            meaning: .moveLittle,
            phrases: directionWords.map { direction, words in
                VoicePhrase(text: words[0] + littleWords[0], command: .move(direction, .little))
            },
            otherWords: directionWords.flatMap { rest($0.1) } + rest(littleWords))
        let centimetres = VoicePhraseRow(
            meaning: .moveCentimetres,
            phrases: centimetreAmounts.map { n, words in
                VoicePhrase(text: firstDirection.1[0] + words[0], command: .move(firstDirection.0, .centimetres(n)))
            },
            otherWords: centimetreAmounts.flatMap { rest($0.1) })
        let again = VoicePhraseRow(
            meaning: .again, phrases: [VoicePhrase(text: againWords[0], command: .again)],
            otherWords: rest(againWords))
        let jaws = VoicePhraseRow(
            meaning: .jaws,
            phrases: jawWords.map { jaws, words in VoicePhrase(text: words[0], command: .gripper(jaws)) },
            otherWords: jawWords.flatMap { rest($0.1) })
        return [little, centimetres, again, jaws]
    }()
}
