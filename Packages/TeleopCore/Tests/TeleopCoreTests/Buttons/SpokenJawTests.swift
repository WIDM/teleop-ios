import XCTest

@testable import TeleopCore

/// A spoken close ends on contact, on jaws that stopped after moving, or at its limit; a spoken open ends fully open
/// or at its limit.
final class SpokenJawTests: XCTestCase {
    private let voice = TestVoice.so101

    private func close(startReading: Double? = 60) -> SpokenJaw {
        SpokenJaw(jaws: .close, startMs: 1_000, voice: voice, startReading: startReading)
    }

    private func open() -> SpokenJaw {
        SpokenJaw(jaws: .open, startMs: 1_000, voice: voice, startReading: 10)
    }

    private func reading(_ ms: Int, _ value: Double) -> SpokenJaw.Reading {
        SpokenJaw.Reading(arrivedAtMs: ms, value: value)
    }

    func testACloseEndsOnContact() {
        var jaw = close()
        XCTAssertNil(jaw.judge(atMs: 1_200, newest: reading(1_200, 50)))
        jaw.contact()
        XCTAssertEqual(jaw.judge(atMs: 1_233, newest: reading(1_200, 50)), .contact)
    }

    /// Distinct readings within `jaw_still` for `jaw_still_s`, once the jaws have moved, end a close; readings that
    /// still change by more do not.
    func testACloseEndsWhenTheJawsStopAfterMoving() {
        var jaw = close()
        let readings: [(Int, Double)] = [
            (1_200, 50), (1_400, 40), (1_600, 30), (1_800, 25.2), (2_000, 25.0), (2_200, 25.4),
        ]
        for (ms, value) in readings {
            XCTAssertNil(jaw.judge(atMs: ms, newest: reading(ms, value)), "\(ms)")
        }
        XCTAssertEqual(jaw.judge(atMs: 2_400, newest: reading(2_400, 25.1)), .still, "25.0 to 25.4 from 1.8 s to 2.4 s")
    }

    /// The still time is counted between distinct readings: one reading seen on many ticks, or readings that stop
    /// coming, never make the jaws still.
    func testOneReadingOnManyTicksIsNotStillness() {
        var jaw = close()
        XCTAssertNil(jaw.judge(atMs: 1_200, newest: reading(1_200, 40)))
        for ms in stride(from: 1_233, to: 6_900, by: 33) {
            XCTAssertNil(jaw.judge(atMs: ms, newest: reading(1_200, 40)), "\(ms)")
        }
        XCTAssertEqual(jaw.judge(atMs: 7_000, newest: reading(1_200, 40)), .timeLimit)
    }

    /// The record's count of readings: each distinct reading after the start once, however many ticks see it.
    func testTheReadingsCountedAreTheDistinctOnesAfterTheStart() {
        var jaw = close()
        _ = jaw.judge(atMs: 1_100, newest: reading(900, 60))
        XCTAssertEqual(jaw.readings, 0, "a reading from before the start")
        for ms in [1_200, 1_233, 1_266] { _ = jaw.judge(atMs: ms, newest: reading(1_200, 50)) }
        XCTAssertEqual(jaw.readings, 1, "one state seen on three ticks")
        _ = jaw.judge(atMs: 1_400, newest: reading(1_400, 45))
        XCTAssertEqual(jaw.readings, 2)
    }

    /// Jaws that never moved more than `jaw_still` from where they started are not "stopped closing": a close that
    /// meets the target at once ends on contact or at the limit.
    func testJawsThatNeverMovedAreNotStill() {
        var jaw = close()
        var ms = 1_200
        while ms < 7_000 {
            XCTAssertNil(jaw.judge(atMs: ms, newest: reading(ms, 59.8)), "\(ms)")
            ms += 200
        }
        XCTAssertEqual(jaw.judge(atMs: 7_000, newest: nil), .timeLimit)
    }

    /// With no reading at the start, the first reading after it is where the jaws are judged to have moved from.
    func testWithoutAStartReadingTheFirstReadingIsTheBaseline() {
        var jaw = close(startReading: nil)
        for (ms, value) in [(1_200, 30.0), (1_400, 30.2), (1_600, 30.1), (1_800, 30.0), (2_000, 30.1)] {
            XCTAssertNil(jaw.judge(atMs: ms, newest: reading(ms, value)), "not moved: \(ms)")
        }
        for (ms, value) in [(2_200, 20.0), (2_400, 19.8), (2_600, 20.1)] {
            XCTAssertNil(jaw.judge(atMs: ms, newest: reading(ms, value)), "\(ms)")
        }
        XCTAssertEqual(jaw.judge(atMs: 2_800, newest: reading(2_800, 20.0)), .still)
    }

