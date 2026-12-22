import Foundation
import simd
import TeleopCore

/// The only place where the phone's inputs become commands: the volume keys, touches on the operating screen and
/// the phone's attitude go through the input rules (`InputArbiter`, schemes A and B), and the pad's buttons through
/// `ButtonArbiter`. Each command they return becomes a session action or a link call on the model, and each cue
/// becomes `raise(_:)`. In buttons mode the input rules still judge the bands (STOP, the reset hold, the gear).
///
/// Main queue only. Time is the uptime clock, which `UITouch.timestamp` and `ARFrame.timestamp` use too.
final class OperatingController {
    /// Every route the operating screen draws, where the operator drives the robot. Leaving them (Settings, Connect,
    /// the tutorial) ends every hold (I-11); moving between them keeps it.
    static let operatingRoutes: Set<Route> = RootView.operatingRoutes

    private unowned let model: AppModel
    let now: () -> TimeInterval
    private(set) var arbiter: InputArbiter
    private(set) var buttons: ButtonArbiter
    private(set) var mode: ControlMode
    private(set) var precisionPanelOpen = false
    private var precisionKeys: Set<InputKey> = []
    private var savedButtonSpeed: ButtonSpeed?
    /// When the fine panel's entry stopped a move nobody holds. The panel opens once that stop is heard, as a second
    /// press would; anything else started meanwhile drops the ask, and a stop not heard in `panelAskWaitS` gives up.
    private var panelAskedAt: TimeInterval?
    /// The fine panel's page: the move buttons, or the wrist buttons in the cross's place.
    private(set) var panelPage: PanelPage = .move
    /// The wrist button whose hold runs now.
    private(set) var wristRamp: WristButtonRamp?
    /// Wrist buttons with a finger on them, running a hold or dead until lifted.
    private(set) var wristDown: Set<WristButton> = []
    /// The running wrist button's hold has played its limit cue.
    private var wristLimitCued = false
    /// Pad buttons a finger slid off: their holds ended, but the finger is down until it lifts.
    private var slippedFingers: Set<ButtonID> = []
    static let panelAskWaitS = 1.5
    var panelAsked: Bool { panelAskedAt != nil }
    private var active = true
    private var hand: Hand
    /// When the reset countdown began, while it runs.
    private var countdownStartedAt: TimeInterval?
    /// The model's `stopEpoch` when the countdown's touch began.
    private var countdownStopEpoch: Int?
    /// The model's `stopEpoch` when each top band touch began: the countdown dates from the touch that started it,
    /// even when it starts in the same step as a stop.
    private var topBandTouchEpochs: [Int: Int] = [:]
    /// Touches on the gear the input rules were handed, until they lift.
    private var gearTouches: Set<Int> = []
    /// The engaged wrist hold's newest target, before the lead bound.
    private(set) var wristTarget = WristTarget.identity
    /// Buttons mode: touches that began in the control surface belong to the pad, not to the input rules.
    private var padTouches: Set<Int> = []
    /// Fingers that came down on the half for looking while the other half was for pressing (`restsOnLookingHalf`):
    /// they do nothing until they lift, and unlike `padTouches` they keep no wrist button and no panel from working.
    private var restingTouches: Set<Int> = []
    private var wasOnOperatingScreen: Bool
    private var wasStopped: Bool
    private var wasConnected: Bool
    private var wasBlocked: Bool
    /// The app's belief that the camera is stopped: set by ARKit's report that it stopped the camera or by a camera
    /// session that failed, cleared by ARKit's report that it gave the camera back or by a frame that shows the camera runs again (`cameraFrame(stampedAt:)`).
    private var cameraStopped = false
    /// The newest report that the camera stopped, on the uptime clock.
    private var markSetAt: TimeInterval?
    /// The tracker's newest run of the camera session, with the time read just before it.
    private var lastRunAt: TimeInterval?
    /// The camera session failed and the tracker has not run it since.
    private var failedSinceRun = false
    /// Which run of the phone's tracking the attitude samples come from, as the input rules are told: one more at each
    /// run and at each camera stop.
    private(set) var attitudeFrame = 0
    /// The newest run or camera stop. No attitude sample stamped at or before it reaches the rules: it was captured in
    /// the run before, or before the camera stopped, even if it is handed over after.
    private var attitudeFrameSince: TimeInterval = -.infinity
    private var queue: [Step] = []
    private var running = false
    private var timer: Timer?
    /// The spoken move that runs now (`spoken(_:)`): from the door's acceptance until its stop has gone out or the
    /// session dropped it. Nobody holds it.
    private(set) var spokenMove: SpokenMoveRun?
    /// The spoken jaw hold that runs now, likewise.
    private(set) var spokenJaw: SpokenJawRun?
    /// The direction "a little more" repeats: the last accepted spoken move's, until something forgets it.
    private(set) var rememberedDirection: VoiceDirection?
    /// The reason the server gave for ending the running spoken move, until the move's ending is settled.
    private var serverEndReason: String?
    /// The lift this controller owes after the server stopped a spoken move for a contact or a joint limit, until it
    /// starts or is given up.
    private var pendingLift: PendingLift?
    private struct PendingLift {
        /// The server's reason for stopping the move.
        let trigger: String
        let sinceMs: Int
        /// What last kept the lift from starting, for the record when it is given up.
        var blockedBy: String?
    }
    /// How far the lift goes: the fewest centimetres a spoken distance can name, and never more than the arm profile
    /// allows a spoken move.
    static func liftM(voice: VoiceProfile) -> Double {
        min(Double(VoiceCommand.fewestCentimetres) / 100, voice.maxStepM)
    }
    /// How long after the server's stop the lift may wait for the door's conditions before it is given up, ms.
    static let liftWaitMs = 2_000
    /// What the record writes as the command of the lift.
    static let liftCommand = "lift_after_refusal"
    /// The door is carrying a spoken start: the session's change it causes is that start's, not an ending.
    private var spokenStarting = false
    /// A spoken hold's stop is being sent: the session's change it causes is that ending's.
    private var spokenStopping = false
    /// Voice fine control's press ended a spoken hold as its touch went down: the rest of that press does nothing.
    private var voicePressEndedHold = false
    /// What the newest lift of voice fine control's press decided, until the app model takes it.
    private var voiceLift: VoiceLift?

    private enum Step {
        case events([InputEvent], TimeInterval)
        case press(ButtonID)
        case release(ButtonID)
        case speed(ButtonSpeed)
        /// `byOperator`: the panel's own button; false when an ending closes it.
        case precision(Bool, byOperator: Bool)
        case page(PanelPage)
        case wristPress(WristButton)
        case wristRelease(WristButton)
        case wristSlip(WristButton)
        case slip(ButtonID)
        case axis(TranslationAxis?)
        /// The pad's running hold ends with its stop, and its button stays dead until lifted (I-11).
        case endButtonHold
        /// The pad's running hold ends with its stop, and every button on it counts as lifted: the pad was laid out
        /// anew under the finger.
        case releasePad
        /// The input rules forget every touch down now, after the steps queued before it have ended their holds, and a
        /// finger on a wrist button, or one that slid off a pad button, counts as lifted with them.
        case forgetTouches
        /// A spoken command handed to the door.
        case spoken(VoiceCommand)
        /// The running spoken hold ends for this reason, its stop sent first.
        case endSpokenHold(SpokenEnding)
        /// The attitude frame moves, and the input rules see it in a call of their own, after every step queued before
        /// it: a camera stop's end of every hold included.
        case newAttitudeFrame
        /// Voice fine control's press: the touch went down on it, or ended inside it.
        case voiceDown
        case voiceLift
    }

