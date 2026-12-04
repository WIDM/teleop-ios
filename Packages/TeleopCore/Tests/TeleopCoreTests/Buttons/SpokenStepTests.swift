import XCTest
import simd

@testable import TeleopCore

/// A spoken move streams a command that grows to its distance and waits there, and ends on the measured arm, on a
/// blocked event, at its time limit, or when nothing has been measured for a while.
final class SpokenStepTests: XCTestCase {
    private let voice = TestVoice.so101
    private let speed = TestMotion.so101.fineMps
    private let fresh = 400
    private let distances = [0.005, 0.01, 0.02, 0.03]

    private func step(
        _ direction: OperatorDirection = .forward, metres: Double = 0.01, frames: Frames = TestFrames.so101,
        voice: VoiceProfile = TestVoice.so101
    ) -> SpokenStep {
        SpokenStep(
            direction: direction, distanceM: metres, speedMps: speed, frames: frames, voice: voice, freshMs: fresh)
    }

    /// A reading of a point `metres` along `direction` from `origin`, plus `sideways` along another axis.
    private func reading(
        at ms: Int, _ metres: Double, from origin: SIMD3<Double>, _ direction: OperatorDirection = .forward,
        frames: Frames = TestFrames.so101, sideways: SIMD3<Double> = .zero
    ) -> SpokenStep.Reading {
        SpokenStep.Reading(arrivedAtMs: ms, point: origin + frames.baseVector(direction) * metres + sideways)
    }

    private let origin = SIMD3<Double>(0.02, -0.18, 0.1)

    func testTheCommandReachesTheDistanceExactlyAndNeverMore() {
        for metres in distances {
            var move = step(metres: metres)
            XCTAssertEqual(move.commandedM(atMs: 5_000), 0, "nothing before the start")
            XCTAssertEqual(move.offset(atMs: 5_000), .zero)
            move.started(atMs: 1_000, origin: origin, coordinatedHeight: false)
            let end = move.rampEndMs!
            XCTAssertEqual(end, 1_000 + Int((metres / speed * 1000).rounded()), "\(metres)")
            for ms in stride(from: 1_000, through: end + 5_000, by: 7) {
                XCTAssertLessThanOrEqual(move.commandedM(atMs: ms), metres, "\(metres) at \(ms)")
            }
            XCTAssertEqual(move.commandedM(atMs: end), metres, "exactly the distance at the ramp's end")
            XCTAssertEqual(move.commandedM(atMs: end + 60_000), metres, "and after")
            XCTAssertEqual(move.commandedM(atMs: 1_500), min(metres, speed * 0.5), accuracy: 1e-12, "the fine speed")
            XCTAssertEqual(move.commandedM(atMs: 900), 0, "never behind the start")
        }
    }

    /// The offsets go out as a pad button of the same direction sends them, in the link's frame.
    func testTheOffsetGoesAlongTheDirectionInTheLinkFrame() {
        for (name, frames) in TestFrames.all {
            for direction in OperatorDirection.allCases {
                var move = step(direction, metres: 0.02, frames: frames)
                move.started(atMs: 0, origin: origin, coordinatedHeight: false)
                XCTAssertEqual(move.offset(atMs: 1_000), frames.linkVector(direction) * 0.01, "\(name) \(direction)")
                XCTAssertEqual(move.offset(atMs: 9_000), frames.linkVector(direction) * 0.02, "\(name) \(direction)")
            }
        }
    }

    /// Travel is along the direction in the base frame: sideways drift is not progress.
    func testItArrivesOnTravelAlongTheDirectionAndNotSideways() {
        for (name, frames) in TestFrames.all {
            for direction in OperatorDirection.allCases {
                let across = OperatorDirection.allCases.first {
                    simd_dot(frames.baseVector($0), frames.baseVector(direction)) == 0
                }!
                var sideways = step(direction, frames: frames)
                sideways.started(atMs: 0, origin: origin, coordinatedHeight: false)
                let drift = frames.baseVector(across) * 0.03
                let drifted = reading(at: 800, 0, from: origin, direction, frames: frames, sideways: drift)
                XCTAssertNil(sideways.judge(atMs: 800, newest: drifted), "\(name) \(direction): 3 cm sideways")
                XCTAssertEqual(sideways.measuredM ?? -1, 0, accuracy: 1e-12)

                var along = step(direction, frames: frames)
                along.started(atMs: 0, origin: origin, coordinatedHeight: false)
                let short = reading(at: 800, 0.0079, from: origin, direction, frames: frames)
                XCTAssertNil(along.judge(atMs: 800, newest: short))
                let nearly = reading(at: 1_000, 0.0081, from: origin, direction, frames: frames)
                XCTAssertEqual(
                    along.judge(atMs: 1_000, newest: nearly), .arrived,
                    "\(name) \(direction): 2 mm short of 1 cm still arrives")
            }
        }
    }

