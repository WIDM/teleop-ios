import XCTest
@testable import TeleopCore

final class VoiceAxisEndpointTests: XCTestCase {
    func testEarlyPhraseFinalizedAfterAdapterEndsAudioRemainsFresh() {
        for captured in [0.7, 1.2, 2.0] {
            var endpoint = VoiceAxisEndpoint(startedAt: 0)
            let deadlines = endpoint.deadlines(for: "只調高度", capturedAt: captured, now: captured + 0.1)
            var session = VoiceAxisSession()
            session.enable()
            let epoch = session.beginListening()!
            XCTAssertNil(
                session.accept(
                    "只調高度", final: false, epoch: epoch, capturedAt: captured,
                    now: captured + 0.1, inputIdle: true))
            let finalizedAt = deadlines.endAudioAt + 0.3
            XCTAssertLessThan(finalizedAt, deadlines.finishAt)
            XCTAssertEqual(
                session.accept(
                    "只調高度", final: true, epoch: epoch, capturedAt: captured,
                    now: finalizedAt, inputIdle: true), .height)
        }
    }

    func testDuplicatePartialDoesNotPostponeEndOfAudio() {
        var endpoint = VoiceAxisEndpoint(startedAt: 0)
        let first = endpoint.deadlines(for: "只調高度", capturedAt: 1, now: 1.1)
        XCTAssertEqual(endpoint.deadlines(for: "只調高度", capturedAt: 1, now: 2.5), first)
    }

    func testSlowPhraseCanUseFullCaptureWindowUntilExactPartialExists() {
        var endpoint = VoiceAxisEndpoint(startedAt: 10)
        XCTAssertEqual(endpoint.deadlines(for: "只調", capturedAt: 12, now: 12.1), endpoint.hardDeadlines)
        let deadlines = endpoint.deadlines(for: "只調前後", capturedAt: 14.3, now: 14.4)
        XCTAssertGreaterThan(deadlines.endAudioAt, 14.4)
        XCTAssertLessThan(deadlines.endAudioAt, 16)
    }

    func testChangedNonCommandPartialCancelsEarlyEndpoint() {
        var endpoint = VoiceAxisEndpoint(startedAt: 0)
        let proposed = endpoint.deadlines(for: "只調高度", capturedAt: 1, now: 1.1)
        XCTAssertLessThan(proposed.endAudioAt, 6)
        XCTAssertEqual(endpoint.deadlines(for: "只調高度不要移動", capturedAt: 1.3, now: 1.4), endpoint.hardDeadlines)
    }

    func testFinalResultAfterFreshnessWindowStillCannotSelect() {
        var endpoint = VoiceAxisEndpoint(startedAt: 0)
        let deadlines = endpoint.deadlines(for: "只調左右", capturedAt: 1, now: 1.1)
        XCTAssertLessThanOrEqual(deadlines.finishAt, 4)
        var session = VoiceAxisSession()
        session.enable()
        let epoch = session.beginListening()!
        XCTAssertNil(session.accept("只調左右", final: true, epoch: epoch, capturedAt: 1, now: 4.01, inputIdle: true))
        session.suspend()
        XCTAssertNil(session.accept("只調左右", final: true, epoch: epoch, capturedAt: 1, now: 1.5, inputIdle: true))
    }

    // MARK: A session's listen

    private func session(startedAt: TimeInterval = 0) -> VoiceAxisEndpoint {
        VoiceAxisEndpoint(startedAt: startedAt, vocabulary: .voiceCommands, timing: .session)
    }

    /// Until a text is heard the audio ends 50 s after the start and the listen is given up at 53 s, both a limit; an
    /// empty partial starts no other time.
    func testASessionsListenWaitsFiftySecondsForAFirstText() {
        var endpoint = session(startedAt: 10)
        XCTAssertEqual(endpoint.hardDeadlines, .init(endAudioAt: 60, finishAt: 63, reason: .limit))
        XCTAssertEqual(endpoint.deadlines(for: "", capturedAt: 10, now: 30), endpoint.hardDeadlines)
        XCTAssertEqual(
            VoiceAxisEndpoint(startedAt: 10).hardDeadlines, .init(endAudioAt: 16, finishAt: 19, reason: .limit))
    }

    /// From the first non-empty partial, at the time it arrived: six seconds of audio and nine to give up, cut as a
    /// limit; a later partial does not move that time.
    func testSixSecondsFromTheFirstText() {
        var endpoint = session()
        XCTAssertEqual(
            endpoint.deadlines(for: "前進", capturedAt: 20, now: 20.2),
            .init(endAudioAt: 26.2, finishAt: 29.2, reason: .limit))
        XCTAssertEqual(
            endpoint.deadlines(for: "前進三", capturedAt: 22, now: 22.1),
            .init(endAudioAt: 26.2, finishAt: 29.2, reason: .limit))
    }

    /// Never later than the 50 and 53 s of the start.
    func testTheFirstTextNeverPassesTheCap() {
        var endpoint = session()
        XCTAssertEqual(
            endpoint.deadlines(for: "往", capturedAt: 47, now: 47.5), .init(endAudioAt: 50, finishAt: 53, reason: .limit)
        )
    }

    /// Only the shortening after a partial that is a phrase of the table is a phrase end; a phrase the six seconds cut
    /// first is a limit.
    func testOnlyTheShorteningAfterAPhraseIsAPhraseEnd() {
        var endpoint = session()
        _ = endpoint.deadlines(for: "前進", capturedAt: 20, now: 20.2)
        let early = endpoint.deadlines(for: "前進一點", capturedAt: 21, now: 21.1)
        XCTAssertEqual(early.endAudioAt, 21.6, accuracy: 1e-6)
        XCTAssertEqual(early.finishAt, 24, accuracy: 1e-6)
        XCTAssertEqual(early.reason, .phraseEnd)
        var cut = session()
        _ = cut.deadlines(for: "前進", capturedAt: 20, now: 20)
        let late = cut.deadlines(for: "前進一點", capturedAt: 25.8, now: 25.9)
        XCTAssertEqual(late.endAudioAt, 26, accuracy: 1e-6)
        XCTAssertEqual(late.reason, .limit, "cut at the first text's six seconds")
        var capped = session()
        let atTheCap = capped.deadlines(for: "前進一點", capturedAt: 49.8, now: 49.9)
        XCTAssertEqual(atTheCap.endAudioAt, 50, accuracy: 1e-6)
        XCTAssertEqual(atTheCap.reason, .limit, "cut at 50 s")
    }

    /// A tap's deadlines carry what 1.8.0 called each end: earlier than the hard deadline is a phrase end.
    func testATapsDeadlinesCarryOneEightsReason() {
        var endpoint = VoiceAxisEndpoint(startedAt: 0, vocabulary: .voiceCommands)
        XCTAssertEqual(endpoint.deadlines(for: "前進", capturedAt: 1, now: 1.1).reason, .limit)
        XCTAssertEqual(endpoint.deadlines(for: "前進一點", capturedAt: 1.2, now: 1.3).reason, .phraseEnd)
        var late = VoiceAxisEndpoint(startedAt: 0, vocabulary: .voiceCommands)
        XCTAssertEqual(late.deadlines(for: "前進一點", capturedAt: 5.8, now: 5.9).reason, .limit, "not before 6 s")
    }
}