    /// What a lift of voice fine control's press asks the app model to do, once the queue has drained.
    enum VoiceLift: Equatable {
        /// The press began on a spoken hold it ended, or a spoken hold is live: nothing.
        case nothing
        /// A listen is in progress: it is cancelled.
        case cancel
        /// Something is held (`holdsAnything`): let go first.
        case held
        /// The listen gate does not hold.
        case notNow
        /// A listen starts, once the control, the held test and the gate are asked again.
        case start
    }

    init(
        model: AppModel, mode: ControlMode, hand: Hand, constants: InputConstants, assist: Assist,
        now: @escaping () -> TimeInterval
    ) {
        self.model = model
        self.mode = mode
        self.hand = hand
        self.now = now
        buttons = ButtonArbiter(frames: model.profile.frames, motion: model.profile.motion)
        arbiter = InputArbiter(
            scheme: Self.scheme(mode) ?? .screenTurns, hand: hand,
            layout: SurfaceLayout(width: 402, height: 874, safeTop: 62, safeBottom: 34, constants: constants),
            constants: constants, assist: assist
        )
        wasOnOperatingScreen = Self.operatingRoutes.contains(model.session.route)
        wasStopped = model.session.state.emergencyStop
        wasConnected = model.session.state.connected
        wasBlocked = model.session.state.commandsBlocked
    }

    deinit { timer?.invalidate() }

    /// Starts the 30 Hz tick that lets the input rules' timers run out and the button ramps advance.
    func startTicking() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Raw inputs

    func key(_ key: InputKey, down: Bool) {
        guard mode != .buttons else { return }
        if down { dropAskedPanel() }
        // The finger comes first: a key going down ends a spoken hold and does nothing else until it lifts.
        if down, spokenHoldLive {
            precisionKeys.insert(key)
            enqueue(.endSpokenHold(.input))
            return
        }
        if down, precisionPanelOpen || precisionKeys.contains(key) || !buttons.down.isEmpty {
            precisionKeys.insert(key)
            return
        }
        if !down { precisionKeys.remove(key) }
        feed([down ? .keyDown(key) : .keyUp(key)], at: now())
    }

    func touch(_ sample: TouchSample, at time: TimeInterval) {
        // Any new touch, the gear and the bands included, is the operator doing something else.
        if sample.phase == .began { dropAskedPanel() }
        let rests = sample.phase == .began && restsOnLookingHalf(sample)
        if rests { restingTouches.insert(sample.id) }
        // The finger comes first: a touch on the control surface, the gear or the top band ends a spoken hold and is
        // dead until it lifts. The STOP band is not one of them: STOP does what it always does.
        if sample.phase == .began, spokenHoldLive,
            [.controlSurface, .gear, .topBand].contains(arbiter.layout.zone(x: sample.x, y: sample.y))
        {
            if !rests { padTouches.insert(sample.id) }
            enqueue(.endSpokenHold(.input))
        }
        if restingTouches.contains(sample.id) {
            if sample.phase == .ended || sample.phase == .cancelled { restingTouches.remove(sample.id) }
            return
        }
        if mode == .buttons || precisionPanelOpen || !buttons.down.isEmpty {
            if sample.phase == .began, arbiter.layout.zone(x: sample.x, y: sample.y) == .controlSurface {
                padTouches.insert(sample.id)
            }
        }
        // The input rules do not see the pad's holds: a gear touch that begins during one is dead until it lifts, so
        // it cannot open Settings once the hold is over.
        if sample.phase == .began, buttons.engaged != nil || wristRamp != nil,
            arbiter.layout.zone(x: sample.x, y: sample.y) == .gear
        {
            padTouches.insert(sample.id)
            model.raise(.refused(.letGoFirst))
        }
        if padTouches.contains(sample.id) {
            if sample.phase == .ended || sample.phase == .cancelled { padTouches.remove(sample.id) }
            return
        }
        if sample.phase == .began, arbiter.layout.zone(x: sample.x, y: sample.y) == .topBand {
            topBandTouchEpochs[sample.id] = model.stopEpoch
        }
        if sample.phase == .began, arbiter.layout.zone(x: sample.x, y: sample.y) == .gear {
            gearTouches.insert(sample.id)
        }
        feed([.touch(sample)], at: time)
        if sample.phase == .ended || sample.phase == .cancelled {
            topBandTouchEpochs[sample.id] = nil
            gearTouches.remove(sample.id)
        }
    }

    /// Who has a touch that is down now, for the phone's record: `judged` or `ignored` by the input rules, kept from
    /// them (`pad`, `resting`), or `forgotten` when everything down was let go meanwhile. Asked before its lift.
    enum TouchFate: String { case judged, ignored, pad, resting, forgotten }

    func touchFate(_ id: Int) -> TouchFate {
        if restingTouches.contains(id) { return .resting }
        if padTouches.contains(id) { return .pad }
        switch arbiter.fate(ofTouch: id) {
        case .judged?: return .judged
        case .ignored?: return .ignored
        case nil: return .forgotten
        }
    }

    /// On a screen in two halves (`OperatingPanes`), the pad or the fine panel is in one half and the guide in the
    /// other, where the hand that only holds the phone rests its thumb. That thumb must not count as a finger busy on
    /// the control surface, or it would keep the wrist buttons dead. The strip along the fold, which has no button,
    /// counts with the half for looking.
    private func restsOnLookingHalf(_ sample: TouchSample) -> Bool {
        guard mode == .buttons || precisionPanelOpen,
            let panes = OperatingPanes(layout: arbiter.layout, nearSideIsRight: hand == .right)
        else { return false }
        return !panes.controls.contains(x: sample.x, y: sample.y)
            && arbiter.layout.zone(x: sample.x, y: sample.y) == .controlSurface
    }

    func attitude(_ attitude: simd_quatd, at time: TimeInterval) {
        guard mode != .buttons, !precisionPanelOpen, time > attitudeFrameSince else { return }
        feed([.attitude(attitude)], at: time)
    }

    func buttonDown(_ button: ButtonID) { enqueue(.press(button)) }
    func buttonUp(_ button: ButtonID) { enqueue(.release(button)) }
    func selectSpeed(_ speed: ButtonSpeed) { enqueue(.speed(speed)) }
    func setPrecisionPanelOpen(_ open: Bool) { enqueue(.precision(open, byOperator: true)) }
    /// A spoken command (docs/ARCHITECTURE.md, "The spoken door"), queued like the other inputs. It returns nothing:
    /// what happened is one typed event (`SpokenEvent`: accepted, refused or, when the hold ends, ended) handed to the
    /// model, synchronously on the main queue, which records it and tells voice fine control.
    func spoken(_ command: VoiceCommand) { enqueue(.spoken(command)) }
    func setPanelPage(_ page: PanelPage) { enqueue(.page(page)) }
    func wristButtonDown(_ button: WristButton) { enqueue(.wristPress(button)) }
    func wristButtonUp(_ button: WristButton) { enqueue(.wristRelease(button)) }
    func wristButtonSlipped(_ button: WristButton) { enqueue(.wristSlip(button)) }
    func buttonSlipped(_ button: ButtonID) { enqueue(.slip(button)) }
    func selectTranslationAxis(_ axis: TranslationAxis?) { enqueue(.axis(axis)) }

    /// Voice fine control's press: the touch went down on its control. During a spoken hold it ends the hold at once,
    /// as a touch on the control surface does, and the rest of the press does nothing.
    func voiceControlDown() { enqueue(.voiceDown) }

