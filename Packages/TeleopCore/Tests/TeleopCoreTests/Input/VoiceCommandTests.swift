import XCTest
@testable import TeleopCore

final class VoiceCommandTests: XCTestCase {
    /// The table as the design writes it, word for word, so a change to the code's table shows here.
    private static let directions: [(VoiceDirection, [String])] = [
        (.forward, ["前進", "往前", "向前"]), (.back, ["後退", "往後", "向後"]),
        (.left, ["往左", "向左"]), (.right, ["往右", "向右"]),
        (.up, ["往上", "向上"]), (.down, ["往下", "向下"]),
    ]
    private static let amounts: [(VoiceAmount, [String])] = [
        (.little, ["一點", "一點點"]), (.centimetres(2), ["兩公分", "二公分", "2公分"]),
        (.centimetres(3), ["三公分", "3公分"]),
    ]
    /// One centimetre, accepted as its own amount and not among the canonical phrases.
    private static let extraAmounts: [(VoiceAmount, [String])] = [(.centimetres(1), ["一公分", "1公分"])]

    func testThereAreTwentyOneCanonicalPhrasesEachParsingToItsCommand() {
        XCTAssertEqual(VoiceCommand.canonical.count, 21)
        XCTAssertEqual(Set(VoiceCommand.canonical).count, 21)
        XCTAssertEqual(
            VoiceCommand.canonical.map(\.canonicalPhrase),
            [
                "前進一點", "前進兩公分", "前進三公分", "後退一點", "後退兩公分", "後退三公分",
                "往左一點", "往左兩公分", "往左三公分", "往右一點", "往右兩公分", "往右三公分",
                "往上一點", "往上兩公分", "往上三公分", "往下一點", "往下兩公分", "往下三公分",
                "再一點", "夾緊", "張開",
            ])
        for command in VoiceCommand.canonical {
            XCTAssertEqual(VoiceCommand.parse(command.canonicalPhrase), command, command.canonicalPhrase)
        }
    }

    func testEveryVariantMapsToItsCommand() {
        var count = 0
        for (direction, directionWords) in Self.directions {
            for (amount, amountWords) in Self.amounts {
                for d in directionWords {
                    for a in amountWords {
                        XCTAssertEqual(VoiceCommand.parse(d + a), .move(direction, amount), d + a)
                        count += 1
                    }
                }
            }
        }
        XCTAssertEqual(count, 98)
        for (direction, directionWords) in Self.directions {
            for (amount, amountWords) in Self.extraAmounts {
                for d in directionWords {
                    for a in amountWords {
                        XCTAssertEqual(VoiceCommand.parse(d + a), .move(direction, amount), d + a)
                        count += 1
                    }
                }
            }
        }
        XCTAssertEqual(count, 126)
        for words in ["再一點", "再一點點"] { XCTAssertEqual(VoiceCommand.parse(words), .again, words) }
        for words in ["夾緊", "夾住"] { XCTAssertEqual(VoiceCommand.parse(words), .gripper(.close), words) }
        for words in ["張開", "打開"] { XCTAssertEqual(VoiceCommand.parse(words), .gripper(.open), words) }
        XCTAssertEqual(VoiceCommand.variants.count, 132)
    }

    func testNoVariantMapsToTwoCommands() {
        var seen: [String: VoiceCommand] = [:]
        for (phrase, command) in VoiceCommand.variants {
            let key = VoiceCommand.normalised(phrase)
            if let earlier = seen[key] { XCTAssertEqual(earlier, command, "\(phrase) means two commands") }
            seen[key] = command
        }
        XCTAssertEqual(seen.count, VoiceCommand.variants.count, "every wording is distinct")
    }

