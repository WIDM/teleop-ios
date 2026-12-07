import XCTest
@testable import TeleopCore

/// Which cue wins (interaction specification §5.4, C-F3).
final class CueSchedulerTests: XCTestCase {
    private var scheduler = CueScheduler()

    override func setUp() {
        scheduler = CueScheduler()
    }

    private func haptics(_ outputs: [CueOutput]) -> [Haptic] {
        outputs.compactMap { if case .haptic(let haptic) = $0 { return haptic } else { return nil } }
    }

    private func speech(_ outputs: [CueOutput]) -> [(keys: [SpeechKey], interrupt: Bool, id: Int)] {
        outputs.compactMap {
            if case .speak(let phrases, let interrupt, let id) = $0 {
                return (phrases.map(\.key), interrupt, id)
            } else {
                return nil
            }
        }
    }

    func testAHigherCuePreemptsALowerOne() {
        XCTAssertEqual(haptics(scheduler.raise(.limit(.workspace), at: 0, currentHold: nil)), [.end])
        XCTAssertEqual(
            haptics(scheduler.raise(.emergencyStop(.button, takeDiscarded: false), at: 100, currentHold: nil)), [.alarm]
        )
    }

    func testALowerCueArrivingWhileAHigherPlaysIsDropped() {
        _ = scheduler.raise(.letGo(.tooFast), at: 0, currentHold: nil)
        XCTAssertEqual(haptics(scheduler.raise(.limit(.blocked), at: 100, currentHold: nil)), [])
        XCTAssertTrue(scheduler.log.last!.dropped)
        XCTAssertEqual(haptics(scheduler.tick(at: 900, currentHold: nil)), [], "a dropped cue never comes back")
    }

    func testGoWaitsForAHigherCueAndPlaysWhenItEnds() {
        _ = scheduler.raise(.limit(.workspace), at: 0, currentHold: 7)
        XCTAssertEqual(haptics(scheduler.raise(.holdLive(hold: 7), at: 50, currentHold: 7)), [])
        XCTAssertEqual(haptics(scheduler.tick(at: 300, currentHold: 7)), [], "END still plays")
        XCTAssertEqual(haptics(scheduler.tick(at: 380, currentHold: 7)), [.go], "END is 380 ms long")
    }

    /// ON TARGET sits between END and GO: GO waits for it, END cuts it short, and it goes into the cue log.
    func testOnTargetPlaysAboveGoAndBelowEnd() {
        XCTAssertEqual(haptics(scheduler.raise(.onTarget, at: 0, currentHold: 2)), [.onTarget])
        XCTAssertEqual(
            scheduler.log.last,
            CueLogEntry(atMs: 0, event: .onTarget, haptic: .onTarget, sound: nil, speech: [], dropped: false))
        XCTAssertEqual(haptics(scheduler.raise(.holdLive(hold: 2), at: 100, currentHold: 2)), [])
        XCTAssertEqual(haptics(scheduler.tick(at: 349, currentHold: 2)), [])
        XCTAssertEqual(haptics(scheduler.tick(at: 350, currentHold: 2)), [.go])
        XCTAssertEqual(haptics(scheduler.raise(.onTarget, at: 1000, currentHold: nil)), [.onTarget])
        XCTAssertEqual(haptics(scheduler.raise(.limit(.blocked), at: 1100, currentHold: nil)), [.end])
        _ = scheduler.raise(.limit(.workspace), at: 2000, currentHold: nil)
        XCTAssertEqual(haptics(scheduler.raise(.onTarget, at: 2100, currentHold: nil)), [], "dropped under END")
    }

    func testGoNeverWaitsLongerThan400Ms() {
        _ = scheduler.raise(.letGo(.watchdog), at: 0, currentHold: 3)
        _ = scheduler.raise(.holdLive(hold: 3), at: 10, currentHold: 3)
        XCTAssertEqual(haptics(scheduler.tick(at: 409, currentHold: 3)), [])
        XCTAssertEqual(haptics(scheduler.tick(at: 410, currentHold: 3)), [.go])
    }

    /// "GO only for its own hold": a GO still waiting when its hold ended is never played.
    func testAWaitingGoIsDroppedWhenItsHoldHasEnded() {
        _ = scheduler.raise(.refused(.deadInput), at: 0, currentHold: 4)
        _ = scheduler.raise(.holdLive(hold: 4), at: 20, currentHold: 4)
        XCTAssertEqual(haptics(scheduler.tick(at: 300, currentHold: nil)), [])
        XCTAssertEqual(haptics(scheduler.tick(at: 500, currentHold: 5)), [])
        XCTAssertFalse(scheduler.needsTicks)
    }

