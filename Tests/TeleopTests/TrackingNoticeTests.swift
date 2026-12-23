import ARKit
import SwiftUI
import TeleopCore
import XCTest
@testable import Teleop

/// While the phone's position is not known, the operating screen says why and what to do about it for as long as it
/// lasts, where it would say "Available": the rule, the words and that they fit.
final class TrackingNoticeTests: XCTestCase {
    typealias Rect = SurfaceLayout.Rect

    private static let reasons: [TrackingTrouble] = [.starting, .tooLittleToSee, .movingTooFast]
    private var savedLanguage = L10n.language

    override func setUp() {
        super.setUp()
        savedLanguage = L10n.language
        L10n.language = .en
    }

    override func tearDown() {
        L10n.language = savedLanguage
        super.tearDown()
    }

    // MARK: When it is told

    /// Connected, with a gap that began at 10 s for `began`, now for `why`, looked at `after` ms into it.
    private func facts(_ began: TrackingTrouble, why: TrackingTrouble? = nil, after: Int) -> OperatingFacts {
        var facts = OperatingFacts()
        facts.connected = true
        facts.nowMs = 10_000 + after
        var gap = TrackingGap(began, sinceMs: 10_000)
        gap.why = why ?? began
        facts.trackingGap = gap
        return facts
    }

    func testALossIsToldAfterHalfASecondForEachReason() {
        for why in [TrackingTrouble.tooLittleToSee, .movingTooFast] {
            XCTAssertEqual(OperatingRules.state(facts(why, after: 499)), .ready, "\(why)")
            XCTAssertEqual(OperatingRules.state(facts(why, after: 500)), .notTracking(why))
            XCTAssertEqual(OperatingRules.state(facts(why, after: 60_000)), .notTracking(why))
        }
    }

    func testAStartIsGivenTwoSecondsWhateverItsReasonBecomes() {
        for why in Self.reasons {
            XCTAssertEqual(OperatingRules.state(facts(.starting, why: why, after: 1999)), .ready, "\(why)")
            XCTAssertEqual(OperatingRules.state(facts(.starting, why: why, after: 2000)), .notTracking(why))
        }
    }

    func testAGapToTellNowWaitsForNothing() {
        for why in Self.reasons {
            var facts = facts(why, after: 0)
            facts.trackingGap?.tellNow = true
            XCTAssertEqual(OperatingRules.state(facts), .notTracking(why))
        }
    }

    func testARefusalFromBeforeTheGapDoesNotCutTheGrace() {
        var facts = facts(.tooLittleToSee, after: 100)
        facts.lastRefusal = (.notTracking, 8_000)
        XCTAssertEqual(OperatingRules.state(facts), .ready)
    }

    /// Every state that comes before the notice holds at first; each is taken away in turn, and the next shows.
    func testWhatComesBeforeTheTrackingNotice() {
        var facts = facts(.tooLittleToSee, after: 5_000)
        let now = facts.nowMs
        facts.simulatorStalled = true
        facts.simulatorPaused = true
        facts.emergencyStop = true
        facts.cameraStopped = true
        facts.lastSaved = (4, now)
        facts.engaged = .gripper(.closed)
        facts.lastEnded = (.tracking, now)
        facts.lastServerRefusal = (.reach, false, now - 10)
        facts.lastRefusal = (.posture, now - 20)
        facts.serverResetting = true
        facts.serverSaving = true
        facts.commandsBlocked = true
        facts.latencyMs = 450
        let rows: [(OperatingState, (inout OperatingFacts) -> Void)] = [
            (.simulatorStalled(stopped: true), { $0.simulatorStalled = false }),
            (.simulatorPaused(stopped: true), { $0.simulatorPaused = false }),
            (.stopped(cause: nil), { $0.emergencyStop = false }),
            (.trackingLost, { $0.cameraStopped = false }),
            (.saved(count: 4), { $0.lastSaved = nil }),
            (.closing(gripped: false), { $0.engaged = nil }),
            (.ended(.tracking), { $0.lastEnded = nil }),
            (.serverRefused(.reach, moveEnded: false), { $0.lastServerRefusal = nil }),
            (.refused(.posture), { $0.lastRefusal = nil }),
            (.wait(.resetting), { $0.serverResetting = false }),
            (.wait(.saving), { $0.serverSaving = false }),
            (.slowLink(ms: 450), { $0.commandsBlocked = false }),
            (.notTracking(.tooLittleToSee), { $0.trackingGap = nil }),
        ]
        for (expected, takeAway) in rows {
            XCTAssertEqual(OperatingRules.state(facts), expected)
            takeAway(&facts)
        }
        XCTAssertEqual(OperatingRules.state(facts), .ready)
        facts = self.facts(.tooLittleToSee, after: 5_000)
        facts.connected = false
        XCTAssertEqual(OperatingRules.state(facts), .notConnected(reason: nil))
    }

