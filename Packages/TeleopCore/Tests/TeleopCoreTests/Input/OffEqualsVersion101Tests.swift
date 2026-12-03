import XCTest
@testable import TeleopCore

/// Today's input rules with the master switch off against version 1.0.1's, frozen in this test target as
/// `InputArbiter101`. The switch off still leaves the grasp hints, so the rules get them as the app passes them, and a
/// read of them by the input rules would show here. Both are fed the same 12,000 generated cases (the property test's
/// generator and seed) and must agree at every step on the commands and on what each input is doing, and on what they
/// report about engagement and timers. Nothing is listed by hand, so whatever is added later is held to 1.0.1 here.
final class OffEqualsVersion101Tests: XCTestCase {
    func testTheArbiterWithTheAidsOffIsVersion101() {
        let grasp = GraspHintRules(
            offTarget: true, noContact: true, liftCheck: true, nearM: 0.10, liftRiseM: 0.010, followShare: 0.75)
        let switchedOff = Assist.resolve(masterOn: false, lockChoice: .off, profile: AssistProfile(grasp: grasp))
        XCTAssertEqual(switchedOff, Assist(grasp: grasp), "the switch off leaves only the grasp hints")
        var rng = SplitMix64(seed: 0x7E1E_0B5)
        for index in 0..<InputArbiterPropertyTests.cases {
            let scenario = Scenario.generate(&rng, index: index)
            var old = InputArbiter101(scheme: scenario.scheme, hand: scenario.hand, layout: ArbiterRig.layout)
            var new = InputArbiter(
                scheme: scenario.scheme, hand: scenario.hand, layout: ArbiterRig.layout, assist: switchedOff)
            for step in scenario.timeline {
                let facts = scenario.facts(at: step.time)
                let expected = old.handle(step.event, at: step.time, facts: facts)
                let got = new.handle(step.event, at: step.time, facts: facts)
                func fail(_ what: String) {
                    XCTFail("case \(index) (\(scenario.summary)) at \(step.time), \(step.event): \(what)")
                }
                guard got == expected else { return fail("\(got), 1.0.1 \(expected)") }
                guard new.held == old.held else { return fail("held \(new.held), 1.0.1 \(old.held)") }
                guard new.engagedHold == old.engagedHold, new.nextDeadline == old.nextDeadline,
                    new.countdownTouchID == old.countdownTouchID, new.isHoldingAnInput == old.isHoldingAnInput
                else { return fail("the state it reports differs from 1.0.1") }
            }
        }
    }
}
