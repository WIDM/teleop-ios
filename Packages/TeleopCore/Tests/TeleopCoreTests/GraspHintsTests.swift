import XCTest
import simd

@testable import TeleopCore

/// The grasp hints, judged in the operator's frame (right, forward, up, metres) with a 25 mm target.
final class GraspHintsTests: XCTestCase {
    private let rules = GraspHintRules(
        offTarget: true, noContact: true, liftCheck: true, nearM: 0.10, liftRiseM: 0.010, followShare: 0.75)
    private let target = SIMD3<Double>(0, 0.20, 0.0125)

    private func hints(_ rules: GraspHintRules? = nil) -> GraspHints {
        GraspHints(rules: rules ?? self.rules, targetSize: 0.025)
    }

    /// The pinch point `offset` from the target's centre, the target where it rests unless given.
    private func look(
        _ offset: SIMD3<Double> = .zero, target: SIMD3<Double>? = nil, approximate: Bool = false,
        jawsOpen: Bool? = false, noTarget: Bool = false
    ) -> GraspHints.Look {
        let thing = target ?? self.target
        return GraspHints.Look(
            pinch: thing + offset, target: noTarget ? nil : thing, approximate: approximate, jawsOpen: jawsOpen)
    }

    // MARK: off target

    func testAFirstCloseBesideTheTargetSaysWhichWayToGo() {
        var rule = hints()
        // The pinch point 20 mm left of and 10 mm behind the target: go right 2 cm and forward 1 cm.
        let hint = rule.closePressed(look(SIMD3(-0.020, -0.010, 0), jawsOpen: true))
        XCTAssertEqual(hint, .offTarget(GraspAim(first: .right, firstCm: 2, second: .forward, secondCm: 1)))
    }

    func testTheLargerWayIsSaidFirst() {
        var rule = hints()
        let hint = rule.closePressed(look(SIMD3(0.004, 0.031, 0), jawsOpen: true))
        XCTAssertEqual(hint, .offTarget(GraspAim(first: .back, firstCm: 3)), "4 mm across rounds to 0 cm: not said")
        rule = hints()
        XCTAssertEqual(
            rule.closePressed(look(SIMD3(-0.012, 0.031, 0), jawsOpen: true)),
            .offTarget(GraspAim(first: .back, firstCm: 3, second: .right, secondCm: 1)), "forward-back is larger here")
    }

    /// Exactly at a threshold, as the guide's single-precision positions deliver it.
    func testTheThresholdsHoldThroughSinglePrecision() {
        func across(_ metres: Double) -> GraspHint? {
            var rule = hints()
            let pinch = SIMD3<Double>(SIMD3<Float>(SIMD3(target.x - metres, target.y, target.z)))
            let thing = SIMD3<Double>(SIMD3<Float>(target))
            return rule.closePressed(GraspHints.Look(pinch: pinch, target: thing, approximate: false, jawsOpen: true))
        }
        XCTAssertNil(across(0.0125), "half the size: still on the target")
        XCTAssertNotNil(across(0.0126))
        XCTAssertNotNil(across(0.10), "exactly near: still aimed at it")
        XCTAssertNil(across(0.1001))
    }

    func testWithinHalfTheTargetsSizeNothingIsSaid() {
        var rule = hints()
        XCTAssertNil(rule.closePressed(look(SIMD3(0.012, 0, 0), jawsOpen: true)))
        rule = hints()
        XCTAssertNotNil(rule.closePressed(look(SIMD3(0.0126, 0, 0), jawsOpen: true)), "just past half of 25 mm")
    }

    func testFartherThanNearIsNotTakenAsAimedAtTheTarget() {
        var rule = hints()
        XCTAssertNil(rule.closePressed(look(SIMD3(0.101, 0, 0), jawsOpen: true)))
        rule = hints()
        XCTAssertNotNil(rule.closePressed(look(SIMD3(0.099, 0, 0), jawsOpen: true)))
    }

    func testHeightIsNotJudged() {
        var rule = hints()
        XCTAssertNil(rule.closePressed(look(SIMD3(0, 0, 0.05), jawsOpen: true)))
    }