    /// The words that show for a moment keep their time: the notice takes only the place of "Available".
    func testTheMomentaryWordsKeepTheirTime() {
        let shown = OperatingRules.refusalShownMs
        for (what, tell, state) in [
            ("an ending", { $0.lastEnded = (.tracking, 14_000) }, .ended(.tracking)),
            ("a refusal", { $0.lastRefusal = (.notTracking, 14_000) }, .refused(.notTracking)),
            (
                "a server's refusal", { $0.lastServerRefusal = (.reach, false, 14_000) },
                .serverRefused(.reach, moveEnded: false)
            ),
        ] as [(String, (inout OperatingFacts) -> Void, OperatingState)] {
            var facts = facts(.tooLittleToSee, after: 4_000)
            facts.trackingGap?.tellNow = true
            tell(&facts)
            for (after, expected) in [(0, state), (shown - 1, state), (shown, .notTracking(.tooLittleToSee))] {
                facts.nowMs = 14_000 + after
                XCTAssertEqual(OperatingRules.state(facts), expected, "\(what), \(after) ms")
            }
        }
    }

    func testTheGraspHintKeepsItsTimeUnderTheNotice() {
        let aim = GraspAim(first: .right, firstCm: 2)
        var facts = facts(.tooLittleToSee, after: 4_000)
        facts.lastGraspAim = (aim, 14_000)
        XCTAssertEqual(OperatingRules.state(facts), .notTracking(.tooLittleToSee))
        facts.nowMs = 14_000 + OperatingRules.graspAimShownMs - 1
        XCTAssertEqual(OperatingRules.graspAim(facts), aim)
        facts.nowMs += 1
        XCTAssertNil(OperatingRules.graspAim(facts))
    }

    // MARK: The words

    private static let words: [(fixture: String, language: AppLanguage, word: String, detail: String)] = [
        ("not_tracking_no_view", .en, "Back camera can't see", "Uncover it or aim at objects"),
        ("not_tracking_no_view", .zhHant, "後鏡頭看不到東西", "別擋住鏡頭，對著有東西的地方"),
        ("not_tracking_too_fast", .en, "Moving too fast", "Hold it still for a moment"),
        ("not_tracking_too_fast", .zhHant, "手機動太快", "先拿穩一下"),
        ("not_tracking_starting", .en, "Finding the phone", "Move the phone slowly"),
        ("not_tracking_starting", .zhHant, "正在找手機位置", "請稍等，慢慢移動手機"),
        ("camera_stopped", .en, "Camera stopped", "Volume keys change the volume"),
        ("camera_stopped", .zhHant, "相機停了", "音量鍵現在只會調音量"),
        ("camera_gave_up", .en, "Camera stopped", "Open and close Settings to retry"),
        ("camera_gave_up", .zhHant, "相機停了", "開設定再關，會再試一次"),
        ("camera_not_allowed", .en, "Camera stopped", "Allow the camera in iOS Settings"),
        ("camera_not_allowed", .zhHant, "相機停了", "到 iOS 設定允許使用相機"),
    ]