    /// A reading that arrived before the hold started says nothing about this close.
    func testAReadingFromBeforeTheStartIsIgnored() {
        var jaw = close()
        XCTAssertNil(jaw.judge(atMs: 1_100, newest: reading(900, 20)))
        XCTAssertNil(jaw.judge(atMs: 1_700, newest: reading(1_000, 20)))
        XCTAssertNil(jaw.judge(atMs: 6_999, newest: reading(1_000, 20)))
        XCTAssertEqual(jaw.judge(atMs: 7_000, newest: reading(1_000, 20)), .timeLimit)
    }

    /// Passing `robot.gripper.empty_at` is not an ending: contact can come below it.
    func testACloseDoesNotEndOnEmptyJaws() {
        var jaw = close()
        for (ms, value) in [(1_200, 40.0), (1_400, 20.0), (1_600, 5.0), (1_800, 1.0), (2_000, 0.2)] {
            XCTAssertNil(jaw.judge(atMs: ms, newest: reading(ms, value)), "\(ms)")
        }
    }

    func testTheLimitsAreTheProfiles() {
        var shut = close()
        XCTAssertNil(shut.judge(atMs: 6_999, newest: nil))
        XCTAssertEqual(shut.judge(atMs: 7_000, newest: nil), .timeLimit, "6 s")
        var wide = open()
        XCTAssertNil(wide.judge(atMs: 4_999, newest: nil))
        XCTAssertEqual(wide.judge(atMs: 5_000, newest: nil), .timeLimit, "4 s")
        var bench = SpokenJaw(jaws: .open, startMs: 0, voice: TestVoice.benchB, startReading: nil)
        XCTAssertEqual(bench.judge(atMs: 3_000, newest: nil), .timeLimit, "bench arm B: 3 s")
    }

    func testAnOpenEndsFullyOpenAndNeverOnStillness() {
        var jaw = open()
        for (ms, value) in [(1_200, 30.0), (1_400, 60.0), (1_600, 80.0), (1_800, 80.1), (2_000, 80.0), (2_400, 80.2)] {
            XCTAssertNil(jaw.judge(atMs: ms, newest: reading(ms, value)), "\(ms)")
        }
        jaw.fullyOpen()
        XCTAssertEqual(jaw.judge(atMs: 2_433, newest: nil), .fullyOpen)
    }

    /// Each event belongs to one direction: contact does not end an open, fully open does not end a close.
    func testEachEventEndsOnlyItsOwnHold() {
        var opening = open()
        opening.contact()
        XCTAssertNil(opening.judge(atMs: 1_500, newest: nil))
        var closing = close()
        closing.fullyOpen()
        XCTAssertNil(closing.judge(atMs: 1_500, newest: nil))
    }

    /// When two endings apply on the same tick: for a close, contact before stillness before the limit; for an open,
    /// fully open before the limit.
    func testTheOrderWhenTwoApplyOnTheSameTick() {
        var contactAndStill = close()
        for (ms, value) in [(1_200, 30.0), (1_400, 30.1), (1_600, 30.0)] {
            contactAndStill.judge(atMs: ms, newest: reading(ms, value))
        }
        contactAndStill.contact()
        XCTAssertEqual(contactAndStill.judge(atMs: 1_800, newest: reading(1_800, 30.0)), .contact)

        var stillAndLimit = close()
        for (ms, value) in [(5_900, 30.0), (6_100, 30.1), (6_300, 30.0)] {
            XCTAssertNil(stillAndLimit.judge(atMs: ms, newest: reading(ms, value)))
        }
        XCTAssertEqual(stillAndLimit.judge(atMs: 7_000, newest: reading(6_500, 30.1)), .still)

        var contactAndLimit = close()
        contactAndLimit.contact()
        XCTAssertEqual(contactAndLimit.judge(atMs: 9_000, newest: nil), .contact)

        var openAndLimit = open()
        openAndLimit.fullyOpen()
        XCTAssertEqual(openAndLimit.judge(atMs: 9_000, newest: nil), .fullyOpen)
    }

    func testAnEndingStays() {
        var jaw = close()
        jaw.contact()
        XCTAssertEqual(jaw.judge(atMs: 1_100, newest: nil), .contact)
        XCTAssertEqual(jaw.judge(atMs: 9_000, newest: nil), .contact)
    }
}