    /// Voice fine control's press: the touch ended inside its control. The step decides; `then` gets the decision
    /// once the queue has drained, so nothing of the listener runs inside a step.
    func voiceControlLift(_ then: @escaping (VoiceLift) -> Void) {
        let insideAStep = running
        enqueue(.voiceLift)
        guard insideAStep else { return takeVoiceLift().map(then) ?? () }
        // Asked from inside a step, the lift's own step runs later in the same drain: act on the next turn.
        DispatchQueue.main.async { [weak self] in self?.takeVoiceLift().map(then) }
    }

    private func takeVoiceLift() -> VoiceLift? {
        defer { voiceLift = nil }
        return voiceLift
    }

    /// A step of the queue is running: voice fine control checks that none runs when it hands a command over, and tests
    /// ask it to show that a listen starts outside one.
    var runningAStep: Bool { running }

    func tick() {
        model.measurementTick()
        tickWristButton()
        tickSpokenHolds()
        tickPendingLift()
        feed([.tick], at: now())
    }

    // MARK: What the rest of the app reports

    func layoutChanged(_ layout: SurfaceLayout) {
        arbiter.layout = layout
    }

    func modeChanged(_ mode: ControlMode, hand: Hand) {
        model.disableVoiceAxis(reason: "mode_changed")
        rememberedDirection = nil
        giveUpPendingLift(why: "mode_changed")
        closePanel()
        self.mode = mode
        self.hand = hand
        releaseAllButtons()
        padTouches = []
        restingTouches = []
        feed([.modeChanged(Self.scheme(mode) ?? arbiter.scheme, hand)], at: now())
    }

    /// The screen changed size (a fold or an unfold): every move ends with its stop, held or not, as on leaving the
    /// app, and every button on the pad counts as lifted, since the pad under the finger was laid out anew. Every touch
    /// down now is forgotten, a finger on a wrist button or one that slid off a pad button included: the platform may
    /// never end a touch on a screen that went dark, and one it does end later is unknown by then and ignored.
    func surfaceResized() {
        model.sessionRecord.note("surface resized: every move ends")
        model.disableVoiceAxis(reason: "surface_resized")
        // A listen in progress ends, as a spoken hold does (`SpokenEnding.surfaceResized`).
        model.cancelVoiceListen(reason: .surfaceResized)
        giveUpPendingLift(why: "surface_resized")
        enqueue(.releasePad)
        enqueue(.endSpokenHold(.surfaceResized))
        feed([.holdsEnded(.unnamed)], at: now())
        enqueue(.forgetTouches)
        padTouches = []
        restingTouches = []
        gearTouches = []
        topBandTouchEpochs = [:]
    }

    /// The aids' configuration changed in Settings. Ends every hold, as a mode change does.
    func assistChanged(_ assist: Assist) {
        feed([.assistChanged(assist)], at: now())
    }

    /// The app left or returned to the active state (I-11): every hold ends on leaving, and every input held across
    /// it stays dead until released.
    func activeChanged(_ active: Bool) {
        self.active = active
        if !active {
            model.disableVoiceAxis(reason: "background")
            giveUpPendingLift(why: "app_inactive")
            closePanel()
            enqueue(.endButtonHold)
            enqueue(.endSpokenHold(.appInactive))
        }
        feed([active ? .becameActive : .holdsEnded(.appLeft)], at: now())
    }

    /// ARKit stopped the camera (true) or reported that it gave it back (false). A stop ends every hold, inputs held
    /// across it stay dead, and once the holds have ended the attitude samples start a new frame. Each report of a stop
    /// dates the mark anew, also while it is set, so a frame stamped before the newest one never clears it.
    func cameraInterrupted(_ interrupted: Bool) {
        guard interrupted else {
            guard cameraStopped else { return }
            cameraStopped = false
            model.sessionRecord.note("camera mark cleared by the end report")
            feed([.becameActive], at: now())
            return
        }
        cameraStops(endingHoldsAgain: false)
    }

    /// Sets the mark and ends every hold. While the mark is already set the holds are ended once more only when
    /// `endingHoldsAgain`: the jaws need no camera, so a jaw hold can have begun since.
    private func cameraStops(endingHoldsAgain: Bool) {
        model.disableVoiceAxis(reason: "camera_interrupted")
        giveUpPendingLift(why: "camera_stopped")
        // A listen in progress ends, as a spoken hold does (`SpokenEnding.cameraStopped`).
        model.cancelVoiceListen(reason: .cameraStopped)
        markSetAt = now()
        let newlyStopped = !cameraStopped
        if newlyStopped {
            cameraStopped = true
            model.sessionRecord.note("camera mark set")
        }
        if newlyStopped || endingHoldsAgain {
            enqueue(.endButtonHold)
            enqueue(.endSpokenHold(.cameraStopped))
            feed([.holdsEnded(.cameraStopped)], at: now())
        }
        startAttitudeFrame(since: now())
    }

    /// The camera session failed and stopped: every hold ends as at an interruption. ARKit reports no end of a failure,
    /// so the tracker's next run stands in for it (`trackerRan(at:)`). No run may follow, and a key let go now may never
    /// say so: a failure while the mark is still set ends the holds begun since too.
    func cameraFailed() {
        failedSinceRun = true
        cameraStops(endingHoldsAgain: true)
    }

    /// The tracker ran the camera session; `time` was read just before the run. The run has a world frame of its own,
    /// so the attitude samples start a new frame.
    func trackerRan(at time: TimeInterval) {
        lastRunAt = time
        if failedSinceRun {
            failedSinceRun = false
            // A key let go while the camera was stopped may never have said so: every input held until now is stale.
            feed([.becameActive], at: now())
        }
        startAttitudeFrame(since: time)
    }

    /// A camera frame arrived, stamped `stamp`, whether or not tracking was normal for it. When the tracker ran the
    /// session after the newest report of a stop, the first frame stamped after that run shows the camera runs, and
    /// the mark clears: ARKit may send no report that the camera is back when the session was paused during the stop,
    /// as leaving the operating screen does. The input rules are told nothing: every input since the run began after
    /// it, and every input from before it ended when the operating screen or the app was left.
    func cameraFrame(stampedAt stamp: TimeInterval) {
        guard cameraStopped, let run = lastRunAt, let stop = markSetAt, run > stop, stamp > run else { return }
        cameraStopped = false
        model.sessionRecord.noteLater { "camera mark cleared by a frame after the app's run stamp=\(stamp)" }
        model.inputsChanged()
    }

    var isCameraStopped: Bool { cameraStopped }

    /// The server reset the scene, started a new episode or a new run.
    func sceneReset() {
        model.disableVoiceAxis(reason: "scene_reset")
        // A listen in progress ends, as a spoken hold does (`SpokenEnding.sceneReset`).
        model.cancelVoiceListen(reason: .sceneReset)
        rememberedDirection = nil
        giveUpPendingLift(why: "scene_reset")
        closePanel()
        enqueue(.endSpokenHold(.sceneReset))
        feed([.sceneReset], at: now())
    }

    /// The wrist hold's `orient_start` went on the wire.
    func wristStartSent() {
        if wristRamp != nil {
            wristRamp?.started(at: now())
            return
        }
        feed([.wristStartSent], at: now())
    }