    func testTheWordsSayWhyAndWhatToDo() throws {
        for row in Self.words {
            L10n.language = row.language
            var display = try XCTUnwrap(OperatingFixtures.all[row.fixture], row.fixture)
            let look = OperatingWords.look(display)
            XCTAssertEqual(look.word, row.word)
            XCTAssertEqual(look.details, [row.detail])
            XCTAssertEqual(look.colour, TeleopColors.stateAmber)
            display.practice = true
            XCTAssertEqual(OperatingWords.look(display).details, [row.detail], "practice says it too")
        }
    }

    func testARestartThatComesByItselfAsksForNothing() throws {
        var display = try XCTUnwrap(OperatingFixtures.all["camera_stopped"])
        let interrupted = OperatingWords.look(display)
        display.cameraFailure = .restarting
        XCTAssertEqual(OperatingWords.look(display), interrupted)
    }

    /// One line fits under the word, so the hint has it for its time.
    func testTheGraspHintTakesTheLineUnderTheNotice() throws {
        var ready = try XCTUnwrap(OperatingFixtures.all["ready"])
        ready.graspAim = GraspAim(first: .right, firstCm: 2, second: .forward, secondCm: 1)
        var notice = try XCTUnwrap(OperatingFixtures.all["not_tracking_no_view"])
        notice.graspAim = ready.graspAim
        let look = OperatingWords.look(notice)
        XCTAssertEqual(look.word, "Back camera can't see")
        XCTAssertEqual(look.details, ["Off target. 2 cm to the right. 1 cm forward."])
        XCTAssertEqual(look.details, OperatingWords.look(ready).details, "as under Available")
    }

    /// At the smallest scale the fixed slots allow, no word or line is cut short. Text is measured at the size it
    /// shrinks to, where the system font spaces its letters wider. The hands-free line follows only on the screen in two
    /// halves: with the aids off the other screens draw the words in lines that wrap.
    func testTheWordsFitTheirSlotsAtTheSmallestScale() throws {
        func width(_ text: String, _ size: Double, _ weight: UIFont.Weight) -> Double {
            Double(
                (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)]).width)
        }
        let profile = TestProfiles.so101
        let reading = ArmReading(pinchPoint: (profile.workspaceMin + profile.workspaceMax) / 2, gripping: false)
        let picture = GuidePicture(reading: reading, profile: profile, views: profile.assist.views)
        for frame in [
            "402x874x59x34", "375x667x20x0", "466x678x0x34+corner=382,0,84,174", "951x669x0x34+corner=867,0,84,124",
        ] {
            let screen = try XCTUnwrap(parseScreenFrame(frame))
            let layout = SurfaceLayout(
                width: screen.width, height: screen.height, safeTop: screen.insets.top,
                safeBottom: screen.insets.bottom, systemCorner: screen.insets.corner,
                constants: profile.inputConstants)
            let scale = layout.height / 874
            for row in Self.words {
                L10n.language = row.language
                var display = try XCTUnwrap(OperatingFixtures.all[row.fixture])
                let placement = OperatingPlacement(
                    layout: layout, plan: OperatingDrawing.plan(display, scale: scale, voiceEntry: false))
                let slots: StateSlots
                if placement.guidePlace == .bothHalves {
                    display.aidsOff = true
                    slots =
                        BothHalvesLayout(
                            placement: placement, panes: try XCTUnwrap(placement.panes),
                            aboveAspect: picture.aboveAspect, behindAspect: picture.behindAspect, practice: false,
                            footerHeight: PanesSurface.bottomRowHeight
                        ).state
                } else {
                    slots =
                        GuideLayout(
                            surface: layout, aboveAspect: picture.aboveAspect, behindAspect: picture.behindAspect,
                            practice: false
                        ).state
                }
                let look = OperatingWords.look(display)
                let line = (look.details + (look.note.map { [$0] } ?? [])).joined(separator: " · ")
                let what = "\(row.fixture) \(row.language) \(frame)"
                XCTAssertLessThanOrEqual(
                    width(look.word, PhoneSurface.wordSize(scale) * 0.6, .bold), slots.word.width, what)
                XCTAssertLessThanOrEqual(
                    width(line, max(15, 20 * scale) * 0.6, .medium), slots.detail.width, what)
            }
        }
    }

    func testTheRecordNamesTheReason() {
        let words = Self.reasons.map { OperatingState.notTracking($0).recordSummary }
        XCTAssertEqual(
            words, ["not tracking starting", "not tracking tooLittleToSee", "not tracking movingTooFast"])
    }
}

