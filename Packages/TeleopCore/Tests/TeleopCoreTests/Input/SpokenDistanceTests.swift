import XCTest

@testable import TeleopCore

/// A spoken command becomes metres only with the arm's `voice` numbers: "a little" and "a little more" are the
/// profile's, a number of centimetres is itself, and no move is longer than the largest step.
final class SpokenDistanceTests: XCTestCase {
    func testTheAmountsAreTheProfilesNumbers() {
        for (name, voice) in TestVoice.all {
            XCTAssertEqual(
                VoiceCommand.move(.forward, .little).resolved(voice: voice, remembered: nil),
                .move(.forward, metres: voice.littleM), name)
            XCTAssertEqual(
                VoiceCommand.again.resolved(voice: voice, remembered: .left), .move(.left, metres: voice.againM), name)
            for n in 1...3 {
                XCTAssertEqual(
                    VoiceCommand.move(.down, .centimetres(n)).resolved(voice: voice, remembered: .up),
                    .move(.down, metres: Double(n) / 100), "\(name) \(n) cm")
            }
        }
        XCTAssertEqual(TestVoice.so101.metres(for: .little), 0.01)
        XCTAssertEqual(TestVoice.benchB.metres(for: .little), 0.015)
    }

    func testAgainNeedsARememberedDirection() {
        XCTAssertEqual(
            VoiceCommand.again.resolved(voice: TestVoice.so101, remembered: nil), .refused(.sayDirectionFirst))
    }

    func testTheLargestStepIsTheCapAndZeroOrLessIsNoDistance() {
        var voice = TestVoice.so101
        XCTAssertEqual(
            VoiceCommand.move(.up, .centimetres(3)).resolved(voice: voice, remembered: nil), .move(.up, metres: 0.03),
            "a step as long as the cap is taken")
        XCTAssertEqual(
            VoiceCommand.move(.up, .centimetres(4)).resolved(voice: voice, remembered: nil),
            .refused(.longerThanLargestStep))
        voice.maxStepM = 0.02
        XCTAssertEqual(
            VoiceCommand.move(.up, .centimetres(3)).resolved(voice: voice, remembered: nil),
            .refused(.longerThanLargestStep))
        XCTAssertEqual(
            VoiceCommand.move(.left, .centimetres(0)).resolved(voice: voice, remembered: nil), .refused(.noDistance))
        XCTAssertEqual(
            VoiceCommand.move(.left, .centimetres(-1)).resolved(voice: voice, remembered: nil), .refused(.noDistance))
    }

    func testNoVoiceSectionRefusesEveryCommand() {
        for command in VoiceCommand.canonical {
            XCTAssertEqual(command.resolved(voice: nil, remembered: .forward), .refused(.notAvailable), command.code)
        }
    }

    func testJawsNeedNoDistance() {
        XCTAssertEqual(VoiceCommand.gripper(.close).resolved(voice: TestVoice.so101, remembered: nil), .gripper(.close))
        XCTAssertEqual(VoiceCommand.gripper(.open).resolved(voice: TestVoice.benchB, remembered: nil), .gripper(.open))
    }

    /// "A little" does the same as one centimetre only where the profile makes them the same distance.
    func testSameMeaningFollowsTheProfile() {
        let little = VoiceCommand.move(.left, .little)
        let oneCentimetre = VoiceCommand.move(.left, .centimetres(1))
        XCTAssertTrue(little.sameMeaning(as: oneCentimetre, voice: TestVoice.so101))
        XCTAssertFalse(little.sameMeaning(as: oneCentimetre, voice: TestVoice.benchB), "1.5 cm is not 1 cm")
        XCTAssertFalse(little.sameMeaning(as: oneCentimetre, voice: nil), "no numbers: only the same words")
        XCTAssertTrue(little.sameMeaning(as: little, voice: nil))
        XCTAssertTrue(VoiceCommand.again.sameMeaning(as: .again, voice: nil))
    }

    /// The voice check counts 一公分 for 一點 as right on the SO-101 and as a wrong command on bench arm B.
    func testTheCheckCountsByTheProfile() throws {
        for (voice, expected) in [(TestVoice.so101, VoiceCheck.Outcome.right), (TestVoice.benchB, .wrongCommand)] {
            var check = VoiceCheck(voice: voice)
            while let prompt = check.prompt, prompt.meant != .move(.forward, .little) {
                check.record(heard: prompt.meant.canonicalPhrase, latencyMs: 300)
            }
            XCTAssertEqual(check.record(heard: "前進一公分", latencyMs: 300)?.outcome, expected)
        }
    }

    func testTheFewestCentimetresOfTheTableIsOne() {
        XCTAssertEqual(VoiceCommand.fewestCentimetres, 1)
    }
}
