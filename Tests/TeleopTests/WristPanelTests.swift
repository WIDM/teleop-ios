import TeleopCore
import XCTest

@testable import Teleop

private final class WristTransport: LinkTransport {
    var onText: ((String) -> Void)?
    var onClose: (() -> Void)?
    var sent: [[String: Any]] = []
    var time: () -> Int = { 0 }
    func open() {}
    func close() {}
    /// The server closes the connection.
    func serverCloses() { onClose?() }
    func send(_ text: String) {
        sent.append(try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any])
    }
    func server(_ type: String, seq: Int = 0, _ payload: [String: Any] = [:]) {
        let message: [String: Any] = ["v": 1, "type": type, "ts": time(), "seq": seq, "payload": payload]
        onText?(String(data: try! JSONSerialization.data(withJSONObject: message), encoding: .utf8)!)
    }
    func count(_ type: String) -> Int { sent.filter { $0["type"] as? String == type }.count }
    func last(_ type: String) -> [String: Any]? { sent.last { $0["type"] as? String == type } }
}

/// The fine panel's wrist page, and the reasons a one-phone server gives for refusing or letting go of a phone.
final class WristPanelTests: XCTestCase {
    private var model: AppModel!
    private var wire: WristTransport!
    private var clock = 10_000
    private var tracking = true
    /// The robot the model is built with; the SO-101's unless a test is about another wrist.
    private var profile = TestProfiles.so101
    private var saved: [String: Any] = [:]
    private let keys = [AppModel.controlModeKey, AppModel.taskAidKey, AppModel.assistKey, AppModel.lockChoiceKey]
    private var state: [String: Any] = [
        "estop": false, "gripper": "open", "ee_pos": [0.0, -0.14, 0.16], "wrist_roll_deg": 90.0,
        "wrist_flex_deg": 40.0,
    ]

    override func setUp() {
        super.setUp()
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
    }

    override func tearDown() {
        model = nil
        wire = nil
        for key in keys { UserDefaults.standard.set(saved[key], forKey: key) }
        super.tearDown()
    }