    func testGoForAHoldThatIsNoLongerEngagedIsNotPlayed() {
        XCTAssertEqual(haptics(scheduler.raise(.holdLive(hold: 1), at: 0, currentHold: 2)), [])
        XCTAssertEqual(haptics(scheduler.raise(.holdLive(hold: 2), at: 0, currentHold: 2)), [.go])
    }

    func testTheSameCueNeverRepeatsWithin300Ms() {
        XCTAssertEqual(haptics(scheduler.raise(.refused(.deadInput), at: 0, currentHold: nil)), [.no])
        XCTAssertEqual(haptics(scheduler.raise(.refused(.deadInput), at: 299, currentHold: nil)), [])
        XCTAssertEqual(haptics(scheduler.raise(.refused(.deadInput), at: 300, currentHold: nil)), [.no])
    }

    /// C-F3: GO is never dropped. A quick release and press makes the next hold's GO come within 300 ms of the
    /// last one; it waits out the repeat gap instead.
    func testAGoWithin300MsOfTheLastOneWaitsInsteadOfBeingDropped() {
        XCTAssertEqual(haptics(scheduler.raise(.holdLive(hold: 1), at: 0, currentHold: 1)), [.go])
        XCTAssertEqual(haptics(scheduler.raise(.holdLive(hold: 2), at: 190, currentHold: 2)), [])
        XCTAssertFalse(scheduler.log.last!.dropped)
        XCTAssertEqual(haptics(scheduler.tick(at: 299, currentHold: 2)), [])
        XCTAssertEqual(haptics(scheduler.tick(at: 300, currentHold: 2)), [.go])
    }

    func testSoundsAlwaysPlay() {
        _ = scheduler.raise(.emergencyStop(.button, takeDiscarded: false), at: 0, currentHold: nil)
        XCTAssertTrue(scheduler.raise(.takeDiscarded, at: 10, currentHold: nil).contains(.sound(.discarded)))
    }

    func testEmergencyStopAndLinkLostInterruptSpeech() {
        let first = speech(scheduler.raise(.takeSaved(count: 3), at: 0, currentHold: nil))
        XCTAssertEqual(first.map(\.interrupt), [false])
        let stop = speech(scheduler.raise(.emergencyStop(.behind, takeDiscarded: true), at: 100, currentHold: nil))
        XCTAssertEqual(stop.map(\.interrupt), [true])
        XCTAssertEqual(stop.first?.keys, [.estop, .causeBehind, .takeDiscarded, .resetPrompt])
        // The cut-off utterance reports its end late; that must not free the voice the stop is using.
        XCTAssertTrue(scheduler.speechFinished(id: first[0].id, at: 110).isEmpty)
        XCTAssertTrue(speech(scheduler.raise(.refused(.emergencyStop), at: 120, currentHold: nil)).isEmpty)
    }

    func testRecorderNewsIsQueuedAndNeverDropped() {
        let first = speech(scheduler.raise(.takeDiscarded, at: 0, currentHold: nil))
        XCTAssertTrue(speech(scheduler.raise(.ready, at: 10, currentHold: nil)).isEmpty)
        XCTAssertTrue(scheduler.needsTicks)
        XCTAssertEqual(speech(scheduler.speechFinished(id: first[0].id, at: 900)).map(\.keys), [[.ready]])
    }

    func testReasonsAreDroppedWhileSomethingIsSpokenButTheirHapticPlays() {
        _ = scheduler.raise(.ready, at: 0, currentHold: nil)
        let outputs = scheduler.raise(.limit(.blocked), at: 50, currentHold: nil)
        XCTAssertEqual(haptics(outputs), [.end])
        XCTAssertTrue(speech(outputs).isEmpty)
        XCTAssertEqual(scheduler.log.last?.speech, [])
    }

    func testEachRefusalReasonIsSpokenAtMostOnceEvery3s() {
        let first = speech(scheduler.raise(.refused(.noLink), at: 0, currentHold: nil))
        XCTAssertEqual(first.map(\.keys), [[.noLink]])
        _ = scheduler.speechFinished(id: first[0].id, at: 500)
        let again = scheduler.raise(.refused(.noLink), at: 1000, currentHold: nil)
        XCTAssertEqual(haptics(again), [.no], "the press is still answered")
        XCTAssertTrue(speech(again).isEmpty)
        XCTAssertEqual(speech(scheduler.raise(.refused(.noLink), at: 3000, currentHold: nil)).map(\.keys), [[.noLink]])
    }