    /// The session changed. A hold the server, the link, STOP or a screen ended is ended in the rules too, with the
    /// reason as far as it is known, and leaving the operating screen ends every hold. `told`: what the model knows of
    /// this change that the session does not show, such as a start it carried that the session or the link refused.
    func sessionChanged(told: Interruption? = nil) {
        let onScreen = Self.operatingRoutes.contains(model.session.route)
        let left = wasOnOperatingScreen && !onScreen
        wasOnOperatingScreen = onScreen
        // A stop the server reports (another client's STOP, a safety stop) ends a reset counting down as the STOP
        // band does: in the stop state that reset would release the stop it never saw. Every held input stays dead.
        let stopped = model.session.state.emergencyStop
        let newlyStopped = stopped && !wasStopped
        wasStopped = stopped
        let connected = model.session.state.connected
        let lostLink = wasConnected && !connected
        wasConnected = connected
        let blocked = model.session.state.commandsBlocked
        let newlyBlocked = blocked && !wasBlocked
        wasBlocked = blocked
        if left || newlyStopped || lostLink || newlyBlocked {
            model.disableVoiceAxis(reason: "session_interrupted")
            closePanel()
        }
        settleSpokenHolds(left: left, stopped: newlyStopped, lostLink: lostLink, blocked: newlyBlocked)
        if let held = buttons.engaged {
            if !Self.holds(held, model.session.state) {
                buttons.holdEnded()
            } else if left {
                enqueue(.endButtonHold)
            }
        }
        let holdGone = arbiter.engagedHold.map { !Self.holds($0, model.session.state) } ?? false
        guard left || newlyStopped || holdGone else { return }
        // The stop's ALARM and the lost link's sound and words have played. Otherwise the reason is never assumed to
        // have been told: one nobody names is heard as unnamed.
        let reason: Interruption =
            newlyStopped || lostLink ? .announced : told ?? (newlyBlocked ? .slowLink : left ? .leftScreen : .unnamed)
        feed([.holdsEnded(reason)], at: now())
    }

    // MARK: Reading the state

    /// Something is engaged: a hold of either set of rules, or the reset countdown.
    var isEngaged: Bool {
        arbiter.engagedHold != nil || countdownStartedAt != nil || buttons.engaged != nil || wristRamp != nil
            || spokenHoldLive
    }

    var engagedHold: HoldKind? {
        if let kind = arbiter.engagedHold { return kind }
        if wristRamp != nil { return .wrist }
        if spokenMove != nil { return .translation }
        if let jaw = spokenJaw { return .gripper(jaw.target) }
        switch buttons.engaged {
        case .open?: return .gripper(.open)
        case .close?: return .gripper(.closed)
        case nil: return nil
        default: return .translation
        }
    }

    /// The move nobody holds, for the screen's words; nil otherwise.
    var loose: Engagement? { arbiter.engagement.flatMap { $0.isLoose ? $0 : nil } }

    /// The move to a point's offset since it started, metres in the link's frame, for the link to stream; nil when
    /// none runs. The rules judge it on their own clock.
    func goOffset() -> SIMD3<Double>? { arbiter.goOffset(at: now()) }

    /// Where the move to a point is headed, robot base frame, pinch point, for the guide; nil when none runs.
    var goTarget: SIMD3<Double>? {
        if case .going(let target, _)? = arbiter.engagement { return target }
        return nil
    }

    /// 0…1 while the top band is held toward a reset.
    var resetCountdown: Double? {
        countdownStartedAt.map { min(max((now() - $0) / arbiter.constants.resetHoldS, 0), 1) }
    }

    /// The running button hold's target, metres in the link's frame, for the link to stream.
    func buttonTarget() -> SIMD3<Double>? {
        guard case .updateTranslation(let offset)? = buttons.tick(atMs: milliseconds(now())).first else { return nil }
        return offset
    }

    // MARK: Carrying out

    private func feed(_ events: [InputEvent], at time: TimeInterval) {
        enqueue(.events(events, time))
    }

    /// A run or a camera stop at `time`: from now on no sample stamped at or before it reaches the rules, and the
    /// count they are told moves in a step of its own, after the steps already queued.
    private func startAttitudeFrame(since time: TimeInterval) {
        attitudeFrameSince = time
        enqueue(.newAttitudeFrame)
    }

    /// Steps run one at a time: a command can make the model report back (a start that went out, a session
    /// change), and that report waits for the step that caused it to finish.
    private func enqueue(_ step: Step) {
        queue.append(step)
        guard !running else { return }
        running = true
        defer { running = false }
        while !queue.isEmpty {
            let next = queue.removeFirst()
            switch next {
            case .events(let events, let time):
                handle(events, at: time)
            case .newAttitudeFrame:
                attitudeFrame += 1
                handle([], at: now())
            case .press(let button):
                press(button)
            case .release(let button):
                slippedFingers.remove(button)
                for command in buttons.release(button) { carry(command) }
                restoreButtonSpeed()
            case .speed(let speed):
                guard !precisionPanelOpen else { continue }
                for command in buttons.selectSpeed(speed) { carry(command) }
            case .precision(let open, let byOperator):
                changePrecisionPanel(open, byOperator: byOperator)
            case .page(let page):
                changePage(page)
            case .wristPress(let button):
                pressWrist(button)
            case .wristRelease(let button):
                releaseWrist(button)
            case .wristSlip(let button):
                // The hold ends as a lift ends it; the finger stays down, so the page cannot change under it.
                if wristRamp?.button == button { endWristButtonHold() }
            case .slip(let button):
                slippedFingers.insert(button)
                for command in buttons.release(button) { carry(command) }
                restoreButtonSpeed()
            case .axis(let axis):
                let commands = arbiter.selectTranslationAxis(axis, at: now(), facts: model.inputFacts())
                var starts = ArraySlice<ArmSource>()
                for command in commands { carry(command, starts: &starts) }
            case .endButtonHold:
                endButtonHold()
            case .releasePad:
                endButtonHold()
                releaseAllButtons()
            case .forgetTouches:
                arbiter.forgetTouches()
                wristDown = []
                slippedFingers = []
            case .spoken(let command):
                handleSpoken(command)
            case .endSpokenHold(let ending):
                endSpokenHolds(ending)
            case .voiceDown:
                voicePressEndedHold = spokenHoldLive
                if spokenHoldLive { endSpokenHolds(.input) }
            case .voiceLift:
                if model.voiceSessionOn {
                    // With a session on, any lift ends it: also one whose touch going down ended a spoken hold.
                    voicePressEndedHold = false
                    voiceLift = .cancel
                } else if voicePressEndedHold || spokenHoldLive {
                    voicePressEndedHold = false
                    voiceLift = .nothing
                } else {
                    voiceLift = model.judgeVoiceLift(holding: holdsAnything)
                }
            }
            settleAskedPanel()
            model.inputsChanged()
        }
    }

    private func handle(_ events: [InputEvent], at time: TimeInterval) {
        var commands = arbiter.handle(events, at: time, facts: model.inputFacts())
        // A countdown that ran out between ticks fires in the same step as a STOP pressed just after: the reset would
        // go out ahead of the STOP and could clear it, so the STOP wins.
        if commands.contains(.emergencyStop) { commands.removeAll { $0 == .fireReset } }
        // What each start of this call was, in order, as the rules recorded it. Steps run one at a time, so no other
        // call to the rules can change the record while this one is carried.
        var starts = arbiter.startsThisCall[...]
        for command in commands { carry(command, starts: &starts) }
    }

    private func changePrecisionPanel(_ open: Bool, byOperator: Bool) {
        // The finger comes first: the panel's button ends a spoken hold, and that press does nothing else.
        if byOperator, open != precisionPanelOpen, spokenHoldLive { return endSpokenHolds(.input) }
        if !open { dropAskedPanel() }
        guard open != precisionPanelOpen, panelAskedAt == nil else { return }
        if open {
            model.disableVoiceAxis(reason: "fine_panel")
            if loose != nil, panelMayOpen(beforeTheArmStops: true), model.inputFacts().refusal == nil {
                handle([.controlPressed], at: now())
                panelAskedAt = now()
                model.sessionRecord.note("precision panel asked: the move nobody holds stopped")
                settleAskedPanel()
                return
            }
            guard panelMayOpen(beforeTheArmStops: false) else {
                model.raise(.refused(.letGoFirst))
                return
            }
            if let refusal = model.inputFacts().refusal {
                model.raise(.refused(Self.refusal(refusal)))
                return
            }
            openPanel()
        } else {
            endButtonHold()
            precisionPanelOpen = false
            panelPage = .move
            restoreButtonSpeed()
            model.sessionRecord.note("precision panel closed")
        }
    }

