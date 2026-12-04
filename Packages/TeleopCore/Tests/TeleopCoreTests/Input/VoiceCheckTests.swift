import XCTest
@testable import TeleopCore

final class VoiceCheckTests: XCTestCase {
    func testRoundOneAsksEachCanonicalPhraseThreeTimesInAFixedOrder() {
        let order = VoiceCheck.readOrder
        XCTAssertEqual(order.count, 63)
        for command in VoiceCommand.canonical {
            XCTAssertEqual(order.filter { $0 == command }.count, 3, command.canonicalPhrase)
        }
        XCTAssertNotEqual(order, VoiceCommand.canonical + VoiceCommand.canonical + VoiceCommand.canonical, "shuffled")
        XCTAssertEqual(order, VoiceCheck.readOrder, "the same every time")
        XCTAssertEqual(
            VoiceCheck.shuffled(VoiceCommand.canonical, seed: 7), VoiceCheck.shuffled(VoiceCommand.canonical, seed: 7))
    }

    func testRoundTwoAsksEachMeaningOnce() {
        XCTAssertEqual(VoiceCheck.ownWordsOrder.count, 21)
        XCTAssertEqual(Set(VoiceCheck.ownWordsOrder), Set(VoiceCommand.canonical))
    }

    func testPromptsRunThroughBothRoundsThenStop() {
        var check = VoiceCheck(voice: TestVoice.so101)
        XCTAssertEqual(
            check.prompt, VoiceCheck.Prompt(round: .read, index: 0, count: 63, meant: VoiceCheck.readOrder[0]))
        for _ in 0..<63 { check.record(heard: check.prompt!.meant.canonicalPhrase, latencyMs: 300) }
        XCTAssertEqual(
            check.prompt, VoiceCheck.Prompt(round: .ownWords, index: 0, count: 21, meant: VoiceCheck.ownWordsOrder[0]))
        for _ in 0..<21 { check.record(heard: check.prompt!.meant.canonicalPhrase, latencyMs: 300) }
        XCTAssertNil(check.prompt)
        XCTAssertTrue(check.finished)
        XCTAssertNil(check.record(heard: "前進一點", latencyMs: 1), "nothing counted after the end")
        XCTAssertEqual(check.tries.count, 84)
    }

    func testATryCountsAsRightWrongCommandOrNotUnderstood() {
        var check = VoiceCheck(voice: TestVoice.so101)
        let meant = check.prompt!.meant
        let other = VoiceCommand.canonical.first { $0 != meant }!
        XCTAssertEqual(check.record(heard: meant.canonicalPhrase, latencyMs: 250)?.outcome, .right)
        check.redoLast()
        XCTAssertEqual(check.record(heard: other.canonicalPhrase, latencyMs: 250)?.outcome, .wrongCommand)
        check.redoLast()
        let missed = check.record(heard: "前進四公分", latencyMs: nil)
        XCTAssertEqual(missed?.outcome, .notUnderstood)
        XCTAssertNil(missed?.parsed)
        XCTAssertEqual(missed?.meant, meant)
        XCTAssertEqual(missed?.heard, "前進四公分")
    }

    func testAListenWithNoTextCountsAsNothingHeardAndMovesOn() {
        var check = VoiceCheck(voice: TestVoice.so101)
        let first = check.prompt!
        let none = check.record(heard: "", latencyMs: nil)
        XCTAssertEqual(none?.outcome, .nothingHeard)
        XCTAssertEqual(none?.meant, first.meant)
        XCTAssertEqual(check.record(heard: " ", latencyMs: nil)?.outcome, .nothingHeard, "spaces are no text")
        XCTAssertEqual(check.prompt?.index, 2, "the prompt advances")
        check.record(heard: "聽不懂", latencyMs: nil)
        let summary = check.summary
        XCTAssertEqual(summary.read.nothingHeard, 2)
        XCTAssertEqual(summary.read.notUnderstood, 1)
        XCTAssertEqual(summary.read.total, 3)
    }