    /// Plays `refusals` at their times, ending each utterance `utteranceMs` after it starts, and returns every
    /// sentence spoken, in order.
    private func spokenSentences(_ refusals: [(atMs: Int, event: FeedbackEvent)], utteranceMs: Int) -> [[SpeechKey]] {
        var spoken: [[SpeechKey]] = []
        var ends: [(atMs: Int, id: Int)] = []
        func take(_ outputs: [CueOutput], at now: Int) {
            for utterance in speech(outputs) {
                spoken.append(utterance.keys)
                ends.append((now + utteranceMs, utterance.id))
            }
        }
        for refusal in refusals {
            while let end = ends.first, end.atMs <= refusal.atMs {
                ends.removeFirst()
                take(scheduler.speechFinished(id: end.id, at: end.atMs), at: end.atMs)
            }
            take(scheduler.raise(refusal.event, at: refusal.atMs, currentHold: nil), at: refusal.atMs)
        }
        while let end = ends.first {
            ends.removeFirst()
            take(scheduler.speechFinished(id: end.id, at: end.atMs), at: end.atMs)
        }
        return spoken
    }

    /// The hand test of 1.9.0: eight presses into a joint limit within seven seconds, each refused by the server. The
    /// reason was said seven times, for 23 s; now at most once every 3 s, so three times.
    func testServerRefusalsInARowAreSpokenAtMostOnceEvery3s() {
        let times = [0, 1_050, 2_750, 3_390, 4_740, 5_750, 6_590, 7_440]
        let spoken = spokenSentences(
            times.map { ($0, .serverRefusal(.jointLimit, accepted: false)) }, utteranceMs: 3_230)
        XCTAssertEqual(spoken, Array(repeating: [.refusedJointLimit], count: 3))
        XCTAssertFalse(scheduler.needsTicks, "nothing is left waiting")
    }

    /// A start refused and a hold ended by the server for the same class say the same reason: held back alike.
    func testAServerRefusalIsHeldBackByTheSameClassEitherWay() {
        let first = scheduler.raise(.serverRefusal(.contact, accepted: true), at: 0, currentHold: nil)
        XCTAssertEqual(speech(first).map(\.keys), [[.refusedContact]])
        _ = scheduler.speechFinished(id: speech(first)[0].id, at: 1_000)
        let again = scheduler.raise(.serverRefusal(.contact, accepted: false), at: 1_500, currentHold: nil)
        XCTAssertEqual(haptics(again), [.no], "the press is still answered")
        XCTAssertTrue(speech(again).isEmpty)
        let other = scheduler.raise(.serverRefusal(.jointLimit, accepted: false), at: 2_000, currentHold: nil)
        XCTAssertEqual(speech(other).map(\.keys), [[.refusedJointLimit]], "another class is its own reason")
    }

    /// A sentence already waiting is not queued a second time; different sentences all wait, in order.
    func testTheSameSentenceNeverWaitsTwice() {
        let first = speech(scheduler.raise(.takeDiscarded, at: 0, currentHold: nil))
        _ = scheduler.raise(.voiceControl(.notUnderstood), at: 100, currentHold: nil)
        _ = scheduler.raise(.voiceControl(.tooFar), at: 200, currentHold: nil)
        _ = scheduler.raise(.voiceControl(.notUnderstood), at: 300, currentHold: nil)
        XCTAssertTrue(scheduler.log.last!.dropped)
        let second = speech(scheduler.speechFinished(id: first[0].id, at: 2_000))
        XCTAssertEqual(second.map(\.keys), [[.voiceNotUnderstood]])
        let third = speech(scheduler.speechFinished(id: second[0].id, at: 3_000))
        XCTAssertEqual(third.map(\.keys), [[.voiceTooFar]])
        XCTAssertTrue(scheduler.speechFinished(id: third[0].id, at: 4_000).isEmpty, "said once each")
    }

    /// A sentence raised while that same sentence is being said is not queued to follow it.
    func testASentenceBeingSaidIsNotQueuedAgain() {
        let first = speech(scheduler.raise(.voiceControl(.notUnderstood), at: 0, currentHold: nil))
        let again = scheduler.raise(.voiceControl(.notUnderstood), at: 500, currentHold: nil)
        XCTAssertEqual(haptics(again), [.no], "still felt")
        XCTAssertTrue(speech(again).isEmpty)
        XCTAssertTrue(scheduler.speechFinished(id: first[0].id, at: 1_500).isEmpty)
        XCTAssertFalse(scheduler.needsTicks)
    }