    func testSpacesPunctuationAndFullWidthDigitsAreIgnored() {
        for (text, command) in [
            (" 前進 一點 ", VoiceCommand.move(.forward, .little)), ("前進一點。", .move(.forward, .little)),
            ("往左，兩公分！", .move(.left, .centimetres(2))), ("往右２公分", .move(.right, .centimetres(2))),
            ("往上 3 公分", .move(.up, .centimetres(3))), ("向下３公分？", .move(.down, .centimetres(3))),
            ("再一點點…", .again), ("「夾緊」", .gripper(.close)), ("打開.", .gripper(.open)),
        ] {
            XCTAssertEqual(VoiceCommand.parse(text), command, text)
        }
    }

    func testOneCentimetreIsItsOwnAmountAndCentimetresReadAsGongfen() {
        XCTAssertEqual(VoiceCommand.parse("往前一公分"), .move(.forward, .centimetres(1)))
        XCTAssertEqual(VoiceCommand.parse("前進1公分"), .move(.forward, .centimetres(1)))
        XCTAssertNotEqual(VoiceCommand.parse("往前一公分"), .move(.forward, .little), "not a little")
        XCTAssertEqual(VoiceCommand.move(.forward, .centimetres(1)).code, "move_forward_1cm")
        XCTAssertFalse(VoiceCommand.canonical.contains(.move(.forward, .centimetres(1))), "not canonical")
        for (text, command) in [
            ("往左2cm", VoiceCommand.move(.left, .centimetres(2))), ("往左 2 cm", .move(.left, .centimetres(2))),
            ("往右3CM", .move(.right, .centimetres(3))), ("往上2㎝", .move(.up, .centimetres(2))),
            ("向下1cm", .move(.down, .centimetres(1))), ("往後２ｃｍ", .move(.back, .centimetres(2))),
        ] {
            XCTAssertEqual(VoiceCommand.parse(text), command, text)
        }
    }

    func testNearMissesMapToNothing() {
        for text in [
            "", "。", "前進", "一點", "前進四公分", "往前往後一點", "往前一點往後一點", "前進一點吧",
            "請前進一點", "前進四cm", "1公分", "再", "再兩公分", "夾", "張", "不要夾緊", "往前一點點點",
            "只調高度", "往前一點，再一點", "forward a little",
        ] {
            XCTAssertNil(VoiceCommand.parse(text), text)
        }
    }

    func testContextualStringsComeFromTheTableAndStayWithinAppleLimit() {
        let strings = VoiceCommand.contextualStrings
        XCTAssertLessThanOrEqual(strings.count, 100)
        XCTAssertEqual(Set(strings).count, strings.count, "each once")
        for command in VoiceCommand.canonical {
            XCTAssertTrue(strings.contains(command.canonicalPhrase), command.canonicalPhrase)
        }
        let words =
            Self.directions.flatMap(\.1) + Self.amounts.flatMap(\.1) + Self.extraAmounts.flatMap(\.1)
            + ["再一點", "再一點點", "夾緊", "夾住", "張開", "打開"]
        for word in words { XCTAssertTrue(strings.contains(word), word) }
        for string in strings {
            let fromTable =
                VoiceCommand.parse(string) != nil || words.contains(string)
            XCTAssertTrue(fromTable, "\(string) is not from the table")
        }
    }

    /// The voice check ends listening half a second after a partial that is a whole phrase of the table, and the old
    /// axis phrases do not end it early; the hidden axis control's endpoint is unchanged by default.
    func testTheCheckEndpointEndsEarlyOnTablePhrasesOnly() {
        var endpoint = VoiceAxisEndpoint(startedAt: 0, vocabulary: .voiceCommands)
        XCTAssertEqual(endpoint.deadlines(for: "前進", capturedAt: 1, now: 1.1), endpoint.hardDeadlines)
        let early = endpoint.deadlines(for: "前進一點", capturedAt: 1.2, now: 1.3)
        XCTAssertEqual(early.endAudioAt, 1.8, accuracy: 1e-6)
        XCTAssertEqual(early.finishAt, 4.2, accuracy: 1e-6)
        XCTAssertEqual(endpoint.deadlines(for: "前進一點吧", capturedAt: 1.4, now: 1.5), endpoint.hardDeadlines)
        XCTAssertEqual(endpoint.deadlines(for: "只調高度", capturedAt: 1.6, now: 1.7), endpoint.hardDeadlines)
        XCTAssertEqual(endpoint.hardDeadlines.endAudioAt, 6, "listening stops after 6 s")
        var axis = VoiceAxisEndpoint(startedAt: 0)
        XCTAssertEqual(axis.vocabulary, .axisSelection)
        XCTAssertEqual(axis.deadlines(for: "前進一點", capturedAt: 1, now: 1.1), axis.hardDeadlines)
    }