    /// Travel of exactly the distance less the tolerance arrives, whatever floating point makes of the subtraction;
    /// 0.1 mm less does not.
    func testTravelOfExactlyTheDistanceLessTheToleranceArrives() {
        let starts = [origin, SIMD3(0.1, 0.1, 0.1), SIMD3(-0.137, 0.291, 0.0731)]
        for (name, frames) in TestFrames.all {
            for direction in OperatorDirection.allCases {
                for start in starts {
                    let base = frames.baseVector(direction)
                    for (travel, expected) in [(0.008, SpokenStep.Verdict.arrived), (0.0079, nil)] {
                        var move = step(direction, frames: frames)
                        move.started(atMs: 0, origin: start, coordinatedHeight: false)
                        let point = start + base * travel
                        XCTAssertEqual(
                            move.judge(atMs: 800, newest: SpokenStep.Reading(arrivedAtMs: 800, point: point)), expected,
                            "\(name) \(direction) from \(start), \(travel) m")
                    }
                }
            }
        }
        // The reviewer's case: up on the SO-101 from z = 0.1 to z = 0.108 projects to 0.007999999999999993.
        var up = step(.up)
        up.started(atMs: 0, origin: SIMD3(0.02, -0.18, 0.1), coordinatedHeight: false)
        XCTAssertEqual(
            up.judge(atMs: 800, newest: SpokenStep.Reading(arrivedAtMs: 800, point: SIMD3(0.02, -0.18, 0.108))),
            .arrived)
        var short = step(.up)
        short.started(atMs: 0, origin: SIMD3(0.02, -0.18, 0.1), coordinatedHeight: false)
        XCTAssertNil(
            short.judge(atMs: 800, newest: SpokenStep.Reading(arrivedAtMs: 800, point: SIMD3(0.02, -0.18, 0.1079))))
        // Exactly at the tolerance with a blocked notice on the same tick: the arrival comes first.
        var both = step(.up)
        both.started(atMs: 0, origin: SIMD3(0.02, -0.18, 0.1), coordinatedHeight: false)
        both.blocked()
        XCTAssertEqual(
            both.judge(atMs: 800, newest: SpokenStep.Reading(arrivedAtMs: 800, point: SIMD3(0.02, -0.18, 0.108))),
            .arrived)
    }

    func testAReadingFromBeforeTheStartOrOlderThanFreshIsIgnored() {
        var move = step()
        move.started(atMs: 1_000, origin: origin, coordinatedHeight: false)
        XCTAssertNil(move.judge(atMs: 1_100, newest: reading(at: 1_000, 0.01, from: origin)), "arrived with the start")
        XCTAssertNil(move.judge(atMs: 1_200, newest: reading(at: 900, 0.01, from: origin)), "arrived before the start")
        XCTAssertEqual(move.readings, 0)
        XCTAssertNil(move.judge(atMs: 1_501, newest: reading(at: 1_100, 0.01, from: origin)), "401 ms old")
        XCTAssertEqual(move.readings, 0)
        XCTAssertEqual(move.judge(atMs: 1_600, newest: reading(at: 1_200, 0.01, from: origin)), .arrived, "400 ms old")
        XCTAssertEqual(move.readings, 1)
    }

    /// A reading first seen when it is already older than fresh is not counted, even if it shows the full travel: it
    /// does not end the move, and a fresh one afterwards still does.
    func testAnOldReadingDoesNotArrive() {
        var move = step(metres: 0.02)
        move.started(atMs: 0, origin: origin, coordinatedHeight: false)
        XCTAssertNil(move.judge(atMs: 900, newest: reading(at: 300, 0.02, from: origin)), "600 ms old, full travel")
        XCTAssertEqual(move.readings, 0)
        XCTAssertNil(move.measuredM)
        XCTAssertNil(move.lastReadingAtMs)
        XCTAssertEqual(move.judge(atMs: 1_000, newest: reading(at: 1_000, 0.02, from: origin)), .arrived)
        XCTAssertEqual(move.readings, 1)
    }

    func testOneStateOnManyTicksIsOneReading() {
        var move = step(metres: 0.02)
        move.started(atMs: 0, origin: origin, coordinatedHeight: false)
        let one = reading(at: 200, 0.002, from: origin)
        for ms in stride(from: 200, through: 400, by: 33) { move.judge(atMs: ms, newest: one) }
        XCTAssertEqual(move.readings, 1)
        move.judge(atMs: 433, newest: reading(at: 400, 0.004, from: origin))
        XCTAssertEqual(move.readings, 2)
        XCTAssertEqual(move.lastReadingAtMs, 400)
    }

