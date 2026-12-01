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
            rule.observe(GraspHints.Look(pinch: target + SIMD3(0, 0, 0.011), target: target, approximate: false,
                jawsOpen: false)), .notLifted, "judged at the first look past the rise")
        XCTAssertNil(
            rule.observe(GraspHints.Look(pinch: target + SIMD3(0, 0, 0.03), target: target, approximate: false,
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
        rule.closeReleased(look())
        XCTAssertNil(rule.observe(look(SIMD3(0, 0, 0.02), noTarget: true)))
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
        XCTAssertNil(rule.observe(GraspHints.Look(pinch: pinch, target: pinch + SIMD3(0, 0, -0.024),
            approximate: false, jawsOpen: false)))
        XCTAssertEqual(
            rule.observe(GraspHints.Look(pinch: pinch, target: target, approximate: false, jawsOpen: false)),
            .dropped)
        XCTAssertNil(
            rule.observe(GraspHints.Look(pinch: pinch, target: target, approximate: false, jawsOpen: false)),
            "once")
    }

    func testLettingGoOnPurposeIsNotDropped() {
        var rule = hints()
        XCTAssertEqual(lift(&rule, pinchRise: 0.02, targetRise: 0.02), .held)
        rule.openPressed()
        XCTAssertNil(rule.observe(GraspHints.Look(pinch: target + SIMD3(0, 0, 0.05), target: target,
            approximate: false, jawsOpen: false)))
    }

    func testTheLiftSwitchSilencesHeldNotLiftedAndDropped() {
        var off = rules
        off.liftCheck = false
        var rule = hints(off)
        XCTAssertNil(lift(&rule, pinchRise: 0.02, targetRise: 0.02))
        XCTAssertNil(rule.observe(GraspHints.Look(pinch: target + SIMD3(0, 0, 0.05), target: target,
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
        XCTAssertEqual(Assist.resolve(masterOn: true, lockChoice: .off, profile: AssistProfile(grasp: rules)).grasp, rules)
        XCTAssertNil(Assist.resolve(masterOn: false, lockChoice: .off, profile: AssistProfile(grasp: rules)).grasp)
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
}