    /// Whether the panel may open now. `beforeTheArmStops`: the press is about to stop a move nobody holds, so that
    /// move, the arm's motion and the link's word on its stop are not judged yet.
    private func panelMayOpen(beforeTheArmStops: Bool) -> Bool {
        let state = model.session.state
        guard mode != .buttons, active, Self.operatingRoutes.contains(model.session.route),
            countdownStartedAt == nil, buttons.engaged == nil, !arbiter.isHoldingAnInput, buttons.down.isEmpty,
            precisionKeys.isEmpty, padTouches.isEmpty, topBandTouchEpochs.isEmpty,
            state.gripperMoving == nil, !state.wristMoving
        else { return false }
        if beforeTheArmStops { return true }
        return arbiter.engagedHold == nil && !state.armMoving
            && (!state.liveLink || model.link.armHeardAfterLastStop)
    }

    private func openPanel() {
        savedButtonSpeed = buttons.speed
        _ = buttons.selectSpeed(.fine)
        precisionPanelOpen = true
        model.sessionRecord.note("precision panel opened")
    }

    /// The asked panel opens once the stop is heard. Anything the operator or the session starts meanwhile, or a
    /// refusal, drops the ask in silence: that event is heard on its own. A stop not heard in time plays NO.
    private func settleAskedPanel() {
        guard let askedAt = panelAskedAt else { return }
        if arbiter.engagement != nil || !panelMayOpen(beforeTheArmStops: true) || model.inputFacts().refusal != nil {
            return dropAskedPanel()
        }
        if now() - askedAt >= Self.panelAskWaitS {
            panelAskedAt = nil
            model.sessionRecord.note("precision panel ask timed out")
            model.raise(.refused(.deadInput))
        } else if panelMayOpen(beforeTheArmStops: false) {
            panelAskedAt = nil
            openPanel()
        }
    }

    private func dropAskedPanel() {
        guard panelAskedAt != nil else { return }
        panelAskedAt = nil
        model.sessionRecord.note("precision panel ask dropped")
    }

    private func restoreButtonSpeed() {
        guard !precisionPanelOpen, buttons.down.isEmpty, let speed = savedButtonSpeed else { return }
        _ = buttons.selectSpeed(speed)
        savedButtonSpeed = nil
    }

    private func press(_ button: ButtonID) {
        let facts = model.inputFacts()
        let commands = buttons.press(button, atMs: milliseconds(now()), gripping: facts.gripping)
        // The finger comes first: the press ends a spoken hold, and its button stays dead until it is released.
        if spokenHoldLive {
            buttons.holdEnded()
            return endSpokenHolds(.input)
        }
        let starts = commands.contains {
            if case .startTranslation = $0 { true } else if case .startGripper = $0 { true } else { false }
        }
        if starts,
            !active || !Self.operatingRoutes.contains(model.session.route)
                || (mode != .buttons && !precisionPanelOpen) || arbiter.isHoldingAnInput
                || arbiter.engagedHold != nil || countdownStartedAt != nil || !wristDown.isEmpty
                || model.session.state.armMoving || model.session.state.gripperMoving != nil
                || model.session.state.wristMoving
                || (precisionPanelOpen && model.session.state.liveLink && !model.link.armHeardAfterLastStop)
        {
            buttons.holdEnded()
            model.raise(.refused(.deadInput))
            return
        }
        if starts, let refusal = facts.refusal {
            // The button stays dead until it is released, as a refused key does.
            buttons.holdEnded()
            model.raise(.refused(Self.refusal(refusal)))
            return
        }
        for command in commands { carry(command) }
    }

    private func carry(_ command: InputCommand, starts: inout ArraySlice<ArmSource>) {
        switch command {
        // The rules recorded what each start was. The engagement after the call cannot say: a STOP later in the same
        // call has already ended a move to a point, and its start would go out as a phone hold.
        case .startTranslation:
            if starts.popFirst() == .going { model.startArmHold(.going) } else { model.send(.holdArmStart) }
        case .stopTranslation: model.send(.holdArmEnd)
        case .startGripper(let target): model.send(.gripperStart(target))
        case .stopGripper: model.send(.gripperEnd)
        case .startWrist:
            wristTarget = .identity
            model.send(.wristStart)
        case .wristUpdate(let target):
            wristTarget = target
            model.link.setWristTarget(target)
        case .stopWrist:
            wristTarget = .identity
            model.send(.wristEnd)
        case .emergencyStop: model.send(.stop)
        case .resetCountdownStarted:
            countdownStartedAt = now()
            countdownStopEpoch = arbiter.countdownTouchID.flatMap { topBandTouchEpochs[$0] } ?? model.stopEpoch
        case .resetCountdownCancelled:
            countdownStartedAt = nil
            countdownStopEpoch = nil
        case .fireReset:
            countdownStartedAt = nil
            let epoch = countdownStopEpoch
            countdownStopEpoch = nil
            model.runReset(stopEpochAtStart: epoch)
        case .openSettings:
            // The input rules do not see the pad's holds: a gear tap during one is dead (§2.2).
            if buttons.engaged != nil || wristRamp != nil {
                model.raise(.refused(.letGoFirst))
            } else {
                model.send(.openSettings)
            }
        // The latch is told only while the session runs the arm hold: a start refused in the same step has played its
        // refusal, and nothing moved.
        case .cue(.drive(.latched)): _ = model.armHoldBecameLoose()
        case .cue(let cue): cueRaised(cue)
        }
    }

    private func carry(_ command: ButtonCommand) {
        switch command {
        case .startTranslation: model.startButtonTranslation()
        case .updateTranslation: break
        case .stopTranslation: model.send(.holdArmEnd)
        case .startGripper(let target): model.send(.gripperStart(target))
        case .stopGripper: model.send(.gripperEnd)
        case .speedChanged: break
        case .cue(.deadInput): model.raise(.refused(.deadInput))
        case .cue(.alreadyGripping): model.raise(.limit(.alreadyGripping))
        case .cue(.speedRefused): model.raise(.refused(.letGoFirst))
        }
    }

    private func cueRaised(_ cue: InputCue) {
        switch cue {
        case .dead: model.raise(.refused(.deadInput))
        // STOP with no connection up: the session's own stop path says "No link. Not stopped." for every STOP.
        case .refused(.notStopped): break
        case .refused(let refusal): model.raise(.refused(Self.refusal(refusal)))
        case .limit: model.raise(.limit(.wrist))
        case .alreadyGripping: model.raise(.limit(.alreadyGripping))
        case .drive(let drive): model.raise(.drive(drive))
        }
    }

    /// Stops the pad's running hold as a lift would. Its button stays down and dead until it is lifted.
    private func endButtonHold() {
        endWristButtonHold()
        guard let held = buttons.engaged else { return }
        buttons.holdEnded()
        carry(held.direction == nil ? ButtonCommand.stopGripper : .stopTranslation)
    }

    // MARK: Spoken commands

    /// A spoken move or jaw hold runs.
    var spokenHoldLive: Bool { spokenMove != nil || spokenJaw != nil }

    /// An ending closes the panel: not the operator's press, so a spoken hold ends for that ending's own reason.
    private func closePanel() { enqueue(.precision(false, byOperator: false)) }

