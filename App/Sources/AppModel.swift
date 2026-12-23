import Observation
import simd
import SwiftUI
import TeleopCore

@Observable
final class AppModel {
    var session: TeleopSession
    @ObservationIgnored private let aimViewsAllowed: Bool
    @ObservationIgnored private let cues: CuePlayer
    @ObservationIgnored let experimentTiming: ExperimentTiming
    @ObservationIgnored private var timingWelcome: [String: Any]?
    @ObservationIgnored let sessionRecord: SessionRecord
    @ObservationIgnored private var recordedTouches: [Int: RecordedTouch] = [:]
    @ObservationIgnored private var lastRecordedLift: TimeInterval?
    @ObservationIgnored private var recentRoundTrips: [Int] = []
    /// The fold's last report and when its status changed, for the record only.
    @ObservationIgnored private var hinge = HingeReading.unknown
    @ObservationIgnored private var hingeSince: TimeInterval?
    @ObservationIgnored private var hingeLines = LineLimiter(perMinute: 20)
    @ObservationIgnored private var surfaceLines = LineLimiter(perMinute: 20)
    /// The newest camera frame's timestamp, tracked or not, for the record only.
    @ObservationIgnored private var lastFrameAt: TimeInterval?
    /// When each volume key now down went down, for the record only.
    @ObservationIgnored private var keyDownAt: [InputKey: TimeInterval] = [:]
    /// The interface orientation, for the record only; a test gives its own.
    @ObservationIgnored var interfaceOrientation: () -> UIInterfaceOrientation = InterfaceReading.current

    private struct RecordedTouch {
        let point: SIMD2<Double>
        let at: TimeInterval
        let layout: SurfaceLayout
        let panel: SurfaceLayout.Rect?
        /// Where it came down.
        let zone: SurfaceLayout.Zone
        /// The widest contact radius so far, in points.
        var widest: Double
        var farthestMm = 0.0

        mutating func track(_ sample: TouchSample) {
            let delta = SIMD2(sample.x, sample.y) - point
            farthestMm = max(farthestMm, layout.millimetres(simd_length(delta)))
            widest = max(widest, sample.majorRadius)
        }

        /// Why nothing came of it, or `none` when the input rules took it. The rules only say that they ignored a
        /// touch; which filter it was is read from the touch itself.
        func dropWords(_ fate: OperatingController.TouchFate, palmRadius: Double) -> String {
            switch fate {
            case .judged: return "none"
            case .pad, .resting, .forgotten: return fate.rawValue
            case .ignored:
                if [.gap, .bottomSafeArea, .systemCorner].contains(zone) { return "zone" }
                if widest >= palmRadius { return "palm" }
                return layout.isAtSideEdge(x: point.x) ? "side_edge" : "other"
            }
        }
    }
    @ObservationIgnored private let pose: () -> simd_float4x4?
    @ObservationIgnored private let nowMs: () -> Int
    @ObservationIgnored private var speechActive = true
    private(set) var voiceAxisSession = VoiceAxisSession()
    private(set) var voiceAxisFailure: AxisSpeechFailure?
    @ObservationIgnored private let axisRecognizer: AxisSpeechRecognizing
    @ObservationIgnored private var voiceResume: DispatchWorkItem?
    /// Whether the operating screen offers the voice control. Off unless the app is launched with `-voiceEntry YES`:
    /// voice input is an unfinished experiment, and a control on the screen would present it as a feature.
    @ObservationIgnored let voiceEntryShown: Bool =
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["voiceEntry"] as? String == "YES"
    @ObservationIgnored var onVoiceEvent: ((String, [String: Any]) -> Void)?
    /// The one listen the voice check and the voice control share: the recogniser, the readiness, the launch's audio
    /// category and the listen number. Observed on its own.
    @ObservationIgnored let voiceListener: VoiceListener
    /// The voice check behind Settings' test switch: listens and moves nothing. Observed on its own.
    @ObservationIgnored let voiceCheck: VoiceCheckModel
    /// Voice fine control behind Settings' switch of that name. Observed on its own.
    @ObservationIgnored let voiceControl: VoiceControlModel
    @ObservationIgnored private var readyAfterWelcome = false
    @ObservationIgnored private var holdStartPose: simd_float4x4?
    @ObservationIgnored private var pendingServerCause: StopCause?
    @ObservationIgnored let link: LiveLinkController
    @ObservationIgnored private var narrator = RecorderNarrator()
    /// Why the press the session just refused was refused, when the app decided it.
    @ObservationIgnored private var pendingRefusal: Refusal?
    /// Where a STOP pressed here stands, from the press that latched the stop until the stop is released (J7). Nil
    /// when no stop is latched, or when the server latched it. Reconnect's stop the server did not confirm before its
    /// connection closed is owed too. Observed, for `practiceBlockedReason`.
    private var pressedStop: PressedStop?
    /// The pressed STOP reached no server: `estop` goes out first after the next `welcome`, and until then the robot
    /// is not stopped. Reconnect's owed stop is not released here until then either (`send`).
    private var stopOwed: Bool { pressedStop == .owed }
    /// A hold was engaged when the link was last lost, so a stopped server found on reconnect is the link's doing.
    @ObservationIgnored private var holdEngagedAtLoss = false
    /// The built-in demo's hold count, for its GO.
    @ObservationIgnored private var demoHold = 0
    /// Real server instead of the practice demo. Not kept across launches: every launch is on the real server.
    /// Only `startPractice` and `leavePractice` change it.
    var liveLink: Bool { session.state.liveLink }
    /// UI tests only: `-liveLink NO` launches in practice. It was once a saved setting; a saved value is ignored.
    static let liveLinkKey = "liveLink"
    static let serverAddressKey = "serverAddress"
    /// Set the first time standby is reached: after the tutorial, or by any other way such as releasing an E-stop
    /// pressed during it. From then on the app opens on standby.
    static let firstRunDoneKey = "firstRunDone"
    /// UI tests only: `-recordHaptics YES` shows requested haptics to XCUITest, which cannot feel them.
    private(set) var hapticLog: [String]? = UserDefaults.standard.bool(forKey: "recordHaptics") ? [] : nil
    var language: AppLanguage = L10n.language {
        didSet {
            L10n.language = language
            language.save()
            recordSettings()
        }
    }
    /// True while the command is held back so the arm can catch up with the phone.
    private(set) var catchingUp = false
    /// Why E-stop is latched, for S4. Nil when not latched.
    private(set) var stopCause: StopCause?
    /// The server latched the stop itself while the simulator was paused, and the operator has not been told: said once
    /// when the simulator runs again, with how to go on. True when the stall is known to be its cause (the server
    /// refused this phone's hold `sim_stalled`, or the state that brought the stop said `sim_stalled`): then it is said
    /// to have stopped automatically. False when the cause is unknown, as another client's STOP: then it is told as any
    /// server stop. Nil again once said or the stop is released.
    @ObservationIgnored private var stopLatchedWhilePaused: Bool?
    /// True only while **Reconnect** presses STOP (`stopBeforeReconnect`): the stop it latches has Reconnect as its cause.
    @ObservationIgnored private var reconnectPressingStop = false
    /// Developer mode log: actions and haptics with times, newest last.
    private(set) var debugLog: [String] = []
    /// The newest `state` from either connection: measured wrist and gripper angles, the arm, the recorder.
    /// Nil before the first.
    private(set) var serverState: ServerState?
    /// What the server's recorder is doing, for the REC line.
    private(set) var recorder: RecorderDisplay = .unknown
    /// The exits the emergency-stop state may offer.
    private(set) var stopExits = StopExits.offered(recorder: nil, practice: true)
    /// On a real server: a close ended in contact and nothing has opened since, no scene reset and no new server run.
    /// While true a second close is refused (`raise(.limit(.alreadyGripping))`). Practice has no jaws to grip with.
    var gripping: Bool { session.state.liveLink && link.gripping }
    /// Everything the operating screen draws.
    private(set) var operating: OperatingDisplay
    /// Where Share log stands: nothing; a copy being made; a copy handed to the share sheet.
    enum LogShare: Equatable {
        case idle, copying, showing(URL)
    }
    private(set) var logShare: LogShare = .idle
    /// The last copy could not be made; cleared by the next tap.
    private(set) var shareLogFailed = false
    /// UI tests only: `-operatingFixture <name>` shows that display, and nothing overwrites it.
    @ObservationIgnored private let fixture: OperatingDisplay?
    private var modeSetting: ControlMode
    private var handSetting: Hand
    private var taskAidSetting: Bool
    private var assistSetting: Bool
    private var lockChoiceSetting: LockChoice
    private var surfaceLayout: SurfaceLayout?
    /// The robot. Tests pass another to run a robot that allows other aids or none.
    @ObservationIgnored let profile: RobotProfile
    /// When the guide's "On target" is felt, in the window the guide draws it with.
    @ObservationIgnored private var onTargetCue: OnTargetCue
    /// A reset's answer came from a server that reports no episode, or a new server run said welcome; the next `state`
    /// from after it arms the on-target cue again.
    @ObservationIgnored private var onTargetRearmOwed = false
    /// The grasp hints, made from the aids in force: nil when this robot has no usable grasp numbers. The master switch
    /// does not reach them.
    @ObservationIgnored private var graspHints: GraspHints?
    /// What the guide showed at the newest refresh, for the grasp hints' presses and releases; nil without one.
    @ObservationIgnored private var graspLook: GraspHints.Look?
    /// The count of the newest close outcome handed to the grasp hints (`LiveLinkController.closeOutcome`).
    @ObservationIgnored private var closeOutcomeSeen = 0
    /// States arrived so far, and the count when the grasp hints last looked: a redraw without a new state is not a
    /// new look, so the jaws seen open before a close cannot cancel the lift watch its release starts.
    @ObservationIgnored private var statesSeen = 0
    @ObservationIgnored private var graspLookedAt = -1
    /// After a reset, the grasp hints take no look from a state that arrived before it: the count to wait past.
    @ObservationIgnored private var graspFreshAfter = -1
    /// A close pressed while its start waits for the server's answer to the last stop, with the look at the press: it
    /// counts once the start goes out, and not at all if it is let go of first.
    @ObservationIgnored private var graspCloseWaiting: GraspHints.Look?
    /// The newest off-target hint, and when, for the words under the state.
    @ObservationIgnored private(set) var lastGraspAim: (aim: GraspAim, atMs: Int)?
    /// Turns the keys, touches, the phone's attitude and the pad's buttons into commands.
    @ObservationIgnored private(set) var controller: OperatingController!
    /// The measured flex in the first state after the last reset, for the tilt window (I-8.3).
    @ObservationIgnored private var flexAtReset: Double?
    @ObservationIgnored private var flexAtResetOwed = true
    @ObservationIgnored private var lastEpisode: Int?
    @ObservationIgnored private var lastWelcomeSession: String?
    /// The newest refusal the operator heard, and when, for the one-second display.
    @ObservationIgnored private var lastRefusal: (refusal: Refusal, atMs: Int)?
    /// What the tracker does about a camera session that failed; nil while nothing is wrong. For the screen only.
    @ObservationIgnored private(set) var cameraFailure: CameraFailure?
    /// Since when and why the phone's position is not known; nil while it is, or while the tracker rests. For the
    /// screen only: the input rules go by the pose.
    @ObservationIgnored private var trackingGap: TrackingGap?
    @ObservationIgnored private var lastServerRefusal: (refusalClass: ServerRefusalClass, moveEnded: Bool, atMs: Int)?
    /// The newest ending of a follow or a move nobody held that the operator did not cause, and when, shown as a
    /// refusal is.
    @ObservationIgnored private var lastEnded: (end: DriveEnd, atMs: Int)?
    /// The newest saved take, and when, for the two-second display.
    @ObservationIgnored private var lastSaved: (count: Int, atMs: Int)?
    /// When the screen last told the operator to open the jaws before moving in, for the line under the moving state.
    @ObservationIgnored private(set) var lastOpenJawsFirstAtMs: Int?
    /// Where the arm hold being started takes its motion from: the phone, a pad button, or a move to a point the
    /// operator tapped. The phone unless a caller says otherwise.
    @ObservationIgnored private var pendingArmSource: ArmSource = .phone
    /// The fine panel's wrist page starts the wrist hold the next `.wristStart` carries; the phone's rotation
    /// otherwise.
    @ObservationIgnored private var pendingWristFromPad = false
    /// The spoken door starts the jaw hold the next `.gripperStart` of this target carries.
    @ObservationIgnored private var pendingSpokenJaw: GripperState?
    /// Why the link did not start the spoken hold just asked for, as the operator heard it; read once by the door.
    @ObservationIgnored private var spokenStartRefusal: Refusal?
    /// Where the guide's view from above is drawn, in the operating screen's coordinates, which touches arrive in, as
    /// the screen reported it; nil while it is not drawn. Not observed: the screen reports it while laying out.
    @ObservationIgnored private(set) var guidePanelRect: SurfaceLayout.Rect?
    @ObservationIgnored private var guideBehindRect: SurfaceLayout.Rect?
    @ObservationIgnored private var lifecycleObservers: [NSObjectProtocol] = []

    static let controlModeKey = "controlMode"
    static let handKey = "hand"
    static let taskAidKey = "taskAid"
    static let operatingFixtureKey = "operatingFixture"
    static let assistKey = "assist"
    static let lockChoiceKey = "lockVariant"