private final class NoticeCameraSession: CameraSession {
    var clock = 100.0
    func runResettingTracking() {}
    func pause() {}
}

private final class NoticeTransport: LinkTransport {
    var onText: ((String) -> Void)?
    var onClose: (() -> Void)?
    private(set) var sent: [[String: Any]] = []

    func open() {}
    func close() {}
    func send(_ text: String) {
        sent.append(try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any])
    }

    func server(_ type: String, seq: Int = 0, _ payload: [String: Any] = [:]) {
        let message: [String: Any] = ["v": 1, "type": type, "ts": 0, "seq": seq, "payload": payload]
        onText?(String(data: try! JSONSerialization.data(withJSONObject: message), encoding: .utf8)!)
    }

    /// The messages by type, without the link's own latency probes.
    var types: [String] { sent.compactMap { $0["type"] as? String }.filter { $0 != "test" } }
}

/// The notice on the operating screen of a model that follows a tracker of the test's own, given frames as ARKit would
/// give them, over a link to a stand-in server.
final class TrackingNoticeModelTests: XCTestCase {
    private var session: NoticeCameraSession!
    private var tracker: PoseTracker!
    private var restart: (() -> Void)?
    private var model: AppModel!
    private var wire: NoticeTransport!
    private var saved: [String: Any] = [:]
    /// Each state the screen showed, a run of the same one once.
    private var shown: [OperatingState] = []
    private let keys = [AppModel.controlModeKey, AppModel.taskAidKey, AppModel.assistKey, AppModel.lockChoiceKey]

    override func setUp() {
        super.setUp()
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
    }

    override func tearDown() {
        model = nil
        wire = nil
        tracker = nil
        restart = nil
        for key in keys { UserDefaults.standard.set(saved[key], forKey: key) }
        super.tearDown()
    }

    /// On the operating screen with the link up (or in practice), the camera running and tracking normal.
    private func bringUp(mode: ControlMode = .screenTurns, live: Bool = true) {
        let session = NoticeCameraSession()
        let tracker = PoseTracker(
            session: session, isSupported: { true }, cameraGranted: { true }, clock: { session.clock },
            later: { [unowned self] _, work in
                restart = work
                return {}
            })
        self.session = session
        self.tracker = tracker
        model = AppModel(
            start: .p4, haptics: NoHaptics(), sounds: SpySounds(), speech: SpySpeech(),
            pose: { tracker.current }, liveLink: live,
            makeTransport: { [unowned self] _ in
                let made = NoticeTransport()
                wire = made
                return made
            },
            makeObserverTransport: { _ in NoticeTransport() },
            nowMs: { Int((session.clock * 1000).rounded()) }, inputClock: { session.clock },
            assistOn: false, lockChoice: .off)
        model.follow(tracker)
        model.controlMode = mode
        model.surfaceChanged(width: 402, height: 874, safeTop: 59, safeBottom: 34)
        if live {
            model.session.state.serverAddress = "100.64.0.1:8765"
            model.connect()
            wire.server("welcome")
            serverState()
        } else {
            model.startPractice()
        }
        XCTAssertTrue(model.session.state.connected)
        tracker.setActive(true)
        pass(0.5)
        XCTAssertEqual(model.operating.state, .ready)
        shown = []
    }