    func testAStateWithoutTheSteeredPointIsNoReading() {
        var move = step()
        move.started(atMs: 0, origin: origin, coordinatedHeight: false)
        XCTAssertNil(move.judge(atMs: 300, newest: SpokenStep.Reading(arrivedAtMs: 300, point: nil)))
        XCTAssertEqual(move.readings, 0)
        XCTAssertNil(move.measuredM)
    }

    /// The time limit is the distance over the speed, times the factor, counted from the start on the wire, not from
    /// when the move was made.
    func testTheTimeLimitIsAtTheFactorFromTheStartOnTheWire() {
        for metres in distances {
            var move = step(metres: metres)
            move.started(atMs: 2_000, origin: origin, coordinatedHeight: false)
            let deadline = 2_000 + Int((metres / speed * voice.timeFactor * 1000).rounded())
            XCTAssertEqual(move.deadlineMs, deadline, "\(metres)")
            // Fresh readings that show no progress keep the move measured and short.
            var ms = 2_100
            while ms <= deadline {
                XCTAssertNil(move.judge(atMs: ms, newest: reading(at: ms, 0, from: origin)), "\(metres) at \(ms)")
                ms += 100
            }
            XCTAssertNil(move.judge(atMs: deadline, newest: reading(at: deadline, 0, from: origin)), "\(metres) at it")
            XCTAssertEqual(move.judge(atMs: deadline + 1, newest: nil), .timeLimit, "\(metres) past it")
        }
        XCTAssertEqual(step(metres: 0.01).deadlineMs, nil, "no limit before the start")
        var one = step(metres: 0.01)
        one.started(atMs: 0, origin: origin, coordinatedHeight: false)
        XCTAssertEqual(one.deadlineMs, 3_000, "three times the second 1 cm takes")
    }

    func testWithNoReadingItEndsUnmeasuredAfterTheWait() {
        for metres in distances {
            var move = step(metres: metres)
            move.started(atMs: 0, origin: origin, coordinatedHeight: false)
            let end = move.rampEndMs!
            for ms in stride(from: 0, to: end + 500, by: 33) {
                XCTAssertNil(move.judge(atMs: ms, newest: nil), "\(metres) at \(ms)")
            }
            XCTAssertEqual(move.judge(atMs: end + 500, newest: nil), .unmeasured, "\(metres)")
            XCTAssertNil(move.measuredM, "never measured")
        }
    }

    /// In practice there is no origin, so a reading never counts: the move ends unmeasured.
    func testWithNoOriginNothingCountsAndItEndsUnmeasured() {
        var move = step()
        move.started(atMs: 0, origin: nil, coordinatedHeight: false)
        XCTAssertNil(move.judge(atMs: 1_000, newest: reading(at: 1_000, 0.01, from: origin)))
        XCTAssertEqual(move.readings, 0)
        XCTAssertEqual(move.judge(atMs: 1_500, newest: reading(at: 1_400, 0.01, from: origin)), .unmeasured)
    }

    /// Readings that stop coming end the move the wait after the last one, once the command has been at its end for
    /// the wait, and the last measured travel stays for the record.
    func testReadingsThatStopEndItUnmeasured() {
        var early = step(metres: 0.02)
        early.started(atMs: 0, origin: origin, coordinatedHeight: false)
        XCTAssertNil(early.judge(atMs: 1_800, newest: reading(at: 1_800, 0.006, from: origin)))
        for ms in stride(from: 1_833, to: 2_500, by: 33) {
            XCTAssertNil(early.judge(atMs: ms, newest: reading(at: 1_800, 0.006, from: origin)), "\(ms)")
        }
        XCTAssertNil(early.judge(atMs: 2_499, newest: nil), "the command reached 2 cm at 2 s")
        XCTAssertEqual(early.judge(atMs: 2_500, newest: nil), .unmeasured)

        var move = step(metres: 0.02)
        move.started(atMs: 0, origin: origin, coordinatedHeight: false)
        XCTAssertNil(move.judge(atMs: 2_400, newest: reading(at: 2_400, 0.006, from: origin)))
        for ms in stride(from: 2_433, to: 2_900, by: 33) {
            XCTAssertNil(move.judge(atMs: ms, newest: reading(at: 2_400, 0.006, from: origin)), "\(ms)")
        }
        XCTAssertEqual(move.judge(atMs: 2_900, newest: reading(at: 2_400, 0.006, from: origin)), .unmeasured)
        XCTAssertEqual(move.measuredM ?? -1, 0.006, accuracy: 1e-12)
        XCTAssertEqual(move.readings, 1)
    }

    /// Readings every 200 ms keep a move that has not arrived going until its time limit.
    func testReadingsEvery200MsNeverEndItUnmeasured() {
        var move = step()
        move.started(atMs: 0, origin: origin, coordinatedHeight: false)
        var verdict: SpokenStep.Verdict?
        var ms = 0
        // Bounded well past the 3 s limit, so a move that never ends fails here instead of hanging.
        while verdict == nil, ms < 10_000 {
            ms += 33
            verdict = move.judge(atMs: ms, newest: reading(at: ms / 200 * 200, 0.004, from: origin))
        }
        XCTAssertEqual(verdict, .timeLimit)
        XCTAssertEqual(ms, 3_003)
    }