    /// Settings → Control → Mode, kept across launches. A change while anything is engaged is refused.
    var controlMode: ControlMode {
        get { modeSetting }
        set {
            guard newValue != modeSetting else { return }
            guard !Self.engaged(session.state), !controller.isEngaged else {
                raise(.refused(.letGoFirst))
                return
            }
            modeSetting = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.controlModeKey)
            recordSettings()
            controller.modeChanged(newValue, hand: handSetting)
            voiceControl.clear()
            refreshOperating()
        }
    }

    /// Settings → Hand, kept across launches.
    var hand: Hand {
        get { handSetting }
        set {
            guard newValue != handSetting else { return }
            handSetting = newValue
            UserDefaults.standard.set(newValue == .left ? "left" : "right", forKey: Self.handKey)
            recordSettings()
            controller.modeChanged(modeSetting, hand: newValue)
            refreshOperating()
        }
    }

    /// Settings → Task aid, kept across launches. On by default.
    var taskAid: Bool {
        get { taskAidSetting }
        set {
            guard newValue != taskAidSetting else { return }
            taskAidSetting = newValue
            UserDefaults.standard.set(newValue, forKey: Self.taskAidKey)
            recordSettings()
            refreshOperating()
        }
    }

    /// Settings → Aids, the master switch, kept across launches. On by default. Off turns every aid under it off: the
    /// operating screen, its guide and its cues are then version 1.0.1's, save the grasp hints, which stay. Refused,
    /// like the mode, while anything is engaged.
    var assistOn: Bool {
        get { assistSetting }
        set {
            guard newValue != assistSetting else { return }
            guard !Self.engaged(session.state), !controller.isEngaged else {
                raise(.refused(.letGoFirst))
                return
            }
            assistSetting = newValue
            UserDefaults.standard.set(newValue, forKey: Self.assistKey)
            // Rounds with and without the aids are compared from the developer log.
            log("assist: \(newValue ? "on" : "off")")
            recordSettings()
            assistDidChange()
        }
    }

    /// Settings → Aids → Lock, kept across launches as its raw value. Off by default. It counts only when the master
    /// switch is on and the robot allows lock. Refused while anything is engaged.
    var lockChoice: LockChoice {
        get { lockChoiceSetting }
        set {
            guard newValue != lockChoiceSetting else { return }
            guard !Self.engaged(session.state), !controller.isEngaged else {
                raise(.refused(.letGoFirst))
                return
            }
            lockChoiceSetting = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.lockChoiceKey)
            log("assist: lock \(newValue.rawValue)")
            recordSettings()
            assistDidChange()
        }
    }

    /// The aids' page in Settings offers lock's choices, each a row under lock's header: the robot allows lock. They
    /// are shown with the master switch off too, disabled, so the choice can be seen and kept.
    var offersLock: Bool { profile.assist.lock != nil }

    /// The one configuration of the aids, resolved from the two settings and the robot. Derived, never stored, so it
    /// cannot disagree with them.
    var assist: Assist {
        var settings = profile.assist
        if !aimViewsAllowed { settings.views = nil }
        return Assist.resolve(masterOn: assistSetting, lockChoice: lockChoiceSetting, profile: settings)
    }

    private func assistDidChange() {
        controller.assistChanged(assist)
        guideAidsChanged()
        link.anyAidOn = anyAidOn
        // A cue keeps the window it was made with: a new window takes a new cue, armed as after a scene reset.
        let window = onTargetWindow
        if window != onTargetCue.window { onTargetCue = OnTargetCue(window: window) }
        // New grasp rules start with no attempt, as after a scene reset.
        let aids = assist
        if aids.grasp != graspHints?.rules {
            graspHints = Self.graspHints(aids, profile: profile)
            forgetGraspAttempt()
        }
        refreshOperating()
    }

    /// The grasp hints run with the master switch off too, and only speak: they never change how the link takes a hold's
    /// start point.
    private var anyAidOn: Bool { assistSetting && assist != .off }

    private static func graspHints(_ aids: Assist, profile: RobotProfile) -> GraspHints? {
        aids.grasp.map { GraspHints(rules: $0, targetSize: Double(profile.targetSize)) }
    }

    /// The window "On target" is judged in now, by the guide and its cue alike.
    private var onTargetWindow: SIMD2<Double> { GuidePicture.onTargetWindow(profile, aids: assist.guide) }

    /// Hands the link the guide's aids it runs, with the work box in gripper-link space: the profile keeps the box for
    /// the pinch point, the server keeps the gripper link in it, and the guide draws ring and box moved by the same
    /// measured offset, so judging the commanded gripper-link point against the box less the tool offset is what the
    /// picture shows. A floor below the table is not told while the lowest rule runs: the table stops the arm first,
    /// and that rule tells it. With the lowest rule off the floor is watched like every other face, so a push into the
    /// table is still told.
    private func guideAidsChanged() {
        var sides = Set(OperatorDirection.allCases)
        if profile.workspaceFloorIsBelowTable, assist.guide?.lowestCue == true { sides.remove(.down) }
        link.guideAidsChanged(
            assist.guide, gripperBox: profile.gripperWorkspace, sides: sides,
            directionalBlocked: profile.usesDirectionalBlockedFeedback)
    }

    /// A saved Bool that a launch argument can set as YES or NO. A launch argument arrives as a string, which a cast
    /// to Bool misses, so whether it is there and what it says are read apart.
    static func savedBool(_ key: String, default value: Bool, _ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
    }

    /// Whether the voice check is on at launch: only when handed in, or pinned for this launch by `-voiceCheck YES`.
    /// Its switch is no longer on the Voice page, so a stored value is not read.
    static func voiceCheckOnAtLaunch(handed: Bool?, arguments: [String: Any]) -> Bool {
        handed ?? (arguments[VoiceCheckModel.key] as? String == "YES")
    }

    /// - Parameters:
    ///   - haptics, sounds, speech: nil plays them on the device, except in the unit-test host and under the UI tests'
    ///     `-quietCues YES`, which stay silent.
    ///   - repeatBackSpeech: makes the voice check's own speech player for its repeat-backs, on first use; nil as
    ///     `speech`, a second player of the same kind.
    ///   - playsCues: whether the players left nil are the device's; nil decides as the app does (`playsCuesOnTheDevice`).
    ///   - makeObserverTransport: the listening connection's socket; `makeTransport` when nil.
    ///   - clientName: how the app names itself to the server; the bundle's version and build unless a test passes one.
    ///   - profile: the robot; everything that needs one, the link included, uses this one.
    ///   - assistOn, lockChoice: the aids' settings for this model in place of the saved ones, and giving them saves
    ///     nothing; nil reads the saved settings.
    ///   - voiceCheckRecognizer, voiceCheckAccess, voiceCheckAudio: the shared listener's recogniser, permissions and
    ///     launch-time audio category; nil uses the device's (`QuietCueAudio` while cues are quiet, where no player is
    ///     made and the recording answer is taken as set), or under the UI tests' `-voiceCheckReadiness` (or
    ///     `-voiceControlReadiness`) and `-voiceCheckHears` stand-ins; `-voiceCheckFinished YES` starts with the
    ///     check done.
    ///   - voiceCheckOn, voiceControlOn: the two voice switches in place of the saved one and the launch argument;
    ///     giving them writes nothing. The check is never read from the saved settings, only from `-voiceCheck YES`.
    ///     Both on: the voice control is kept and the check is off, and nothing is written. With a profile that has no
    ///     `voice` section the voice control counts as off.
    ///   - voiceContinuous: voice fine control's continuous setting in place of the saved one (nil reads it, on by
    ///     default; `-voiceContinuous YES|NO` pins it for one launch); giving it writes nothing.
    ///   - voiceLater: runs a continuous-listening session's delayed looks, `(seconds, work) -> cancel`; nil: the main
    ///     queue. Tests run them by hand.
    init(
        start: Route = .s2,
        haptics: HapticsPlaying? = nil,
        sounds: SoundPlaying? = nil,
        speech: SpeechPlaying? = nil,
        repeatBackSpeech: (() -> SpeechPlaying)? = nil,
        playsCues: Bool? = nil,
        axisRecognizer: AxisSpeechRecognizing? = nil,
        pose: @escaping () -> simd_float4x4? = { PoseTracker.shared.current },
        liveLink: Bool = AppModel.launchesOnTheRealServer(),
        makeTransport: @escaping (URL) -> LinkTransport = { WebSocketTransport(url: $0) },
        makeObserverTransport: ((URL) -> LinkTransport)? = nil,
        nowMs: @escaping () -> Int = { Int(Date().timeIntervalSince1970 * 1000) },
        inputClock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        clientName: String = LiveLinkController.clientName(),
        profile: RobotProfile = ProfileLoader.current,
        assistOn: Bool? = nil,
        lockChoice: LockChoice? = nil,
        voiceCheckRecognizer: AxisSpeechRecognizing? = nil,
        voiceCheckAccess: VoiceCheckAccessing? = nil,
        voiceCheckAudio: VoiceCheckAudioSession? = nil,
        voiceCheckOn: Bool? = nil,
        voiceControlOn: Bool? = nil,
        voiceContinuous: Bool? = nil,
        voiceLater: ((TimeInterval, @escaping () -> Void) -> () -> Void)? = nil,
        sessionRecord: SessionRecord = .shared,
        experimentTiming: ExperimentTiming? = nil
    ) {
        self.profile = profile
        self.sessionRecord = sessionRecord
        self.experimentTiming = experimentTiming ?? ExperimentTiming()
        self.axisRecognizer = axisRecognizer ?? AxisSpeechRecognizer()
        let audible = playsCues ?? Self.playsCuesOnTheDevice()
        // One switch at a time, settled before either model is made. Without a `voice` section the stored voice
        // control counts as off, first, so it neither asks for recording nor turns the check off.
        let offersVoiceControl = profile.voice != nil
        let controlOn = offersVoiceControl && (voiceControlOn ?? Self.savedBool(VoiceControlModel.key, default: false))
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        // With voice fine control also on, the feature wins for this launch; nothing is written back for the check.
        let checkOn = Self.voiceCheckOnAtLaunch(handed: voiceCheckOn, arguments: arguments) && !controlOn
        // Made before the players: with either switch stored on, their first `activate` sets the recording category.
        voiceListener = VoiceListener(
            recordsAtLaunch: controlOn || checkOn,
            recognizer: voiceCheckRecognizer ?? Self.voiceCheckRecognizer(),
            access: voiceCheckAccess ?? Self.voiceCheckAccess(),
            audio: voiceCheckAudio ?? (audible ? CueAudioCategory() : QuietCueAudio()))
        voiceCheck = VoiceCheckModel(on: checkOn, voice: profile.voice, listener: voiceListener)
        voiceControl = VoiceControlModel(
            on: controlOn,
            continuous: voiceContinuous ?? Self.savedBool(VoiceControlModel.continuousKey, default: true),
            available: offersVoiceControl, voice: profile.voice, listener: voiceListener)
        if let shown = UserDefaults.standard.string(forKey: "voiceControlShows") { voiceControl.showForUITests(shown) }
        if let index = (arguments["voiceControlExample"] as? String).flatMap(Int.init) {
            voiceControl.pinExample(index)
        }
        if UserDefaults.standard.bool(forKey: "voiceCheckFinished") { voiceCheck.finishForUITests() }
        var state = FakeTeleopState()
        state.liveLink = liveLink
        // Loaded in practice too, so leaving practice connects to it.
        if let saved = UserDefaults.standard.string(forKey: Self.serverAddressKey) {
            state.serverAddress = saved
        }
        session = TeleopSession(state: state, start: start)
        let defaults = UserDefaults.standard
        aimViewsAllowed = Self.savedBool("aimViews", default: true, defaults)
        let mode = defaults.string(forKey: Self.controlModeKey).flatMap(ControlMode.init(rawValue:)) ?? .screenTurns
        let hand: Hand = defaults.string(forKey: Self.handKey) == "left" ? .left : .right
        let taskAid = Self.savedBool(Self.taskAidKey, default: true, defaults)
        let fixture = defaults.string(forKey: Self.operatingFixtureKey).flatMap(OperatingDisplay.fixture(named:))
        modeSetting = mode
        handSetting = hand
        taskAidSetting = taskAid
        let masterOn = assistOn ?? Self.savedBool(Self.assistKey, default: true, defaults)
        let chosenLock =
            lockChoice ?? defaults.string(forKey: Self.lockChoiceKey).flatMap(LockChoice.init(rawValue:)) ?? .off
        assistSetting = masterOn
        lockChoiceSetting = chosenLock
        let resolved = Assist.resolve(masterOn: masterOn, lockChoice: chosenLock, profile: profile.assist)
        onTargetCue = OnTargetCue(window: GuidePicture.onTargetWindow(profile, aids: resolved.guide))
        graspHints = Self.graspHints(resolved, profile: profile)
        self.fixture = fixture
        operating =
            fixture
            ?? OperatingDisplay(
                mode: mode, hand: hand, state: .notConnected(reason: nil), layout: nil, engaged: nil,
                resetCountdown: nil, heldButton: nil, speed: .coarse, recorder: .unknown,
                stopExits: StopExits.offered(recorder: nil, practice: !liveLink), linkUp: false, latencyMs: nil,
                address: state.serverAddress, arm: nil, practice: !liveLink, taskAid: taskAid
            )
        cues = CuePlayer(
            haptics: haptics ?? (audible ? HapticsController() : NoHaptics()),
            sounds: sounds ?? (audible ? SoundPlayer() : NoSounds()),
            speech: speech ?? (audible ? SpeechPlayer() : NoSpeech()), nowMs: nowMs,
            makeRepeatBackSpeech: repeatBackSpeech ?? (audible ? { SpeechPlayer() } : { NoSpeech() })
        )
        self.pose = pose
        self.nowMs = nowMs
        link = LiveLinkController(
            makeTransport: makeTransport, makeObserverTransport: makeObserverTransport, pose: pose, nowMs: nowMs,
            profile: profile, clientName: clientName
        )
        stopExits = StopExits.offered(recorder: nil, practice: !liveLink)
        self.experimentTiming.send = { [weak self] type, payload in
            _ = self?.link.sendDiagnostic(type: type, payload: payload)
        }
        link.onWireEvent = { [weak self] type, payload, at in
            guard let self else { return }
            if type == "welcome" { timingWelcome = payload }
            guard speechActive else { return }
            self.experimentTiming.receive(type: type, payload: payload, localMonotonicNs: at)
        }
        cues.onDecision = { [weak self] event, at in
            self?.experimentTiming.decision(event: String(describing: event), localMonotonicNs: at)
        }
        cues.onSpeechEvent = { [weak self] stage, id, at in
            self?.experimentTiming.speech(stage: stage, id: id, localMonotonicNs: at)
        }
        sessionRecord.launched()
        recordSettings()
        cues.onSpeechLog = { [weak sessionRecord] in sessionRecord?.note($0) }
        cues.onAudioWillPlay = { [weak self] in
            self?.suspendVoiceListening()
            self?.voiceCheck.cueStarting()
            self?.voiceControl.cancel(reason: .cueAudio)
        }
        cues.onAudioSettled = { [weak self] in
            self?.resumeVoiceListening()
            self?.voiceControl.resumeIfDue()
        }
        cues.onListenAgainSettled = { [weak self] in self?.voiceControl.listenAgainSettled(played: $0) }
        self.axisRecognizer.onEvent = { [weak self] epoch, event in self?.voiceRecognition(epoch: epoch, event: event) }
        voiceListener.mayListen = { [weak self] in self?.voiceListenAllowed == true }
        voiceListener.whenHapticsAnswered { [weak sessionRecord] in
            sessionRecord?.note("audio haptics_while_recording ok=\($0)")
        }
        voiceListener.onReadiness = { [weak self] found in
            guard let self else { return }
            if voiceCheck.on { voiceCheck.readinessFound(found) }
            if voiceControl.on { voiceControl.readinessFound(found) }
        }
        voiceCheck.speak = { [weak self] in self?.cues.sayVoiceCheck($0) }
        voiceCheck.stopRepeatBack = { [weak self] in self?.cues.cancelVoiceCheckSpeech(reason: $0) }
        voiceCheck.record = { [weak self] in self?.voiceCheckRecord($0, $1) }
        voiceControl.record = { [weak self] in self?.voiceControlRecord($0, $1) }
        voiceControl.listenRecord = { [weak self] in self?.voiceListenRecord($0, $1) }
        voiceControl.handOver = { [weak self] in self?.controller.spoken($0) }
        voiceControl.insideAStep = { [weak self] in self?.controller.runningAStep == true }
        voiceControl.speak = { [weak self] in self?.cues.sayVoiceCheck($0) }
        voiceControl.stopRepeatBack = { [weak self] in self?.cues.cancelVoiceCheckSpeech(reason: $0) }
        voiceControl.raise = { [weak self] in self?.raise(.voiceControl($0)) }
        voiceControl.listenRecordLocal = { [weak self] in self?.voiceListenRecord($0, $1, telemetry: false) }
        voiceControl.sessionRecord = { [weak self] in self?.voiceSessionRecord($0, $1) }
        voiceControl.clockMs = nowMs
        voiceControl.later = voiceLater ?? Self.mainQueueLater
        voiceControl.blocker = { [weak self] in
            guard let self else { return .gone }
            return voiceSessionBlocker()
        }
        voiceControl.dropListenAgain = { [weak self] in self?.cues.dropListenAgain() }
        voiceControl.forgetSpokenDirection = { [weak self] in self?.controller?.forgetSpokenDirection() }
        cues.currentHold = { [weak self] in self?.currentHold }
        cues.isReady = { [weak self] in self?.readyToAnnounce == true }
        cues.onLog = { [weak self] in self?.log("~ \($0)") }
        link.onFeedback = { [weak self] in self?.raise($0) }
        link.onOpenJawsFirst = { [weak self] in self?.showOpenJawsFirst() }
        link.onState = { [weak self] in self?.stateArrived($0) }
        link.onWelcome = { [weak self] in self?.welcomed(session: $0) }
        link.onGripping = { [weak self] _ in self?.refreshOperating() }
        link.onAction = { [weak self] in self?.fromServer($0) }
        link.onLog = { [weak self] in self?.log($0) }
        link.onCatchingUp = { [weak self] in
            // Set only on a change: this runs 30 times a second and every write redraws the readout.
            if self?.catchingUp != $0 {
                self?.catchingUp = $0
                self?.refreshOperating()
            }
        }
        link.onServerStop = { [weak self] in self?.pendingServerCause = StopCause(serverReason: $0) }
        link.onStopSeen = { [weak self] in self?.stopEpoch += 1 }
        link.onWristStartSent = { [weak self] in self?.controller.wristStartSent() }
        // A close that waited and never went out closed nothing: it is neither told nor watched.
        link.onGripperStartDropped = { [weak self] in if $0 == .closed { self?.graspCloseWaiting = nil } }
        link.onSimulatorLevel = { [weak self] in self?.simulatorLevelChanged(from: $0, to: $1) }
        link.onTranslationStartSent = { [weak self] in
            self?.controller.spokenStartSent(atMs: $0, steered: $1, coordinatedHeight: $2)
        }
        link.onMonitorEvents = { [weak self] in self?.controller.spokenMonitorEvents($0) }
        link.onHoldEndedByServer = { [weak self] in self?.controller.serverEndedHold(reason: $0) }
        controller = OperatingController(
            model: self, mode: mode, hand: hand, constants: profile.inputConstants, assist: assist, now: inputClock
        )
        guideAidsChanged()
        link.anyAidOn = anyAidOn
        // UI tests only: `-startConnected YES` marks the link live without navigating,
        // so the launch route stays put and control input is accepted.
        if UserDefaults.standard.bool(forKey: "startConnected") { session.state.markConnected() }
        // UI tests only: `-startBlocked YES` starts with commands blocked, as a slow live link does.
        // The built-in demo has no latency of its own, so there is no other way to reach that state without a server.
        if UserDefaults.standard.bool(forKey: "startBlocked") { session.state.commandsBlocked = true }
        // UI tests only: `-startConnectionLost YES` starts as a dropped live link leaves things, with the notice on S1.
        // The built-in demo cannot drop its link.
        if UserDefaults.standard.bool(forKey: "startConnectionLost") {
            session.state.markDisconnected()
            session.state.connectionLost = true
        }
        // A setting from before practice stopped being one.
        UserDefaults.standard.removeObject(forKey: Self.liveLinkKey)
        follow(PoseTracker.shared)
        controller.startTicking()
        let center = NotificationCenter.default
        lifecycleObservers = [
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) {
                [weak self] _ in self?.activeChanged(false)
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) {
                [weak self] _ in self?.activeChanged(true)
            },
        ]
        refreshOperating()
    }

    deinit {
        voiceResume?.cancel()
        axisRecognizer.stop()
        for observer in lifecycleObservers { NotificationCenter.default.removeObserver(observer) }
    }

    /// The launch is on the real server, except when a UI test passes `-liveLink NO` for practice.
    static func launchesOnTheRealServer(_ defaults: UserDefaults = .standard) -> Bool {
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        return arguments[liveLinkKey] == nil || defaults.bool(forKey: liveLinkKey)
    }

    // MARK: Operating screen intents

    /// The operating screen's size, safe-area insets and the system's corner, in points, whenever they change. A new
    /// width or height (a fold or an unfold) ends every move first; new insets or a new corner alone do not.
    func surfaceChanged(
        width: Double, height: Double, safeTop: Double, safeBottom: Double, corner: SurfaceLayout.Rect? = nil
    ) {
        let layout = SurfaceLayout(
            width: width, height: height, safeTop: safeTop, safeBottom: safeBottom, systemCorner: corner,
            constants: profile.inputConstants
        )
        guard layout != surfaceLayout else { return }
        recordSurface(layout, was: surfaceLayout)
        if let old = surfaceLayout, old.width != width || old.height != height { controller.surfaceResized() }
        surfaceLayout = layout
        controller.layoutChanged(layout)
        refreshOperating()
    }

    /// The operating screen's new size, insets or corner and the size before, for the record. At most 20 lines a minute,
    /// so a size that changes frame by frame is not written frame by frame.
    private func recordSurface(_ new: SurfaceLayout, was old: SurfaceLayout?) {
        guard sessionRecord.url != nil, let skipped = surfaceLines.admit(at: controller.now()) else { return }
        let interface = InterfaceReading.name(interfaceOrientation())
        let hinge = hinge
        sessionRecord.noteLater {
            let was = old.map(Self.sizeWords) ?? "none"
            let top = RecordNumber.fixed(new.safeTop, 1)
            let bottom = RecordNumber.fixed(new.bottomSafeArea.height, 1)
            let corner = new.systemCorner.map(Self.rectWords) ?? "none"
            return "surface size=\(Self.sizeWords(new)) was=\(was) safe_top=\(top) safe_bottom=\(bottom)"
                + " corner=\(corner) interface=\(interface) \(hinge.words) skipped=\(skipped)"
        }
    }

    /// The fold's report changed. Written to the phone's record when its status is a new one; nothing else reads it.
    func hingeChanged(_ reading: HingeReading) {
        let old = hinge
        hinge = reading
        guard old.status != reading.status || hingeSince == nil else { return }
        let now = controller.now()
        let lasted = hingeSince.map { RecordNumber.fixed(now - $0, 3) } ?? "none"
        hingeSince = now
        guard sessionRecord.url != nil, let skipped = hingeLines.admit(at: now) else { return }
        let screen = screenWords()
        sessionRecord.noteLater {
            "hinge status=\(reading.status) deg=\(reading.degreesWords) was=\(old.status) for_s=\(lasted)"
                + " \(screen) skipped=\(skipped)"
        }
    }

    /// `screen=951.0x669.0 interface=portrait`, for the record; `screen=none` before the operating screen's first size.
    private func screenWords() -> String {
        let screen = surfaceLayout.map(Self.sizeWords) ?? "none"
        return "screen=\(screen) interface=\(InterfaceReading.name(interfaceOrientation()))"
    }

    private static func sizeWords(_ layout: SurfaceLayout) -> String {
        RecordNumber.fixed(layout.width, 1) + "x" + RecordNumber.fixed(layout.height, 1)
    }

    /// `867.0,0.0,84.0,124.0`: x, y, width and height.
    private static func rectWords(_ rect: SurfaceLayout.Rect) -> String {
        [rect.x, rect.y, rect.width, rect.height].map { RecordNumber.fixed($0, 1) }.joined(separator: ",")
    }

    /// The operating screen: where the guide's view from above is drawn, or nil when it is not.
    func guidePanelChanged(_ rect: SurfaceLayout.Rect?) {
        guard rect != guidePanelRect else { return }
        guidePanelRect = rect
    }

    func guideBehindChanged(_ rect: SurfaceLayout.Rect?) {
        guideBehindRect = rect
    }

    /// One raw touch on the operating screen, with `UITouch.timestamp`.
    func touch(_ sample: TouchSample, at time: TimeInterval) {
        recordTouch(sample, at: time)
        controller.touch(sample, at: time)
    }

    func setPrecisionPanelOpen(_ open: Bool) {
        controller.setPrecisionPanelOpen(open)
    }

    func setPanelPage(_ page: PanelPage) { controller.setPanelPage(page) }
    func wristButtonDown(_ button: WristButton) { controller.wristButtonDown(button) }
    func wristButtonUp(_ button: WristButton) { controller.wristButtonUp(button) }
    func wristButtonSlipped(_ button: WristButton) { controller.wristButtonSlipped(button) }

    /// Buttons mode: a finger came down on `button`.
    func buttonDown(_ button: ButtonID) {
        controller.buttonDown(button)
    }

    /// Buttons mode: the finger lifted, the touch was cancelled, or the finger slid off `button`.
    func buttonUp(_ button: ButtonID) {
        controller.buttonUp(button)
    }

    /// The finger slid off the button: its hold ends, but the finger is still down until `buttonUp`.
    func buttonSlipped(_ button: ButtonID) {
        controller.buttonSlipped(button)
    }

    /// Buttons mode: the Fine / Coarse switch. Refused while a button is down.
    func selectSpeed(_ speed: ButtonSpeed) {
        controller.selectSpeed(speed)
    }

    /// Practice without a robot: the built-in demo. Never the default and never kept across launches; no message
    /// reaches any server while it runs. Refused while the robot is in emergency stop.
    func startPractice() {
        switchLink(live: false)
    }

    /// Back to the real server at the saved address. Refused while the robot is in emergency stop.
    func leavePractice() {
        switchLink(live: true)
    }

    /// What Connect and Settings say while practice is refused for the latched stop. An owed STOP has reached no robot
    /// yet (J7): the robot is not stopped then, and the way out starts with connecting. Reconnect's unconfirmed stop is
    /// not said to have stopped the robot either: only that it goes out again on connecting.
    var practiceBlockedReason: LocalizedStringKey {
        if stopCause == .reconnect, pressedStop == .owed || pressedStop == .sent {
            return "settings.practice_blocked_unconfirmed"
        }
        return stopOwed ? "settings.practice_blocked_unsent" : "settings.practice_blocked"
    }

    /// Drops the current link and starts the other, so no session spans both.
    private func switchLink(live: Bool) {
        guard live != session.state.liveLink, !session.state.emergencyStop else { return }
        link.closeQuietly()
        session.state.liveLink = live
        if live, session.state.serverAddress.isEmpty,
            let saved = UserDefaults.standard.string(forKey: Self.serverAddressKey)
        {
            session.state.serverAddress = saved
        }
        send(.switchLink)
    }

    var voiceAxisLabel: String {
        if let failure = voiceAxisFailure {
            switch failure {
            case .permission: return L10n.string("voice.error.permission")
            case .unavailable: return L10n.string("voice.error.unavailable")
            case .audio: return L10n.string("voice.error.audio")
            case .interrupted: return L10n.string("voice.error.interrupted")
            case .unsupportedTool: return L10n.string("voice.error.unsupported_tool")
            }
        }
        if let axis = voiceAxisSession.axis {
            switch axis {
            case .height: return L10n.string("voice.axis.height")
            case .foreAft: return L10n.string("voice.axis.fore_aft")
            case .leftRight: return L10n.string("voice.axis.left_right")
            }
        }
        return L10n.string(voiceAxisSession.enabled ? "voice.listening" : "voice.enable")
    }

    func toggleVoiceAxis() {
        if voiceAxisSession.enabled { disableVoiceAxis(reason: "operator_disabled"); return }
        guard voiceInputIdle else { raise(.refused(.letGoFirst)); return }
        guard session.state.liveLink, link.toolCalibrationID != nil else {
            voiceAxisFailure = .unsupportedTool
            return
        }
        voiceAxisFailure = nil
        voiceAxisSession.enable()
        voiceRecord("enabled")
        resumeVoiceListening()
    }

    func disableVoiceAxis(reason: String) {
        guard voiceAxisSession.enabled else { return }
        voiceAxisSession.disable()
        voiceResume?.cancel()
        voiceResume = nil
        axisRecognizer.stop()
        cues.cancelVoiceAxisConfirmation()
        controller?.selectTranslationAxis(nil)
        voiceRecord("disabled", ["reason": reason])
    }

    private var voiceInputIdle: Bool {
        guard let controller else { return false }
        return !controller.isEngaged && !controller.arbiter.isHoldingAnInput
            && controller.buttons.down.isEmpty
            && !controller.precisionPanelOpen && !session.state.armMoving && !session.state.wristMoving
            && session.state.gripperMoving == nil
    }

    private var voiceMayListen: Bool {
        speechActive && voiceInputIdle && !cues.hasAudio && modeSetting != .buttons
            && OperatingController.operatingRoutes.contains(session.route)
            && session.state.connected && !session.state.emergencyStop && !session.state.commandsBlocked
            && !link.resetPending && serverState?.simBusy != true && link.toolCalibrationID != nil
    }

    private func suspendVoiceListening() {
        guard voiceAxisSession.enabled else { return }
        voiceResume?.cancel()
        voiceResume = nil
        if voiceAxisSession.listeningEpoch != nil {
            voiceAxisSession.suspend()
            axisRecognizer.stop()
            voiceRecord("capture_suspended")
        }
    }

    private func resumeVoiceListening() {
        guard voiceAxisSession.enabled, voiceAxisSession.listeningEpoch == nil,
            voiceResume == nil, voiceMayListen
        else { return }
        let resume = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.voiceResume = nil
            guard self.voiceMayListen, let epoch = self.voiceAxisSession.beginListening() else { return }
            self.voiceRecord("capture_requested", ["epoch": epoch])
            self.axisRecognizer.start(epoch: epoch, language: SpeechText.voiceLanguage())
        }
        voiceResume = resume
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: resume)
    }

    private func voiceRecognition(epoch: Int, event: AxisSpeechEvent) {
        guard voiceAxisSession.listeningEpoch == epoch else { return }
        switch event {
        case .listening:
            voiceRecord("capture_started", ["epoch": epoch])
        case .reachedLimit:
            // Sent for the voice check's vocabulary only.
            break
        case .transcript(let text, let final, let captured):
            let now = controller.now()
            let inputIdle = voiceInputIdle
            guard
                let axis = voiceAxisSession.accept(
                    text, final: final, epoch: epoch, capturedAt: captured, now: now, inputIdle: inputIdle)
            else {
                if final {
                    let age = now - captured
                    voiceRecord(
                        "selection_rejected",
                        [
                            "epoch": epoch,
                            "input_idle": inputIdle,
                            "phrase_matched": TranslationAxis.recognized(text) != nil,
                            "capture_age_s": age.isFinite ? String(format: "%.3f", age) : "invalid",
                        ])
                }
                return
            }
            axisRecognizer.stop()
            controller.selectTranslationAxis(axis)
            voiceRecord("axis_selected", ["axis": axis.rawValue, "epoch": epoch, "capture_uptime_s": captured])
            raise(.voiceAxis(axis))
            resumeVoiceListening()
        case .ended:
            voiceAxisSession.suspend()
            voiceRecord("capture_ended", ["epoch": epoch])
            resumeVoiceListening()
        case .failed(let failure):
            disableVoiceAxis(reason: "recognition_" + failure.rawValue)
            voiceAxisFailure = failure
        }
    }

    // MARK: Voice check

    /// Settings → Aids → Voice → Voice fine control (test), kept across launches. Off by default.
    var voiceCheckOn: Bool {
        get { voiceCheck.on }
        set { setVoiceSwitch(.check, on: newValue) }
    }

    /// Settings → Aids → Voice → Voice fine control, kept across launches. Off by default; offered only with a profile that
    /// has a `voice` section.
    var voiceControlOn: Bool {
        get { voiceControl.on }
        set { setVoiceSwitch(.control, on: newValue) }
    }

    /// Settings → Aids → Voice → 「連續聆聽」, kept across launches. On by default; it counts only while voice fine control
    /// is on.
    var voiceContinuousOn: Bool {
        get { voiceControl.continuous }
        set {
            voiceControl.setContinuous(newValue)
            recordSettings()
        }
    }

    /// Turns one of the two voice switches. Only one can be on: turning one on first turns the other off (its listen
    /// is cancelled), then this one on, as one change of the listener, so readiness is kept and nothing is asked twice.
    /// Each switch records its own change. `save` false only for tests.
    func setVoiceSwitch(_ which: VoiceListenUser, on: Bool, save: Bool = true) {
        // Without a `voice` section the feature cannot be turned on, so the check is left as it is.
        if which == .control, on, !voiceControl.available { return }
        voiceListener.change {
            switch which {
            case .check:
                if on { voiceControl.setOn(false, save: save) }
                voiceCheck.setOn(on, save: save)
            case .control:
                if on { voiceCheck.setOn(false, save: save) }
                voiceControl.setOn(on, save: save)
            }
        }
        recordSettings()
    }

    /// A listen, whoever it is for, starts and goes on only while input is idle, as the hidden axis control does, on
    /// an operating route, with the app in front and none of its own cues playing.
    var voiceListenAllowed: Bool {
        speechActive && voiceInputIdle && !cues.hasAudio && OperatingController.operatingRoutes.contains(session.route)
    }

    /// Ends the listen in progress, whichever user it is for, uncounted and handing back nothing: also from the
    /// controller, for a camera stop and a scene reset, beside the hidden axis control's own stop for them.
    func cancelVoiceListen(reason: VoiceControlModel.CancelReason) {
        voiceCheck.cancel(reason: reason.rawValue)
        voiceControl.cancel(reason: reason)
    }

    /// The operating screen went away: the panel closes, and that is no operator's press (a spoken hold ends for
    /// leaving the screen, not as a finger's input), the fingers it saw on the top band and the gear are forgotten,
    /// then the voice check leaves and a listen in progress ends uncounted, and voice fine control shows nothing.
    func operatingScreenLeft() {
        controller.screenLeft()
        voiceCheck.leave(reason: "left_screen")
        voiceControl.cancel(reason: .leftScreen)
        voiceControl.clear()
    }

    // MARK: Voice fine control

    /// The operating screen draws voice fine control's microphone: the feature ready to listen (a `voice` section,
    /// the switch on, the phone ready, the launch having got the recording category), a phone mode, the link up, no
    /// release and no reconnect offered, the state not stopped, simulator stalled or simulator paused, the camera not
    /// interrupted (the controller's mark), the fine panel closed, and no `-voiceEntry YES`. One predicate, asked again
    /// wherever the display is brought up to date; when it turns false a listen in progress is cancelled.
    var voiceControlDrawn: Bool {
        guard let controller else { return false }
        return Self.voiceControlDrawn(
            operating, ready: voiceControl.readyToListen, voiceEntry: voiceEntryShown,
            cameraStopped: controller.isCameraStopped, panelOpen: controller.precisionPanelOpen)
    }

    /// The predicate itself, from the display and the facts the display does not carry.
    static func voiceControlDrawn(
        _ display: OperatingDisplay, ready: Bool, voiceEntry: Bool, cameraStopped: Bool, panelOpen: Bool
    ) -> Bool {
        guard ready, !voiceEntry, !cameraStopped, !panelOpen, display.mode != .buttons, display.linkUp,
            !display.precisionPanelOpen,
            // The design's rule: no release or reconnect offered. The stopping states below cover both today.
            !OperatingWords.offersRelease(display), !OperatingWords.offersReconnect(display)
        else { return false }
        switch display.state {
        case .stopped, .simulatorStalled, .simulatorPaused: return false
        default: return true
        }
    }

    /// A hold that is not a spoken one was engaged at the last refresh.
    @ObservationIgnored private var handHoldEngaged = false

    /// Brought up to date with the display: the control gone cancels a listen and clears the result; a hold that is
    /// not a spoken one clears it as it starts, so a result newer than that start, such as the door's "Let go first."
    /// for a command that met the hold, stays while the hold lasts. A result that says to let go first returns to
    /// ready once nothing is held.
    private func refreshVoiceControl() {
        let handHold = operating.engaged != nil && controller?.spokenHoldLive != true
        let handHoldStarted = handHold && !handHoldEngaged
        handHoldEngaged = handHold
        guard voiceControl.on else { return }
        voiceControl.rotateExample()
        if !voiceControlDrawn {
            voiceControl.cancel(reason: .controlGone)
            voiceControl.clear()
        } else if handHoldStarted {
            voiceControl.clear()
        } else if controller?.holdsAnything == false {
            voiceControl.nothingHeld()
        }
        guard voiceControl.sessionOn, let controller else { return }
        let held = controller.holdsAnything
        if held || !voiceInputIdle { voiceControl.handActive() }
        if voiceControl.idleLimitReached { return voiceControl.endSession(.idle) }
        // In a session a finger resting on the gear or the top band also ends a listen, not only an input.
        if held, voiceControl.listening { voiceControl.cancel(reason: .input) }
        voiceControl.resumeIfDue()
    }

    /// What keeps a continuous-listening session from listening now, in the order the design asks: the control gone
    /// (no pause: the refresh ends the session), something held, the app's own audio, the rest of the gate, a press in
    /// progress, the last stop unanswered (the door's own barrier).
    private func voiceSessionBlocker() -> VoiceControlModel.Blocker? {
        guard voiceControlDrawn, let controller else { return .gone }
        if controller.holdsAnything { return .held }
        if cues.hasAudio { return .audio }
        if !voiceListenAllowed { return .gate }
        if voiceControl.pressInProgress { return .press }
        if session.state.liveLink,
            !link.lastStopAnswered || (link.positionsReported && !link.armHeardAfterLastStop)
        {
            return .stopUnanswered
        }
        return nil
    }

    /// Takes the phone's pose events from `tracker`: the shared one, or a test's own over a stand-in session.
    func follow(_ tracker: PoseTracker) {
        tracker.onFrame = { [weak self] camera, time in self?.poseFrame(camera, at: time) }
        tracker.onInterruption = { [weak self] in self?.controller.cameraInterrupted($0) }
        tracker.onRun = { [weak self] in self?.controller.trackerRan(at: $0) }
        tracker.onFailed = { [weak self] in self?.controller.cameraFailed() }
        tracker.onFailureChanged = { [weak self] in
            self?.cameraFailure = $0
            self?.refreshOperating()
        }
        tracker.onTrouble = { [weak self] in self?.trackingChanged($0) }
        tracker.onRecord = { [weak record = sessionRecord] in record?.note($0) }
        cameraFailure = tracker.failure
        trackingGap = tracker.trouble.map { TrackingGap($0, sinceMs: nowMs()) }
    }

    /// The tracker's reason for having no pose changed, or it has one again or rests (nil). A new reason goes on with
    /// the same gap.
    private func trackingChanged(_ trouble: TrackingTrouble?) {
        if let trouble {
            if trackingGap == nil { trackingGap = TrackingGap(trouble, sinceMs: nowMs()) }
            trackingGap?.why = trouble
        } else {
            trackingGap = nil
        }
        refreshOperating()
    }

    /// Runs `work` on the main queue after `seconds`; the returned closure cancels it.
    static func mainQueueLater(_ seconds: TimeInterval, _ work: @escaping () -> Void) -> () -> Void {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
        return { item.cancel() }
    }

    /// A continuous-listening session is on: the controller's step makes any lift of the microphone end it.
    var voiceSessionOn: Bool { voiceControl.sessionOn }

    /// The touch went down on voice fine control's microphone.
    func voiceControlDown() {
        guard voiceControlDrawn else { return }
        controller.voiceControlDown()
        voiceControl.pressBegan()
    }

    /// The touch ended inside voice fine control's microphone while it is drawn. A control that vanished under the
    /// finger starts nothing.
    func voiceControlLift() {
        guard voiceControlDrawn else { return voiceControl.pressEnded() }
        controller.voiceControlLift { [weak self] in
            self?.voiceControl.pressEnded()
            self?.voiceControlLifted($0)
        }
    }

    /// The touch on voice fine control's microphone ended some other way: off the control, cancelled by the system, or
    /// with the control gone. A session goes on and listens again; outside one nothing changes.
    func voiceControlTouchEnded() {
        voiceControl.pressEnded()
        voiceControl.resumeIfDue()
    }

    /// The controller's step judges a lift: a listen in progress is cancelled, something held says let go first, a
    /// gate that does not hold says not now, else a listen starts.
    func judgeVoiceLift(holding: Bool) -> OperatingController.VoiceLift {
        if voiceControl.listening { return .cancel }
        if holding { return .held }
        return voiceListenAllowed ? .start : .notNow
    }

    /// Acts on the lift once the controller's queue has drained. A start asks the control, the held test and the gate
    /// again: if one no longer holds, nothing starts. The control gone shows and plays nothing; something held says let
    /// go first; the gate says not now.
    private func voiceControlLifted(_ lift: OperatingController.VoiceLift) {
        switch lift {
        case .nothing: return
        case .cancel: voiceControl.cancel(reason: .tappedAgain)
        case .held: voiceControl.refusePress(.held)
        case .notNow: voiceControl.refusePress(.gate)
        case .start:
            guard voiceControlDrawn else { return voiceControl.refusePress(.controlGone) }
            guard !controller.holdsAnything else { return voiceControl.refusePress(.held) }
            guard voiceListenAllowed else { return voiceControl.refusePress(.gate) }
            voiceControl.listen()
        }
    }

    /// The voice check events that also go out as telemetry, when the link's telemetry is on: each try, each listen
    /// that could not start, each redo, each restart and the summary, so a reader of the server's log can rebuild the
    /// check.
    static let voiceCheckTelemetry: Set<String> = ["try", "not_started", "redo", "restart", "summary"]

    /// Each voice check event goes to the phone's diagnostic record; tries, listens that could not start, redos,
    /// restarts and the summary also go out as telemetry, as kind `voice_check_<event>`.
    private func voiceCheckRecord(_ kind: String, _ details: [String: Any]) {
        sessionRecord.note(
            "voice_check " + kind + " " + details.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))
        if Self.voiceCheckTelemetry.contains(kind) {
            experimentTiming.event(kind: "voice_check_" + kind, details: details)
        }
        onVoiceCheckEvent?(kind, details)
    }

    /// Tests: every voice check event, as recorded.
    @ObservationIgnored var onVoiceCheckEvent: ((String, [String: Any]) -> Void)?

    /// Each voice control event (`switch`, `readiness`) goes to the phone's diagnostic record as
    /// `voice_control <event> k=v...`.
    private func voiceControlRecord(_ kind: String, _ details: [String: Any]) {
        sessionRecord.note(
            "voice_control " + kind + " " + details.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))
        onVoiceControlEvent?(kind, details)
    }

    /// Tests: every voice control event, as recorded.
    @ObservationIgnored var onVoiceControlEvent: ((String, [String: Any]) -> Void)?

    /// The listen events of voice fine control that also go out as telemetry, kind `voice_listen_<event>`, when the
    /// link's telemetry is on.
    static let voiceListenTelemetry: Set<String> = ["not_started", "ended", "outcome"]

    /// Each listen event of voice fine control goes to the phone's diagnostic record as `voice_listen <event> k=v...`;
    /// a listen that could not start, each ending and each outcome also go out as telemetry.
    private func voiceListenRecord(_ kind: String, _ details: [String: Any], telemetry: Bool = true) {
        sessionRecord.note(
            "voice_listen " + kind + " " + details.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))
        if telemetry, Self.voiceListenTelemetry.contains(kind) {
            experimentTiming.event(kind: "voice_listen_" + kind, details: details)
            onVoiceListenTelemetry?(kind, details)
        }
        onVoiceListenEvent?(kind, details)
    }

    /// Tests: every listen event of voice fine control, as recorded.
    @ObservationIgnored var onVoiceListenEvent: ((String, [String: Any]) -> Void)?

    /// Tests: every listen event of voice fine control that goes out as telemetry when the link's telemetry is on.
    @ObservationIgnored var onVoiceListenTelemetry: ((String, [String: Any]) -> Void)?

    /// The session events that also go out as telemetry, kind `voice_session_<event>`, when the link's telemetry is on;
    /// a set of their own, apart from the listens'.
    static let voiceSessionTelemetry: Set<String> = ["started", "ended"]

    /// Each continuous-listening session event goes to the phone's diagnostic record as `voice_session <event> k=v...`;
    /// its start and end also go out as telemetry.
    private func voiceSessionRecord(_ kind: String, _ details: [String: Any]) {
        sessionRecord.note(
            (["voice_session", kind] + details.map { "\($0.key)=\($0.value)" }.sorted()).joined(separator: " "))
        if Self.voiceSessionTelemetry.contains(kind) {
            experimentTiming.event(kind: "voice_session_" + kind, details: details)
        }
        onVoiceSessionEvent?(kind, details)
    }

    /// Tests: every session event of voice fine control, as recorded.
    @ObservationIgnored var onVoiceSessionEvent: ((String, [String: Any]) -> Void)?

    // MARK: Spoken moves

    /// Each event of the spoken door, `accepted`, `refused` and `ended`, goes to the phone's diagnostic record as
    /// `voice_move <event> k=v...` and out as telemetry, kind `voice_move_<event>`, when the link's telemetry is on.
    /// The text, the tests' hook and voice fine control are all told from the one typed event.
    func spokenRecord(_ event: SpokenEvent) {
        writeSpokenRecord(event.kind, event.details)
        voiceControl.doorSaid(event)
    }

    /// The record of the lift after a refused spoken move (`OperatingController.startLift`): the same lines and fields
    /// as a spoken move's, with its own command code. Voice fine control is not told: no phrase handed it over.
    func liftRecord(_ kind: String, _ details: [String: Any]) { writeSpokenRecord(kind, details) }

    /// Why the link would refuse the lift's hold now, when it asks as it does for a pad button: with a tool calibration
    /// (`LiveLinkController.startBodyHold`); nil otherwise. The lift waits for it to pass instead of starting into the
    /// refusal, which the pad's refusal cue would tell.
    var liftStartRefusal: Refusal? {
        session.state.liveLink && link.toolCalibrationID != nil ? link.padStartRefusal : nil
    }

    private func writeSpokenRecord(_ kind: String, _ details: [String: Any]) {
        sessionRecord.note(
            "voice_move " + kind + " " + details.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))
        experimentTiming.event(kind: "voice_move_" + kind, details: details)
        onSpokenEvent?(kind, details)
    }

    /// Tests: every spoken door event, as recorded.
    @ObservationIgnored var onSpokenEvent: ((String, [String: Any]) -> Void)?

    /// The clock the link dates states by, which spoken moves are judged on.
    func clockMs() -> Int { nowMs() }

    /// The newest arm state's steered point, dated by its arrival, for the running spoken move; nil in practice and
    /// before the first.
    var spokenReading: SpokenStep.Reading? {
        guard session.state.liveLink, let reading = link.steeredReading else { return nil }
        return SpokenStep.Reading(arrivedAtMs: reading.arrivedAtMs, point: reading.point)
    }

    /// The newest jaw reading, dated by its arrival, for the running spoken jaw hold; nil in practice and before one.
    var spokenJawReading: SpokenJaw.Reading? {
        guard session.state.liveLink, let reading = link.newestJawReading else { return nil }
        return SpokenJaw.Reading(arrivedAtMs: reading.arrivedAtMs, value: reading.value)
    }

    /// A move phrase is near enough the target: the pinch point of the newest state that reports `tool_pos` or
    /// `ee_pos` and the target that state reports, both in the base frame, are at most `voice.near_target_m` apart
    /// across the table (the two axes that are not up). The pinch point is the reported `tool_pos`, or, without it,
    /// estimated from `ee_pos` as the guide does. True when there is no such state, it reports no target, it is not
    /// fresh (the blocked rule's freshness), or in practice: no gate then.
    func spokenMoveNearTarget(_ voice: VoiceProfile) -> Bool {
        guard session.state.liveLink, let newest = link.newestPositioned,
            nowMs() - newest.arrivedAtMs <= profile.blocked.freshMs, let object = newest.state.object
        else { return true }
        let state = newest.state
        let pinch: SIMD3<Float>
        if let tool = state.toolPoint {
            pinch = SIMD3<Float>(tool)
        } else if let gripper = state.endEffector {
            pinch =
                profile.pinchPoint(
                    gripper: SIMD3<Float>(gripper), tool: nil, flexDeg: state.wristFlexDeg, rollDeg: state.wristRollDeg
                ).point
        } else {
            return true
        }
        var across = SIMD3<Double>(pinch) - SIMD3<Double>(profile.inBase(world: SIMD3<Float>(object)))
        across[profile.frames.up.axis.index] = 0
        return simd_length(across) <= voice.nearTargetM
    }

    /// The spoken door is carrying a jaw start for `target` (nil once it is carried): `send` lets that start through
    /// with the panel open, and one the link cannot send is noted for the door to end (`spokenJawNotSent`).
    func spokenJawStart(_ target: GripperState?) {
        pendingSpokenJaw = target
        if target != nil { spokenJawNotSent = false }
    }

    /// The link could not send the spoken jaw start just carried; the session still holds it, as it holds a press.
    @ObservationIgnored private(set) var spokenJawNotSent = false

    /// Why the link did not start the spoken hold just asked for; nil when it gave no reason. Read once.
    func takeSpokenStartRefusal() -> Refusal? {
        defer { spokenStartRefusal = nil }
        return spokenStartRefusal
    }

    /// The device's recogniser for the table's phrases, or under `-voiceCheckHears <text>` or `-voiceControlHears
    /// <text>` a stand-in that hears it (the two share one listener, so one recogniser), or under
    /// `-voiceControlSilent YES` a stand-in that listens and hears nothing until it is stopped.
    /// It prepares no audio: the launch set the category. `system`: tests stand in for the system's steps of a listen.
    static func voiceCheckRecognizer(system: AxisSpeechSystem = .device) -> AxisSpeechRecognizing {
        let defaults = UserDefaults.standard
        if let text = defaults.string(forKey: "voiceCheckHears") ?? defaults.string(forKey: "voiceControlHears") {
            return ScriptedVoiceRecognizer(hears: text)
        }
        if defaults.volatileDomain(forName: UserDefaults.argumentDomain)["voiceControlSilent"] as? String == "YES" {
            return ScriptedVoiceRecognizer(hears: nil)
        }
        return AxisSpeechRecognizer(vocabulary: .voiceCommands, preparesAudio: false, system: system)
    }

    /// The device's permissions, or under `-voiceControlReadiness` or `-voiceCheckReadiness`
    /// `ready|refused|unsupported` a fixed answer (the two share one listener, so one readiness).
    private static func voiceCheckAccess() -> VoiceCheckAccessing {
        let defaults = UserDefaults.standard
        let named = defaults.string(forKey: "voiceControlReadiness") ?? defaults.string(forKey: "voiceCheckReadiness")
        if let fixed = named.flatMap(VoiceCheckReadiness.init) {
            return FixedVoiceCheckAccess(fixed)
        }
        return SystemVoiceCheckAccess()
    }

    private func voiceRecord(_ kind: String, _ details: [String: Any] = [:]) {
        sessionRecord.note(
            "voice " + kind + " " + details.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))
        experimentTiming.event(kind: "voice." + kind, details: details)
        onVoiceEvent?(kind, details)
    }

    // MARK: Raw inputs from the device

    /// A volume key's capture event: `down` for began, false for ended or cancelled. `cancelled`: the system took the
    /// press back; it acts as a release does and only the record tells them apart.
    func keyEvent(_ key: InputKey, down: Bool, cancelled: Bool = false) {
        recordKey(key, down: down, cancelled: cancelled)
        experimentTiming.event(kind: "key_edge", details: ["key": String(describing: key), "down": down])
        if down {
            suspendVoiceListening()
            cancelVoiceListen(reason: .volumeKey)
        }
        controller.key(key, down: down)
        if !down { resumeVoiceListening() }
    }

    /// A press and a release are a line each, so a release that never comes shows. The times are when the events reached
    /// the app: `AVCaptureEvent` carries none of its own.
    private func recordKey(_ key: InputKey, down: Bool, cancelled: Bool) {
        guard sessionRecord.url != nil else { return }
        let now = controller.now()
        guard !down else {
            keyDownAt[key] = now
            sessionRecord.noteLater { "key \(key) down" }
            return
        }
        let held = keyDownAt.removeValue(forKey: key).map { (now - $0) * 1000 }
        sessionRecord.noteLater {
            "key \(key) up held_ms=\(held.map { RecordNumber.fixed($0, 0) } ?? "none")"
                + " end=\(cancelled ? "cancelled" : "released")"
        }
    }

    /// An ARKit frame: the camera's transform while tracking is normal, nil otherwise, and the frame's timestamp. Any
    /// frame, tracked or not, can show that the camera runs again after the app ran it.
    func poseFrame(_ camera: simd_float4x4?, at time: TimeInterval) {
        lastFrameAt = time
        controller.cameraFrame(stampedAt: time)
        cues.refreshReadiness()
        guard let camera else { disableVoiceAxis(reason: "tracking_lost"); return }
        controller.attitude(PhoneAttitude.portrait(cameraTransform: camera), at: time)
    }

    /// The app became active or left the active state (a call, the home screen, Control Center). Every hold ends, with
    /// its stop, on leaving; inputs held across it stay dead; the link's old latency probes are dropped.
    func activeChanged(_ active: Bool) {
        speechActive = active
        if active {
            voiceListener.appBecameActive()
        } else {
            voiceCheck.leave(reason: "app_inactive")
            voiceControl.cancel(reason: .appInactive)
        }
        cues.refreshReadiness()
        if !active { recordedTouches.removeAll() }
        controller.activeChanged(active)
        link.foregroundChanged(active)
        if !active {
            experimentTiming.event(kind: "app_suspended", details: [:])
            experimentTiming.reset()
        } else if link.isUp, let timingWelcome {
            experimentTiming.receive(
                type: "welcome", payload: timingWelcome,
                localMonotonicNs: DispatchTime.now().uptimeNanoseconds)
        }
    }

    func measurementTick() {
        experimentTiming.tick()
    }

    // MARK: What the input rules are told

    /// The facts of this moment for the input rules (§2.3 I-5, A-2g, I-8.3).
    func inputFacts() -> InputFacts {
        let s = session.state
        let settingsOpen = session.route == .s6
        let notReady = s.liveLink && (link.resetPending || serverState?.simBusy == true)
        var refusal: InputRefusal?
        if robotStopped(s) {
            refusal = .stopped
        } else if !s.connected || stopOwed {
            refusal = .noLink
        } else if settingsOpen {
            refusal = .settingsOpen
        } else if s.commandsBlocked {
            refusal = .slowLink
        } else if notReady {
            refusal = .wait
        } else if voiceAxisSession.enabled, voiceAxisSession.axis == nil {
            refusal = .wait
        }
        let camera = pose()
        var resetRefusal: InputRefusal?
        if controller.buttons.engaged != nil || controller.wristRamp != nil {
            // The input rules do not see the pad's holds, and the top band is dead while one runs (I-3).
            resetRefusal = .letGoFirst
        } else if !s.connected {
            resetRefusal = .noLink
        } else if settingsOpen {
            resetRefusal = .settingsOpen
        } else if notReady {
            resetRefusal = .wait
        }
        var facts = InputFacts(
            refusal: refusal,
            trackingRefusal: controller.isCameraStopped || camera == nil ? .notTracking : nil,
            translationRefusal: PhonePosture.of(camera) == .tilted ? .posture : nil,
            resetRefusal: resetRefusal,
            gripping: profile.recloseLoosensGrip && gripping,
            wrist: WristReadings(
                rollDeg: serverState?.wristRollDeg, flexDeg: serverState?.wristFlexDeg,
                flexAtResetDeg: profile.wrist.tiltCentreDeg(measuredAfterReset: flexAtReset)
            ),
            connectionUp: !s.liveLink || link.isUp || link.observerUp,
            attitudeFrame: controller.attitudeFrame
        )
        // Tap-to-go starts from where the arm was measured and judges a tap against the panel drawn; without it the
        // facts are version 1.0.1's. While the camera is stopped no key reaches the app and the screen says so, so a
        // move started then could not be seen or stopped with a key: the rules get no panel, and a touch on the guide
        // is what it was without tap-to-go.
        if assist.goTo != nil {
            facts.arm = armFix
            if !controller.isCameraStopped { facts.goPanel = goPanel }
        }
        return facts
    }

    /// The panel the input rules judge a tap against: where the screen reported the guide's view from above, with the
    /// projection, the work box and the table of the picture drawn there. Nil unless the guide is drawn and a tap on it
    /// may go: a phone mode, the task aid on, an arm reading, and the view reported. Buttons mode has no tap-to-go,
    /// though a screen in two halves draws the guide there too.
    private var goPanel: GoPanel? {
        guard operating.mode != .buttons, operating.taskAid, let picture = operating.guide, let rect = guidePanelRect
        else { return nil }
        return GoPanel(
            rect: rect, projection: picture.projection, boxLow: picture.workBoxLow, boxHigh: picture.workBoxHigh,
            tableHeight: Double(profile.tableHeight), behind: assist.views == nil ? nil : guideBehindRect)
    }

    /// Where the arm was last measured, for tap-to-go: the pinch point of the newest position either connection
    /// reported, how old it is, whether the link is pausing the hold, whether a position from after the server
    /// finished the last hold this phone ended has been heard, and the gripper link of the same position with whether
    /// the server reported the pinch point there, so that a move can follow how the pinch point turns about the
    /// gripper link. Nil before the server has reported one.
    private var armFix: ArmFix? {
        guard let state = link.newestArmState, let gripper = state.endEffector, let ageMs = link.newestArmAgeMs else {
            return nil
        }
        let pinch = profile.pinchPoint(
            gripper: SIMD3<Float>(gripper), tool: state.toolPoint.map { SIMD3<Float>($0) },
            flexDeg: state.wristFlexDeg, rollDeg: state.wristRollDeg)
        return ArmFix(
            pinch: SIMD3<Double>(pinch.point), ageS: Double(ageMs) / 1000, holdPaused: link.holdPaused,
            heardAfterLastStop: link.armHeardAfterLastStop, gripper: gripper, pinchReported: pinch.source == .reported)
    }

    /// The controller handled an input; what the screen draws may have changed.
    func inputsChanged() {
        refreshOperating()
        resumeVoiceListening()
        if voiceListener.user != nil, !voiceInputIdle { cancelVoiceListen(reason: .input) }
    }

    /// Starts the session's arm hold with its motion from `source`. `send(.holdArmStart)` alone starts a phone hold,
    /// as in version 1.0.1.
    func startArmHold(_ source: ArmSource) {
        pendingArmSource = source
        send(.holdArmStart)
        pendingArmSource = .phone
    }

    /// Buttons mode: a direction button's hold. The link streams the pad's ramp instead of the phone's movement.
    func startButtonTranslation() {
        startArmHold(.pad)
    }

    /// The fine panel's wrist button: a wrist hold whose angle the panel sets, with no phone rotation behind it. True
    /// when the hold started.
    func startPadWrist() -> Bool {
        pendingWristFromPad = true
        send(.wristStart)
        pendingWristFromPad = false
        return session.state.wristMoving
    }

    /// The input rules latched the arm hold: it goes on with no input held. Marks the link's hold as one nobody holds,
    /// so the endings the link causes are told as the follow's own, and plays the latch cue. False, and silent, when
    /// the session runs no arm hold: the start the latch came with was refused, and that refusal is what the operator
    /// heard.
    func armHoldBecameLoose() -> Bool {
        guard session.state.armMoving else { return false }
        if session.state.liveLink { link.holdIsLoose = true }
        raise(.drive(.latched))
        return true
    }

    /// Counts every stop that began: each STOP press, and each stop the server began on either connection, also
    /// while the stop is already latched here. A reset counted down from before a stop must not clear it.
    private(set) var stopEpoch = 0
    /// `stopEpoch` when a reset was asked for from the stop: its confirmation releases the stop only if no stop
    /// began since.
    private var resetFromStopEpoch: Int?

    /// The top band was held 2 s (§6.4): reset the scene. In the stop state the server's reset clears the stop
    /// once it confirms it (`sceneResetDone`), unless STOP is pressed again first; the practice link resets at once.
    /// `stopEpochAtStart` is `stopEpoch` when the countdown began: a stop since then makes this reset not go out.
    func runReset(stopEpochAtStart: Int? = nil) {
        if let start = stopEpochAtStart, start != stopEpoch {
            log("→ reset dropped: a stop began during its countdown")
            raise(.notReset)
            return
        }
        let s = session.state
        // A stopped simulator could never run the reset, and a server may clear its stop for one.
        if s.liveLink, link.simulatorStalled {
            log("→ reset refused: the simulator is not responding")
            raise(.refused(.simulatorStalled))
            return
        }
        guard s.liveLink else {
            send(.resetScene)
            perform(.sceneResetDone, fromServer: false)
            // In the stop state the first only asked for the reset and the confirmation released the stop; the reset
            // itself, which opens the jaws, runs now.
            if s.emergencyStop { send(.resetScene) }
            controller.sceneReset()
            raise(.ready)
            return
        }
        if s.emergencyStop {
            if link.resetScene() {
                resetFromStopEpoch = stopEpoch
                perform(.resetScene, fromServer: false)
            } else {
                raise(.notReset)
            }
        } else {
            send(.resetScene)
        }
    }

    func send(_ action: TeleopAction) {
        if controller?.precisionPanelOpen == true {
            let allowed: Bool
            switch action {
            // A spoken hold is let through only for its own owner: the door holds the move or the jaw hold.
            case .holdArmStart:
                allowed =
                    (pendingArmSource == .pad && controller.buttons.engaged?.direction != nil)
                    || (pendingArmSource.isSpoken && controller.spokenMove != nil)
            case .gripperStart(let target):
                allowed =
                    controller.buttons.engaged == (target == .open ? .open : .close)
                    || (pendingSpokenJaw == target && controller.spokenJaw?.target == target)
            case .wristStart:
                allowed = pendingWristFromPad && controller.wristRamp != nil
            default:
                allowed = true
            }
            if !allowed {
                raise(.refused(.letGoFirst))
                return
            }
        }
        if action == .stop { stopEpoch += 1 }
        // A reset is refused while anything is held: the operator lets go first.
        if action == .resetScene, Self.engaged(session.state) {
            log("→ \(action) refused: something is held")
            raise(.refused(.letGoFirst))
            return
        }
        // With the simulator not responding the server could never release its stop, or would release one nothing
        // holds: the stop stays latched here, and the press is felt, not spoken, since the screen already says why.
        if action == .releaseStop, session.state.liveLink, link.simulatorStalled {
            log("→ \(action) refused: the simulator is not responding")
            raise(.refused(.simulatorStalled))
            return
        }
        // Reconnect's owed stop may have reached the server unconfirmed: releasing it here would leave that server
        // stopped by nothing the phone still holds, and the stop would never be sent again. It is released once a
        // server has it. A STOP pressed with no link reached no server, so it may still be released here.
        if action == .releaseStop, session.state.emergencyStop, stopOwed, stopCause == .reconnect {
            log("→ \(action) refused: no server has confirmed Reconnect's stop")
            raise(.refused(.noLink))
            return
        }
        // §6.5: with a recorder, estop_reset would leave it off, so the release is not offered at all and the reset is
        // the way out of the stop. The screen shows no release then; this keeps the rule whatever sends it.
        if action == .releaseStop, session.state.emergencyStop, !stopExits.exits.contains(.releaseKeepScene) {
            log("→ \(action) refused: the recorder needs a reset")
            raise(.refused(.deadInput))
            return
        }
        perform(action, fromServer: false)
    }

    /// Plays an event's cue: felt, heard or both. Other parts raise their own here, as the input does for a dead
    /// input (`.refused(.deadInput)`) or a second close while gripping (`.limit(.alreadyGripping)`).
    func raise(_ event: FeedbackEvent) {
        // A wrist button's hold is told its limit once, whether the panel's own range or the server found it first.
        if case .limit(.wrist) = event, controller.wristRamp != nil, !controller.claimWristLimitCue() { return }
        if case .ready = event, session.state.liveLink, link.isUp, !session.state.connected, session.route == .s1 {
            readyAfterWelcome = true
            return
        }
        recordPosture(event)
        cues.raise(event)
        switch event {
        case .refused(let refusal):
            lastRefusal = (refusal, nowMs())
            if refusal == .notTracking { trackingGap?.tellNow = true }
        // A server's refusal of a start is shown as a refusal is, and its ending of a move nobody holds as that move's
        // ending; its ending of a hold someone holds, as a let-go, is not.
        case .serverRefusal(let refusalClass, accepted: false): lastServerRefusal = (refusalClass, false, nowMs())
        case .drive(.endedByServer(let refusalClass)): lastServerRefusal = (refusalClass, true, nowMs())
        // The operator's own ending and an arrival are not shown: the operator knows why.
        case .drive(.ended(let end)): lastEnded = (end, nowMs())
        case .takeSaved(let count): lastSaved = (count, nowMs())
        default: return
        }
        refreshOperating()
    }

    /// Why a phone move was refused, or a follow ended, for how the phone is held: what the rule read, for the record.
    /// Every such refusal and ending is raised, so one place covers them all. The pose read here is the one judged:
    /// frames arrive on the main thread, as this call does.
    private func recordPosture(_ event: FeedbackEvent) {
        let source: String
        switch event {
        case .refused(.posture): source = "refused"
        case .drive(.ended(.posture)): source = "ended"
        default: return
        }
        guard sessionRecord.url != nil else { return }
        let tilt = pose().map(PhonePosture.Tilt.init)
        let age = lastFrameAt.map { RecordNumber.fixed((controller.now() - $0) * 1000, 0) } ?? "none"
        let phone = "\(screenWords()) \(hinge.words)"
        sessionRecord.noteLater {
            "posture source=\(source) \(tilt?.words ?? PhonePosture.Tilt.noWords) frame_age_ms=\(age) \(phone)"
        }
    }

    /// The line under the moving state that says to open the jaws before moving in: shown only, never a cue.
    private func showOpenJawsFirst() {
        lastOpenJawsFirstAtMs = nowMs()
        refreshOperating()
    }

    /// The cues decided so far, newest last.
    var cueLog: [CueLogEntry] { cues.log }

    /// The simulator paused, stopped responding or runs again. A pause is only shown; not responding is said once, and
    /// so is the simulator coming back from it.
    private func simulatorLevelChanged(from before: SimStallDetector.Level, to after: SimStallDetector.Level) {
        if after == .notResponding {
            // The server's own newest state counts too: a stop it reports latches here a moment later.
            let stopped = (session.state.emergencyStop && !stopOwed) || link.serverSaysStopped
            raise(stopped ? .simulatorStalled : .simulatorStalledUnstopped)
        }
        if after == .running {
            if before == .notResponding { raise(.simulatorBack) }
            if let automatic = stopLatchedWhilePaused, session.state.emergencyStop {
                raise(
                    automatic
                        ? .simulatorAutoStopped
                        : .emergencyStop(.other, takeDiscarded: session.state.liveLink && narrator.stopDiscardsTake))
            }
            stopLatchedWhilePaused = nil
        }
        refreshOperating()
    }

    /// **Reconnect** while the simulator is not responding leaves the server stopped: a stop not latched yet is pressed
    /// here as STOP is, so it is recorded as sent, then confirmed, or owed when its connection closes first, and it goes
    /// out again after the next welcome. Only the cause differs: no alarm and no "you pressed stop".
    /// True when it sent an `estop`.
    @discardableResult
    func stopBeforeReconnect() -> Bool {
        guard session.state.liveLink, link.isOpen, !session.state.emergencyStop else { return false }
        log("link: Reconnect latches the stop and sends it before disconnecting")
        reconnectPressingStop = true
        defer { reconnectPressingStop = false }
        send(.stop)
        return true
    }

    /// **Reconnect**: the server is left stopped before the connection goes, then Connect opens. A stop sent now keeps
    /// the connection until the server confirms it, for at most `LiveLinkController.reconnectStopWaitMs`: closing at
    /// once could cancel the `estop` before it leaves. Closed before it was confirmed, by the wait's end or any other
    /// way, the stop is owed as any pressed STOP is.
    func reconnect() {
        guard !link.waitingToCloseAfterStop else { return }
        guard stopBeforeReconnect() else {
            leaveForConnect()
            return
        }
        link.whenStopConfirmed { [weak self] confirmed in
            guard let self else { return }
            if !confirmed { log("link: Reconnect's stop was not confirmed; it is sent again after the next welcome") }
            leaveForConnect()
        }
    }

    private func leaveForConnect() {
        send(.disconnect)
        send(.changeServer)
    }

    /// Live link only: opens the socket to the saved server, so standby is ready without a trip to the connect
    /// screen. Called at launch and when practice ends.
    func trySavedServer() {
        guard session.state.liveLink, !session.state.connected, !link.isOpen else { return }
        _ = link.connect(to: session.state.serverAddress)
    }

    /// UI tests only: `-quietCues YES` plays no sound, speech or haptics, which the simulator would put through the
    /// computer's speakers. The cue log still records every cue.
    static let quietCuesKey = "quietCues"

    /// Haptics, sounds and speech play on the device: not in the unit-test host, and not under `-quietCues YES`.
    static func playsCuesOnTheDevice(
        _ defaults: UserDefaults = .standard, environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        opensSavedServerAtLaunch(environment: environment) && !defaults.bool(forKey: quietCuesKey)
    }

    /// False when the app is only the host process of the unit tests. That launch reads whatever Real server
    /// setting and address the simulator has saved, and must never reach a live server.
    static func opensSavedServerAtLaunch(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["XCTestConfigurationFilePath"] == nil
    }

    /// S1 Connect. Fake link: connected at once. Live link: opens the socket; `linkUp` or `linkLost` follows.
    func connect() {
        guard session.state.liveLink else {
            send(.connect)
            return
        }
        // A new attempt is judged on its own: the last server's reason is not this one's.
        session.state.dismissal = nil
        let address = session.state.serverAddress
        if link.connect(to: address) {
            session.state.serverInputError = false
            UserDefaults.standard.set(address, forKey: Self.serverAddressKey)
        } else {
            session.state.serverInputError = true
        }
        refreshOperating()
    }

    /// Server-side changes. A server E-stop latches here too, but is not echoed back.
    private func fromServer(_ action: TeleopAction) {
        if action == .linkLost {
            experimentTiming.reset()
            timingWelcome = nil
        }
        if action == .stop, session.state.emergencyStop { return }
        if action == .sceneResetDone {
            // A server that counts no episodes says a reset only here: the attempt before it is over.
            graspSceneReset()
            // A stop that began after the reset was asked for is one the reset never meant to clear.
            if let asked = resetFromStopEpoch, asked != stopEpoch { session.state.resetClearsStop = false }
            resetFromStopEpoch = nil
        }
        if action == .linkLost, session.state.connected {
            let engaged = Self.engaged(session.state)
            holdEngagedAtLoss = engaged
            narrator.linkLost()
            raise(.linkLost(holdEngaged: engaged))
        }
        perform(action, fromServer: true)
        if case .linkUp = action, readyAfterWelcome {
            readyAfterWelcome = false
            if readyToAnnounce { raise(.ready) }
        }
    }

    /// A `state` from either connection.
    private func stateArrived(_ state: ServerState) {
        statesSeen += 1
        let wasResetting = serverState?.activity == .resetting
        if serverState != state { serverState = state }
        // A reset the server runs by itself, as after a success on a server that counts no episodes, ends the attempt.
        if state.activity == .resetting, !wasResetting { graspSceneReset() }
        // Only a state the server wrote after reading this STOP's `estop` confirms it, never one from before the press.
        // Once a reset has been asked for from the stop, which clears the server's stop even when refused, none does:
        // only a new STOP can be confirmed again.
        if pressedStop == .sent, link.estopConfirmed, !session.state.resetClearsStop { pressedStop = .confirmed }
        // The on-target cue is armed again on a state from after a reset, never on the reset's answer: until then the
        // guide still shows the arm from before the reset, and so may a state the server sent while still resetting.
        if onTargetRearmOwed, state.activity != .resetting {
            onTargetRearmOwed = false
            onTargetCue.rearm()
        }
        if let episode = state.episode {
            if let last = lastEpisode, episode != last {
                sceneWasReset()
                onTargetCue.rearm()
            }
            lastEpisode = episode
        }
        // A released close has ended: the grasp hints hear how.
        if let close = link.closeOutcome, close.count != closeOutcomeSeen {
            closeOutcomeSeen = close.count
            if !graspStopped, let hint = graspHints?.closeEnded(close.outcome) { raise(.grasp(hint)) }
        }
        if flexAtResetOwed, !state.estop, !state.simBusy, let flex = state.wristFlexDeg {
            flexAtReset = flex
            flexAtResetOwed = false
        }
        let now = nowMs()
        for event in narrator.observe(state, moving: Self.engaged(session.state), at: now) + narrator.tick(at: now) {
            raise(event)
        }
        refreshRecorder()
        experimentTiming.event(
            kind: "state_model_commit",
            details: [
                "presentation": "not_measured", "source_binding": "unavailable_typed_state_has_no_source_id",
            ])
    }

    /// The control connection's welcome. With the stop latched, `estop` goes out first, whatever latched it: the server
    /// may have restarted and forgotten it, and one still stopped loses nothing by hearing it again. Only a STOP that
    /// reached no server before is announced, with the alarm.
    private func welcomed(session run: String?) {
        narrator.welcomed(session: run)
        // A new connection knows nothing of the attempt before it.
        forgetGraspAttempt()
        // A new server run starts from its own reset pose. A server that names no run cannot tell a reconnect from a
        // new run, so the tilt window keeps counting from the last reset seen (I-8.3).
        if let run, run != lastWelcomeSession {
            lastWelcomeSession = run
            lastEpisode = nil
            sceneWasReset()
            onTargetRearmOwed = true
        }
        guard session.state.emergencyStop else { return }
        link.estop()
        let owed = stopOwed
        // This server has not confirmed a STOP pressed here yet.
        if pressedStop != nil { pressedStop = .sent }
        // Reconnect's stop was never announced: the operator pressed Reconnect, not STOP.
        guard owed, stopCause != .reconnect else {
            log("link: the stop is latched, so estop is sent again")
            if owed { refreshOperating() }
            return
        }
        narrator.emergencyStopLearned()
        log("link: the STOP pressed while the link was down is sent now")
        raise(.emergencyStop(.button, takeDiscarded: narrator.stopDiscardsTake))
        refreshOperating()
    }

    private func refreshRecorder() {
        if recorder != narrator.display { recorder = narrator.display }
        let exits = StopExits.offered(recorder: narrator.recorder, practice: !session.state.liveLink)
        if stopExits != exits { stopExits = exits }
        refreshOperating()
    }

    // MARK: Share log

    /// Share log can be pressed only while the arm cannot move: in practice, stopped, or with no connection. A
    /// connection that is opening counts as connected, and so does every state not named here, so a state added later
    /// is refused until someone decides.
    static func mayShareLog(_ display: OperatingDisplay) -> Bool {
        if display.practice { return true }
        switch display.state {
        case .stopped, .simulatorStalled(stopped: true), .simulatorPaused(stopped: true), .notConnected, .linkLost:
            return true
        case .connecting, .ready, .moving, .locked, .going, .turning, .tilting, .opening, .closing, .wait,
            .trackingLost, .notTracking, .refused, .serverRefused, .ended, .slowLink, .simulatorStalled(stopped: false),
            .simulatorPaused(stopped: false), .saved:
            return false
        }
    }

    var mayShareLog: Bool { Self.mayShareLog(operating) }

    /// The copy the share sheet shows now: nil once sharing is no longer allowed or Settings is left, which closes it.
    var logShareShown: URL? {
        guard case .showing(let url) = logShare, mayShareLog, session.route == .s6 else { return nil }
        return url
    }

    /// The row's action: writes `share log` as the record's last line, makes the copy, then shows the share sheet.
    func shareLog() {
        guard mayShareLog, logShare == .idle else { return }
        shareLogFailed = false
        logShare = .copying
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let name = SessionRecord.shareName(date: Date(), version: version)
        sessionRecord.copyForSharing(line: "share log", name: name) { [weak self] copy in
            guard let self else { return }
            guard let copy else {
                logShare = .idle
                shareLogFailed = true
                return
            }
            // The copy stays until the next share or launch, whichever comes first.
            logShare = mayShareLog && session.route == .s6 ? .showing(copy) : .idle
        }
    }

    /// The sheet for `url` went, or never came: by the operator, the app or UIKit. A late call for an older copy
    /// changes nothing.
    func logShareEnded(_ url: URL) {
        guard logShare == .showing(url) else { return }
        logShare = .idle
    }

    /// Back to idle once the sheet may no longer show, so that nothing waits on the sheet to say it went.
    private func settleLogShare() {
        guard case .showing = logShare, !(mayShareLog && session.route == .s6) else { return }
        logShare = .idle
    }

    /// Recomputes what the operating screen draws, and writes it only on a change: every write redraws.
    private func refreshOperating() {
        defer { settleLogShare() }
        cues.refreshReadiness()
        guard fixture == nil, let controller else { return }
        if controller.isCameraStopped { trackingGap?.tellNow = true }
        let s = session.state
        let arm =
            s.liveLink
            ? OperatingRules.arm(
                serverState, commanded: link.commandedArm, gripping: gripping, profile: profile,
                goTarget: controller.goTarget.map { SIMD3<Float>($0) },
                commandOutside: link.commandOutside, lowestGripperZ: link.lowestSeen.map { Float($0) },
                lowestPinchZ: link.lowestPinchSeen.map { Float($0) }) : nil
        // The guide's aids in force draw into the one picture; nil draws version 1.0.1's.
        let aids = assist
        let facts = operatingFacts
        let display = OperatingDisplay(
            mode: modeSetting, hand: handSetting, state: OperatingRules.state(facts), layout: surfaceLayout,
            engaged: controller.engagedHold ?? Self.heldControl(s).map(Self.holdKind),
            resetCountdown: controller.resetCountdown, heldButton: controller.buttons.engaged,
            speed: controller.buttons.speed, recorder: recorder, stopExits: stopExits, linkUp: s.connected,
            latencyMs: s.latencyMs, address: s.serverAddress, arm: arm, practice: !s.liveLink, taskAid: taskAidSetting,
            guide: arm.map { GuidePicture(reading: $0, profile: profile, aids: aids.guide, views: aids.views) },
            aidsOff: s.liveLink && !assistSetting && profile.assist != .none,
            precisionPanelOpen: controller.precisionPanelOpen,
            openJawsFirst: OperatingRules.showsOpenJawsFirst(facts),
            graspAim: OperatingRules.graspAim(facts),
            cameraFailure: facts.cameraFailure,
            dismissal: s.dismissal,
            panelPage: controller.panelPage,
            heldWrist: controller.wristRamp?.button
        )
        if operating.state != display.state {
            let summary = display.state.recordSummary
            if operating.state.recordSummary != summary { sessionRecord.note("screen \(summary)") }
        }
        if operating != display { operating = display }
        refreshVoiceControl()
        feelOnTarget(display)
        observeGrasp(display)
    }

    /// Keeps what the arm reading shows for the grasp hints and plays the lift's verdict or a drop when one comes. Only
    /// on the real server, connected, and never during a stop. Whether the guide or the target is drawn does not
    /// matter: the operator may be watching the simulator instead.
    private func observeGrasp(_ display: OperatingDisplay) {
        guard session.state.liveLink, session.state.connected else {
            // Off the real server nothing of an attempt is kept for later.
            if graspLook != nil || lastGraspAim != nil { forgetGraspAttempt() }
            graspLook = nil
            return
        }
        // While a reset runs, and until a state from after it, the guide may still show the scene before it: nothing is
        // judged from it.
        guard let reading = display.arm, !link.resetPending, serverState?.activity != .resetting,
            statesSeen > graspFreshAfter
        else {
            graspLook = nil
            return
        }
        if let waiting = graspCloseWaiting, !link.startWaiting {
            graspCloseWaiting = nil
            if session.state.gripperMoving == .closed { closeWentOut(waiting) }
        }
        let frames = profile.frames
        let closed = JawsClosedReminder.jawsClosed(
            serverState?.gripper, degrees: serverState?.gripperDeg, limits: profile.gripperLimits)
        let look = GraspHints.Look(
            pinch: GuidePicture.operatorPoint(reading.pinchPoint, frames: frames),
            target: reading.target.map { GuidePicture.operatorPoint($0, frames: frames) },
            approximate: display.guide?.approximate ?? reading.pinchSource.isApproximate,
            jawsOpen: closed.map { !$0 })
        graspLook = look
        guard statesSeen != graspLookedAt else { return }
        graspLookedAt = statesSeen
        guard !graspStopped, let hint = graspHints?.observe(look) else { return }
        // The target is not in the jaws: the next close is not refused as a second one.
        if hint == .notLifted || hint == .dropped { link.targetLeftJaws() }
        raise(.grasp(hint))
    }

    /// Tests: each call of the grasp hints' two hooks, `press` (a gripper start went on the wire) and `release` (a
    /// close was let go of).
    @ObservationIgnored var onGraspHook: ((String) -> Void)?

    /// The attempt is over for every grasp hint: a reset, a new connection, new rules, or the hints out of reach.
    private func forgetGraspAttempt() {
        graspHints?.reset()
        lastGraspAim = nil
        graspCloseWaiting = nil
        cues.dropGraspHints()
    }

    /// A reset was asked for or confirmed: the attempt is over, and only a state from after now is looked at.
    private func graspSceneReset() {
        forgetGraspAttempt()
        graspFreshAfter = statesSeen
    }

    /// A stop latched here or reported by the server: the grasp hints say nothing then.
    private var graspStopped: Bool { session.state.emergencyStop || serverState?.estop == true }

    /// A gripper press went on the wire (`target`), or the close key was let go (nil after a close).
    private func graspPressed(_ target: GripperState) {
        onGraspHook?("press")
        guard session.state.liveLink else { return }
        if target == .open {
            graspHints?.openPressed()
            graspCloseWaiting = nil
            // The way to the target an off-target hint names is still true after the open; the rest is about the close.
            cues.dropGraspHints(keepingOffTarget: true)
            return
        }
        guard let look = graspLook, !graspStopped else { return }
        // A start that waits for the server's answer to the last stop has not closed anything yet.
        if link.startWaiting {
            graspCloseWaiting = look
            return
        }
        closeWentOut(look)
    }

    /// A close went on the wire with the guide showing `look` at its press.
    private func closeWentOut(_ look: GraspHints.Look) {
        guard let hint = graspHints?.closePressed(look) else { return }
        if case .offTarget(let aim) = hint { lastGraspAim = (aim, nowMs()) }
        raise(.grasp(hint))
        refreshOperating()
    }

    private func graspCloseReleased() {
        onGraspHook?("release")
        guard session.state.liveLink else { return }
        // A close that waited and went out since, with no state in between to count it: it counts now.
        if let waiting = graspCloseWaiting, !link.startWaiting, !graspStopped { closeWentOut(waiting) }
        graspCloseWaiting = nil
        // A close let go of before it went on the wire never closed the jaws: nothing to watch.
        // A stop during the close leaves nothing to judge a lift from.
        guard !link.startWaiting, !graspStopped, let look = graspLook else {
            graspHints?.closeCancelled()
            return
        }
        graspHints?.closeReleased(look)
    }

    /// Plays ON TARGET once as the guide's "On target" turns true with the jaws open, during a hold or after one.
    private func feelOnTarget(_ display: OperatingDisplay) {
        // Only with the server connected: practice draws no arm, and a closed link leaves its last state behind, which
        // must not count as a target reported anew when the link or the real server comes back.
        guard session.state.liveLink, session.state.connected else { return }
        // The picture the screen draws: the cue judges by what is shown, never by a second picture of its own.
        let picture = display.guide
        // A stop the server reports counts before the session has latched it: the same state may bring both.
        let stopped = session.state.emergencyStop || serverState?.estop == true
        let look = OnTargetCue.Look(
            gap: picture?.targetGap,
            target: display.arm?.target.map { GuidePicture.operatorPoint($0, frames: profile.frames) },
            approximate: picture?.approximate ?? false, holding: picture?.holding ?? false, taskAid: display.taskAid,
            jawsOpen: serverState?.gripper.map { $0 == .open }, stopped: stopped
        )
        if onTargetCue.observe(look, at: nowMs()) { raise(.onTarget) }
    }

    private var readyToAnnounce: Bool {
        guard speechActive, controller != nil, OperatingController.operatingRoutes.contains(session.route) else {
            return false
        }
        let facts = operatingFacts
        let needsCamera = session.state.liveLink && modeSetting != .buttons && !controller.precisionPanelOpen
        let connected = session.state.liveLink ? link.isUp : facts.connected
        return connected && !facts.emergencyStop && !facts.stopOwed && !facts.cameraStopped && !facts.simulatorStalled
            && !facts.simulatorPaused
            && !facts.commandsBlocked && facts.engaged == nil && !facts.serverSaving && !facts.serverResetting
            && (!session.state.liveLink || (serverState?.estop != true && serverState?.simBusy != true))
            && (!needsCamera || pose() != nil)
    }

    private var operatingFacts: OperatingFacts {
        let s = session.state
        var facts = OperatingFacts(wrist: profile.wrist)
        facts.connected = s.connected
        facts.connecting = s.liveLink && link.isOpen
        facts.connectionLost = s.connectionLost
        facts.address = s.serverAddress
        facts.emergencyStop = s.emergencyStop
        facts.stopOwed = stopOwed
        // Reconnect's stop names no cause: none of the causes the screen knows is what happened.
        facts.stopCause = s.emergencyStop && stopCause != .reconnect ? emergencyCause : nil
        facts.simulatorPaused = s.liveLink && link.simulatorLevel == .paused
        facts.simulatorStalled = s.liveLink && link.simulatorLevel == .notResponding
        // Buttons mode pauses the tracking on purpose, so no frame can come there to show the camera runs. The pad
        // needs no camera, and the screen does not say it stopped, nor that the phone's position is not known.
        if modeSetting != .buttons, !controller.precisionPanelOpen {
            facts.cameraStopped = controller.isCameraStopped
            facts.cameraFailure = facts.cameraStopped ? cameraFailure : nil
            facts.trackingGap = trackingGap
        }
        facts.commandsBlocked = s.commandsBlocked
        facts.latencyMs = s.latencyMs
        facts.engaged = controller.engagedHold ?? Self.heldControl(s).map(Self.holdKind)
        facts.loose = controller.loose
        facts.wristTarget = controller.wristTarget
        facts.wristMeasured = serverState?.wristRollDeg != nil
        facts.catchingUp = catchingUp
        facts.gripping = gripping
        if s.liveLink {
            facts.serverSaving = serverState?.taskSuccess == true || serverState?.activity == .taskSuccess
            facts.serverResetting = link.resetPending || serverState?.activity == .resetting
        }
        facts.lastRefusal = lastRefusal
        facts.lastServerRefusal = lastServerRefusal
        facts.lastEnded = lastEnded
        facts.lastSaved = lastSaved
        // The line is taken down as soon as it is no longer true: the jaws opened, or they hold something.
        facts.lastOpenJawsFirstAtMs = link.jawsClosedWithNothingHeld ? lastOpenJawsFirstAtMs : nil
        // The words show only while the hints can run: on the real server with the hints on.
        facts.lastGraspAim = s.liveLink && assist.grasp != nil ? lastGraspAim : nil
        facts.nowMs = nowMs()
        return facts
    }

    private static func holdKind(_ control: ControlKind) -> HoldKind {
        switch control {
        case .pose: return .translation
        case .gripper(let target): return .gripper(target)
        case .wrist: return .wrist
        }
    }

    /// A reset, a new episode or a new server run: the tilt window and the wrist lead start again.
    private func sceneWasReset() {
        forgetGraspAttempt()
        flexAtReset = nil
        flexAtResetOwed = true
        link.sceneWasReset()
        controller.sceneReset()
    }

    /// The hold the feedback belongs to: the link's on a real server, the demo's own count otherwise.
    private var currentHold: Int? {
        if session.state.liveLink { return link.engagedHold }
        return Self.engaged(session.state) ? demoHold : nil
    }

    /// The stop is latched and, as far as the app knows, the robot is stopped. An owed STOP has reached no robot yet
    /// (J7), so a refused press then says "No link." and the screen shows the link's state, also while Connect
    /// replaces a link that is up and the session still reads connected.
    private func robotStopped(_ state: FakeTeleopState) -> Bool {
        state.emergencyStop && !stopOwed
    }

    private static func engaged(_ state: FakeTeleopState) -> Bool {
        heldControl(state) != nil
    }

    /// The one control held now, if any.
    private static func heldControl(_ state: FakeTeleopState) -> ControlKind? {
        if state.armMoving { return .pose }
        if let target = state.gripperMoving { return .gripper(target) }
        return state.wristMoving ? .wrist : nil
    }

    private func perform(_ action: TeleopAction, fromServer: Bool) {
        let before = session.state
        let routeBefore = session.route
        let wasMoving = before.armMoving
        let heldOnTheLink =
            Self.isLatency(action) && Self.heldControl(before) != nil && controller.loose == nil
            && !controller.spokenHoldLive
        // A server that counts episodes says every reset with a new episode, which arms the cue once (`stateArrived`).
        if action == .sceneResetDone, lastEpisode == nil { onTargetRearmOwed = true }
        session.perform(action)
        if case .linkLatency(let ms) = action, before.connected, before.liveLink {
            recentRoundTrips.append(ms)
            if recentRoundTrips.count > 8 { recentRoundTrips.removeFirst() }
        }
        if before.commandsBlocked != session.state.commandsBlocked {
            let state = session.state.commandsBlocked ? "on" : "off"
            let sample = recentRoundTrips
            recentRoundTrips.removeAll(keepingCapacity: true)
            sessionRecord.noteLater { "slow link \(state) rtt_ms=\(sample)" }
        } else if before.connected && !session.state.connected {
            recentRoundTrips.removeAll(keepingCapacity: true)
        }
        if routeBefore != .p4, session.route == .p4 {
            UserDefaults.standard.set(true, forKey: Self.firstRunDoneKey)
        }
        // Any hold but a spoken move that starts moves the arm, the wrist or the jaws: "a little more" forgets.
        if Self.isPress(action), Self.heldControl(session.state) != Self.heldControl(before),
            Self.heldControl(session.state) != nil, !pendingArmSource.isSpoken
        {
            controller.forgetSpokenDirection()
            controller.operatorTookOver()
        }
        if session.state.liveLink { driveLink(action, before: before, fromServer: fromServer) }
        if !session.state.emergencyStop {
            pressedStop = nil
        } else if pressedStop == .sent, !session.state.connected, !link.isOpen {
            // The connection went before the server confirmed the STOP: it is owed, as if pressed with no link, and the
            // operator, who heard the alarm, hears that it has reached no robot. Reconnect's stop played no alarm and
            // may have reached the server: nothing is said, and Connect says it goes out again on connecting.
            pressedStop = .owed
            if stopCause != .reconnect { raise(.refused(.notStopped)) }
        }
        if !before.emergencyStop, session.state.emergencyStop {
            stopCause =
                fromServer ? (pendingServerCause ?? .server("unknown")) : reconnectPressingStop ? .reconnect : .button
        } else if !session.state.emergencyStop {
            stopCause = nil
            stopLatchedWhilePaused = nil
        }
        pendingServerCause = nil
        // The latency probe ticks every second; logging it would bury everything else.
        if !Self.isLatency(action) { log("→ \(action)") }
        logPose(wasMoving: wasMoving)
        let commands = session.drainHaptics()
        for command in commands {
            hapticLog?.append(Self.logName(command))
            log("~ \(Self.logName(command))")
            feedback(for: command, before: before)
        }
        pendingRefusal = nil
        if commands.isEmpty, Self.isPress(action), !Self.engaged(before), !Self.engaged(session.state) {
            // The session ignores a press while stopped or with no link; the operator still hears why.
            if robotStopped(before) {
                raise(.refused(.emergencyStop))
            } else if !before.connected || stopOwed {
                raise(.refused(.noLink))
            }
        }
        if !session.state.liveLink, let held = Self.heldControl(session.state), held != Self.heldControl(before) {
            // The demo has no server to accept the hold: it is live at once.
            demoHold += 1
            raise(.holdLive(hold: demoHold))
        }
        refreshRecorder()
        // A start the session ignored, or the link could not start, was refused: the operator has heard why. A hold the
        // link ended comes with how the link told the operator, when the hold was one nobody held.
        let told: Interruption? =
            action == .holdArmStart && !session.state.armMoving
            ? .startRefused : action == .holdArmEnd && fromServer ? link.takeLooseEnding() : nil
        if heldOnTheLink, !before.commandsBlocked, session.state.commandsBlocked,
            Self.heldControl(session.state) == nil, assist.explain?.slowLinkLetGo == true
        {
            raise(.letGo(.slowLink))
        }
        controller.sessionChanged(told: told)
    }

    /// The session asks for its own haptic commands; the operator feels and hears the events they stand for.
    private func feedback(for command: HapticCommand, before: FakeTeleopState) {
        switch command {
        case .play(.emergencyLoop):
            guard !stopOwed else {
                raise(.refused(.notStopped))
                return
            }
            narrator.emergencyStopLearned()
            // Reconnect latched it on the way to Connect: the operator pressed Reconnect, not STOP.
            if stopCause == .reconnect {
                log("link: the stop is latched for Reconnect, without the alarm")
                return
            }
            // A stop the server reports while the simulator is paused or not responding is one its loop never ran: it
            // latches without the alarm, and the screen says why. A STOP pressed here is still heard.
            if session.state.liveLink, link.simulatorStalled, stopCause != .button {
                log("link: the stop is kept, not announced again: the simulator is \(link.simulatorLevel)")
                // The server's own stop, not the phone's refused release latching again.
                if case .server(let reason) = stopCause, reason != LiveLinkController.releaseRefusedStallReason {
                    stopLatchedWhilePaused = reason == TeleopLink.simulatorStalledReason
                }
                return
            }
            raise(.emergencyStop(emergencyCause, takeDiscarded: session.state.liveLink && narrator.stopDiscardsTake))
        case .cancel:
            cues.stopHaptics()
        case .play(.stopReleased):
            raise(.ready)
        case .play(.commandBlocked):
            raise(.refused(pendingRefusal ?? (before.commandsBlocked ? .slowLink : .deadInput)))
        case .play(.gripperClosed), .play(.gripperOpened), .play(.postureOk), .play(.postureOff):
            // A gripper press is live when the server accepts it (GO); the posture is a reason for a refusal.
            break
        }
    }

    private var emergencyCause: EmergencyCause {
        switch stopCause {
        case .button, nil: return .button
        case .armBehind: return .behind
        case .onConnect: return holdEngagedAtLoss ? .link : .onConnect
        case .server: return .other
        // Never told: Reconnect's stop plays no alarm and the screen names no cause for it.
        case .reconnect: return .other
        }
    }

    private static func isPress(_ action: TeleopAction) -> Bool {
        switch action {
        case .holdArmStart, .gripperStart, .wristStart: return true
        default: return false
        }
    }

    /// Mirrors what the session just decided onto the wire. The session decides; the link only follows.
    private func driveLink(_ action: TeleopAction, before: FakeTeleopState, fromServer: Bool) {
        let after = session.state
        // E-stop goes out first, on every STOP (I-3): with the stop already latched, a reset asked for from it may
        // have cleared the server's stop. A server-side E-stop is not echoed, but our own hold still has to end.
        if action == .stop, !fromServer {
            let reached = link.estop()
            // The press that latches the stop starts a pressed STOP. One pressed while it is latched changes nothing,
            // unless a reset asked for from the stop may have cleared the server's stop: then it waits to be confirmed,
            // and as it plays no alarm of its own, the operator hears here if it reached no server.
            if !before.emergencyStop || before.resetClearsStop {
                pressedStop = reached ? .sent : .owed
                if before.emergencyStop, !reached { raise(.refused(.notStopped)) }
            }
        }
        // The server clears its stop as soon as it reads a reset asked for from the stop, even one it then refuses: a
        // confirmed STOP counts as only sent again, and is owed if the link goes before the reset releases the stop.
        if action == .resetScene, after.resetClearsStop, pressedStop == .confirmed { pressedStop = .sent }
        if before.armMoving, !after.armMoving {
            link.endHold()
        }
        // Release, keep scene. A reset that cleared the stop needs no estop_reset.
        if before.emergencyStop, !after.emergencyStop, action == .releaseStop { link.estopReset() }
        if !before.armMoving, after.armMoving {
            switch pendingArmSource {
            case .pad:
                if !link.startPadHold(
                    vertical: controller.buttons.engaged == .up || controller.buttons.engaged == .down,
                    { [weak self] in self?.controller.buttonTarget() })
                {
                    buttonHoldNotStarted()
                }
            case .voice:
                // A spoken move: the pad's path, its vertical taken from the spoken direction, the spoken step's
                // offsets. Nobody holds it, so the endings the link causes are told as a move's own, never with the
                // words for letting go; nobody steers it into a limit on purpose, but the limit cues stay.
                if link.startPadHold(
                    vertical: controller.spokenMoveIsVertical, { [weak self] in self?.controller.spokenTarget() })
                {
                    link.holdIsLoose = true
                } else {
                    buttonHoldNotStarted()
                }
            case .voiceLift:
                // The lift after a refused spoken move: the body's path, as with an object in the jaws. Nobody holds it.
                if link.startBodyHold({ [weak self] in self?.controller.spokenTarget() }) {
                    link.holdIsLoose = true
                } else {
                    // The lift records its own `not_started`; no pad button was pressed, so no pad refusal is told.
                    log("link: lift hold not started reason=\((link.padStartRefusal ?? .busy).rawValue)")
                    session.perform(.holdArmEnd)
                }
            case .going:
                // A move to a point the operator tapped: a hold on the pad's path, with the input rules' offsets.
                // Nobody holds it, so the link tells the endings it causes as the move's own; nobody steers it, so the
                // link leaves a limit it meets to that ending.
                if link.startButtonHold({ [weak self] in self?.controller.goOffset() }) {
                    link.holdIsLoose = true
                    link.holdIsGoing = true
                } else {
                    buttonHoldNotStarted()
                }
            case .phone:
                let axis = controller.arbiter.translationAxis
                let params = PoseParams(
                    gain: axis == nil ? after.sensitivity : 0.2, smoothing: axis == nil ? after.smoothing : 0,
                    // A free move follows the hand, which turns and curves; the tool-point path holds each server
                    // hold to one straight line and a fixed wrist, so it is asked for only when one axis is chosen.
                    toolCalibrationID: axis == nil ? nil : link.toolCalibrationID,
                    toolMotion: axis == .height && link.supportsCoordinatedHeight ? .coordinatedHeight : nil)
                let held = PhonePosture.of(pose())
                if held == .tilted || !link.startHold(params, axis: axis) {
                    let why = held == .tilted ? "phone held wrong" : "no tracking, no link or a reset"
                    log("link: hold not started (\(why))")
                    if held == .tilted {
                        pendingRefusal = .posture
                    } else if held == .unknown {
                        pendingRefusal = .notTracking
                    } else {
                        pendingRefusal =
                            (axis == nil ? link.freePhoneStartRefusal : link.manualTranslationStartRefusal) ?? .busy
                    }
                    session.perform(.holdArmEnd)
                    session.pendingCue(.commandBlocked)
                }
            }
        }
        if before.wristMoving != after.wristMoving {
            if after.wristMoving {
                if !link.startWristHold(fromPad: pendingWristFromPad) {
                    log("link: wrist hold not started (no link or a reset)")
                    pendingRefusal =
                        link.simulatorStalled ? .simulatorStalled : link.resetPending ? .notReady : .noLink
                    session.perform(.wristEnd)
                    session.pendingCue(.commandBlocked)
                }
            } else {
                link.stopWristHold()
            }
        }
        if before.gripperMoving != after.gripperMoving {
            if let target = after.gripperMoving {
                // The session keeps the press until it is released; nothing goes out, and the operator hears why.
                if !link.startGripper(target) {
                    var refusal: Refusal?
                    if link.simulatorStalled {
                        refusal = .simulatorStalled
                    } else if link.resetPending {
                        refusal = .notReady
                    }
                    if let refusal { raise(.refused(refusal)) }
                    // A spoken jaw hold has no finger to release it: the door ends it.
                    if pendingSpokenJaw == target {
                        spokenStartRefusal = refusal
                        spokenJawNotSent = true
                    }
                } else {
                    graspPressed(target)
                    if pendingSpokenJaw == target {
                        link.holdIsLoose = true
                        link.jawHoldIsSpoken = true
                    }
                }
            } else {
                if before.gripperMoving == .closed { graspCloseReleased() }
                link.stopGripper()
            }
        }
        switch action {
        case .resetScene where before.connected && !before.emergencyStop:
            if link.resetScene() { graspSceneReset() }
        case .disconnect:
            experimentTiming.reset()
            timingWelcome = nil
            link.closeQuietly()
            holdEngagedAtLoss = false
        case .switchLink:
            experimentTiming.reset()
            timingWelcome = nil
            link.closeQuietly()
            holdEngagedAtLoss = false
            trySavedServer()
        default:
            break
        }
    }

    /// A hold on the pad's path the link could not start: the session drops it, and the operator hears why.
    private func buttonHoldNotStarted() {
        let reason = link.padStartRefusal ?? .busy
        log("link: button hold not started reason=\(reason.rawValue)")
        pendingRefusal = reason
        if pendingArmSource.isSpoken { spokenStartRefusal = reason }
        session.perform(.holdArmEnd)
        session.pendingCue(.commandBlocked)
    }

    private static func isLatency(_ action: TeleopAction) -> Bool {
        if case .linkLatency = action { return true }
        return false
    }

    private func recordSettings() {
        let mode = modeSetting.rawValue
        let hand = handSetting == .left ? "left" : "right"
        let taskAid = taskAidSetting
        let assist = assistSetting
        let lock = lockChoiceSetting.rawValue
        let language = language.rawValue
        let voiceCheck = voiceCheck.on
        let voiceControl = voiceControl.on
        let voiceContinuous = self.voiceControl.continuous
        sessionRecord.noteLater {
            "settings mode=\(mode) hand=\(hand) taskAid=\(taskAid) assist=\(assist) lock=\(lock) language=\(language)"
                + " voiceCheck=\(voiceCheck) voiceControl=\(voiceControl) voiceContinuous=\(voiceContinuous)"
        }
    }

    /// One line for each touch as it lifts, wherever on the operating screen it came down. It comes before the
    /// controller gets the lift, while the rules still know the touch.
    private func recordTouch(_ sample: TouchSample, at time: TimeInterval) {
        guard sessionRecord.url != nil else { return }
        if sample.phase == .began {
            if let layout = surfaceLayout {
                recordedTouches[sample.id] = RecordedTouch(
                    point: SIMD2(sample.x, sample.y), at: time, layout: layout, panel: guidePanelRect,
                    zone: layout.zone(x: sample.x, y: sample.y), widest: sample.majorRadius)
            }
            return
        }
        guard var touch = recordedTouches[sample.id] else { return }
        touch.track(sample)
        if sample.phase == .moved {
            recordedTouches[sample.id] = touch
            return
        }
        recordedTouches[sample.id] = nil
        let elapsed = time - touch.at
        let gap = lastRecordedLift.map { time - $0 }
        // Since the last lift on the control surface: a second tap there is what the gap is read for.
        if touch.zone == .controlSurface { lastRecordedLift = time }
        let fate = controller.touchFate(sample.id)
        let palmRadius = profile.inputConstants.palmRadiusPt
        let cancelled = sample.phase == .cancelled
        sessionRecord.noteLater { [touch] in
            let rect = touch.panel.map { "\($0)" } ?? "none"
            let spacing = gap.map { String(format: "%.3f", $0) } ?? "none"
            return String(
                format: "touch x=%.1f y=%.1f duration_s=%.3f travel_mm=%.2f", touch.point.x,
                touch.point.y, elapsed, touch.farthestMm)
                + " panel=\(rect) since_lift_s=\(spacing) cancelled=\(cancelled) zone=\(touch.zone)"
                + " drop=\(touch.dropWords(fate, palmRadius: palmRadius)) radius=\(RecordNumber.fixed(touch.widest, 1))"
        }
    }

    func log(_ line: String) {
        sessionRecord.note(line)
        debugLog.append(Self.clock.string(from: Date()) + " " + line)
        if debugLog.count > 40 { debugLog.removeFirst(debugLog.count - 40) }
    }

    func clearLog() { debugLog = [] }

    private func logPose(wasMoving: Bool) {
        let moving = session.state.armMoving
        if !wasMoving, moving {
            holdStartPose = pose()
            if holdStartPose == nil { log("pose: no tracking") }
        } else if wasMoving, !moving {
            if let start = holdStartPose, let end = pose() { log(PoseDelta(from: start, to: end).logLine) }
            holdStartPose = nil
        }
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static func logName(_ command: HapticCommand) -> String {
        switch command {
        case .play(let cue): return "\(cue)"
        case .cancel: return "cancel"
        }
    }

    /// A fresh install opens on the permissions screen, every later launch on standby.
    /// UI tests and screenshots can open any screen with `-startRoute <raw value>`.
    static func startRoute(from defaults: UserDefaults = .standard) -> Route {
        if let route = defaults.string(forKey: "startRoute").flatMap(Route.init(rawValue:)) { return route }
        return defaults.bool(forKey: firstRunDoneKey) ? .p4 : .s2
    }
}