    private func serverState() {
        wire?.server("state", ["estop": false, "gripper": "open", "ee_pos": [0.0, -0.14, 0.16]])
    }

    private enum Frames {
        case tracked, none
        case not(TrackingTrouble)
    }

    private func frame(_ frames: Frames) {
        switch frames {
        case .none: return
        case .tracked: tracker.frameArrived(TestPose.portrait, tracked: true, stampedAt: session.clock)
        case .not(let why):
            tracker.frameArrived(TestPose.portrait, tracked: false, trouble: why, stampedAt: session.clock)
        }
        look()
    }

    private func look() { if shown.last != model.operating.state { shown.append(model.operating.state) } }

    /// Time passes with the app's and the link's ticks, a frame of this kind with each.
    private func pass(_ seconds: Double, _ frames: Frames = .tracked) {
        for _ in 0..<Int((seconds * 30).rounded()) {
            session.clock += 1.0 / 30
            frame(frames)
            let before = wire?.sent.count ?? 0
            model.controller.tick()
            model.link.tick()
            for message in Array((wire?.sent ?? []).dropFirst(before)) where message["type"] as? String == "test" {
                wire.server("test", seq: message["seq"] as! Int)
            }
            serverState()
            look()
        }
    }

    private var cues: Int { model.cueLog.count }

    func testACoveredCameraIsToldUntilTheTrackingIsBack() {
        bringUp()
        pass(0.4, .not(.tooLittleToSee))
        XCTAssertEqual(shown, [.ready])
        pass(0.2, .not(.tooLittleToSee))
        XCTAssertEqual(shown, [.ready, .notTracking(.tooLittleToSee)])
        let heard = cues
        model.keyEvent(.upper, down: true)
        look()
        XCTAssertFalse(model.session.state.armMoving)
        XCTAssertEqual(model.cueLog.dropFirst(heard).map(\.event), [.refused(.notTracking)])
        model.keyEvent(.upper, down: false)
        pass(5, .not(.tooLittleToSee))
        XCTAssertEqual(
            shown,
            [.ready, .notTracking(.tooLittleToSee), .refused(.notTracking), .notTracking(.tooLittleToSee)],
            "the refusal has its second, and Available does not come back")
        frame(.tracked)
        XCTAssertEqual(model.operating.state, .ready, "at once")
    }

    /// Refused within the grace, with another refusal after it: no "Available" until the tracking is back.
    func testARefusedPressEndsTheGraceWhateverIsRefusedNext() {
        bringUp()
        tracker.interrupted()
        tracker.interruptionEnded()
        frame(.tracked)
        XCTAssertEqual(model.operating.state, .ready)
        frame(.not(.starting))
        shown = []
        look()
        XCTAssertEqual(shown, [.ready], "a new gap has its grace")
        model.raise(.refused(.notTracking))
        pass(0.1, .not(.starting))
        model.raise(.refused(.deadInput))
        pass(1.5, .not(.starting))
        XCTAssertEqual(
            shown, [.ready, .refused(.notTracking), .refused(.deadInput), .notTracking(.starting)])
    }

    func testANewReasonGoesOnWithTheSameGap() {
        bringUp()
        tracker.setActive(false)
        tracker.setActive(true)
        pass(1.2, .not(.starting))
        pass(0.7, .not(.tooLittleToSee))
        XCTAssertEqual(shown, [.ready])
        pass(0.2, .not(.tooLittleToSee))
        XCTAssertEqual(shown, [.ready, .notTracking(.tooLittleToSee)])
        pass(0.1, .not(.movingTooFast))
        XCTAssertEqual(model.operating.state, .notTracking(.movingTooFast))
    }