    func testEachCommandHasItsOwnRecordName() {
        let codes = VoiceCommand.canonical.map(\.code)
        XCTAssertEqual(Set(codes).count, 21)
        XCTAssertEqual(codes.first, "move_forward_little")
        XCTAssertEqual(VoiceCommand.move(.left, .centimetres(2)).code, "move_left_2cm")
        XCTAssertEqual(Array(codes.suffix(3)), ["again", "close", "open"])
    }

    func testTheHiddenAxisVoiceListsAreLeftAsTheyWere() {
        XCTAssertNil(VoiceCommand.parse("只調高度"))
        XCTAssertNil(VoiceCommand.parse("開爪"))
        XCTAssertEqual(VoiceAction.recognized("往前一點"), .forward)
        XCTAssertNil(VoiceAction.recognized("前進一點"))
    }

    // MARK: What the Voice page lists

    /// Every phrase the list shows parses to the command of its row, and the rows are the four meanings in order.
    func testEveryPhraseTheListShowsParsesToItsRowsCommand() {
        let rows = VoiceCommand.phraseRows
        XCTAssertEqual(rows.map(\.meaning), VoicePhraseRow.Meaning.allCases)
        for row in rows {
            XCTAssertFalse(row.phrases.isEmpty, row.meaning.rawValue)
            for phrase in row.phrases {
                XCTAssertEqual(VoiceCommand.parse(phrase.text), phrase.command, phrase.text)
                switch (row.meaning, phrase.command) {
                case (.moveLittle, .move(_, .little)), (.moveCentimetres, .move(_, .centimetres)),
                    (.again, .again), (.jaws, .gripper):
                    break
                default:
                    XCTFail("\(phrase.text) is not a phrase of \(row.meaning.rawValue)")
                }
            }
        }
        XCTAssertEqual(rows[0].phrases.map(\.text), ["前進一點", "後退一點", "往左一點", "往右一點", "往上一點", "往下一點"])
        XCTAssertEqual(rows[1].phrases.map(\.text), ["前進一公分", "前進兩公分", "前進三公分"])
        XCTAssertEqual(rows[2].phrases.map(\.text), ["再一點"])
        XCTAssertEqual(rows[3].phrases.map(\.text), ["夾緊", "張開"])
    }

    /// Every word of the tables is in the list: in a phrase it shows, or among its row's other words; and every other
    /// word a row lists is a word of the tables.
    func testEveryWordOfTheTablesIsInTheList() {
        let tables =
            VoiceCommand.directionWords.flatMap(\.1)
            + (VoiceCommand.amountWords + VoiceCommand.extraAmountWords).flatMap(\.1) + VoiceCommand.againWords
            + VoiceCommand.jawWords.flatMap(\.1)
        let rows = VoiceCommand.phraseRows
        let shown = rows.flatMap(\.phrases).map(\.text)
        let others = rows.flatMap(\.otherWords)
        for word in tables {
            let inAPhrase = shown.contains { $0 == word || $0.hasPrefix(word) || $0.hasSuffix(word) }
            XCTAssertTrue(inAPhrase || others.contains(word), word)
        }
        for word in others { XCTAssertTrue(tables.contains(word), word) }
        XCTAssertEqual(Set(others).count, others.count, "each other word once")
    }
}