    /// On the coordinated-height path the path itself ends a hold with no fresh reading: the move does not end
    /// unmeasured, only at its other verdicts.
    func testTheCoordinatedHeightPathIsNotJudgedUnmeasured() {
        var move = step(.up)
        move.started(atMs: 0, origin: origin, coordinatedHeight: true)
        XCTAssertNil(move.judge(atMs: 2_999, newest: nil))
        XCTAssertEqual(move.judge(atMs: 3_001, newest: nil), .timeLimit)
    }

    func testABlockedEventEndsItAndAFreshArrivalOnTheSameTickComesFirst() {
        var blocked = step()
        blocked.started(atMs: 0, origin: origin, coordinatedHeight: false)
        XCTAssertNil(blocked.judge(atMs: 300, newest: reading(at: 300, 0.003, from: origin)))
        blocked.blocked()
        XCTAssertEqual(blocked.judge(atMs: 333, newest: reading(at: 300, 0.003, from: origin)), .blocked)

        var both = step()
        both.started(atMs: 0, origin: origin, coordinatedHeight: false)
        both.blocked()
        XCTAssertEqual(both.judge(atMs: 900, newest: reading(at: 900, 0.009, from: origin)), .arrived)
    }

    /// Blocked comes before the time limit and unmeasured when they apply on the same tick, and the time limit before
    /// unmeasured.
    func testTheOrderOfTheOtherVerdicts() {
        var move = step()
        move.started(atMs: 0, origin: origin, coordinatedHeight: false)
        move.blocked()
        XCTAssertEqual(move.judge(atMs: 5_000, newest: nil), .blocked)

        var late = step()
        late.started(atMs: 0, origin: origin, coordinatedHeight: false)
        XCTAssertEqual(late.judge(atMs: 5_000, newest: nil), .timeLimit, "past both, first judged at 5 s")
    }

    func testAVerdictStays() {
        var move = step()
        move.started(atMs: 0, origin: origin, coordinatedHeight: false)
        XCTAssertEqual(move.judge(atMs: 1_000, newest: reading(at: 1_000, 0.01, from: origin)), .arrived)
        move.blocked()
        XCTAssertEqual(move.judge(atMs: 9_000, newest: nil), .arrived)
        XCTAssertEqual(move.readings, 1)
    }

    /// Neither the start nor the origin moves once the first start went on the wire: a start re-sent by a resync, or
    /// one that was held back and goes later, changes nothing.
    func testTheStartAndTheOriginAreTakenOnce() {
        var move = step()
        move.started(atMs: 500, origin: origin, coordinatedHeight: false)
        move.started(atMs: 1_200, origin: origin + SIMD3(0, -0.005, 0), coordinatedHeight: true)
        XCTAssertEqual(move.startMs, 500)
        XCTAssertEqual(move.origin, origin)
        XCTAssertTrue(move.judgesUnmeasured)
    }

    /// An arm that follows at the fine speed arrives within one reading of the distance, for each distance a phrase
    /// asks for, along each direction of each arm.
    func testAFollowingArmArrivesForEachDistance() {
        for (name, frames) in TestFrames.all {
            for direction in OperatorDirection.allCases {
                for metres in distances {
                    var move = step(direction, metres: metres, frames: frames)
                    move.started(atMs: 0, origin: origin, coordinatedHeight: false)
                    var verdict: SpokenStep.Verdict?
                    var ms = 0
                    while verdict == nil, ms < 20_000 {
                        ms += 33
                        // The arm trails the command by 300 ms; a state every 200 ms.
                        let stamp = ms / 200 * 200
                        let travelled = move.commandedM(atMs: stamp - 300)
                        verdict = move.judge(
                            atMs: ms, newest: reading(at: stamp, travelled, from: origin, direction, frames: frames))
                    }
                    XCTAssertEqual(verdict, .arrived, "\(name) \(direction) \(metres)")
                    // The fixture's points are sums of floating-point numbers: a picometre is neither short nor
                    // overshoot.
                    XCTAssertGreaterThanOrEqual(move.measuredM ?? 0, metres - voice.arriveToleranceM - 1e-12)
                    XCTAssertLessThanOrEqual(move.measuredM ?? 1, metres + 1e-12)
                }
            }
        }
    }

    func testASpokenDirectionNamesTheSameOperatorDirection() {
        for spoken in VoiceDirection.allCases {
            XCTAssertEqual(OperatorDirection(spoken).rawValue, spoken.rawValue)
        }
    }
}