    /// Right means the same direction and distance: 一公分 answers 一點, since both resolve to 1 cm in this build; the
    /// amount word said stays in the try.
    func testATryIsScoredByWhatItWouldDoNotByItsAmountWord() {
        var check = VoiceCheck(voice: TestVoice.so101)
        while check.prompt?.meant != .move(.forward, .little) {
            check.record(heard: check.prompt!.meant.canonicalPhrase, latencyMs: 300)
        }
        let index = check.tries.count
        let oneCm = check.record(heard: "往前一公分", latencyMs: 300)
        XCTAssertEqual(oneCm?.outcome, .right)
        XCTAssertEqual(oneCm?.parsed, .move(.forward, .centimetres(1)), "the amount word said is kept")
        XCTAssertEqual(oneCm?.meant, .move(.forward, .little))
        for (heard, outcome) in [
            ("前進1cm", VoiceCheck.Outcome.right), ("前進兩公分", .wrongCommand), ("後退一公分", .wrongCommand),
            ("再一點", .wrongCommand),
        ] {
            check.redoLast()
            XCTAssertEqual(check.prompt?.index, index)
            XCTAssertEqual(check.record(heard: heard, latencyMs: 300)?.outcome, outcome, heard)
        }
        XCTAssertTrue(
            VoiceCommand.move(.left, .little).sameMeaning(as: .move(.left, .centimetres(1)), voice: TestVoice.so101))
        XCTAssertFalse(
            VoiceCommand.move(.left, .little).sameMeaning(as: .move(.right, .centimetres(1)), voice: TestVoice.so101))
        XCTAssertFalse(
            VoiceCommand.move(.up, .centimetres(2)).sameMeaning(as: .move(.up, .centimetres(3)), voice: TestVoice.so101)
        )
        XCTAssertTrue(VoiceCommand.again.sameMeaning(as: .again, voice: TestVoice.so101), "again matches only again")
        XCTAssertFalse(VoiceCommand.again.sameMeaning(as: .move(.forward, .little), voice: TestVoice.so101))
        XCTAssertFalse(VoiceCommand.move(.forward, .little).sameMeaning(as: .again, voice: TestVoice.so101))
        XCTAssertFalse(VoiceCommand.gripper(.close).sameMeaning(as: .gripper(.open), voice: TestVoice.so101))
        XCTAssertNotEqual(VoiceCommand.move(.left, .little), .move(.left, .centimetres(1)), "still distinct")
    }

    func testAFailedListenCountsAsListeningFailedAndIsARoundOneMiss() {
        var check = VoiceCheck(voice: TestVoice.so101)
        let failed = check.record(heard: "前進", latencyMs: 300, failure: "unavailable")
        XCTAssertEqual(failed?.outcome, .listeningFailed)
        XCTAssertEqual(failed?.failure, "unavailable")
        XCTAssertNil(failed?.parsed, "no command from a failed listen")
        XCTAssertNil(failed?.latencyMs, "not timed")
        XCTAssertEqual(check.prompt?.index, 1, "the prompt advances")
        let summary = check.summary
        XCTAssertEqual(summary.read.listeningFailed, 1)
        XCTAssertEqual(summary.read.notUnderstood, 0)
        XCTAssertEqual(summary.read.total, 1)
        XCTAssertEqual(summary.read.missed, 1)
    }

    func testAListenThatNeverStartedIsNotATryAndIsCountedOnItsOwn() {
        var check = VoiceCheck(voice: TestVoice.so101)
        let first = check.prompt
        check.listenDidNotStart()
        check.listenDidNotStart()
        XCTAssertEqual(check.prompt, first, "the prompt does not advance")
        XCTAssertTrue(check.tries.isEmpty)
        XCTAssertEqual(check.notStarted, 2)
        let summary = check.summary
        XCTAssertEqual(summary.notStarted, 2)
        XCTAssertEqual(summary.read.total, 0, "in no other count")
        XCTAssertEqual(summary.read.missed, 0, "and not in the gate")
        check.restart()
        XCTAssertEqual(check.notStarted, 0, "a restart drops them")
        for _ in 0..<84 { check.record(heard: check.prompt!.meant.canonicalPhrase, latencyMs: 300) }
        check.listenDidNotStart()
        XCTAssertEqual(check.notStarted, 0, "nothing counted after the end")
        XCTAssertTrue(check.summary.gatePassed)
    }

    func testARedoneTryIsKeptAndARedoneWrongCommandShowsInTheSummary() {
        var check = VoiceCheck(voice: TestVoice.so101)
        let meant = check.prompt!.meant
        let other = VoiceCommand.canonical.first { $0 != meant }!
        check.record(heard: other.canonicalPhrase, latencyMs: 300)
        let taken = check.redoLast()
        XCTAssertEqual(taken?.outcome, .wrongCommand)
        check.record(heard: meant.canonicalPhrase, latencyMs: 300)
        check.record(heard: "聽不懂", latencyMs: nil)
        check.redoLast()
        XCTAssertEqual(check.redone.map(\.outcome), [.wrongCommand, .notUnderstood], "kept, marked as redone")
        XCTAssertEqual(check.tries.count, 1)
        let summary = check.summary
        XCTAssertEqual(summary.read.wrongCommand, 0)
        XCTAssertEqual(summary.redoneWrongCommand, 1)
        check.restart()
        XCTAssertTrue(check.redone.isEmpty)
        XCTAssertEqual(check.summary.redoneWrongCommand, 0)
    }

    func testRedoAsksTheSamePromptAgainAndRestartBeginsAtTheTop() {
        var check = VoiceCheck(voice: TestVoice.so101)
        check.record(heard: "x", latencyMs: nil)
        check.record(heard: "y", latencyMs: nil)
        XCTAssertEqual(check.prompt?.index, 2)
        check.redoLast()
        XCTAssertEqual(check.prompt?.index, 1)
        XCTAssertEqual(check.tries.map(\.heard), ["x"])
        check.restart()
        XCTAssertEqual(check.prompt?.index, 0)
        XCTAssertTrue(check.tries.isEmpty)
        check.redoLast()
        XCTAssertEqual(check.prompt?.index, 0, "redo with no try does nothing")
    }