    /// A STOP that has reached no robot is said after "Link lost.", never dropped under it, nor under the alarm's own
    /// words (J7).
    func testNotStoppedWaitsForTheVoiceAndIsNeverDropped() {
        let alarm = speech(scheduler.raise(.emergencyStop(.button, takeDiscarded: false), at: 0, currentHold: nil))
        let lost = speech(scheduler.raise(.linkLost(holdEngaged: false), at: 2700, currentHold: nil))
        XCTAssertEqual(lost.map(\.keys), [[.linkLost]])
        XCTAssertTrue(scheduler.speechFinished(id: alarm[0].id, at: 2710).isEmpty, "the alarm's words were cut off")
        let refused = scheduler.raise(.refused(.notStopped), at: 2720, currentHold: nil)
        XCTAssertEqual(haptics(refused), [.no], "the alarm's rattle has ended")
        XCTAssertTrue(speech(refused).isEmpty, "not over Link lost.")
        XCTAssertEqual(scheduler.log.last?.speech, [.notStopped])
        XCTAssertEqual(scheduler.log.last?.dropped, false)
        XCTAssertEqual(speech(scheduler.speechFinished(id: lost[0].id, at: 3500)).map(\.keys), [[.notStopped]])
    }

    /// A "No link. Not stopped." still waiting when the phone announces an emergency stop, as when the owed STOP goes out
    /// at a quick reconnect, is no longer said: it would follow the alarm's words and contradict them. Other news waits.
    func testAnEmergencyStopDropsAWaitingNotStoppedButNoOtherNews() {
        let lost = speech(scheduler.raise(.linkLost(holdEngaged: false), at: 0, currentHold: nil))
        _ = scheduler.raise(.refused(.notStopped), at: 10, currentHold: nil)
        _ = scheduler.raise(.takeDiscarded, at: 20, currentHold: nil)
        let alarm = speech(scheduler.raise(.emergencyStop(.button, takeDiscarded: false), at: 300, currentHold: nil))
        XCTAssertEqual(alarm.map(\.interrupt), [true])
        XCTAssertTrue(scheduler.speechFinished(id: lost[0].id, at: 310).isEmpty)
        let next = speech(scheduler.speechFinished(id: alarm[0].id, at: 4000))
        XCTAssertEqual(next.map(\.keys), [[.takeDiscarded]])
        XCTAssertTrue(scheduler.speechFinished(id: next[0].id, at: 5000).isEmpty, "nothing else waits")
    }

    /// The dropped "No link. Not stopped." was never said: one raised soon after, as when the connection that took the
    /// owed STOP fails right after its welcome, is said after the alarm's words, not kept quiet as a repeat.
    func testANotStoppedDroppedByTheAlarmDoesNotSilenceTheNextOne() {
        let lost = speech(scheduler.raise(.linkLost(holdEngaged: false), at: 0, currentHold: nil))
        _ = scheduler.raise(.refused(.notStopped), at: 10, currentHold: nil)
        let alarm = speech(scheduler.raise(.emergencyStop(.button, takeDiscarded: false), at: 1500, currentHold: nil))
        XCTAssertTrue(scheduler.speechFinished(id: lost[0].id, at: 1510).isEmpty, "the first one was dropped")
        _ = scheduler.raise(.refused(.notStopped), at: 2500, currentHold: nil)
        XCTAssertEqual(scheduler.log.last?.speech, [.notStopped])
        XCTAssertEqual(speech(scheduler.speechFinished(id: alarm[0].id, at: 4000)).map(\.keys), [[.notStopped]])
    }

    /// Voice fine control's sentences are not refusals: a second "Not understood." two seconds after the first is
    /// spoken, and one raised while another phrase is said waits for the voice.
    func testVoiceControlSentencesRepeatAndWaitForTheVoice() {
        let first = scheduler.raise(.voiceControl(.notUnderstood), at: 0, currentHold: nil)
        XCTAssertEqual(haptics(first), [.no])
        XCTAssertEqual(speech(first).map(\.keys), [[.voiceNotUnderstood]])
        _ = scheduler.speechFinished(id: speech(first)[0].id, at: 1_000)
        let second = scheduler.raise(.voiceControl(.notUnderstood), at: 2_000, currentHold: nil)
        XCTAssertEqual(speech(second).map(\.keys), [[.voiceNotUnderstood]], "not held back as a refusal is")
        let queued = scheduler.raise(.voiceControl(.tooFar), at: 2_500, currentHold: nil)
        XCTAssertTrue(speech(queued).isEmpty, "queued behind the phrase in progress")
        XCTAssertFalse(scheduler.log.last!.dropped)
        let next = scheduler.speechFinished(id: speech(second)[0].id, at: 3_000)
        XCTAssertEqual(speech(next).map(\.keys), [[.voiceTooFar]], "said once the voice is free")
    }