/// A STOP pressed on the phone is, from the press that latched the stop until the stop is released, exactly one of
/// these: never dropped without the operator being told.
enum PressedStop {
    /// `estop` went out on a connection the server had welcomed, or on the listening connection while it was up, and
    /// no `state` the server wrote after reading it has said stopped, or a reset has been asked for from the stop since
    /// one did.
    case sent
    /// A `state` the server wrote after reading that `estop` said stopped (`LiveLinkController.estopConfirmed`).
    case confirmed
    /// It has reached no server: pressed before any connection was welcomed, or the connection went while it was only
    /// sent. The robot is not stopped; `estop` goes out first after the next `welcome`, with the alarm (J7).
    case owed
}

/// What latched E-stop, shown on S4 so a stop the operator did not ask for is not a mystery.
enum StopCause: Equatable {
    /// STOP was pressed on the phone.
    case button
    /// The server stopped because the arm fell too far behind the commanded position.
    case armBehind
    /// The server was already stopped when the link came up, as it is after a connection dropped mid-command.
    case onConnect
    /// Reconnect pressed STOP, with the simulator not responding, before the connection went.
    case reconnect
    case server(String)

    init(serverReason: String) {
        switch serverReason {
        case "pose_tracking_safety_stop", "tracking_safety_stop": self = .armBehind
        case "on_connect": self = .onConnect
        default: self = .server(serverReason)
        }
    }

    /// The sentence for this cause. `stopDistanceM` is how far behind the phone the profile's server lets the arm fall
    /// before it stops it: the sentence for `armBehind` says that distance.
    func text(stopDistanceM: Double) -> String {
        switch self {
        case .button: return L10n.string("stop.cause_button")
        case .armBehind:
            // Tenths of a centimetre, so that 0.07 m reads "7" and not "7.000000000000001".
            let centimetres = (stopDistanceM * 1000).rounded() / 10
            return String(format: L10n.string("stop.cause_arm_behind"), String(format: "%g", centimetres))
        case .onConnect: return L10n.string("stop.cause_on_connect")
        case .reconnect: return L10n.string("stop.cause_reconnect")
        case .server(let reason): return String(format: L10n.string("stop.cause_server"), reason)
        }
    }
}