    func testOnlyTheFirstCloseOfAnAttemptIsJudged() {
        var rule = hints()
        XCTAssertNotNil(rule.closePressed(look(SIMD3(0.03, 0, 0), jawsOpen: true)))
        XCTAssertNil(rule.closePressed(look(SIMD3(0.03, 0, 0))), "a second press without an open: same attempt")
        rule.openPressed()
        XCTAssertNotNil(rule.closePressed(look(SIMD3(0.03, 0, 0), jawsOpen: true)), "an open ends the attempt")
        rule.reset()
        XCTAssertNotNil(rule.closePressed(look(SIMD3(0.03, 0, 0), jawsOpen: true)), "a reset ends it too")
    }

    func testNoTargetOrAnApproximatePinchPointSaysNothing() {
        var rule = hints()
        XCTAssertNil(rule.closePressed(look(SIMD3(0.03, 0, 0), jawsOpen: true, noTarget: true)))
        rule = hints()
        XCTAssertNil(rule.closePressed(look(SIMD3(0.03, 0, 0), approximate: true, jawsOpen: true)))
    }

    func testTheSwitchSilencesOffTargetOnly() {
        var off = rules
        off.offTarget = false
        var rule = hints(off)
        XCTAssertNil(rule.closePressed(look(SIMD3(0.03, 0, 0), jawsOpen: true)))
    }

    func testTheAimRoundsToWholeCentimetres() {
        XCTAssertEqual(GraspAim.from(SIMD2(0.0149, 0)), GraspAim(first: .right, firstCm: 1))
        XCTAssertEqual(GraspAim.from(SIMD2(-0.015, 0)), GraspAim(first: .left, firstCm: 2))
        XCTAssertNil(GraspAim.from(SIMD2(0.0049, -0.0049)))
        XCTAssertEqual(
            GraspAim.from(SIMD2(0.009, -0.009)), GraspAim(first: .right, firstCm: 1, second: .back, secondCm: 1),
            "on a tie the left-right way comes first")
    }

    // MARK: no contact yet

    /// The attempt's first close decides: one begun beside the target leaves it to the off-target hint even after the
    /// jaws are moved onto it, and one begun on it is told even if a later close is beside it.
    func testTheFirstCloseOfTheAttemptDecides() {
        var rule = hints()
        XCTAssertNotNil(rule.closePressed(look(SIMD3(0.03, 0, 0), jawsOpen: true)))
        rule.closeReleased(look(SIMD3(0.03, 0, 0)))
        XCTAssertNil(rule.closePressed(look()))
        XCTAssertNil(rule.closeEnded(.unconfirmed))
        rule = hints()
        XCTAssertNil(rule.closePressed(look(jawsOpen: true)))
        rule.closeReleased(look())
        XCTAssertNil(rule.closePressed(look(SIMD3(0.03, 0, 0))))
        XCTAssertEqual(rule.closeEnded(.unconfirmed), .noContactYet)
    }

    func testACloseOnTheTargetEndingUnconfirmedSaysToHoldOnce() {
        var rule = hints()
        XCTAssertNil(rule.closePressed(look(SIMD3(0.005, 0, 0), jawsOpen: true)))
        XCTAssertEqual(rule.closeEnded(.unconfirmed), .noContactYet)
        XCTAssertNil(rule.closePressed(look(SIMD3(0.005, 0, 0))))
        XCTAssertNil(rule.closeEnded(.unconfirmed), "once per attempt")
        rule.openPressed()
        XCTAssertNil(rule.closePressed(look(SIMD3(0.005, 0, 0), jawsOpen: true)))
        XCTAssertEqual(rule.closeEnded(.unconfirmed), .noContactYet, "a new attempt may say it again")
    }

    func testContactOrEmptyJawsSayNothingNew() {
        var rule = hints()
        _ = rule.closePressed(look(SIMD3(0.005, 0, 0), jawsOpen: true))
        XCTAssertNil(rule.closeEnded(.contact))
        XCTAssertNil(rule.closeEnded(.empty))
    }