    private func bringUp() {
        clock = 10_000
        tracking = true
        UserDefaults.standard.set(false, forKey: AppModel.taskAidKey)
        model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
            pose: { [unowned self] in tracking ? TestPose.portrait : nil }, liveLink: true,
            makeTransport: { [unowned self] _ in
                let made = WristTransport()
                made.time = { [unowned self] in clock }
                wire = made
                return made
            },
            makeObserverTransport: { _ in WristTransport() },
            nowMs: { [unowned self] in clock }, inputClock: { [unowned self] in Double(clock) / 1000 },
            profile: profile, assistOn: false, lockChoice: .off
        )
        model.controlMode = .screenTurns
        model.session.state.serverAddress = "100.64.0.1:8765"
        model.connect()
        wire.server("welcome")
        wire.server("state", state)
        model.surfaceChanged(width: 375, height: 667, safeTop: 20, safeBottom: 0)
    }

    private func tick(_ count: Int = 1) {
        for _ in 0..<count {
            clock += 33
            let before = wire.sent.count
            model.controller.tick()
            model.link.tick()
            for message in Array(wire.sent.dropFirst(before)) where message["type"] as? String == "test" {
                wire.server("test", seq: message["seq"] as! Int)
            }
        }
    }

    /// Ticks with a server whose wrist follows what was asked, as a healthy one does; the lead bound then never holds
    /// the angle back.
    private func tickFollowing(_ count: Int) {
        for _ in 0..<count {
            tick()
            var now = state
            if let (axis, degrees) = lastAngle() {
                if axis == .tilt {
                    now["wrist_flex_deg"] = (state["wrist_flex_deg"] as! Double) + degrees
                } else {
                    now["wrist_roll_deg"] = (state["wrist_roll_deg"] as! Double) + degrees
                }
            }
            wire.server("state", now)
        }
    }

    /// The angle the newest `orient_update` asks for: (axis, server degrees).
    private func lastAngle() -> (WristAxis, Double)? {
        guard let q = (wire.last("orient_update")?["payload"] as? [String: Any])?["q_rel"] as? [Double] else {
            return nil
        }
        if abs(q[0]) > 1e-9 { return (.tilt, 2 * asin(q[0]) * 180 / .pi) }
        return (.turn, -2 * asin(q[1]) * 180 / .pi)
    }

    private func openWristPage() {
        model.setPrecisionPanelOpen(true)
        XCTAssertTrue(model.operating.precisionPanelOpen)
        model.setPanelPage(.wrist)
        XCTAssertEqual(model.operating.panelPage, .wrist)
    }

    private func heard(since mark: Int) -> [CueKey] { model.cueLog.dropFirst(mark).map(\.event) }

    // MARK: Pages

    func testThePanelOpensOnTheMovePageAndReturnsToItWhenClosed() {
        bringUp()
        model.setPrecisionPanelOpen(true)
        XCTAssertEqual(model.operating.panelPage, .move)
        model.setPanelPage(.wrist)
        XCTAssertEqual(model.operating.panelPage, .wrist)
        model.setPrecisionPanelOpen(false)
        model.setPrecisionPanelOpen(true)
        XCTAssertEqual(model.operating.panelPage, .move)
    }

    func testThePageDoesNotChangeWhileAFingerIsOnAButton() {
        bringUp()
        model.setPrecisionPanelOpen(true)
        model.buttonDown(.up)
        let mark = model.cueLog.count
        model.setPanelPage(.wrist)
        XCTAssertEqual(model.operating.panelPage, .move)
        XCTAssertEqual(heard(since: mark), [.refused(.letGoFirst)])
        model.buttonUp(.up)
        openWristPageAfterStop()
        model.wristButtonDown(.tiltDown)
        model.setPanelPage(.move)
        XCTAssertEqual(model.operating.panelPage, .wrist, "a wrist button down holds the page too")
        model.wristButtonUp(.tiltDown)
    }

    private func openWristPageAfterStop() {
        let start = wire.sent.last { $0["type"] as? String == "pose_start" }!["seq"] as! Int
        wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "pose_stopped"])
        wire.server("state", state)
        model.setPanelPage(.wrist)
        XCTAssertEqual(model.operating.panelPage, .wrist)
    }

    /// The screen changing size (a fold or an unfold) ends a hold of the panel's move button and of a wrist button with
    /// its stop; the button counts as lifted, so its late lift sends nothing.
    func testASizeChangeEndsAPanelButtonHoldWithItsStop() {
        bringUp()
        model.setPrecisionPanelOpen(true)
        model.buttonDown(.up)
        tick(3)
        XCTAssertTrue(model.session.state.armMoving)
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        XCTAssertFalse(model.session.state.armMoving, "the move button's hold ended")
        XCTAssertEqual(wire.count("pose_stop"), 1)
        XCTAssertNil(model.operating.heldButton)
        model.buttonUp(.up)
        XCTAssertEqual(wire.count("pose_stop"), 1, "the lift has nothing left to stop")

        bringUp()
        openWristPage()
        model.wristButtonDown(.turnRight)
        tickFollowing(5)
        XCTAssertTrue(model.session.state.wristMoving)
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        XCTAssertFalse(model.session.state.wristMoving, "the wrist button's hold ended")
        XCTAssertEqual(wire.count("orient_stop"), 1)
        let sent = wire.sent.count
        tick(10)
        XCTAssertFalse(wire.sent.dropFirst(sent).contains { $0["type"] as? String == "orient_update" })
        model.wristButtonUp(.turnRight)
        XCTAssertEqual(wire.count("orient_stop"), 1, "the lift has nothing left to stop")
    }

    // MARK: A screen in two halves

    /// An iPhone Duo's inner screen: the panel in the holding hand's half, the guide in the other.
    private func unfold() {
        model.surfaceChanged(
            width: 951, height: 669, safeTop: 0, safeBottom: 34,
            corner: SurfaceLayout.Rect(x: 867, y: 0, width: 84, height: 124))
    }

    private func finger(_ phase: TouchSample.Phase, x: Double, y: Double = 350, id: Int = 1) {
        model.touch(TouchSample(id: id, phase: phase, x: x, y: y, majorRadius: 8), at: Double(clock) / 1000)
    }

    /// The thumb that only holds the phone rests on the half for looking: the wrist buttons, the page and the panel
    /// work as if it were not there. A finger on the panel's own half still keeps them dead, as on every phone.
    func testAThumbRestingOnTheHalfForLookingLeavesThePanelWorking() {
        for hand in [Hand.right, .left] {
            bringUp()
            model.hand = hand
            unfold()
            openWristPage()
            let looking = hand == .right ? 200.0 : 750, pressing = hand == .right ? 750.0 : 200
            finger(.began, x: looking)
            let sent = wire.sent.count
            tick(40)
            XCTAssertFalse(
                wire.sent.dropFirst(sent).contains { ($0["type"] as? String)?.hasSuffix("_start") == true },
                "\(hand): the thumb starts nothing")
            model.wristButtonDown(.turnRight)
            XCTAssertEqual(wire.count("orient_start"), 1, "\(hand): the button starts its hold")
            model.wristButtonUp(.turnRight)
            finger(.ended, x: looking)

            bringUp()
            model.hand = hand
            unfold()
            openWristPage()
            finger(.began, x: pressing)
            model.wristButtonDown(.turnRight)
            XCTAssertEqual(wire.count("orient_start"), 0, "\(hand): a finger on the panel's half keeps it dead")
        }
        model.hand = .right
    }

    /// A thumb still resting there when the panel closes does not turn into an input of the phone mode: sliding up, it
    /// opens nothing until it has lifted, and the next touch's slide works in either half.
    func testAThumbStillDownWhenThePanelClosesMovesNothing() {
        bringUp()
        unfold()
        wire.server("state", state.merging(["gripper": "closed"]) { $1 })
        model.setPrecisionPanelOpen(true)
        finger(.began, x: 200)
        model.setPrecisionPanelOpen(false)
        XCTAssertFalse(model.operating.precisionPanelOpen)
        tick(10)
        finger(.moved, x: 200, y: 200)
        tick()
        XCTAssertNil(model.session.state.gripperMoving)
        finger(.ended, x: 200, y: 200)
        XCTAssertFalse(model.controller.holdsAnything)
        for x in [200.0, 750] {
            tick(10)
            finger(.began, x: x, id: 2)
            tick(10)
            finger(.moved, x: x, y: 200, id: 2)
            XCTAssertEqual(model.session.state.gripperMoving, .open, "\(x)")
            finger(.ended, x: x, y: 200, id: 2)
            tick()
        }
    }

    /// Buttons mode draws the guide in the half for looking; a tap on it sends nothing, and STOP answers as ever.
    func testATapOnTheGuideInButtonsModeSendsNothingAndStopStillStops() {
        bringUp()
        model.taskAid = true
        model.controlMode = .buttons
        unfold()
        model.guidePanelChanged(SurfaceLayout.Rect(x: 90, y: 60, width: 280, height: 280))
        model.guideBehindChanged(SurfaceLayout.Rect(x: 90, y: 346, width: 280, height: 137))
        XCTAssertNotNil(model.operating.guide)
        XCTAssertNil(model.inputFacts().goPanel)
        let sent = wire.sent.count
        for y in [200.0, 400] {
            finger(.began, x: 230, y: y)
            clock += 50
            finger(.ended, x: 230, y: y)
            tick(10)
        }
        let kinds = Set(wire.sent.dropFirst(sent).compactMap { $0["type"] as? String })
        XCTAssertTrue(kinds.isSubset(of: ["test"]), "\(kinds)")
        finger(.began, x: 230, y: 610)
        tick()
        XCTAssertEqual(wire.count("estop"), 1, "STOP reaches under both halves")
    }

    /// Folding with the fine panel open ends the panel's hold, and the panel works on the outer screen too.
    func testFoldingWithThePanelOpenEndsItsHold() {
        bringUp()
        unfold()
        model.setPrecisionPanelOpen(true)
        finger(.began, x: 200, id: 7)
        model.buttonDown(.up)
        tick(3)
        XCTAssertTrue(model.session.state.armMoving)
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(wire.count("pose_stop"), 1)
        XCTAssertFalse(model.controller.holdsAnything, "the thumb on the other half is forgotten with the rest")
        XCTAssertTrue(model.operating.precisionPanelOpen, "the panel stays open")
    }

    /// The narrow strip along the fold belongs to neither half's buttons: a thumb that reaches into it rests as it does
    /// on the half for looking, and the first point of the buttons' half is already a finger on the panel.
    func testAThumbOnTheFoldRestsToo() {
        for hand in [Hand.right, .left] {
            for (x, rests) in [(468.0, true), (475.5, true), (483, true), (hand == .right ? 484 : 467, false)] {
                bringUp()
                model.hand = hand
                unfold()
                openWristPage()
                finger(.began, x: x)
                model.wristButtonDown(.turnRight)
                XCTAssertEqual(wire.count("orient_start"), rests ? 1 : 0, "\(hand) hand, \(x)")
            }
        }
        model.hand = .right
    }

    /// Another mode or the other hand puts the halves to another use, so a thumb that was resting is forgotten.
    func testAnotherModeOrHandForgetsARestingThumb() {
        for (name, change) in [
            ("mode", { $0.controlMode = .buttons }), ("hand", { $0.hand = .left }),
        ] as [(String, (AppModel) -> Void)] {
            bringUp()
            model.hand = .right
            unfold()
            model.setPrecisionPanelOpen(true)
            finger(.began, x: 200)
            XCTAssertTrue(model.controller.holdsAnything, name)
            change(model)
            XCTAssertFalse(model.controller.holdsAnything, name)
        }
        model.hand = .right
    }

    /// A finger left down when the operating screen goes away, whose end never comes: on the pad of a phone, on either
    /// half of a wide screen, and on the control surface of a phone mode. Back on the screen nothing counts as held, and
    /// the first touch on STOP stops, even one with the old finger's id.
    func testAFingerLeftWhenTheScreenGoesNeverSwallowsTheNextStop() {
        for (name, mode, wide, x) in [
            ("the pad", ControlMode.buttons, false, 200.0), ("the half for looking", .buttons, true, 200),
            ("the pad's half", .buttons, true, 750), ("a phone mode", .keyTurns, false, 300),
        ] {
            bringUp()
            model.controlMode = mode
            if wide { unfold() }
            finger(.began, x: x)
            tick(10)
            model.send(.openSettings)
            model.operatingScreenLeft()
            model.send(.settingsDone)
            tick(10)
            XCTAssertFalse(model.controller.holdsAnything, name)
            XCTAssertEqual(wire.count("estop"), 0, name)
            let stop = model.operating.layout!.bottomBand
            finger(.began, x: 230, y: stop.y + stop.height / 2)
            tick()
            XCTAssertEqual(wire.count("estop"), 1, "\(name): the first touch on STOP")
        }
    }

    /// The same finger, back in a phone mode: the next thumb on the control surface moves the jaws again.
    func testAFingerLeftWhenTheScreenGoesDoesNotDeadenTheNextThumb() {
        bringUp()
        wire.server("state", state.merging(["gripper": "closed"]) { $1 })
        finger(.began, x: 200, id: 1)
        tick(2)
        model.send(.openSettings)
        model.operatingScreenLeft()
        model.send(.settingsDone)
        tick(10)
        finger(.began, x: 200, id: 2)
        tick(10)
        finger(.moved, x: 200, y: 200, id: 2)
        XCTAssertEqual(model.session.state.gripperMoving, .open)
        finger(.ended, x: 200, y: 200, id: 2)
    }

    /// A finger on a wrist button, or one that slid off a button, whose lift never comes after the screen changed size
    /// holds nothing: the page changes, another wrist button starts its hold, and the late lift does nothing.
    func testAPanelFingerWhoseLiftNeverCameAcrossASizeChangeBlocksNothing() {
        bringUp()
        openWristPage()
        model.wristButtonDown(.turnRight)
        tickFollowing(5)
        XCTAssertTrue(model.controller.holdsAnything)
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        XCTAssertFalse(model.controller.holdsAnything, "the wrist button counts as lifted")
        XCTAssertFalse(model.session.state.wristMoving)
        // The server answers the stop, as before any next start.
        let start = wire.last("orient_start")!["seq"] as! Int
        wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "orient_stopped"])
        wire.server("state", state)
        model.wristButtonDown(.turnLeft)
        XCTAssertEqual(wire.count("orient_start"), 2, "another wrist button starts its hold")
        XCTAssertEqual(model.operating.heldWrist, .turnLeft)
        model.wristButtonUp(.turnRight)
        XCTAssertEqual(wire.count("orient_stop"), 1, "the old finger's late lift does nothing")
        model.wristButtonUp(.turnLeft)
        XCTAssertEqual(wire.count("orient_stop"), 2)

        bringUp()
        openWristPage()
        model.wristButtonDown(.turnLeft)
        tick(3)
        model.wristButtonSlipped(.turnLeft)
        model.surfaceChanged(width: 466, height: 678, safeTop: 0, safeBottom: 34)
        model.setPanelPage(.move)
        XCTAssertEqual(model.operating.panelPage, .move, "the finger that slid off a wrist button is forgotten")
        model.buttonDown(.open)
        model.buttonSlipped(.open)
        XCTAssertTrue(model.controller.holdsAnything)
        model.surfaceChanged(width: 951, height: 669, safeTop: 0, safeBottom: 34)
        XCTAssertFalse(model.controller.holdsAnything, "and the one that slid off a move page button")
        model.setPanelPage(.wrist)
        XCTAssertEqual(model.operating.panelPage, .wrist)
        model.buttonUp(.open)
        XCTAssertFalse(model.controller.holdsAnything)
    }

    // MARK: The wrist buttons

    func testEachWristButtonSendsItsAxisAtItsRateFromWhenTheStartWentOut() {
        let expected: [(WristButton, WristAxis, Double)] = [
            (.tiltDown, .tilt, 10), (.tiltUp, .tilt, -10), (.turnRight, .turn, 20), (.turnLeft, .turn, -20),
        ]
        for (button, axis, rate) in expected {
            bringUp()
            openWristPage()
            model.wristButtonDown(button)
            XCTAssertEqual(wire.count("orient_start"), 1, "\(button)")
            XCTAssertEqual(model.operating.heldWrist, button)
            tickFollowing(15)  // about 0.5 s
            guard let (sentAxis, degrees) = lastAngle() else { return XCTFail("\(button): no update") }
            XCTAssertEqual(sentAxis, axis, "\(button)")
            XCTAssertEqual(degrees, rate * 0.495, accuracy: abs(rate) * 0.07, "\(button)")
            model.wristButtonUp(button)
            XCTAssertEqual(wire.count("orient_stop"), 1, "\(button): one stop")
            XCTAssertNil(model.operating.heldWrist)
            tick(3)
            XCTAssertEqual(wire.count("orient_stop"), 1, "\(button): still one")
        }
    }

    /// The SO-101's wrist and bench arm B's: what the profile says is what the buttons do. Each button sends its axis
    /// at its profile's rate and sign; Turn right and Tilt down count positive in the operator's terms, and the same
    /// sign serves the phone's turn and tilt.
    func testEachWristButtonMovesTheWristOfItsProfile() {
        for (name, wrist) in TestProfiles.wrists {
            profile = TestProfiles.so101
            profile.wrist = wrist
            state["wrist_roll_deg"] = 0.0  // inside every wrist's roll window, whichever way a button turns it
            let expected: [(WristButton, WristAxis, Double)] = [
                (.tiltDown, .tilt, wrist.tiltSign * wrist.tiltRateDegS),
                (.tiltUp, .tilt, -wrist.tiltSign * wrist.tiltRateDegS),
                (.turnRight, .turn, wrist.rollSign * wrist.turnRateDegS),
                (.turnLeft, .turn, -wrist.rollSign * wrist.turnRateDegS),
            ]
            defer { state["wrist_roll_deg"] = 90.0 }
            for (button, axis, rate) in expected {
                bringUp()
                openWristPage()
                model.wristButtonDown(button)
                tickFollowing(15)
                guard let (sentAxis, degrees) = lastAngle() else { return XCTFail("\(name) \(button): no update") }
                XCTAssertEqual(sentAxis, axis, "\(name) \(button)")
                XCTAssertEqual(degrees, rate * 0.495, accuracy: abs(rate) * 0.07, "\(name) \(button)")
                model.wristButtonUp(button)
            }
        }
    }

    /// The SO-101's window test with each wrist's own window, clamp and centre: 5 degrees of the tilt window left in
    /// the direction the button runs, so the hold stops 5 degrees out and the limit is felt once.
    func testTheAngleStopsAtTheProfilesWindowAndTheLimitIsFeltOnce() {
        for (name, wrist) in TestProfiles.wrists {
            profile = TestProfiles.so101
            profile.wrist = wrist
            bringUp()
            let centre = wrist.tiltCentreDeg(measuredAfterReset: 40) ?? 40
            var near = state
            near["wrist_flex_deg"] = centre + wrist.tiltWindowDeg - 5
            wire.server("state", near)
            openWristPage()
            let mark = model.cueLog.count
            let towardTheEdge: WristButton = wrist.tiltSign > 0 ? .tiltDown : .tiltUp
            model.wristButtonDown(towardTheEdge)
            tick(Int(3 * 30 + 1))
            guard let (_, degrees) = lastAngle() else { return XCTFail("\(name): no update") }
            XCTAssertLessThanOrEqual(degrees, 5.0 + 1e-6, "\(name): held to the window")
            XCTAssertEqual(heard(since: mark).filter { $0 == .limit(.wrist) }.count, 1, name)
            model.wristButtonUp(towardTheEdge)
        }
    }

    func testTheAngleStopsAtTheWindowAndTheLimitIsFeltOnce() {
        bringUp()
        var near = state
        near["wrist_flex_deg"] = 60.0  // 20 of the 25 degrees used since the reset at 40
        wire.server("state", near)
        // The tilt window counts from the flex after the last reset, which this server reported as 40.
        openWristPage()
        let mark = model.cueLog.count
        model.wristButtonDown(.tiltDown)
        tick(60)  // 2 s at 10 degrees a second would be 20
        guard let (_, degrees) = lastAngle() else { return XCTFail("no update") }
        XCTAssertLessThanOrEqual(degrees, 5.0 + 1e-6, "held to the 25 degree window")
        XCTAssertEqual(heard(since: mark).filter { $0 == .limit(.wrist) }.count, 1)
        model.wristButtonUp(.tiltDown)
    }

    func testAWristButtonOnTheMovePageOrWithTheJawsMovingIsDead() {
        bringUp()
        model.setPrecisionPanelOpen(true)
        var mark = model.cueLog.count
        model.wristButtonDown(.turnLeft)
        XCTAssertEqual(wire.count("orient_start"), 0, "not on the move page")
        XCTAssertEqual(heard(since: mark), [.refused(.deadInput)])
        model.wristButtonUp(.turnLeft)
        model.setPanelPage(.wrist)
        model.buttonDown(.close)
        XCTAssertEqual(model.session.state.gripperMoving, .closed)
        mark = model.cueLog.count
        model.wristButtonDown(.turnLeft)
        XCTAssertEqual(wire.count("orient_start"), 0, "the jaws are moving")
        model.wristButtonUp(.turnLeft)
        model.buttonUp(.close)
    }

    func testAMoveButtonWhileAWristButtonIsDownIsDead() {
        bringUp()
        openWristPage()
        model.wristButtonDown(.turnRight)
        model.buttonDown(.up)
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(wire.count("pose_start"), 0)
        model.buttonUp(.up)
        model.wristButtonUp(.turnRight)
    }

    func testStopBackgroundAndClosingThePanelEndTheWristHoldOnce() {
        let endings: [(String, (AppModel, WristPanelTests) -> Void)] = [
            ("STOP", { model, _ in model.send(.stop) }),
            ("background", { model, _ in model.activeChanged(false) }),
            ("closing the panel", { model, _ in model.setPrecisionPanelOpen(false) }),
        ]
        for (name, end) in endings {
            bringUp()
            openWristPage()
            model.wristButtonDown(.turnRight)
            tick(5)
            end(model, self)
            XCTAssertFalse(model.session.state.wristMoving, name)
            XCTAssertNil(model.controller.wristRamp, name)
            tick(5)
            XCTAssertLessThanOrEqual(wire.count("orient_stop"), 1, name)
            let updates = wire.count("orient_update")
            tick(5)
            XCTAssertEqual(wire.count("orient_update"), updates, "\(name): nothing more goes out")
            model.activeChanged(true)
            model.wristButtonUp(.turnRight)
        }
    }

    func testLosingTheCameraDoesNotEndAWristButtonsHold() {
        bringUp()
        openWristPage()
        model.wristButtonDown(.tiltUp)
        tick(3)
        tracking = false
        tick(10)
        XCTAssertTrue(model.session.state.wristMoving, "the panel does not need the phone's pose")
        XCTAssertEqual(wire.count("orient_stop"), 0)
        model.wristButtonUp(.tiltUp)
        XCTAssertEqual(wire.count("orient_stop"), 1)
    }

    func testAServerThatEndsTheHoldEndsTheButtonsHold() {
        bringUp()
        openWristPage()
        model.wristButtonDown(.turnLeft)
        tick(3)
        let start = wire.last("orient_start")!["seq"] as! Int
        wire.server("ack", seq: start, ["seq": start, "status": "ok", "reason": "orient_watchdog_timeout"])
        tick(3)
        XCTAssertNil(model.controller.wristRamp)
        XCTAssertNil(model.operating.heldWrist)
        model.wristButtonUp(.turnLeft)
    }

    // MARK: A server that keeps one phone per simulator

    func testARefusedPhoneIsToldTheSimulatorIsInUse() {
        clock = 10_000
        UserDefaults.standard.set(false, forKey: AppModel.taskAidKey)
        model = AppModel(
            start: .s1, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
            pose: { TestPose.portrait }, liveLink: true,
            makeTransport: { [unowned self] _ in
                let made = WristTransport()
                wire = made
                return made
            },
            makeObserverTransport: { _ in WristTransport() },
            nowMs: { [unowned self] in clock }, inputClock: { [unowned self] in Double(clock) / 1000 },
            assistOn: false, lockChoice: .off
        )
        model.session.state.serverAddress = "100.64.0.1:8765"
        model.connect()
        wire.server("error", ["code": "session_in_use", "msg": "this simulator is in use"])
        wire.serverCloses()
        XCTAssertEqual(model.session.state.dismissal, .inUse)
        XCTAssertFalse(model.session.state.connected)
        model.connect()
        wire.server("welcome")
        wire.server("state", state)
        XCTAssertNil(model.session.state.dismissal, "a new connection clears it")
    }

    func testAnIdlePhoneLetGoSeesWhyOnTheLinkLostAndStoppedStates() {
        for stopped in [false, true] {
            bringUp()
            if stopped {
                model.send(.stop)
                wire.server("state", state.merging(["estop": true]) { $1 })
            }
            wire.server("error", ["code": "idle_timeout", "msg": "no operation for too long"])
            wire.serverCloses()
            XCTAssertEqual(model.session.state.dismissal, .idle, "stopped \(stopped)")
            let words = OperatingWords.look(model.operating).details
            XCTAssertTrue(
                words.contains(OperatingWords.dismissal(.idle)), "stopped \(stopped): \(words)")
        }
    }

    func testTheResetBandAndTheGearAreDeadDuringAWristButtonsHold() {
        bringUp()
        openWristPage()
        model.wristButtonDown(.turnRight)
        tick(2)
        let mark = model.cueLog.count
        let band = model.operating.layout!.topBand
        model.touch(
            TouchSample(id: 7, phase: .began, x: 200, y: band.maxY - 20, majorRadius: 8), at: Double(clock) / 1000)
        tick(30)  // inside the 2 s a countdown would take
        XCTAssertNil(model.operating.resetCountdown, "no countdown while the wrist moves")
        model.wristButtonUp(.turnRight)
        tick(80)  // the band still held, past when a countdown begun at the touch would have fired
        XCTAssertNil(model.operating.resetCountdown, "the refused touch stays dead after the wrist button lifts")
        XCTAssertEqual(wire.count("reset_scene"), 0)
        model.touch(
            TouchSample(id: 7, phase: .ended, x: 200, y: band.maxY - 20, majorRadius: 8), at: Double(clock) / 1000)
        XCTAssertTrue(heard(since: mark).contains(.refused(.letGoFirst)))

        let gear = model.operating.layout!.gear
        let centre = (x: gear.x + gear.width / 2, y: gear.y + gear.height / 2)
        model.wristButtonDown(.turnRight)
        model.touch(
            TouchSample(id: 8, phase: .began, x: centre.x, y: centre.y, majorRadius: 8), at: Double(clock) / 1000)
        model.wristButtonUp(.turnRight)  // the wrist lets go first, the gear touch after
        model.touch(
            TouchSample(id: 8, phase: .ended, x: centre.x, y: centre.y, majorRadius: 8),
            at: Double(clock) / 1000 + 0.05)
        XCTAssertNotEqual(model.session.route, .s6, "a gear touch begun during the wrist hold stays dead")
    }

    func testAKeyOrATouchStillDownMakesAWristButtonDead() {
        bringUp()
        openWristPage()
        model.keyEvent(.upper, down: true)
        model.wristButtonDown(.tiltUp)
        XCTAssertEqual(wire.count("orient_start"), 0, "the volume key the panel swallowed is still down")
        model.wristButtonUp(.tiltUp)
        model.keyEvent(.upper, down: false)
        let surface = model.operating.layout!.controlSurface
        model.touch(
            TouchSample(id: 3, phase: .began, x: (surface.x + surface.width / 2), y: surface.y + 10, majorRadius: 8),
            at: Double(clock) / 1000)
        model.wristButtonDown(.tiltUp)
        XCTAssertEqual(wire.count("orient_start"), 0, "a touch on the panel's margin is still down")
        model.wristButtonUp(.tiltUp)
        model.touch(
            TouchSample(id: 3, phase: .ended, x: (surface.x + surface.width / 2), y: surface.y + 10, majorRadius: 8),
            at: Double(clock) / 1000)
        model.wristButtonDown(.tiltUp)
        XCTAssertEqual(wire.count("orient_start"), 1)
        model.wristButtonUp(.tiltUp)
    }

    func testAFingerThatSlidOffKeepsThePageUntilItLifts() {
        bringUp()
        openWristPage()
        model.wristButtonDown(.turnLeft)
        tick(3)
        model.wristButtonSlipped(.turnLeft)
        XCTAssertEqual(wire.count("orient_stop"), 1, "sliding off ends the hold")
        model.setPanelPage(.move)
        XCTAssertEqual(model.operating.panelPage, .wrist, "the finger is still down")
        model.wristButtonUp(.turnLeft)
        model.setPanelPage(.move)
        XCTAssertEqual(model.operating.panelPage, .move)
        model.buttonDown(.open)
        model.buttonSlipped(.open)
        model.setPanelPage(.wrist)
        XCTAssertEqual(model.operating.panelPage, .move, "the same for a move page button")
        model.buttonUp(.open)
    }

    func testCameraStopAndLinkLossEndTheWristButtonsHold() {
        for ending in ["camera", "link"] {
            bringUp()
            openWristPage()
            model.wristButtonDown(.tiltDown)
            tick(3)
            if ending == "camera" { model.controller.cameraInterrupted(true) } else { wire.serverCloses() }
            tick(2)
            XCTAssertFalse(model.session.state.wristMoving, ending)
            XCTAssertNil(model.controller.wristRamp, ending)
            model.wristButtonUp(.tiltDown)
        }
    }

    func testReleasingWhileTheStartWaitsSendsNothing() {
        bringUp()
        model.setPrecisionPanelOpen(true)
        model.buttonDown(.close)
        model.buttonUp(.close)  // its stop is not answered yet, so a new start waits behind it
        model.setPanelPage(.wrist)
        let starts = wire.count("orient_start")
        model.wristButtonDown(.turnRight)
        XCTAssertEqual(wire.count("orient_start"), starts, "waiting behind the finishing jaws")
        model.wristButtonUp(.turnRight)
        let stop = wire.last("gripper_jog_start")!["seq"] as! Int
        wire.server("ack", seq: stop, ["seq": stop, "status": "ok", "reason": "gripper_jog_stopped"])
        tick(5)
        XCTAssertEqual(wire.count("orient_start"), starts, "released before it went out: it never does")
        XCTAssertEqual(wire.count("orient_update"), 0)
    }

    func testTheAngleCountsFromWhenAWaitingStartWentOut() {
        bringUp()
        model.setPrecisionPanelOpen(true)
        model.buttonDown(.close)
        model.buttonUp(.close)
        model.setPanelPage(.wrist)
        let starts = wire.count("orient_start")
        model.wristButtonDown(.tiltDown)
        tick(15)  // half a second waiting behind the finishing jaws
        XCTAssertEqual(wire.count("orient_start"), starts)
        let jog = wire.last("gripper_jog_start")!["seq"] as! Int
        wire.server("ack", seq: jog, ["seq": jog, "status": "ok", "reason": "gripper_jog_stopped"])
        tickFollowing(3)
        XCTAssertEqual(wire.count("orient_start"), starts + 1)
        guard let (_, degrees) = lastAngle() else { return XCTFail("no update") }
        XCTAssertLessThan(degrees, 2.0, "the half second of waiting is not counted")
        model.wristButtonUp(.tiltDown)
    }

    func testTurnStaysInsideTheRollWindow() {
        bringUp()
        var near = state
        near["wrist_roll_deg"] = 140.0
        wire.server("state", near)
        openWristPage()
        model.wristButtonDown(.turnRight)
        for _ in 0..<45 {
            tick()
            var now = near
            if let (_, degrees) = lastAngle() { now["wrist_roll_deg"] = 140.0 + degrees }
            wire.server("state", now)  // the wrist follows, so the lead bound holds nothing back
        }
        guard let (axis, degrees) = lastAngle() else { return XCTFail("no update") }
        XCTAssertEqual(axis, .turn)
        XCTAssertLessThanOrEqual(degrees, 10.0 + 1e-3, "150 degrees either way of zero, from a roll of 140")
        XCTAssertGreaterThan(degrees, 9.0, "and it gets there")
        model.wristButtonUp(.turnRight)
    }

    func testAServerLimitAndThePanelsOwnLimitAreFeltOnceBetweenThem() {
        bringUp()
        openWristPage()
        let mark = model.cueLog.count
        model.wristButtonDown(.tiltDown)
        tick(3)
        model.raise(.limit(.wrist))  // as the feedback monitor does when the server reports orient_clamped
        tick(80)  // the panel's own range is reached too
        XCTAssertEqual(heard(since: mark).filter { $0 == .limit(.wrist) }.count, 1)
        model.wristButtonUp(.tiltDown)
    }

    func testANewAttemptForgetsTheLastServersReason() {
        bringUp()
        wire.server("error", ["code": "session_taken", "msg": "another phone took this simulator"])
        XCTAssertEqual(model.session.state.dismissal, .taken)
        wire.serverCloses()
        model.connect()
        XCTAssertNil(model.session.state.dismissal, "a new attempt starts without the old reason")
    }

    func testOtherServerErrorsAreNotDismissals() {
        bringUp()
        wire.server("error", ["code": "invalid_json", "msg": "unable to parse JSON"])
        XCTAssertNil(model.session.state.dismissal)
        XCTAssertTrue(model.session.state.connected)
    }
}