    /// "Not now" is one NO for each press that starts nothing, and never spoken.
    func testVoiceControlNotNowIsFeltOnly() {
        let outputs = scheduler.raise(.voiceControl(.notNow), at: 0, currentHold: nil)
        XCTAssertEqual(haptics(outputs), [.no])
        XCTAssertTrue(speech(outputs).isEmpty)
        XCTAssertEqual(haptics(scheduler.raise(.voiceControl(.notNow), at: 400, currentHold: nil)), [.no])
    }

    func testADeadInputIsFeltButNotSpoken() {
        let outputs = scheduler.raise(.refused(.deadInput), at: 0, currentHold: nil)
        XCTAssertEqual(outputs, [.haptic(.no)])
    }

    func testAnUnreportedEndOfSpeechDoesNotSilenceTheAppForever() {
        _ = scheduler.raise(.ready, at: 0, currentHold: nil)
        _ = scheduler.raise(.takeDiscarded, at: 10, currentHold: nil)
        XCTAssertEqual(speech(scheduler.tick(at: 15_000, currentHold: nil)).map(\.keys), [[.takeDiscarded]])
    }

    func testStoppingHapticsForgetsAWaitingGo() {
        _ = scheduler.raise(.emergencyStop(.button, takeDiscarded: false), at: 0, currentHold: 1)
        _ = scheduler.raise(.holdLive(hold: 1), at: 10, currentHold: 1)
        XCTAssertEqual(scheduler.stopHaptics(), [.stopHaptics])
        XCTAssertEqual(haptics(scheduler.tick(at: 500, currentHold: 1)), [])
        XCTAssertEqual(
            haptics(scheduler.raise(.limit(.wrist), at: 520, currentHold: nil)), [.end], "nothing plays any more")
    }

    // MARK: Voice fine control's tick that says the app listens again

    private let listenAgain = FeedbackEvent.voiceControl(.listenAgain)

    func testTheListenAgainTickPlaysAtOnceWhenTheChannelIsFree() {
        XCTAssertEqual(
            scheduler.raise(listenAgain, at: 0, currentHold: nil), [.haptic(.go), .listenAgainSettled(played: true)])
        XCTAssertFalse(scheduler.needsTicks)
    }

    func testTheListenAgainTickWaitsBehindAnEndAndIsNotDropped() {
        _ = scheduler.raise(.limit(.workspace), at: 0, currentHold: nil)
        XCTAssertEqual(scheduler.raise(listenAgain, at: 50, currentHold: nil), [])
        XCTAssertFalse(scheduler.log.last!.dropped)
        XCTAssertTrue(scheduler.needsTicks)
        XCTAssertEqual(scheduler.tick(at: 300, currentHold: nil), [], "END still plays")
        XCTAssertEqual(
            scheduler.tick(at: 380, currentHold: nil), [.haptic(.go), .listenAgainSettled(played: true)],
            "END is 380 ms long")
        XCTAssertFalse(scheduler.needsTicks)
    }

    func testTheListenAgainTickPlaysAtTheLongestWait() {
        _ = scheduler.raise(.emergencyStop(.button, takeDiscarded: false), at: 0, currentHold: nil)
        XCTAssertEqual(scheduler.raise(listenAgain, at: 100, currentHold: nil), [])
        XCTAssertEqual(scheduler.tick(at: 499, currentHold: nil), [])
        XCTAssertEqual(
            scheduler.tick(at: 100 + CueScheduler.goWaitMaxMs, currentHold: nil),
            [.haptic(.go), .listenAgainSettled(played: true)])
    }

    func testStoppingTheHapticsForgetsAWaitingTickAndSaysSo() {
        _ = scheduler.raise(.limit(.workspace), at: 0, currentHold: nil)
        _ = scheduler.raise(listenAgain, at: 50, currentHold: nil)
        XCTAssertEqual(scheduler.stopHaptics(), [.stopHaptics, .listenAgainSettled(played: false)])
        XCTAssertEqual(scheduler.tick(at: 1000, currentHold: nil), [], "forgotten")
        XCTAssertEqual(scheduler.stopHaptics(), [.stopHaptics], "nothing waits: nothing to say")
    }

    func testDroppingTheTickForgetsItWithNoOutput() {
        _ = scheduler.raise(.limit(.workspace), at: 0, currentHold: nil)
        _ = scheduler.raise(listenAgain, at: 50, currentHold: nil)
        scheduler.dropListenAgain()
        XCTAssertFalse(scheduler.needsTicks)
        XCTAssertEqual(scheduler.tick(at: 1000, currentHold: nil), [])
    }
}
