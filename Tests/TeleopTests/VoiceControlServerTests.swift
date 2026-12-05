import simd
import TeleopCore
import TeleopServerHost
import TeleopServerModel
import XCTest
@testable import Teleop

/// Voice fine control against the in-app server model on a local socket, in wall time, through the press of its
/// microphone and a recogniser that answers on a later turn of the main queue, as the device's does: for the six
/// directions "a little" and "one centimetre" reach the door, show and say the same sentence once, after the
/// acceptance; the jaws are not said back; a server's scene reset ends a listen and nothing reaches the door; moves
/// away from the target end in "too far from the target", said and shown.
final class VoiceControlServerTests: XCTestCase {
    private var server: LocalTeleopServer!
    private var hand: ScriptedOperator!
    private var ears: VoiceCheckEars!
    private var sentences: QueuedSpeech!
    private var savedLanguage = L10n.language

    override func setUp() {
        super.setUp()
        savedLanguage = L10n.language
        L10n.language = .zhHant
    }

    override func tearDown() {
        hand?.finish()
        if hand != nil, let server {
            XCTAssertTrue(server.waitForTheAppsSocketsToClose(), "the server still holds \(server.openSockets) sockets")
        }
        hand = nil
        server?.stop()
        server = nil
        L10n.language = savedLanguage
        super.tearDown()
    }

    private func bringUp() throws -> AppModel {
        let profile = TestProfiles.so101
        let config = try ServerModelConfig.s4Simulator(stepsPerSecond: 60).settingFrames(from: profile.frames)
        server = LocalTeleopServer(config: config)
        try server.start()
        ears = VoiceCheckEars()
        ears.laterTurn = true
        sentences = QueuedSpeech()
        let voice = VoiceStandIns(
            recognizer: ears, access: VoiceCheckGate(now: .ready), audio: VoiceCheckCategory(),
            repeatBackSpeech: { [unowned self] in sentences }, controlOn: true)
        hand = ScriptedOperator(
            address: server.address, mode: .screenTurns, smoothing: 0, pace: 0.3, profile: profile,
            makeTransport: { ToolCalibratedTransport(url: $0) }, voice: voice)
        XCTAssertTrue(hand.connect(within: TestWaits.linkUp), "could not connect to the local server")
        return try XCTUnwrap(hand.model)
    }

    /// A press that listens once the microphone is drawn and the app is quiet; false if it did not.
    private func press(_ model: AppModel) -> Bool {
        guard hand.wait(5, until: { model.voiceControlDrawn && model.voiceListenAllowed }) else { return false }
        model.voiceControlDown()
        model.voiceControlLift()
        return model.voiceControl.listening
    }

    private func line(_ model: AppModel) -> String {
        VoiceControlWords.line1(model.voiceControl.result, voice: model.profile.voice)
    }

    func testThePhrasesReachTheDoorAndAreSaidBackOnce() throws {
        let model = try bringUp()
        var door: [(String, [String: Any])] = []
        model.onSpokenEvent = { door.append(($0, $1)) }
        for direction in VoiceDirection.allCases {
            var shown: [String] = []
            for amount in [VoiceAmount.little, .centimetres(1)] {
                let command = VoiceCommand.move(direction, amount)
                let phrase = VoiceCommand.variants.first { $0.command == command }!.phrase
                XCTAssertTrue(freshScene(model), "\(phrase): no fresh scene")
                door = []
                let handed = sentences.handed.count
                XCTAssertTrue(press(model), "\(phrase): no listen")
                ears.hear(phrase, final: true)
                XCTAssertTrue(hand.wait(3, until: { !door.isEmpty }), "\(phrase): the door said nothing")
                XCTAssertEqual(door.first?.0, "accepted", phrase)
                XCTAssertEqual(door.first?.1["command"] as? String, command.code, phrase)
                XCTAssertEqual(sentences.handed.count, handed + 1, "\(phrase): said back once, after the acceptance")
                XCTAssertEqual(sentences.handed.last, line(model), phrase)
                shown.append(line(model))
                XCTAssertTrue(hand.wait(6, until: { door.contains { $0.0 == "ended" } }), "\(phrase): never ended")
                sentences.startNext()
                sentences.finishSpeaking()
            }
            XCTAssertEqual(Set(shown).count, 1, "\(direction): \(shown)")
        }
        for phrase in ["夾緊", "張開"] {
            XCTAssertTrue(freshScene(model), phrase)
            door = []
            let handed = sentences.handed.count
            XCTAssertTrue(press(model), phrase)
            ears.hear(phrase, final: true)
            XCTAssertTrue(hand.wait(3, until: { !door.isEmpty }), phrase)
            XCTAssertEqual(door.first?.0, "accepted", phrase)
            XCTAssertEqual(door.first?.1["hold"] as? String, "jaws", phrase)
            XCTAssertEqual(sentences.handed.count, handed, "\(phrase): the jaws are not said back")
            XCTAssertTrue(hand.wait(6, until: { door.contains { $0.0 == "ended" } }), "\(phrase): never ended")
        }
    }

