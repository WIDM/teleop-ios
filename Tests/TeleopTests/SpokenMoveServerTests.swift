import simd
import TeleopCore
import TeleopServerHost
import TeleopServerModel
import XCTest
@testable import Teleop

/// Spoken moves against the in-app server model on a local socket, in wall time: for each of the six directions, ten
/// spoken "a little" (1 cm on the SO-101), each from a fresh scene with the arm where a reset puts it, inside the work
/// area and within `near_target_m` of the target. The app is told the server has a tool calibration
/// (`ToolCalibratedTransport`), so it drives the tool point with its 5 mm cap and its resyncs, the path the lab's
/// simulator runs. Every measured travel, read on the steered point after the arm has settled, lies between 0.7 and
/// 1.3 cm. What the model cannot show (its arm follows without the simulator's lag and sag) is measured on the lab's
/// simulator in a later step.
final class SpokenMoveServerTests: XCTestCase {
    private var server: LocalTeleopServer!
    private var hand: ScriptedOperator!

    override func tearDown() {
        hand?.finish()
        if hand != nil, let server {
            XCTAssertTrue(server.waitForTheAppsSocketsToClose(), "the server still holds \(server.openSockets) sockets")
        }
        hand = nil
        server?.stop()
        server = nil
    }

    func testSixtySpokenMovesOfALittleEachTravelSevenToThirteenMillimetres() throws {
        let profile = TestProfiles.so101
        let config = try ServerModelConfig.s4Simulator(stepsPerSecond: 60).settingFrames(from: profile.frames)
        server = LocalTeleopServer(config: config)
        try server.start()
        hand = ScriptedOperator(
            address: server.address, mode: .screenTurns, smoothing: 0, pace: 0.3, profile: profile,
            makeTransport: { ToolCalibratedTransport(url: $0) })
        XCTAssertTrue(hand.connect(within: TestWaits.linkUp), "could not connect to the local server")
        let model = try XCTUnwrap(hand.model)
        XCTAssertNotNil(model.link.toolCalibrationID, "the app drives the tool point")
        var ended: [String: Any]?
        var accepted = false
        model.onSpokenEvent = { kind, details in
            if kind == "ended" { ended = details }
            if kind == "accepted" { accepted = true }
        }
        var travels: [VoiceDirection: [Double]] = [:]
        var verdicts: [String: Int] = [:]
        for direction in VoiceDirection.allCases {
            let along = profile.frames.baseVector(OperatorDirection(direction))
            for take in 1...10 {
                let name = "\(direction) \(take)"
                XCTAssertTrue(freshScene(model), "\(name): no fresh scene")
                let origin = try XCTUnwrap(hand.reportedControlledPoint(name), name)
                XCTAssertEqual(origin.kind, .tool, name)
                ended = nil
                accepted = false
                model.controller.spoken(.move(direction, .little))
                XCTAssertTrue(accepted, "\(name): refused")
                XCTAssertTrue(hand.wait(6, until: { ended != nil }), "\(name): never ended")
                verdicts[ended?["verdict"] as? String ?? "none", default: 0] += 1
                // The arm settles: the server drops the lead it had left at the stop.
                hand.pump(2)
                let final = try XCTUnwrap(hand.reportedControlledPoint(name), name)
                let travel = simd_dot(SIMD3<Double>(final.point - origin.point), along)
                travels[direction, default: []].append(travel)
                XCTAssertTrue((0.007...0.013).contains(travel), "\(name): travelled \(travel * 1000) mm")
            }
        }
        for direction in VoiceDirection.allCases {
            let mm = (travels[direction] ?? []).map { $0 * 1000 }
            print(
                String(
                    format: "SPOKEN %@: smallest %.2f mm, largest %.2f mm, mean %.2f mm (%d moves)",
                    direction.rawValue, mm.min() ?? 0, mm.max() ?? 0, mm.reduce(0, +) / Double(max(mm.count, 1)),
                    mm.count))
        }
        let all = travels.values.flatMap { $0 }.map { $0 * 1000 }
        print(String(format: "SPOKEN all: smallest %.2f mm, largest %.2f mm", all.min() ?? 0, all.max() ?? 0))
        print("SPOKEN verdicts: \(verdicts.sorted { $0.key < $1.key })")
        XCTAssertEqual(all.count, 60)
    }

    /// Resets the scene and waits until the reset has run, the arm has settled where the reset puts it and the door
    /// may take a command: the last stop answered and a position heard since. False if that did not come.
    private func freshScene(_ model: AppModel) -> Bool {
        _ = hand.wait(3, until: { model.link.lastStopAnswered && model.link.armHeardAfterLastStop })
        model.runReset()
        guard hand.wait(5, until: { !model.link.resetPending && model.serverState?.activity != .resetting }) else {
            return false
        }
        hand.pump(2)
        return hand.wait(3, until: { model.link.lastStopAnswered && model.link.armHeardAfterLastStop })
    }
}