    func testAnAttemptBegunOffTargetLeavesItToTheOffTargetHint() {
        var rule = hints()
        XCTAssertNotNil(rule.closePressed(look(SIMD3(0.03, 0, 0), jawsOpen: true)))
        XCTAssertNil(rule.closeEnded(.unconfirmed))
    }

    func testWithoutAnAttemptOrWithTheSwitchOffNothingIsSaid() {
        var rule = hints()
        XCTAssertNil(rule.closeEnded(.unconfirmed))
        var off = rules
        off.noContact = false
        rule = hints(off)
        _ = rule.closePressed(look(SIMD3(0.005, 0, 0), jawsOpen: true))
        XCTAssertNil(rule.closeEnded(.unconfirmed))
    }

    // MARK: held, not lifted, dropped

    /// A close on the target, released, then the pinch point raised by `pinchRise` while the target rises `targetRise`.
    private func lift(_ rule: inout GraspHints, pinchRise: Double, targetRise: Double) -> GraspHint? {
        _ = rule.closePressed(look(jawsOpen: true))
        rule.closeReleased(look())
        let raised = target + SIMD3(0, 0, targetRise)
        let pinch = target + SIMD3(0, 0, pinchRise)
        return rule.observe(GraspHints.Look(pinch: pinch, target: raised, approximate: false, jawsOpen: false))
    }