    /// A reset the server confirms ends a listen in progress; its result arriving afterwards reaches nothing.
    func testAServersSceneResetEndsAListen() throws {
        let model = try bringUp()
        var door: [String] = []
        model.onSpokenEvent = { kind, _ in door.append(kind) }
        var listens: [(String, [String: Any])] = []
        model.onVoiceListenEvent = { listens.append(($0, $1)) }
        XCTAssertTrue(freshScene(model))
        XCTAssertTrue(press(model))
        let old = try XCTUnwrap(ears.starts.last).epoch
        model.runReset()
        XCTAssertTrue(hand.wait(5, until: { !model.voiceControl.listening }), "the reset did not end the listen")
        XCTAssertEqual(listens.last { $0.0 == "cancelled" }?.1["reason"] as? String, "scene_reset")
        ears.send(.transcript("前進一點", final: true, capturedAt: 0), epoch: old)
        ears.send(.ended(.finalResult), epoch: old)
        hand.pump(1)
        XCTAssertTrue(door.isEmpty, "nothing reaches the door")
    }

    /// Three-centimetre moves away from the target until the door refuses one as too far: the line says so, and so
    /// does the voice.
    func testMovesAwayFromTheTargetEndTooFar() throws {
        let model = try bringUp()
        var door: [(String, [String: Any])] = []
        model.onSpokenEvent = { door.append(($0, $1)) }
        XCTAssertTrue(freshScene(model))
        let voice = try XCTUnwrap(model.profile.voice)
        var refusedTooFar = false
        for take in 1...8 {
            let away = try XCTUnwrap(awayFromTheTarget(model), "take \(take): no target reported")
            let phrase = VoiceCommand.variants.first { $0.command == .move(away, .centimetres(3)) }!.phrase
            _ = hand.wait(3, until: { model.link.lastStopAnswered && model.link.armHeardAfterLastStop })
            door = []
            let mark = model.cueLog.count
            XCTAssertTrue(press(model), "take \(take)")
            ears.hear(phrase, final: true)
            XCTAssertTrue(hand.wait(3, until: { !door.isEmpty }), "take \(take)")
            if door.first?.0 == "refused" {
                XCTAssertEqual(door.first?.1["reason"] as? String, "too_far_from_target", "take \(take)")
                XCTAssertFalse(model.spokenMoveNearTarget(voice))
                XCTAssertEqual(line(model), "離目標太遠")
                XCTAssertTrue(model.cueLog.dropFirst(mark).contains { $0.event == .voiceControl(.tooFar) })
                refusedTooFar = true
                break
            }
            XCTAssertEqual(door.first?.0, "accepted", "take \(take)")
            XCTAssertTrue(hand.wait(8, until: { door.contains { $0.0 == "ended" } }), "take \(take): never ended")
            sentences.startNext()
            sentences.finishSpeaking()
            hand.pump(1)
        }
        XCTAssertTrue(refusedTooFar, "never too far")
    }

    /// The way across the table that leads away from the reported target: the operator direction whose base vector
    /// points most along the pinch point's offset from the target.
    private func awayFromTheTarget(_ model: AppModel) -> VoiceDirection? {
        guard let state = model.link.newestPositioned?.state, let object = state.object,
            let tool = state.toolPoint
        else { return nil }
        let profile = model.profile
        var across = SIMD3<Double>(SIMD3<Float>(tool)) - SIMD3<Double>(profile.inBase(world: SIMD3<Float>(object)))
        across[profile.frames.up.axis.index] = 0
        let candidates: [VoiceDirection] = [.forward, .back, .left, .right]
        return candidates.max {
            simd_dot(profile.frames.baseVector(OperatorDirection($0)), across)
                < simd_dot(profile.frames.baseVector(OperatorDirection($1)), across)
        }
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