    /// The operating screen went away: its panel closes, which no finger pressed, and every finger it last saw is
    /// forgotten. Its touch surface goes with it, so their ends may never come, and one kept would hold the door and the
    /// panel shut. Leaving the operating routes has ended every hold by now (`sessionChanged`).
    func screenLeft() {
        closePanel()
        enqueue(.forgetTouches)
        padTouches = []
        restingTouches = []
        gearTouches = []
        topBandTouchEpochs = [:]
    }

    /// Something is engaged or held, as the door judges it: a hold of either set of rules, a key, a pad or wrist button,
    /// a finger resting on the top band or the gear, a pending ask to open the panel, any arm, jaw or wrist motion.
    /// Voice fine control's press asks the same.
    var holdsAnything: Bool {
        let state = model.session.state
        return isEngaged || arbiter.engagement != nil || arbiter.isHoldingAnInput || !buttons.down.isEmpty
            || !wristDown.isEmpty || !slippedFingers.isEmpty || !precisionKeys.isEmpty || !padTouches.isEmpty
            || !restingTouches.isEmpty || !topBandTouchEpochs.isEmpty || !gearTouches.isEmpty || panelAskedAt != nil
            || state.armMoving || state.gripperMoving != nil || state.wristMoving
    }

    /// The door. Each check refuses in this order, the first that fails wins: the arm takes spoken commands, the app
    /// is in a phone mode, active, on an operating route and with the camera running (the volume keys that end a
    /// spoken hold reach the app only while it runs); nothing is engaged or held (`holdsAnything`); the input rules'
    /// refusal of a start, and the hidden axis control's launch argument; the phrase resolved on this arm (and a close
    /// while gripping); a move near the target; the last stop answered. The link's own refusals of the start come back
    /// as they do for a pad hold.
    private func handleSpoken(_ command: VoiceCommand) {
        guard let voice = model.profile.voice else { return refuseSpoken(command, .notAvailable) }
        if let refusal = doorRefusal() { return refuseSpoken(command, refusal) }
        let resolution = command.resolved(voice: voice, remembered: rememberedDirection)
        switch resolution {
        case .refused(let why):
            return refuseSpoken(command, .voice(why))
        // The jaws' real grip, not the pad's view of it: an arm whose second close does not loosen the grip lets a
        // pressed close through (`recloseLoosensGrip`), but a spoken close never squeezes on a grip.
        case .gripper(.close) where model.gripping:
            return refuseSpoken(command, .alreadyGripping)
        case .move where !model.spokenMoveNearTarget(voice):
            return refuseSpoken(command, .tooFarFromTarget)
        default:
            break
        }
        if lastStopUnanswered { return refuseSpoken(command, .wait) }
        switch resolution {
        case .move(let direction, let metres):
            startSpokenMove(command, direction, metres: metres, voice: voice)
        case .gripper(let jaws):
            startSpokenJaw(command, jaws, voice: voice)
        case .refused:
            break
        }
    }

    /// The checks of the door that do not depend on the phrase, in the door's order: a phone mode, active, on an
    /// operating route with the camera running, nothing engaged or held, the input rules' refusal of a start, and the
    /// other listen's hold on the microphone. The lift after a refused move waits on the same ones.
    private func doorRefusal() -> SpokenRefusal? {
        guard mode != .buttons else { return .notInThisMode }
        guard active, Self.operatingRoutes.contains(model.session.route), !cameraStopped else { return .notOperating }
        // The lift is the app's hold, not the operator's: nothing is in their hand, so a command that reaches the door
        // while it runs is told to wait, never to let go.
        guard !holdsAnything else { return liftRuns ? .wait : .engaged }
        if let refusal = model.inputFacts().refusal { return .input(refusal) }
        // The two listens share one microphone and one idle rule: with the hidden axis control's argument the door
        // refuses whether or not an axis is chosen.
        if model.voiceEntryShown { return .input(.wait) }
        return nil
    }

    /// The lift after a refused move is the running spoken move.
    private var liftRuns: Bool { spokenMove?.liftTrigger != nil }

    /// The last stop has not been answered, or no position has been heard since on a link that reports them. On a link
    /// that has never reported a position the answered stop alone is the barrier: the flag that a position was heard
    /// since is cleared only by a position.
    private var lastStopUnanswered: Bool {
        model.session.state.liveLink
            && (!model.link.lastStopAnswered || (model.link.positionsReported && !model.link.armHeardAfterLastStop))
    }

    private func startSpokenMove(
        _ command: VoiceCommand, _ direction: VoiceDirection, metres: Double, voice: VoiceProfile
    ) {
        let profile = model.profile
        let step = SpokenStep(
            direction: OperatorDirection(direction), distanceM: metres, speedMps: profile.motion.fineMps,
            frames: profile.frames, voice: voice, freshMs: profile.blocked.freshMs)
        let now = model.clockMs()
        pendingLift = nil
        serverEndReason = nil
        spokenMove = SpokenMoveRun(command: command, step: step, acceptedAtMs: now)
        spokenStarting = true
        model.startArmHold(.voice)
        spokenStarting = false
        guard model.session.state.armMoving else {
            spokenMove = nil
            return refuseSpoken(command, .notStarted(model.takeSpokenStartRefusal()))
        }
        rememberedDirection = direction
        // In practice nothing goes on a wire: the start is the session's acceptance, with no origin to measure from.
        if !model.session.state.liveLink {
            spokenMove?.step.started(atMs: now, origin: nil, coordinatedHeight: false)
        }
        model.spokenRecord(.accepted(command, .move, metres: metres))
    }

    /// The link reports that the server ended the translation hold for `reason`, before the session hears of it. The
    /// ending of a running spoken move (not of a lift) remembers it for `finishSpokenMove`.
    func serverEndedHold(reason: String) {
        guard let run = spokenMove, run.liftTrigger == nil else { return }
        serverEndReason = reason
    }

    /// Each tick: the owed lift starts once the door's conditions and the link's own refusal of the start are gone, or
    /// is given up after `liftWaitMs`.
    private func tickPendingLift() {
        guard var pending = pendingLift else { return }
        let waited = model.clockMs() - pending.sinceMs
        let blocked: String? =
            doorRefusal()?.code ?? (lastStopUnanswered ? SpokenRefusal.wait.code : nil)
            ?? (model.profile.voice == nil ? SpokenRefusal.notAvailable.code : nil)
            ?? model.liftStartRefusal.map { "link_" + $0.rawValue }
        guard blocked == nil, let voice = model.profile.voice else {
            pending.blockedBy = blocked
            pendingLift = pending
            if waited > Self.liftWaitMs { giveUpLift(pending, why: "timeout") }
            return
        }
        pendingLift = nil
        startLift(trigger: pending.trigger, voice: voice)
    }

    private func giveUpPendingLift(why: String) {
        if let pending = pendingLift { giveUpLift(pending, why: why) }
    }

    /// The operator started a hold of their own (a button, a tap to move, the jaws or the wrist, or a spoken jaw
    /// hold): the lift owed after the refused move is theirs to ask for again.
    func operatorTookOver() { giveUpPendingLift(why: "operator_input") }

    private func giveUpLift(_ pending: PendingLift, why: String) {
        pendingLift = nil
        model.liftRecord(
            "abandoned",
            [
                "command": Self.liftCommand, "trigger": pending.trigger, "reason": why,
                "blocked_by": pending.blockedBy ?? "none",
            ])
    }