    func testAnInterruptionOfAnyLengthNeverShowsAvailableBeforeTheTrackingIsBack() {
        for seconds in [0.3, 5] {
            bringUp()
            tracker.interrupted()
            look()
            pass(seconds, .none)
            tracker.interruptionEnded()
            look()
            pass(1, .not(.starting))
            XCTAssertEqual(shown, [.trackingLost, .notTracking(.starting)], "\(seconds) s")
            frame(.tracked)
            XCTAssertEqual(model.operating.state, .ready)
        }
    }

    func testARestartAfterAFailureNeverShowsAvailableBeforeTheTrackingIsBack() throws {
        bringUp()
        tracker.failed(ARError(.sensorFailed))
        look()
        XCTAssertEqual(model.operating.cameraFailure, .restarting)
        pass(1, .none)
        try XCTUnwrap(restart)()
        look()
        pass(0.3, .none)
        XCTAssertEqual(shown, [.trackingLost])
        pass(1, .not(.starting))
        XCTAssertEqual(shown, [.trackingLost, .notTracking(.starting)])
        XCTAssertNil(model.operating.cameraFailure)
        frame(.tracked)
        XCTAssertEqual(model.operating.state, .ready)
    }

    func testTheScreenSaysWhatToDoOnceNoRestartComes() {
        for (code, failure) in [
            (ARError.Code.unsupportedConfiguration, CameraFailure.gaveUp), (.cameraUnauthorized, .notAllowed),
        ] {
            bringUp()
            tracker.failed(ARError(code))
            pass(1, .none)
            XCTAssertEqual(model.operating.state, .trackingLost)
            XCTAssertEqual(model.operating.cameraFailure, failure)
            model.setPrecisionPanelOpen(true)
            XCTAssertEqual(model.operating.state, .ready, "the panel needs no camera")
            XCTAssertNil(model.operating.cameraFailure)
        }
    }

    func testTheNoticeSendsNothingAndPlaysNothing() {
        bringUp()
        let sent = wire.types, heard = cues
        pass(2, .not(.tooLittleToSee))
        XCTAssertEqual(model.operating.state, .notTracking(.tooLittleToSee))
        pass(1)
        XCTAssertEqual(model.operating.state, .ready)
        XCTAssertEqual(wire.types, sent)
        XCTAssertEqual(cues, heard)
    }

    func testButtonsModeAndTheFinePanelNeedNoPhonePosition() {
        bringUp(mode: .buttons)
        pass(3, .not(.tooLittleToSee))
        XCTAssertEqual(shown, [.ready])
        bringUp()
        pass(1, .not(.tooLittleToSee))
        XCTAssertEqual(model.operating.state, .notTracking(.tooLittleToSee))
        model.setPrecisionPanelOpen(true)
        XCTAssertEqual(model.operating.state, .ready)
        model.setPrecisionPanelOpen(false)
        pass(0.1, .not(.tooLittleToSee))
        XCTAssertEqual(model.operating.state, .notTracking(.tooLittleToSee))
    }

    func testPracticeTellsItToo() {
        bringUp(live: false)
        pass(1, .not(.movingTooFast))
        XCTAssertTrue(model.operating.practice)
        XCTAssertEqual(model.operating.state, .notTracking(.movingTooFast))
    }

    func testTheJawsStillCloseUnderTheNotice() {
        bringUp()
        pass(1, .not(.tooLittleToSee))
        model.keyEvent(.lower, down: true)
        XCTAssertEqual(model.session.state.gripperMoving, .closed)
        XCTAssertEqual(model.operating.state, .closing(gripped: false))
        pass(0.3, .not(.tooLittleToSee))
        model.keyEvent(.lower, down: false)
        pass(0.1, .not(.tooLittleToSee))
        XCTAssertEqual(model.operating.state, .notTracking(.tooLittleToSee))
    }
}