    func testTheSummaryCountsPerRoundWithMedianAndWorstLatency() {
        var check = VoiceCheck(voice: TestVoice.so101)
        let latencies = [400, 100, 300, 200]
        for latency in latencies { check.record(heard: check.prompt!.meant.canonicalPhrase, latencyMs: latency) }
        check.record(heard: "聽不懂", latencyMs: nil)
        let summary = check.summary
        XCTAssertEqual(summary.read, VoiceCheck.Counts(right: 4, wrongCommand: 0, notUnderstood: 1))
        XCTAssertEqual(summary.ownWords.total, 0)
        XCTAssertEqual(summary.medianLatencyMs, 250)
        XCTAssertEqual(summary.worstLatencyMs, 400)
        XCTAssertEqual(VoiceCheck.median([5, 1, 3].sorted()), 3)
        XCTAssertNil(VoiceCheck.median([]))
    }

    func testLatencyIsTakenOverParsedTriesAndATryAtTheLimitIsCountedNotTimed() {
        var check = VoiceCheck(voice: TestVoice.so101)
        check.record(heard: check.prompt!.meant.canonicalPhrase, latencyMs: 600)
        check.record(heard: check.prompt!.meant.canonicalPhrase, latencyMs: 700)
        check.record(heard: "網上一點", latencyMs: 5400)
        let limit = check.record(heard: check.prompt!.meant.canonicalPhrase, latencyMs: 300, reachedLimit: true)
        XCTAssertNil(limit?.latencyMs, "not timed")
        XCTAssertEqual(limit?.outcome, .right, "counted")
        let summary = check.summary
        XCTAssertEqual(summary.medianLatencyMs, 650, "the not-understood try is not timed in the summary")
        XCTAssertEqual(summary.worstLatencyMs, 700)
        XCTAssertEqual(summary.reachedLimit, 1)
        XCTAssertEqual(summary.read.right, 3)
        XCTAssertEqual(VoiceAxisEndpoint.phraseEndWait, 0.5)
        XCTAssertEqual(VoiceAxisEndpoint.listenLimit, 6)
    }

    func testTheGateWantsNoWrongCommandAndAtMostATenthOfRoundOneMissed() {
        func run(
            wrongAt: Set<Int> = [], missedAt: Set<Int> = [], silentAt: Set<Int> = [], failedAt: Set<Int> = []
        ) -> VoiceCheck.Summary {
            var check = VoiceCheck(voice: TestVoice.so101)
            var index = 0
            while let prompt = check.prompt {
                let heard: String
                if wrongAt.contains(index) {
                    heard = VoiceCommand.canonical.first { $0 != prompt.meant }!.canonicalPhrase
                } else if missedAt.contains(index) {
                    heard = "聽不懂\(index)"
                } else if silentAt.contains(index) {
                    heard = ""
                } else {
                    heard = prompt.meant.canonicalPhrase
                }
                check.record(heard: heard, latencyMs: 200, failure: failedAt.contains(index) ? "audio" : nil)
                index += 1
            }
            return check.summary
        }
        XCTAssertTrue(run().gatePassed)
        XCTAssertTrue(run(missedAt: Set(0..<6)).gatePassed, "6 of round 1's 63 is under a tenth")
        XCTAssertFalse(run(missedAt: Set(0..<7)).gatePassed, "7 of 63 is over a tenth")
        XCTAssertTrue(run(missedAt: [0, 1, 2], silentAt: [3, 4, 5]).gatePassed, "nothing heard is a miss too")
        XCTAssertFalse(run(missedAt: [0, 1, 2], silentAt: [3, 4, 5, 6]).gatePassed)
        XCTAssertTrue(run(missedAt: [0, 1], silentAt: [2, 3], failedAt: [4, 5]).gatePassed, "a failed listen too")
        XCTAssertFalse(run(missedAt: [0, 1], silentAt: [2, 3], failedAt: [4, 5, 6]).gatePassed)
        XCTAssertTrue(run(failedAt: Set(63..<84)).gatePassed, "round 2 has no miss limit for failures either")
        let ownWords = run(missedAt: Set(63..<84))
        XCTAssertTrue(ownWords.gatePassed, "round 2 has no miss limit")
        XCTAssertEqual(ownWords.ownWordsMisses, (63..<84).map { "聽不懂\($0)" }, "round 2's misses are listed")
        XCTAssertEqual(run(missedAt: [1, 70], silentAt: [71]).ownWordsMisses, ["聽不懂70"], "with text, round 2 only")
        XCTAssertFalse(run(wrongAt: [70]).gatePassed, "one wrong command fails, in either round")
        XCTAssertFalse(run(wrongAt: [5]).gatePassed)
        let split = run(wrongAt: [70], missedAt: [1, 2])
        XCTAssertEqual(split.read.notUnderstood, 2)
        XCTAssertEqual(split.ownWords.wrongCommand, 1)
        XCTAssertFalse(VoiceCheck(voice: TestVoice.so101).summary.gatePassed, "no try passes nothing")
    }
}