    /// 1 cm up on the body's path, at the fine speed, as a spoken step: it ends as one does, and says so first. The
    /// direction "a little more" repeats stays the operator's.
    private func startLift(trigger: String, voice: VoiceProfile) {
        let profile = model.profile
        let liftM = Self.liftM(voice: voice)
        let step = SpokenStep(
            direction: .up, distanceM: liftM, speedMps: profile.motion.fineMps, frames: profile.frames,
            voice: voice,
            freshMs: profile.blocked.freshMs)
        let now = model.clockMs()
        spokenMove = SpokenMoveRun(
            command: .move(.up, .centimetres(1)), step: step, acceptedAtMs: now, liftTrigger: trigger)
        spokenStarting = true
        model.startArmHold(.voiceLift)
        spokenStarting = false
        guard model.session.state.armMoving else {
            spokenMove = nil
            _ = model.takeSpokenStartRefusal()
            model.liftRecord(
                "abandoned",
                ["command": Self.liftCommand, "trigger": trigger, "reason": "not_started", "blocked_by": "none"])
            return
        }
        if !model.session.state.liveLink {
            spokenMove?.step.started(atMs: now, origin: nil, coordinatedHeight: false)
        }
        model.liftRecord(
            "accepted",
            [
                "hold": SpokenHoldKind.move.rawValue, "command": Self.liftCommand,
                "metres": SpokenEvent.number(liftM, digits: 4), "trigger": trigger,
            ])
        model.raise(.voiceControl(.tryAnotherWay))
    }

    private func startSpokenJaw(_ command: VoiceCommand, _ jaws: VoiceJaws, voice: VoiceProfile) {
        let target: GripperState = jaws == .close ? .closed : .open
        let now = model.clockMs()
        let start = model.session.state.liveLink ? model.link.newestJawReading?.value : nil
        spokenJaw = SpokenJawRun(
            command: command, target: target,
            jaw: SpokenJaw(jaws: jaws, startMs: now, voice: voice, startReading: start)
        )
        spokenStarting = true
        model.spokenJawStart(target)
        model.send(.gripperStart(target))
        model.spokenJawStart(nil)
        // Nothing went out, and no finger will release it: the door ends the press the session keeps.
        if model.spokenJawNotSent, model.session.state.gripperMoving == target { model.send(.gripperEnd) }
        spokenStarting = false
        guard model.session.state.gripperMoving == target else {
            spokenJaw = nil
            return refuseSpoken(command, .notStarted(model.takeSpokenStartRefusal()))
        }
        operatorTookOver()
        model.spokenRecord(.accepted(command, .jaws, metres: nil))
    }

    /// Records the refusal and tells it. One whose reason a pad press has is told as the pad's; something held as the
    /// pad's "Let go first."; the reasons only a spoken command has in voice fine control's words (docs/ARCHITECTURE.md,
    /// "Words and sounds of voice fine control"); a race with the camera felt only. A refusal that no drawn control can
    /// meet is silent.
    private func refuseSpoken(_ command: VoiceCommand, _ refusal: SpokenRefusal) {
        model.spokenRecord(.refused(command, refusal))
        switch refusal {
        case .input(let reason): model.raise(.refused(Self.refusal(reason)))
        case .wait: model.raise(.refused(.notReady))
        case .alreadyGripping: model.raise(.limit(.alreadyGripping))
        // The session or the link has told its own refusal of the start.
        case .notStarted: break
        case .engaged: model.raise(.refused(.letGoFirst))
        case .notOperating: model.raise(.voiceControl(.notNow))
        case .tooFarFromTarget: model.raise(.voiceControl(.tooFar))
        case .voice(.sayDirectionFirst): model.raise(.voiceControl(.sayDirectionFirst))
        case .voice(.longerThanLargestStep): model.raise(.voiceControl(.tooLong))
        // No control is drawn for these: the arm takes no spoken commands, or no phrase says such an amount.
        case .voice(.noDistance), .voice(.notAvailable), .notAvailable, .notInThisMode: break
        }
    }

    /// The offset the running spoken move asks for now, metres in the link's frame, for the link to stream.
    func spokenTarget() -> SIMD3<Double>? { spokenMove?.step.offset(atMs: model.clockMs()) }

    /// The running spoken move goes along up or down: the link takes the coordinated-height path for it where the
    /// server has one.
    var spokenMoveIsVertical: Bool {
        spokenMove.map { $0.step.direction == .up || $0.step.direction == .down } ?? false
    }

    /// The spoken move's first start went on the wire at `atMs`, with the steered point where `steered` says.
    func spokenStartSent(atMs: Int, steered: SIMD3<Double>?, coordinatedHeight: Bool) {
        spokenMove?.step.started(atMs: atMs, origin: steered, coordinatedHeight: coordinatedHeight)
    }

    /// The feedback monitor's events for a state, before the link replaces or drops any: the measured arm stopped
    /// following, or is held at an edge or at the lowest point, ends a spoken move; contact ends a spoken close, the
    /// fully-open limit a spoken open.
    func spokenMonitorEvents(_ events: [FeedbackEvent]) {
        if spokenMove != nil,
            events.contains(where: { $0 == .limit(.blocked) || $0 == .limit(.workspace) || $0 == .limit(.lowest) })
        {
            spokenMove?.step.blocked()
        }
        if spokenJaw != nil {
            if events.contains(.contact) { spokenJaw?.jaw.contact() }
            if events.contains(.limit(.fullyOpen)) { spokenJaw?.jaw.fullyOpen() }
        }
    }

    /// Something other than a spoken move moved the arm or the jaws: "a little more" has no direction to repeat.
    func forgetSpokenDirection() { rememberedDirection = nil }

    /// Each tick judges the running spoken hold on the newest readings and ends it on its verdict.
    private func tickSpokenHolds() {
        let now = model.clockMs()
        if var run = spokenMove, model.session.state.armMoving {
            let verdict = run.step.judge(atMs: now, newest: model.spokenReading)
            spokenMove = run
            if let verdict {
                endSpokenMove(.move(verdict))
                model.inputsChanged()
            }
        }
        if var run = spokenJaw, model.session.state.gripperMoving == run.target {
            let ending = run.jaw.judge(atMs: now, newest: model.spokenJawReading)
            spokenJaw = run
            if let ending {
                endSpokenJaw(.jaws(ending))
                model.inputsChanged()
            }
        }
    }

    private func endSpokenHolds(_ ending: SpokenEnding) {
        endSpokenMove(ending)
        endSpokenJaw(ending)
    }

    /// Sends the spoken move's stop, as a released button does, and then forgets it. The owner is kept while the
    /// session still runs the hold.
    private func endSpokenMove(_ ending: SpokenEnding) {
        guard spokenMove != nil else { return }
        if model.session.state.armMoving {
            spokenStopping = true
            model.send(.holdArmEnd)
            spokenStopping = false
        }
        guard !model.session.state.armMoving else { return }
        finishSpokenMove(ending)
    }

    /// Sends the spoken jaw hold's stop (`gripper_jog_stop`: the link keeps a jaw hold alive by itself), then forgets it.
    private func endSpokenJaw(_ ending: SpokenEnding) {
        guard let run = spokenJaw else { return }
        if model.session.state.gripperMoving == run.target {
            spokenStopping = true
            model.send(.gripperEnd)
            spokenStopping = false
        }
        guard model.session.state.gripperMoving != run.target else { return }
        finishSpokenJaw(ending)
    }