    func testATargetThatComesAlongIsHeld() {
        var rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.012, targetRise: 0.010), .held, "83% of the rise")
    }

    func testATargetThatStaysIsNotLifted() {
        var rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.013, targetRise: 0.008), .notLifted, "62% of the rise")
        rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.010, targetRise: 0), .notLifted)
    }

    func testTheShareIsJudgedAtItsBoundary() {
        var rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.012, targetRise: 0.009), .held, "exactly three quarters")
        rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.012, targetRise: 0.0089), .notLifted)
    }

    func testNothingIsJudgedBeforeTheRise() {
        var rule = hints()
        XCTAssertNil(lift(&rule, pinchRise: 0.009, targetRise: 0))
        XCTAssertEqual(
            rule.observe(
                GraspHints.Look(
                    pinch: target + SIMD3(0, 0, 0.011), target: target, approximate: false,
                    jawsOpen: false)), .notLifted, "judged at the first look past the rise")
        XCTAssertNil(
            rule.observe(
                GraspHints.Look(
                    pinch: target + SIMD3(0, 0, 0.03), target: target, approximate: false,
                    jawsOpen: false)), "judged once per close")
    }

    func testTheLiftIsMeasuredFromTheRelease() {
        var rule = hints()
        _ = rule.closePressed(look(jawsOpen: true))
        // Released with the jaws already 5 mm up: the rise counts from there.
        rule.closeReleased(look(SIMD3(0, 0, 0.005)))
        XCTAssertNil(rule.observe(look(SIMD3(0, 0, 0.012))))
        XCTAssertEqual(rule.observe(look(SIMD3(0, 0, 0.016))), .notLifted)
    }

    func testJawsSeenOpenOrAGripperPressEndTheWatch() {
        var rule = hints()
        _ = rule.closePressed(look(jawsOpen: true))
        rule.closeReleased(look())
        XCTAssertNil(rule.observe(look(SIMD3(0, 0, 0.002), jawsOpen: true)))
        XCTAssertNil(rule.observe(look(SIMD3(0, 0, 0.02))), "the jaws opened: nothing to judge")
        rule.closeReleased(look())
        _ = rule.closePressed(look())
        XCTAssertNil(rule.observe(look(SIMD3(0, 0, 0.02))), "a new press: judged after its own release")
    }

    func testAnApproximatePinchPointOrNoTargetIsNotJudged() {
        var rule = hints()
        _ = rule.closePressed(look(jawsOpen: true))
        rule.closeReleased(look(approximate: true))
        XCTAssertNil(rule.observe(look(SIMD3(0, 0, 0.02))))
        _ = rule.closePressed(look())
        rule.closeReleased(look())
        XCTAssertNil(rule.observe(look(SIMD3(0, 0, 0.02), noTarget: true)), "a watch is running, but no target")
        XCTAssertEqual(rule.observe(look(SIMD3(0, 0, 0.02))), .notLifted, "the same watch, judged once a target shows")
    }

    func testACloseCancelledBeforeItWentOutStartsNoWatch() {
        var rule = hints()
        _ = rule.closePressed(look(jawsOpen: true))
        rule.closeCancelled()
        rule.closeReleased(look())
        XCTAssertNil(rule.observe(look(SIMD3(0, 0, 0.02))))
    }

    func testAReleaseWithoutAPressStartsNoWatch() {
        var rule = hints()
        rule.closeReleased(look())
        XCTAssertNil(rule.observe(look(SIMD3(0, 0, 0.02))), "no close went out")
        _ = rule.closePressed(look(jawsOpen: true))
        rule.closeReleased(look())
        rule.closeReleased(look())
        XCTAssertEqual(rule.observe(look(SIMD3(0, 0, 0.02))), .notLifted, "a second release changes nothing")
    }

    func testEachAttemptIsToldHeldAgain() {
        var rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.02, targetRise: 0.02), .held)
        rule.openPressed()
        XCTAssertEqual(lift(&rule, pinchRise: 0.02, targetRise: 0.02), .held)
    }

    func testAfterHeldNoOtherVerdictComesInTheAttempt() {
        var rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.012, targetRise: 0.012), .held)
        let up = target + SIMD3(0, 0, 0.012)
        _ = rule.closePressed(look(target: up))
        rule.closeReleased(look(target: up))
        XCTAssertNil(rule.observe(look(SIMD3(0, 0, 0.02), target: up)), "a squeeze again while carrying")
    }

    func testATargetThatLeavesTheClosedJawsAfterHeldIsDropped() {
        var rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.02, targetRise: 0.02), .held)
        let pinch = target + SIMD3(0, 0, 0.05)
        XCTAssertNil(
            rule.observe(
                GraspHints.Look(
                    pinch: pinch, target: pinch + SIMD3(0, 0, -0.024),
                    approximate: false, jawsOpen: false)))
        XCTAssertEqual(
            rule.observe(GraspHints.Look(pinch: pinch, target: target, approximate: false, jawsOpen: false)),
            .dropped)
        XCTAssertNil(
            rule.observe(GraspHints.Look(pinch: pinch, target: target, approximate: false, jawsOpen: false)),
            "once")
    }

    func testADropIsJudgedAcrossTheTableToo() {
        var rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.02, targetRise: 0.02), .held)
        let up = target + SIMD3(0, 0, 0.02)
        XCTAssertNil(
            rule.observe(
                GraspHints.Look(
                    pinch: up + SIMD3(0.025, 0, 0), target: up, approximate: false,
                    jawsOpen: false)), "exactly its size away")
        XCTAssertEqual(
            rule.observe(
                GraspHints.Look(
                    pinch: up + SIMD3(0.026, 0, 0), target: up, approximate: false,
                    jawsOpen: false)), .dropped)
    }

    func testOneSwitchOffLeavesTheOtherTwo() {
        var off = rules
        off.offTarget = false
        var rule = hints(off)
        XCTAssertNil(rule.closePressed(look(SIMD3(0.005, 0, 0), jawsOpen: true)))
        XCTAssertEqual(rule.closeEnded(.unconfirmed), .noContactYet)
        rule.closeReleased(look(SIMD3(0.005, 0, 0)))
        XCTAssertEqual(rule.observe(look(SIMD3(0.005, 0, 0.02))), .notLifted)
    }

    func testJawsSeenOpenAfterHeldEndTheDropWatch() {
        var rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.02, targetRise: 0.02), .held)
        let pinch = target + SIMD3(0, 0, 0.05)
        XCTAssertNil(rule.observe(GraspHints.Look(pinch: pinch, target: pinch, approximate: false, jawsOpen: true)))
        XCTAssertNil(
            rule.observe(GraspHints.Look(pinch: pinch, target: target, approximate: false, jawsOpen: false)),
            "opened on purpose, then closed again away from it")
    }

    func testLettingGoOnPurposeIsNotDropped() {
        var rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.02, targetRise: 0.02), .held)
        rule.openPressed()
        XCTAssertNil(
            rule.observe(
                GraspHints.Look(
                    pinch: target + SIMD3(0, 0, 0.05), target: target,
                    approximate: false, jawsOpen: false)))
    }

    func testTheLiftSwitchSilencesHeldNotLiftedAndDropped() {
        var off = rules
        off.liftCheck = false
        var rule = hints(off)
        XCTAssertNil(lift(&rule, pinchRise: 0.02, targetRise: 0.02))
        XCTAssertNil(
            rule.observe(
                GraspHints.Look(
                    pinch: target + SIMD3(0, 0, 0.05), target: target,
                    approximate: false, jawsOpen: false)))
        rule = hints(off)
        XCTAssertNil(lift(&rule, pinchRise: 0.02, targetRise: 0))
    }

    // MARK: rules and cues

    func testUnusableNumbersAreRefused() {
        XCTAssertTrue(rules.isUsable)
        for broken in [
            { (r: inout GraspHintRules) in r.nearM = 0 }, { $0.liftRiseM = .nan }, { $0.followShare = 0 },
            { $0.followShare = 1.01 }, { $0.nearM = .infinity },
        ] {
            var r = rules
            broken(&r)
            XCTAssertFalse(r.isUsable)
            XCTAssertNil(
                Assist.resolve(masterOn: true, lockChoice: .off, profile: AssistProfile(grasp: r)).grasp)
        }
        XCTAssertEqual(
            Assist.resolve(masterOn: true, lockChoice: .off, profile: AssistProfile(grasp: rules)).grasp, rules)
        XCTAssertEqual(
            Assist.resolve(masterOn: false, lockChoice: .off, profile: AssistProfile(grasp: rules)).grasp, rules,
            "the master switch does not reach the grasp hints")
    }

    /// A hint still waiting for the voice is dropped by a stop, a lost link, a newer hint or an attempt that ended, so it
    /// is never said about a press already past.
    func testAWaitingHintIsDroppedWhenItNoLongerHolds() {
        func spoken(_ outputs: [CueOutput]) -> [[Phrase]] {
            outputs.compactMap { if case .speak(let phrases, _, _) = $0 { phrases } else { nil } }
        }
        func speakingID(_ outputs: [CueOutput]) -> Int? {
            outputs.compactMap { if case .speak(_, _, let id) = $0 { id } else { nil } }.first
        }
        // Each case starts with "Not reset." being spoken, so the hint waits behind it.
        var scheduler = CueScheduler()
        var first = speakingID(scheduler.raise(.notReset, at: 0, currentHold: nil))
        _ = scheduler.raise(.grasp(.noContactYet), at: 10, currentHold: nil)
        _ = scheduler.raise(.emergencyStop(.button, takeDiscarded: false), at: 20, currentHold: nil)
        XCTAssertFalse(
            spoken(scheduler.speechFinished(id: first ?? -1, at: 5000)).contains([Phrase(.graspNoContact)]),
            "dropped by the stop")

        scheduler = CueScheduler()
        first = speakingID(scheduler.raise(.notReset, at: 0, currentHold: nil))
        _ = scheduler.raise(.grasp(.noContactYet), at: 10, currentHold: nil)
        _ = scheduler.raise(.grasp(.held), at: 20, currentHold: nil)
        XCTAssertEqual(
            spoken(scheduler.speechFinished(id: first ?? -1, at: 1000)), [[Phrase(.graspHeld)]],
            "the newer hint replaces the waiting one")

        scheduler = CueScheduler()
        first = speakingID(scheduler.raise(.notReset, at: 0, currentHold: nil))
        _ = scheduler.raise(.grasp(.noContactYet), at: 10, currentHold: nil)
        _ = scheduler.raise(.contact, at: 20, currentHold: nil)
        XCTAssertEqual(spoken(scheduler.speechFinished(id: first ?? -1, at: 1000)), [], "contact came: untrue now")

        scheduler = CueScheduler()
        first = speakingID(scheduler.raise(.notReset, at: 0, currentHold: nil))
        _ = scheduler.raise(.grasp(.held), at: 10, currentHold: nil)
        _ = scheduler.dropGraspHints(at: 20)
        XCTAssertEqual(spoken(scheduler.speechFinished(id: first ?? -1, at: 1000)), [], "the attempt ended")

        let aim = GraspAim(first: .right, firstCm: 2)
        scheduler = CueScheduler()
        first = speakingID(scheduler.raise(.notReset, at: 0, currentHold: nil))
        _ = scheduler.raise(.grasp(.offTarget(aim)), at: 10, currentHold: nil)
        XCTAssertTrue(scheduler.dropGraspHints(at: 20, keepOffTarget: true).isEmpty)
        XCTAssertEqual(
            spoken(scheduler.speechFinished(id: first ?? -1, at: 1000)),
            [CueTable.phrases(for: .grasp(.offTarget(aim)))],
            "an open keeps a waiting off-target hint")

        scheduler = CueScheduler()
        XCTAssertNotNil(speakingID(scheduler.raise(.grasp(.offTarget(aim)), at: 0, currentHold: nil)))
        XCTAssertTrue(scheduler.dropGraspHints(at: 10, keepOffTarget: true).isEmpty, "an open does not cut it off")
        XCTAssertFalse(scheduler.dropGraspHints(at: 20).isEmpty, "a reset does")
    }

    func testEveryHintIsSpokenAndTheOffTargetWordsCarryTheirCentimetres() {
        let aim = GraspAim(first: .right, firstCm: 2, second: .forward, secondCm: 1)
        XCTAssertEqual(
            CueTable.phrases(for: .grasp(.offTarget(aim))),
            [Phrase(.graspOff), Phrase(.graspRight, number: 2), Phrase(.graspForward, number: 1)])
        XCTAssertEqual(
            CueTable.phrases(for: .grasp(.offTarget(GraspAim(first: .back, firstCm: 3)))),
            [Phrase(.graspOff), Phrase(.graspBack, number: 3)])
        XCTAssertEqual(CueTable.phrases(for: .grasp(.noContactYet)), [Phrase(.graspNoContact)])
        XCTAssertEqual(CueTable.phrases(for: .grasp(.held)), [Phrase(.graspHeld)])
        XCTAssertEqual(CueTable.phrases(for: .grasp(.dropped)), [Phrase(.graspDropped)])
        XCTAssertEqual(CueTable.row(for: .grasp(.notLifted)).haptic, .no)
        XCTAssertEqual(CueTable.row(for: .grasp(.notLifted)).speech, [.graspNotLifted])
        for key in GraspHintKey.all { XCTAssertEqual(CueTable.row(for: .grasp(key)).level, .p2, "\(key)") }
    }

    /// The server's contact report misses some real grips, so "Held." brings the two strong pulses of contact with it;
    /// contact itself is felt as before, with no words.
    func testHeldIsFeltAsContactIs() {
        let contact = CueTable.row(for: .contact)
        let held = CueTable.row(for: .grasp(.held))
        XCTAssertEqual(contact.haptic, .grip)
        XCTAssertEqual(contact.speech, [])
        XCTAssertEqual(held.haptic, contact.haptic)
        XCTAssertEqual(held.sound, contact.sound)
        XCTAssertEqual(held.speech, [.graspHeld])
        var scheduler = CueScheduler()
        let outputs = scheduler.raise(.grasp(.held), at: 0, currentHold: nil)
        XCTAssertTrue(outputs.contains(.haptic(.grip)), "\(outputs)")
        XCTAssertTrue(outputs.contains { if case .speak([Phrase(.graspHeld)], _, _) = $0 { true } else { false } })
    }
}