    private func finishSpokenMove(_ ending: SpokenEnding) {
        guard let run = spokenMove else { return }
        spokenMove = nil
        let now = model.clockMs()
        let step = run.step
        let facts = SpokenEndFacts(
            commandedMm: step.commandedM(atMs: now) * 1000, measuredMm: step.measuredM.map { $0 * 1000 },
            durationMs: now - (step.startMs ?? run.acceptedAtMs), readings: step.readings)
        let serverReason = serverEndReason
        serverEndReason = nil
        if let trigger = run.liftTrigger {
            var details = SpokenEvent.endedDetails(
                command: Self.liftCommand, hold: .move, ending: ending, facts: facts)
            details["trigger"] = trigger
            return model.liftRecord("ended", details)
        }
        model.spokenRecord(.ended(run.command, .move, ending, facts))
        // Only a move the server ended by its own reason is left by lifting: not a stop, a finger or a lost link.
        if ending == .endedByLink, let serverReason, ServerRefusalClass(reason: serverReason).liftsAfterSpokenMove {
            pendingLift = PendingLift(trigger: serverReason, sinceMs: now)
        }
    }

    private func finishSpokenJaw(_ ending: SpokenEnding) {
        guard let run = spokenJaw else { return }
        spokenJaw = nil
        model.spokenRecord(
            .ended(
                run.command, .jaws, ending,
                SpokenEndFacts(
                    commandedMm: nil, measuredMm: nil, durationMs: model.clockMs() - run.jaw.startMs,
                    readings: run.jaw.readings)))
    }

    /// The session changed: a spoken hold the session dropped is over (its stop went out with the drop, or nothing is
    /// left to stop), and one still running on leaving the operating routes is ended. STOP, a lost link and leaving
    /// forget the direction of "a little more".
    private func settleSpokenHolds(left: Bool, stopped: Bool, lostLink: Bool, blocked: Bool) {
        if stopped || lostLink || left {
            rememberedDirection = nil
            giveUpPendingLift(why: stopped ? "stop" : lostLink ? "link_lost" : "left_screen")
        }
        guard !spokenStarting, !spokenStopping else { return }
        let state = model.session.state
        let dropped: SpokenEnding =
            stopped ? .stop : lostLink ? .linkLost : blocked ? .slowLink : left ? .leftScreen : .endedByLink
        if spokenMove != nil {
            if !state.armMoving {
                finishSpokenMove(dropped)
            } else if left {
                enqueue(.endSpokenHold(.leftScreen))
            }
        }
        if let run = spokenJaw {
            if state.gripperMoving != run.target {
                finishSpokenJaw(dropped)
            } else if left {
                enqueue(.endSpokenHold(.leftScreen))
            }
        }
    }

    // MARK: The wrist page

    private func changePage(_ page: PanelPage) {
        if spokenHoldLive { return endSpokenHolds(.input) }
        guard page != panelPage else { return }
        guard precisionPanelOpen, buttons.down.isEmpty, slippedFingers.isEmpty, wristDown.isEmpty,
            buttons.engaged == nil, wristRamp == nil
        else {
            model.raise(.refused(.letGoFirst))
            return
        }
        panelPage = page
        model.sessionRecord.note("precision panel page \(page.rawValue)")
    }

    private func pressWrist(_ button: WristButton) {
        guard wristDown.insert(button).inserted else { return }
        model.sessionRecord.note("wrist button \(button.rawValue) down")
        // The finger comes first: the press ends a spoken hold, and the button is dead until it is lifted.
        if spokenHoldLive { return endSpokenHolds(.input) }
        let state = model.session.state
        guard precisionPanelOpen, panelPage == .wrist, active, Self.operatingRoutes.contains(model.session.route),
            wristDown.count == 1, buttons.down.isEmpty, slippedFingers.isEmpty, !isEngaged, !arbiter.isHoldingAnInput,
            precisionKeys.isEmpty, padTouches.isEmpty, topBandTouchEpochs.isEmpty,
            !state.armMoving, state.gripperMoving == nil, !state.wristMoving
        else {
            model.raise(.refused(.deadInput))
            return
        }
        let facts = model.inputFacts()
        if let refusal = facts.refusal {
            model.raise(.refused(Self.refusal(refusal)))
            return
        }
        let range = RotationMapper.limits(
            for: button.axis, readings: facts.wrist, commandedTiltSinceResetDeg: arbiter.commandedTiltSinceReset,
            constants: arbiter.constants)
        wristRamp = WristButtonRamp(button: button, range: range, wrist: model.profile.wrist)
        wristLimitCued = false
        wristTarget = WristTarget(axis: button.axis, degrees: 0)
        if !model.startPadWrist() {
            wristRamp = nil
            wristTarget = .identity
        }
    }

    /// True once per wrist button hold: the first limit cue of the hold plays, any later one does not.
    func claimWristLimitCue() -> Bool {
        guard !wristLimitCued else { return false }
        wristLimitCued = true
        return true
    }

    private func releaseWrist(_ button: WristButton) {
        guard wristDown.remove(button) != nil else { return }
        model.sessionRecord.note("wrist button \(button.rawValue) up")
        guard wristRamp?.button == button else { return }
        endWristButtonHold()
    }

    /// Ends the running wrist button's hold, as a lift does. A finger still on the button keeps it dead until lifted.
    private func endWristButtonHold() {
        guard let ramp = wristRamp else { return }
        wristRamp = nil
        wristTarget = .identity
        if ramp.button.axis == .tilt { arbiter.addPanelTilt(ramp.target(at: now()).degrees) }
        if model.session.state.wristMoving { model.send(.wristEnd) }
    }

    /// The running wrist button's angle for this tick, and the limit cue once when it reaches the end of its range.
    private func tickWristButton() {
        guard let ramp = wristRamp else { return }
        guard model.session.state.wristMoving else {
            // The server, the link or a STOP ended the hold: nothing more goes out for it.
            endWristButtonHold()
            return
        }
        let time = now()
        let target = ramp.target(at: time)
        wristTarget = target
        model.link.setWristTarget(target)
        if ramp.atLimit(at: time), !wristLimitCued { model.raise(.limit(.wrist)) }
    }

    /// A mode or hand change, refused while a hold runs: the pad goes away, so nothing on it stays down.
    private func releaseAllButtons() {
        buttons.holdEnded()
        for button in buttons.down { _ = buttons.release(button) }
        restoreButtonSpeed()
    }

    private func milliseconds(_ time: TimeInterval) -> Int { Int((time * 1000).rounded()) }

    // MARK: Mapping

    private static func scheme(_ mode: ControlMode) -> InputScheme? {
        switch mode {
        case .screenTurns: return .screenTurns
        case .keyTurns: return .keyTurns
        case .buttons: return nil
        }
    }

    /// Whether the session still runs the hold the rules think is engaged.
    private static func holds(_ kind: HoldKind, _ state: FakeTeleopState) -> Bool {
        switch kind {
        case .translation: return state.armMoving
        case .gripper(let target): return state.gripperMoving == target
        case .wrist: return state.wristMoving
        }
    }

    private static func holds(_ button: ButtonID, _ state: FakeTeleopState) -> Bool {
        switch button {
        case .open: return state.gripperMoving == .open
        case .close: return state.gripperMoving == .closed
        default: return state.armMoving
        }
    }

    /// The reason the operator hears. Settings, heat and a take that needs a reset have no phrase in version 1's cue
    /// table yet, so they play NO alone.
    static func refusal(_ refusal: InputRefusal) -> Refusal {
        switch refusal {
        case .noLink: return .noLink
        case .stopped: return .emergencyStop
        case .wait: return .notReady
        case .slowLink: return .slowLink
        case .tapStill: return .tapStill
        case .tapLetGo: return .tapLetGo
        case .tapViewAbove: return .tapViewAbove
        case .notTracking: return .notTracking
        case .posture: return .posture
        case .letGoFirst: return .letGoFirst
        case .notStopped: return .notStopped
        case .settingsOpen, .tooHot, .resetFirst: return .deadInput
        case .useUpperKey: return .useUpperKey
        case .outsideWorkArea: return .outsideWorkArea
        case .noArmData: return .noArmData
        }
    }
}
