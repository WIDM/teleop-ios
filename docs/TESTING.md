# Testing

The app drives a robot arm in Isaac Sim, a robot simulator, on a machine that is slow, shared and out of reach
of CI. So most tests run against a model of its server instead (`TeleopServerModel`), and the model is itself
checked against recordings of the real server. Only the live layer touches the real one.

Two simulators appear below. *Isaac Sim* is always the robot simulator the server runs in. An *iPhone simulator*
is Xcode's simulated phone, which the app and UI tests run on.

All commands below run from the repository root unless they say otherwise.

## The layers

Each layer catches a different kind of mistake. Lower layers are fast and exact; higher ones are slower and closer
to the real thing.

| Layer | Where | What it can catch | What it cannot catch |
|---|---|---|---|
| Core | `Packages/TeleopCore/Tests/TeleopCoreTests` | a wrong rule in the session, the link, the feedback, the recorder narration, the input rules, the buttons mode or the hands-free aids (lock, tap-to-go and the path of a move inside its work box, how a move follows the pinch point a server reports, also against an arm whose pinch point turns with its posture (`GoMoveFollowTests`, `GoingFollowTests`), the work-area cue, the lowest rule), the wrist buttons' angles (`WristButtonTests`), which path a pad hold takes (`ObjectHoldTests`), whether the simulation behind the server runs (`SimStallDetectorTests`), the sorting of a server's refusal (`ServerRefusalClassTests`), the open-the-gripper-first line (`JawsClosedReminderTests`), the grasp hints and how each released close ended (`GraspHintsTests`, `FeedbackMonitorTests`), the voice check's phrase table, its parser and its script of prompts, outcomes and gate, and the list of what can be said that the Voice page shows, every phrase of it parsing to its row's command and every word of the tables in it (`VoiceCommandTests`, `VoiceCheckTests`), a spoken move's command and verdicts and a spoken jaw hold's endings (`SpokenStepTests`, `SpokenJawTests`) the robot profile file's strict format and validation sentences (`ProfileFormatTests`), and an iPhone Duo's system corner: where it comes from, a touch there doing nothing, and every plan of the operating screen keeping its controls 8 pt clear of it on both Duo screens, with the corner on the right and on the left, the lift column staying put when the room under the corner is too short for two buttons, and nothing moved on a phone without one (`SystemCornerTests`), the gear's 44 pt past the strip where edge touches are dropped, at every screen height and on both Duo screens, where it is also drawn clear of the glass's rounded corner (`SurfaceLayoutTests`, `SystemCornerTests`), everything a finger presses on the operating screen having a 44 by 44 pt square it can really press, on 14 screens, in every state and for either hand, and no button running past the control surface but the ones listed as known (`PressReachTests`), and its inner screen in two halves: every plan's buttons whole inside one half, 8 pt clear of the fold and the corner and none over another, for either hand, and no halves at 700 pt and under (`OperatingPanesTests`), with hand-written messages and a test clock | anything the real server does differently from what the test author wrote down |
| Server model rules | `RuleTests`, `RecorderTests` (in `RuleTests.swift`), `ProtocolTests`, `ToolTurnTests`, `StallRuleTests` | the model breaking one of the server rules that have bitten the app (each is explained in `docs/PROTOCOL.md`): a start refused `busy` while the last hold finishes; the final ack that comes only after the hold has really ended; no `state` to a client while it keeps sending; the watchdog that ends a hold with no updates; the emergency stop; a scene reset sent right behind a stop; a stopped simulation loop that refuses a start, a scene reset and a stop release; the workspace box; the arm trailing its target; success; the recorder. And the model's two options for tests of a move that follows the pinch point (`ToolTurnTests`): a pinch point that turns with the arm's posture, which the tool point in `state`, the grasp and where the jaw tips stop on the table follow, and a model told during a run to stop reporting the tool point | whether the real server still behaves so |
| Conformance | `ConformanceTests` | the model drifting from the real server in any of the 18 recorded scenarios | situations no recording has: the recorder on, a success, a tracking stop |
| Link against the model | `LinkTests`, `FeedbackFromModelTests`, `NarrationTests` | the app's real `TeleopLink`, `FeedbackMonitor` and `RecorderNarrator` disagreeing with the server's rules, in one process on a test clock | sockets, threads, real time |
| Socket host | `LocalTeleopServerTests` | `LocalTeleopServer` failing to serve the model on a real WebSocket at 127.0.0.1 | the app |
| App | `Tests/TeleopTests` | the wiring of `AppModel`, `OperatingController` and `LiveLinkController` over a fake socket on a test clock (`LiveLinkTests`, `OperatingLinkTests`, `AppModelTests`), every move ending with its stop when the screen changes size, a fold or an unfold (a pad hold, a held key's move and a wrist hold here; a move to a tapped point in `AssistLinkTests`; the fine panel's move and wrist buttons in `WristPanelTests`; a spoken move, a spoken jaw hold and an owed lift in `SpokenMoveTests`; a listen in progress ended, its late result starting nothing, in `VoiceControlTests`, and a continuous-listening session ended in `VoiceContinuousTests`), and not when only the corner or the insets change, and every touch down across it forgotten, so the next touch, the fine panel and the spoken door work again (`OperatingLinkTests`, `SpokenMoveTests`), a finger on a wrist button or one that slid off a button forgotten with them (`WristPanelTests`), every operating fixture on both iPhone Duo screens clear of the system corner, and `-screenFrame`'s corner (`SystemCornerLayoutTests`), the guide on the inner screen's two halves clear of the fold, the corner and every button for every fixture and arm, and in one place in every state a hold can start from (`PanesLayoutTests`), buttons mode's strip as tall in each state as `PressReachTests` takes it to be (`PressReachStatesTests`), a thumb resting on the half for looking leaving the fine panel and its Wrist page working and never turning into a hold, a finger left down when the operating screen goes away never swallowing the next touch on STOP, and a tap on the guide in buttons mode sending nothing (`WristPanelTests`, `TouchSurfaceViewTests`), and over real sockets to the local server in real time (`LocalServerTests`, `ObserverTests`, and, through raw inputs only, `LocalOperatorTests`, `LocalPickAndPlaceTests` and `LinkStallTests`); the operating state (`OperatingRulesTests`); the guide's numbers (`GuidePictureTests`); the robot profile (`RobotProfileTests`, `ServerModelProfileTests`), the SO-101 file's every field against the SO-101's literal (`ProfileFileTests`), and how a build chooses its profile file and refuses a missing, misspelt or invalid one (`ProfileLoaderTests`); the spoken strings in both languages (`SpeechTextTests`); two screen strings' keys resolving to their words in the app's bundle (`LocalizationTests`); the developer log's line on how far the phone moved and turned during a hold, or that it was not tracked (`PoseLogTests`); Settings' Share log: the copy of the record (its last line, the order of `session.1.log` and `session.log`, rotation, no server address, where it lies, its name, the removal of earlier copies), when the row can be pressed, when the share sheet closes itself, the line shown when the copy fails, and the presenter's decision (`ShareLogTests`); the hands-free aids: their settings and what the input rules are told (`AssistModelTests`, `OffPlanTests`), each ending of a follow or a move nobody holds carried and heard once (`AssistControllerTests`, `AssistLinkTests`, `LooseEndingHeardTests`, `DriveCuePlayTests`), a "Locked on." still waiting for the voice never said after STOP or a lost link, and, while the camera is stopped, no tap taken and, with the aids off, presses answered as in version 1.0.1 (`AssistControllerTests`), the limits a move to a tapped point meets told by its ending alone while a latched follow is told them as a held hold is, and a held hold after a move told its side again, a tap that waits for an arm position from after the last stop, and where an arm hold's commanded point starts with the aids on and off (`AssistLinkTests`), the guide's cues at the link, a resync's pause included (`GuideAidsLinkTests`), the guide's additions and the on-target window (`GuidePictureAssistTests`, `OnTargetWindowTests`, `SingleGuidePictureTests`), the locked, going and ended states (`OperatingRulesAssistTests`), the tutorial's on-target line and its longer form with the sentence about the guide's arrows, which begins with it word for word in both languages (`TutorialLinesTests`), the profile's numbers for the aids (`RobotProfileAssistTests`), lock and taps through raw inputs against the local server (`LocalAssistTests`), moves that follow a pinch point that turns with the arm's posture against the local server (`LocalFollowTests`), and the helper that counts a move's corrections there, on a clock it is handed (`CommandLegsTests`), the Fine controls panel and its Wrist page (`PrecisionControlTests`, `WristPanelTests`), the paths and refusals of manual holds over a fake socket (`ManualToolControlTests`, `ServerRefusalWordsTests`), the pause of the simulator, Reconnect and the stop kept (`SimStallTests`), the open-the-gripper-first line (`OpenJawsFirstTests`), the grasp hints from the pad's gripper buttons to what is spoken and written (`GraspHintsModelTests`) and through raw inputs against the local server, a miss and a grasp included (`LocalPickAndPlaceTests`, `BenchArmBTests`), the line that says the aids are off (`AidsOffWordsTests`), the voice check with a recogniser the test speaks for: the switch, off after a relaunch whatever was stored and on with `-voiceCheck YES`, the permissions and their re-reading when the app is active again, when it may listen and each way input is not idle (a finger on the control surface or the top band and a volume key with the panel closed included), how a try counts (nothing heard, only for error 1110, listening failed, error 203 included, a listen that could not start, which is no try, and how the recogniser says a listen ended included; one centimetre for "a little" scored right) and its latency (a final that differs from the last partial, no partial, the 6 s limit, also when no speech or a failure follows it, a late final at a phrase end), redo and the gate, the last summary kept for the Voice page, round 2's prompts against the table, what ends a listen uncounted, the audio session's category chosen once at launch, with the model made before the players as the app makes them: recording with the switch stored on whatever the readiness, playback after a failed recording change, 1.6.0's playback with it stored off (on a scripted session and on the device's own), and no category call after the launch through a whole check, the switch, a cue during a listen and the background, nor, through the recogniser the app makes for the check with only the system's steps stood in for, a listen's call of `prepareRecording` or `reactivate`; the mic only with the switch on at launch and recording set, none while the launch's answer is still pending (a switch turned off then stays off after it), the close-and-open lines, and the mic gone at once when the switch is turned off, the Chinese words for a wrong command and the limit, the repeat-back on its own speech player and what cuts it (one the synthesiser holds included, on the device's speech player too, and a cue sentence handed over in the same turn as the cut, said whole on the device's players), a live link that carries only telemetry over a whole check, and the record and telemetry of each try, redo, restart and the summary, asserted on the envelopes that reach the link (`VoiceCheckControlTests`), voice fine control's switch over the one listener it shares with the check: off by default and stored apart from the test switch, kept across a relaunch, only one of the two on either way (also during a listen, whose late result is dropped, and while a permission answer is pending, which lands on the listener, or changes nothing once both are off), a launch with both stored (the stored check no longer read, nothing written for it), the ready line in its two wordings, the Voice page's rows of what can be said with the arm's distances in both languages, the settings record and its own `voice_control` lines, a profile with no `voice` section, the recording category asked when either switch is stored on and never after the launch through listens, switch changes, spoken commands, a reset and the background, ready without reopening after a hand-over, the reopen and microphone-unavailable lines (also with the launch's answer arriving after a hand-over), refused and unsupported, a listen's permission failure, turning the feature on without a `voice` section leaving the check on, the check's start recorded only once the listener took it and a start while another user listens counted as could not start, and the feature's cancel recording its reason (`VoiceControlSwitchTests`; the shared stand-ins are in `VoiceTestDoubles.swift`: the recogniser the test speaks for, at once, on a later turn or failing inside its start, and the queued speech fake that keeps the sentence being said, ends it when told and can report an end late), a camera stop, a controller's reset and a practice reset ending the check's listen (`VoiceListenCancelTests`), voice fine control on the operating screen in practice: each condition alone, and each stopping state alone (stopped, the simulator stalled or paused), removing the microphone and a listen ending, with its reason, when it goes, the capsule's touch rules as a unit (`VoiceControlTouch`: the going down reported once, a lift only inside the capsule, a cancel or the capsule going away starting nothing), the press (a lift that listens, a touch that never lifts inside, a second press, a finger on the gear, the gate, asked by the controller's step itself and again by the start it defers (the control gone written `control_gone` with no NO, something held `held`, the gate `gate`), the listen started outside the controller's step, a press while the check holds the listener, which could not start), every cancel with the old listen's result reaching nothing, what a listen hands back (final, last partial, no speech after a partial, the limit even with a table phrase, a text that is no phrase, a system cancel and a failure after the start, a failure before it, and a result inside a step, which hands nothing over), every wording of the table reaching the door as its command, the sentence said once as the move starts for the six directions in both amount words and in the English interface, never for the jaws or a refusal, what cuts the sentence and what leaves it and other speech whole, each refusal's line in both languages, the largest step from the profile, the endings, the press during a spoken hold, what clears a result (a hold by hand as it starts, so the door's "Let go first." stays while a key holds; a "Let go first." of the press or the door back to ready once the key or the finger on the gear lifts, at the next tick at the latest; any other result kept when nothing is held), the `voice_listen` lines and the state word (`VoiceControlTests`), the live endings of a move it handed over on the scripted link (`SpokenMoveTests`), and against the server model through the press: the six directions in both amount words, the jaws, a server's reset during a listen, and moves away from the target ending too far (`VoiceControlServerTests`), the spoken door over a fake socket with readings on the listening connection: what it accepts in each phone mode with the panel closed and open and refuses in buttons mode, each refusal with its reason and nothing on the wire (no voice section, buttons mode, the app inactive or off the operating routes, a camera interruption (while a phone that lost tracking with the camera running is accepted), a lost link, every other owner of the arm, a finger resting on the top band or the gear (but not one the operating screen left behind when it went away), a pending panel ask, a scene reset waiting, a success on show, slow link, stopped, the `-voiceEntry` launch argument, the phrase, the target, a close while gripping on the SO-101 and on bench arm B, the barrier of the last stop for moves and jaws, also on a link that never reports a position, and the link's own refusals of a start), the order when two checks fail, the near-target gate (also from `tool_pos` alone, and on the newest state with positions when a newer one has none), the command at the fine speed and never past the distance, each verdict (arrived at exactly the distance less the tolerance, a clamp and an arm that does not follow with the aids off and on, a clamp the work-area rule foresaw, the lowest limit reaching the move through the link with the aids on and the other blocked rule with them off, the time limit, unmeasured with no readings, with readings that stop and in practice), the step's own verdicts saying nothing new, an arrival across a resync and the origin kept across one (an arm scripted so that a move judged from the restart point would fall short), the tool point or the gripper link steered, the coordinated-height path, a profile with reversed link signs and a turned world, every input that ends a spoken hold and is swallowed, and the same control working again on its next press (each key, touch zone and panel control, a second wrist press included), the endings the app, the link and the server cause for a move and for a jaw hold, exactly one stop and the keepalive ending for each the app causes on a jaw hold, and what is said for them (a success, a stopped simulator, a resync's timeout, a watchdog, a stopped robot's late refusal of a spoken jaw hold told by the alarm alone, and of a pressed one as before, a jaw start the link cannot send), "a little more" and what forgets it, the jaws' endings, the Close button's message, a spoken close's grasp hint and the hints' hooks counted (one press and one release), the pad's two panel guards unchanged, the door's refusals told in their own words, and the three record events as written to `session.log` and sent as telemetry, kind and fields; tests whose verdict the aids switch could change (where the link takes a start point, the monitor's blocked and lowest rules, the slow-link words, the conversions of the link's endings, the endings the app causes) run with it off and on (`SpokenMoveTests`), sixty spoken moves of "a little" against the local server through the tool-calibrated adapter, each measured from a fresh scene, in about two and a half minutes of wall time (`SpokenMoveServerTests`), voice fine control's continuous-listening sessions in practice, on the test's clock with the session's delayed looks run by hand and cue speech that ends only when told: one press and several phrases with no further press, nothing started between two queued phrases, each pausing reason keeping the session while the cancelled listen hands nothing over, each ending listening and paused, the press (the touch going down cancels, the lift ends the session, a touch ending off the control resumes), nothing heard raising no cue, a phrase not understood felt once with the resume after the NO, three listens that broke off and ten quick silences ending the session, the idle limit and what moves it on, the tick only on a resume after a pause, waiting behind a pattern, forgotten or dropped, the paused state found by a look and recorded once, "a little more" kept across a pause and forgotten at the end, the records of a session and of a listen outside one, the timing a listen asks for, the haptics-while-recording option set once with the launch's recording category, and the setting off; and the microphone's words: the five examples from the table, the example moving on after 4 s and at each listen's start in both modes, a pinned example staying, a miss in a session showing what was heard and an example, and the not-understood line cut at 8 characters (`VoiceContinuousTests`), a session after a spoken move listening again only once the last stop is answered and a position heard since (`SpokenMoveTests`), the whole pick and place through raw inputs against the local server with one press of the microphone and its alignment, descent, close, last lowering and open spoken in one session, in scheme A and B (`LocalPickAndPlaceTests`), and the record kept on the phone (`SessionRecordTests`) | ARKit (the phone's pose is scripted), real touches, the volume keys themselves, what the operator actually feels or hears, the real server |
| UI | `Tests/TeleopUITests` | every operating state, in both languages and at two screen heights (`OperatingScreenTests`); touches on the bands and the gear, the gear at both of its ends on the test device, a short phone and both iPhone Duo screens (`OperatingTouchTests`); where the STOP band ends on every screen, read from the picture's pixels, that a press under it does nothing, and with a side safe area that it runs to both edges and stops at the right one (`StopBandTests`); with an iPhone Duo's system corner, nothing on the operating screen within 8 pt of it in all three modes and stopped (`SystemCornerUITests`); scheme B's words against everything else on the screen (`SchemeBHintTests`); practice, Settings, Connect, the tutorial and the first-run camera prompt (`PracticeTests`, `SettingsTests`, `ConnectFlowTests`, `ManualCheckTests`); Settings' Share log row: where it sits under the version, that it opens the share sheet, that it does not count as a tap on the version, that it is grey while the arm is connected, and, at 667 pt and 874 pt, that the form's last screenful shows the row and its whole footer above the STOP band (`ShareLogUITests`); the app connecting to a model served by the test process (`LocalServerUITests`); which haptics the app asks for; the aids' page that the Aids button in the Settings header opens, with the master switch and the lock choices, the word Lock drawn on the page's background as a section header and not on a row, what VoiceOver calls the way back to Settings in both languages, Settings opening on its form again after a STOP on that page, the Voice page that the aids' page's last row opens, with the row's value, its title, its way back and no test switch, in both languages at both heights: with voice fine control off, and with only the check pinned on, its switch and line inside the screen and above the STOP band; with it on in each readiness, the switch and line on screen before any scrolling and the continuous setting under them; and, at the smaller height, the page scrolled until the last row of what can be said, and with a finished check the summary's last line, is whole above the band in both languages, and the aids' tutorial lines (`AssistSettingsTests`), the locked, going and ended states and the guide with its aids (`AssistOperatingScreenTests`, `GuideAidsScreenTests`), and a tap on the drawn view from above that goes and arrives, taps 6 pt outside each of its four edges, which name the top view without starting a move, and 6 pt inside each, which are judged against the view (`GuidePanelTapUITests`), the Fine controls panel and its pages against the local server (`PrecisionPanelUITests`), the voice experiment's control, shown only when asked for (`VoiceAxisEntryUITests`), the voice check: nothing of it without `-voiceCheck YES` and no switch of it on the Voice page, the mic, redo, restart and the card inside the screen and clear of each other in both languages at both heights, the card clear of the guide's read-outs, views, state, hint and buttons while asking and with the whole summary, one try counted, and refused and unsupported showing no mic (`VoiceCheckUITests`), voice fine control's row on the Voice page, alone with it off: label in both languages, value, and its line while off and when ready (in both wordings of the continuous setting), refused or unsupported, both pinned on for one launch, and with it on the continuous setting and what can be said, with the arm's distances, in both languages (`VoiceControlSettingsUITests`), voice fine control's microphone inside the screen at both heights in both languages, above the STOP band and clear of Fine controls, the hint, the guide and its read-outs, one press in practice to the accepted line, the five named results and the paused and after-miss lines as they read and look, a press with continuous listening on that listens with an example until a second press, and no microphone with `-voiceEntry YES` (`VoiceControlUITests`), the words of a refused tap (`TapWordsScreenTests`) and the aids-off line (`AidsOffScreenTests`) | how a haptic feels, the volume keys (XCUITest cannot press them), ARKit motion |
| Live | `OperatorLiveTests`, `ServerMotionTests` in `Tests/TeleopTests` | the app against the real server in Isaac Sim: its lag, its safety stop, a pick-and-place in each control mode, and one with its fine steps spoken in one listening session | anything, unless someone runs it: it moves the shared arm in Isaac Sim, so it never runs by default or in CI |

Rules that take the profile's frames run with more than the SO-101's. `TestFrames` (in the core tests, the server
model tests and the app tests) holds two test-only sets: a bench arm whose forward is base +x, whose z points down,
whose link has no flip and whose world is turned, and an arm mounted on its side, so that up is not along the base's z
at all. `RulesAcrossFramesTests` runs the buttons' ramps, the voice axes, the guide's projection and a tap on it, a
going move (also one that follows the measured offset and is retargeted, and one whose correction the box top limits),
the work-area cue and the blocked and lowest rules through each set and checks that what a rule does is what it does
for the SO-101, carried through the frames (`TestFrames.carry`): no expected value of the other arms is typed by
hand. `ServerModelFramesTests` serves the model with each set and checks that each direction moves the tool along the
base axis it names, that the table stops the jaw tips at the same place in the world, and that the grasp and a whole
pick and place work; `ServerModelConfigFramesTests` that the model refuses frames that cannot be a base. `LinkFramesTests`
runs the link controller over a fake socket with each set: a resync after a hand that went right and up, and a
coordinated height hold, reading back what it sends. `ProfileFramesTests` does the same for the app's rules: the guide's picture and a tap read back
through it, the world to base conversion, the floor-below-the-table question and the phone's offsets in the link's
frame. `ScriptedHandFramesTests` checks that the scripted hand turns a move into the right phone
movement and the right button through the frames.

The wrist and the jaw are run the same way, with a test-only wrist and jaw as bench arm B has them (`TestWrist`
and `TestJaw` in the core tests, `TestProfiles.benchBWrist` and `benchBGripper` in the app tests): a narrower turn, a
wider tilt on a fixed centre, the turn sign the other way and the tilt sign as the SO-101's, buttons twice as fast, parallel jaws reading 0 to 40 mm.
`WristAcrossWristsTests` runs the buttons' signs and rates (a button and the phone agree on the sign), the ranges a hold
may command, the tilt window's centre, the phone hold's stop at the clamp and the lead bound's allowance, freshness and
memory through both wrists, each expectation written in the wrist's own numbers; `JawAcrossJawsTests` the opening
share, "fully open", "closed on nothing", the reminder and the readings that count through both jaws. `WristPanelTests`
runs the Wrist page's buttons and window through both wrists at the app, `OperatingRulesTests` the opening share, and
`ScriptedHandJawTests` checks that the scripted hand names the jaw's readings in the jaw's unit.

Motion and response run the same way, with test-only numbers as bench arm B has them (`TestMotion`, `TestServer`,
`TestResponse` and `TestPacing` in the core tests, `TestProfiles.benchBMotion` and `benchBServer` in the app tests):
buttons twice as fast, a 6 cm stop distance with a lead cap under it, quicker resync times, no simulation loop to watch,
and a blocked rule, lowest rule and pacing of their own. `MotionAcrossMotionsTests` runs the button ramp, the pad and the
path of a pad hold through both; `ResponseAcrossResponsesTests` and `GoMoveAcrossPacingsTests` run each number of the
blocked rule, the lowest rule and a going move's pacing just inside and just outside through both, each case built from
the profile's own numbers; `StallDetectionAcrossServersTests` runs every way the stall detector fires through `simulation`
and `none`; `LiveLinkTests` runs the lead cap and the resync times through both at the link controller. The scripted
hand holds a button for the time the profile's speed needs.

A whole second arm runs the whole task. Bench arm B is a profile file in the app tests' own resources
(`Tests/TeleopTests/Profiles/bench-arm-b.json`, not in the app) and `BenchArmB.config` sets the in-app server model up
as its server from that file and a world scene: the base hangs 28 cm over the table (40 cm from the world origin)
with its z pointing down, the model steps 8 times a second (each step a real eighth of a second, so what an arm may move in a step and the counts of
steps for a reset or a success on show are scaled to keep the SO-101 model's speed and durations), the arm stops at
6 cm, and the jaw is a linear one that reads the gap in millimetres. `BenchArmBTests` runs the same `ScriptedOperator`
the SO-101 runs, with B's profile given to the app, through every control mode, with and without a reported tool
point, and passes on the server's own `task_success`; nothing in it asks which arm it is. It also checks that the
file carries the numbers the package tests use for B, and that the model and the profile describe one arm (pinch
offset, table height, work box, sizes). `BenchArmBScenesTests` draws the UI tests' scenes for B, along its up. B's
grasp tolerance is the SO-101's and it has no wider on-target window, and the cue rules (on target felt once on the
approach, none while holding, none after the release) are the SO-101's, counted by the same `OnTargetCueTally`. The
task cannot prove B's forward, left, wrist or jaw numbers: the script and the app read them from the same file, so a
wrong sign there moves both and the task still finishes. The wrist and jaw numbers are pinned by their own rule
tests; directions are checked on the arm itself before its first move (`docs/PROFILE.md`). To
run the whole task on B 20 times in a row:
`xcodebuild test ... -testPlan Default -test-iterations 20 -only-testing:TeleopTests/BenchArmBTests/<test>`.

The direction check is the test to run before the first move on a new arm. `DirectionCheck` (in `Tests/TeleopTests`)
has the scripted hand press the six direction buttons once each for about 1 cm and read back from the server's state the
point the buttons drive (`tool_pos` where the server has a tool calibration, else `ee_pos`). It judges each move as it is
read and stops at the first one that did not lie within 30 degrees of the base axis the profile names, the right way; the
failure names the direction and the axis the arm went along instead. A short or long move is a warning, as is a work box
that lies clearly behind the base along forward. It does not reset the scene or release a stop, so the arm must be
brought to a clear start pose first. `DirectionCheckTests` runs it in the Default plan against the in-app server model for
the SO-101 and for bench arm B, with planted wrong link signs and a swapped server frame, which must fail it.
`OperatorLiveTests.testEveryDirectionGoesTheNamedWay` runs it against a real server in the Live plan (skipped unless
`TEST_RUNNER_TELEOP_MOTION=1`, at `TEST_RUNNER_TELEOP_ADDRESS`), with the SO-101's profile or the one
`TEST_RUNNER_TELEOP_PROFILE=<id>` names; for example `TEST_RUNNER_TELEOP_MOTION=1 TEST_RUNNER_TELEOP_PROFILE=<id>
xcodebuild test ... -testPlan Live -only-testing:TeleopTests/OperatorLiveTests/testEveryDirectionGoesTheNamedWay`. It
cannot tell which way forward points in the room (`docs/PROFILE.md`, "Before the first move on a new arm").
`python3 scripts/check-profile-doc.py` fails when the file printed in the guide is not a bundled profile file (the scripts'
unit tests run it, so CI does too).

The core package has 1238 test methods, the app tests 1116 and the UI tests 134. The Default plan skips the 13
live ones by name (`OperatorLiveTests` has 5, `ServerMotionTests` 8), so it runs 1103 app tests and the 134 UI tests.
The counts are the `func test...` methods in `Packages/TeleopCore/Tests`, `Tests/TeleopTests` and
`Tests/TeleopUITests`; a test plan's own list (below) says what it runs. A run of the Default plan passes 1236 (1103 app and 134 UI
tests less the 1 skipped by design, `OffPlanTests` outside the AssistOff plan), the AssistOff plan 1103 and `swift test`
1251 (more than the 1238 methods, because test classes that other test classes inherit run again in each). The 1251 is
the number of `Test Case … passed` lines; XCTest's last summary line counts only the `TeleopCoreTests` target (1133,
without the 118 of `TeleopServerModelTests`), so do not check against that line.

Two more checks sit beside the tests:

- The **session safety checker** tries every action in every reachable state of the real `TeleopSession`
  (`docs/ARCHITECTURE.md` says what it proves). Run it with
  `tools/session-safety/scripts/check.sh`.
- **Scripts.** `python3 scripts/check-strings.py` checks every string table in `App/Resources`: each key has English
  and Traditional Chinese, the two carry the same format specifiers, the Chinese uses full-width punctuation, and no
  key the code uses is missing and none is unused. `python3 scripts/check-dead-buttons.py` fails on a button with an
  empty action. `scripts/check-format.sh` fails when a Swift file of the app, the core package, the tests or the
  safety checker is not laid out as `.swift-format` says (`swift format lint --strict`); the same file list with
  `swift format format -i --parallel` lays them out. `python3 scripts/check-arm-constants.py` fails when code outside
  the profile loader and the tests names a profile id or a profile's name, holds a profile in a `static let` or
  `static var`, builds a profile outside `Packages/TeleopCore/Sources/TeleopCore/Profile/` or names `so101Simulator`,
  when code outside the tests holds a direction table or a conversion by base axis or holds a
  `Frames` in a static (a static whose type is not written included), when code outside the tests gives a wrist or jaw
number as a default or a constant, names a removed one (`WristButton.turnRate`, `InputConstants.appendixA`,
`gripperOpenDeg`) or builds or holds a `WristProfile` or `GripperProfile`, when it does the same for the motion, server
and response numbers (`LiveLinkController.maxLeadMeters`, `FeedbackMonitor.blockedShortMeters`, `GoMove.followShare` and
the rest of the removed statics; a `MotionProfile`, `ServerProfile`, `BlockedRule`, `LowestRule` or `GoToPacing` built or
held in a static), and when any code, tests included, reads
`ProfileLoader.current` outside `AppModel` and
  `OperatingFixtures` (`docs/PROFILE.md`).
  `python3 -B -m unittest scripts/test_check_strings.py scripts/test_analyze_holds.py
  scripts/test_check_arm_constants.py` tests three of the scripts; `-B` leaves no `scripts/__pycache__/` behind for
  `git status` to show.

The camera recovery and wrist re-anchoring use fake camera runs and frame timestamps
(`PoseTrackerTests`, `CameraMarkTests`, `AttitudeFrameTests`), and so do a camera session that fails, its restarts and
the arm's stop (`CameraFailureTests`, `CameraFailureModelTests`); that ARKit really recovers from a restart can only be
seen on a phone. `TrackingNoticeTests` and `TrackingNoticeModelTests` cover what the operating screen says while the
phone's position is not known: when, in which words, that the words fit, and that it sends and plays nothing. Which
reason ARKit gives for a covered lens, and how soon, can only be seen on a phone. The touch tests check that the failed taps explain
why they did not go and that a second contact still stops a move. The link tests check that the second slow
sample stops a held control, with the cue enabled by the robot profile and the operator's aids setting.

`PressReachTests` measures what a finger can really press of each target on the operating screen: its rectangle less
what is off the glass, under STOP or in the gap, less the system's corner and the glass's rounded corners, and for the gear
and "Hold to reset" less the 12 pt at each side where a touch is dropped. A 44 by 44 pt square must fit in what is left.
It reads its targets from `OperatingPlacement.targets`, so a control added there is measured by itself. A second test
lists every button that runs past the control surface into the gap above STOP, and the list must match exactly: today
Fine and Coarse, by 4.4 pt, on the inner screen while stopped with the line about recording showing. It does not know
the glass of a real phone (the corner radii are the simulator's), does not take off a round button's own corners, leaves
out 320 by 568 pt, and covers no other screen of the app. The strip heights it uses are held to the app's by
`PressReachStatesTests`.

The app keeps a rotating record at `Documents/session.log` in its copy on the phone. It includes settings, tracker
events, screen changes, slow-link samples, touch travel and speech events. Server addresses are masked. On a
simulator use `xcrun simctl get_app_container <udid> widm.teleop.app data` to find the app container and read
the file from its `Documents` directory. On a phone or a simulator the record can also be saved to Files from Settings →
About → Share log, which works only while the arm is not connected, the robot is stopped or in practice (a simulator's Files app is
reached from the share sheet's Save to Files). The unit-test host has no record unless a test supplies a file.
`ShareLogTests` covers the copy and the row's rules; `ShareLogUITests` runs only in the Default plan, so the Critical run
of a pull request does not run it: start the workflow by hand with Default (`ios.yml`, `workflow_dispatch`), or read
the nightly Default run on the default branch.

A `hinge` line is written each time the fold's status changes, never for a change of angle alone, and at most 20 times
a minute: `status` (`closed`, `partially_open`, `fully_open`, `unknown`, or `none` when the system reports no hinge),
`deg` (the angle in degrees), `was` and `for_s` (the status before it and how many seconds it lasted), `screen` (the
operating screen's last size in points), `interface` (the interface orientation, not how the phone is held) and
`skipped` (lines held back by the limit since the last one). Systems before iOS 27.1 write none. An iPhone that does not
fold may write `closed` at 0 degrees; the `launch` line's `device` tells them apart. `PhoneStateRecordTests` covers
the line; that a real hinge reports can only be seen on an iPhone Duo or its simulator.

A `surface size=` line is written when the operating screen first reports its size and each time its size, insets or
system corner change, at most 20 times a minute: `size` and `was` (the size before, `none` for the first), `safe_top`
and `safe_bottom`, `corner` (the system's corner as x, y, width and height, or `none`), `interface`, `hinge` and
`hinge_deg` (the fold's last status and angle, `unknown` when none was reported) and `skipped`. Sizes are in points.
When the width or height changed, `surface resized: every move ends` follows it. While another screen shows, no size
is reported.

A `posture` line is written each time a phone move is refused (`source=refused`) or a follow ends (`source=ended`)
because of how the phone is held. `right_y`, `view_y` and `top_y` are the heights of the phone's right edge, of where the
back camera looks and of its top edge, from -1 to 1, 1 being straight up. `sideways`, `face_down` and `upside_down` say
which limits of `PhonePosture` they pass; any one of them refuses, and all are written. `frame_age_ms` is the age of the
newest camera frame, and `screen`, `interface`, `hinge` and `hinge_deg` are as above. The rule and the line read the same
`PhonePosture.Tilt`; `testTheTiltReadingJudgesExactlyAsTheRuleBefore` holds it to a copy of the 1.12.0 rule.

A `tracker tracking` line is written each time ARKit reports a new tracking state, with its reason when tracking is
limited. It ends with `was` and `for_s`: the state that ended and how many seconds it lasted. `was=run` and
`was=interrupted` count from the camera's start and from its interruption to the first state after it. `tracker pause`
and `tracker interrupted` end with the same two fields when a state was reported before them, so the last state of a
session has its length too. A `tracker view` line says what the camera saw: `points` (the feature points ARKit found),
`light` (its light estimate, about 1000 in a well lit room), `exposure_ms`, and the `state` with its length so far. While
tracking is not normal it is written at the state's first frame, every second for ten seconds, then every ten; once when
tracking turns normal, to compare with; and never twice within a second. `PoseTrackerTests` covers the lines and their
times; the camera's real numbers can only be seen on a phone.

A `tracker failed` line is written when ARKit ends the camera session with an error: `domain` and `code`, `next` (what
the tracker does: `restart` with `in_s` and `attempt`, `gave_up`, `not_allowed`, or `ignored` when the session was
already stopped), `underlying` (the error behind it, when there is one), `was` and `for_s` as above, and `text`, the
system's own words. A `tracker run` line follows each restart. `tracker restart waits for the app to be active` and
`tracker restart given up: no camera access` say why one did not come. `CameraFailureTests` covers them.

A `touch` line is written as each touch lifts, wherever on the operating screen it came down; SwiftUI buttons take their
own touches and write none. `x`, `y` and `zone` are where it came down (`gear`, `topBand`, `controlSurface`, `gap`,
`bottomBand`, which is STOP, `bottomSafeArea` or `systemCorner`), `radius` its widest contact in points, and
`since_lift_s` the time from the last lift on the control surface to this one. `drop` says why nothing came of it,
`none` when the input rules took it: `zone` (nothing there answers), `palm` (the contact was too wide), `side_edge`
(within 12 pt of the left or right edge, the gear included), `other` (such as a second finger), `pad` (a panel or the
buttons had the screen, or the touch ended a spoken move), `resting` (a thumb on the inner screen's half for looking) or
`forgotten` (the screen changed size while it was down). A contact that is too wide only as it lifts shows in `radius`,
not in `drop`. `TouchFateTests` and `PhoneStateRecordTests` cover them; the latter also checks that none of these lines
sends anything (`testTheNewLinesSendNothing`) and that none reads as a server address.

When a hold ends because the phone moved too fast, `link: speeds before too fast` follows the line that says so:
`mps` holds the last speeds judged in that hold, ten at most, oldest first and ending with the one over the limit, and
`dt_ms` the time each was measured over. One jump after slow speeds looks like the tracked position leaping, speeds that
climb like a fast hand. The limit and the ending are unchanged (`LiveLinkTests`).

A volume key writes `key upper down` or `key lower down` when it goes down and `key ... up` when it comes up, with
`held_ms`, the milliseconds between the two (`none` without a press before it), and `end`: `released`, or `cancelled` when
the system took the press back. Both end a hold alike, and the `key_edge` telemetry is the same for both. A press with no
`up` line lost its release, as when the app is left with the key held. The times are when the events reached the app, so
a few milliseconds can also mean that the main thread was busy and got the press and the release together.

During translation, `motion` records appear at most once per second. They distinguish requested link-frame
offsets, sent offsets and base-frame targets, and measured arm positions, all in metres. Each retained request
or update has its own age; measured age is time since local receipt, not network latency. Cap, resync and held-back
start flags explain pauses. `ManualMotionRecordTests` compares complete wire messages with logging on and off
for both vertical directions and a resync. The older `pose` summary describes phone movement, not arm movement.

Rear-height regressions cover rising, descending without horizontal drift, changing height while moving, and
requesting descent below the automatic floor. At the floor, that request must explain manual descent and must
not start a move or announce arrival. The floor remains 5 cm with the SO-101 profile. UI screenshots show the
height-only column and the floor instruction; they do not establish physical grasp quality or phone tracking.
Short moves may finish during XCTest's post-tap idle wait. The height UI tests keep the normal server-model
physics and capture bounded command metadata instead of slowing the arm. They require one start and stop with
a successful completion for the same connection and sequence; retargeting must keep that single hold. Exact
endpoint checks remain, and a floor refusal must send no new start. Long moves still check the visible Going state.

## How to run each

### The core package

Everything in `Packages/TeleopCore/Tests`, from the core rules to the socket host, in about a minute, with no
iPhone simulator:

    cd Packages/TeleopCore && swift test

One class or one test (the filter is a regular expression on `Target.Class/test`):

    cd Packages/TeleopCore && swift test --filter ConformanceTests
    cd Packages/TeleopCore && swift test --filter 'RuleTests/testAHoldEnds750MsAfterItsLastUpdateWithoutAnEmergencyStop'

The socket host needs Network.framework, so its tests run only on a Mac.

`InputArbiterPropertyTests` generates 12,000 cases from a fixed seed (`SplitMix64`), so a failure names the case
index and replays the same way every time. `HomeSwipeTests` replays, sample by sample, the swipes home and the
taps on the STOP band that a person's phone logged.

The hands-free aids under the master switch are held to version 1.0.1 when it is off, without a list of features
written by hand (the grasp hints are not under it):

- `AssistConfigTests` checks by reflection that `Assist.off` has every member nil.
- `OffEqualsVersion101Tests` feeds the property test's 12,000 cases both to today's input rules with the master
  switch off (the grasp hints alone, as the app passes them) and to `InputArbiter101`, a frozen copy of version
  1.0.1's input rules in the test target, and wants the same commands and the same state of every input at every
  step. `FeedbackMonitorLowestTests` compares today's `FeedbackMonitor` with the lowest rule off against
  `FeedbackMonitor101`, a frozen copy of version 1.0.1's. Each frozen copy says at its top how it was made, and is
  never edited to make a test pass.
- `AssistPropertyTests` generates 12,000 cases with the aids (one in five with `.off`), checks the promises of lock
  and tap-to-go after every step, and compares each case with an `.off` twin up to the first new gesture.
- The AssistOff plan (below) runs the app's unit tests again with the master switch off.

### The app and UI tests

These need Xcode, XcodeGen and an iPhone simulator. Generate the project first, after any change to
`project.yml` or to the list of source files:

    xcodegen generate

Pick an iPhone simulator the same way CI does, then run the default test plan:

    SIM=$(xcrun simctl list devices available | grep -oE 'iPhone 1[0-9] Pro( Max)?|iPhone 1[0-9]' | head -n 1)
    xcodebuild test -project Teleop.xcodeproj -scheme Teleop -testPlan Default \
      -destination "platform=iOS Simulator,name=$SIM" CODE_SIGNING_ALLOWED=NO

Every test plan runs the tests in English, with the United States as the region, whatever language and region the
iPhone simulator is set to and whatever language the app last saved there. Each plan launches the app's unit tests
with `-appLanguage en`, and a UI test names the app's language at every launch: one that needs Traditional Chinese
asks for it (`-appLanguage zh-Hant`, below).

On a recent Mac the test phase of the Default plan takes about 75 minutes (1103 app unit tests and 134 UI tests) and
the AssistOff plan about 17 minutes, each plus its build.
Two things make a run fail for reasons that have nothing to do with the code:

- **Nothing else may use the iPhone simulator while the tests run on it**: no second test run, and no other tool
  that drives, records or streams that device. Another tool attached to the same iPhone simulator can make UI
  tests fail. Give a run its own iPhone simulator, chosen by its UDID (`-destination 'id=<UDID>'`), when
  something else needs one.
- **The Mac must stay awake for the whole run.** A Mac that sleeps, from idle or from a closed lid, breaks the
  timing of the local-server tests and the pick-and-place. Keep the lid open and start the run under
  `caffeinate -i`, which keeps the Mac from idle sleep while the command runs.

While working on one thing, run only that:

    xcodebuild test -project Teleop.xcodeproj -scheme Teleop -testPlan Default \
      -destination "platform=iOS Simulator,name=$SIM" CODE_SIGNING_ALLOWED=NO \
      -only-testing:TeleopTests/OperatingRulesTests

To see what a plan contains without running it, build once and list the tests:

    xcodebuild build-for-testing -project Teleop.xcodeproj -scheme Teleop -testPlan Default \
      -destination "platform=iOS Simulator,name=$SIM" CODE_SIGNING_ALLOWED=NO
    xcodebuild test-without-building -project Teleop.xcodeproj -scheme Teleop -testPlan Default \
      -destination "platform=iOS Simulator,name=$SIM" -enumerate-tests

The AssistOff plan runs the app's unit tests again with the aids' master switch off (`-assist NO` on launch), and
`OffPlanTests` fails if the switch did not reach them. CI runs it after the Critical or the Default plan, and only
when that plan passed:

    caffeinate -i xcodebuild test -project Teleop.xcodeproj -scheme Teleop -testPlan AssistOff \
      -destination "platform=iOS Simulator,name=$SIM" CODE_SIGNING_ALLOWED=NO

Both plans must pass with the same tests unedited, so the aids' saved settings must never leak from one test into
another. An app test that turns the master switch or the lock choice removes both saved keys in its tearDown and
never puts back a value it read. A UI test cannot remove a saved setting afterwards, so every UI test that needs the
aids pins both at launch (`-assist`, `-lockVariant`, below) and never turns either in the app.

The app's unit tests, and the UI tests that pin neither setting, read whatever the iPhone simulator has saved: a
lock chosen once by hand on it changes what they see. Run them on an iPhone simulator where the aids' settings were
never changed by hand, or erase it first (`xcrun simctl erase <UDID>`, with that iPhone simulator shut down).

### Launch arguments for UI tests

The app reads these from its launch arguments (`XCUIApplication.launchArguments`). Every UI test launch passes
`-quietCues YES`, through `XCUIApplication.quiet` and `XCUIApplication.teleop` in `UITestSupport.swift`, so the
iPhone simulator plays no vibration, sound or speech through the computer's speakers; the app still records every
cue.
The app is silent by itself as the unit-test host.

| Argument | What it does |
|---|---|
| `-quietCues YES` | no haptics, sounds or speech |
| `-robotProfile <id>` | drive the robot profile `App/Resources/Profiles/<id>.json` instead of the one the build names (`docs/PROFILE.md`) |
| `-liveLink NO` | launch in practice instead of on the real server |
| `-serverAddress <host:port>` | the saved server address; on the real server the app connects to it at launch |
| `-startRoute <raw value>` | open on that route (`Route.swift`), for example `s1_connect` |
| `-firstRunDone YES` | skip the permissions screen and the tutorial at launch |
| `-controlMode screenTurns`, `keyTurns` or `buttons`; `-hand left` or `right`; `-taskAid YES` or `NO`; `-appLanguage en` or `zh-Hant` | the saved settings, pinned for one launch |
| `-assist YES` or `NO`; `-lockVariant off`, `pressPress` or `holdThenSlide` | the aids' master switch and lock choice, pinned for one launch; a change in Settings still applies until the app quits |
| `-operatingFixture <name>` | show one of the named displays in `OperatingFixtures.swift` on the operating screen, and nothing else |
| `-screenFrame 375x667x20x0` | draw the app in a frame of that width and height, at the top left, with those top and bottom safe-area insets, to check a smaller phone's layout. `+corner=x,y,width,height` after it (for example `402x678x0x34+corner=318,0,84,174`) adds an iPhone Duo's system corner and a side safe area as wide as the corner on its side, so the corner's layout and the STOP band's reach can be checked on an ordinary simulator |
| `-voiceEntry YES` | show the control of the unfinished voice experiment on the operating screen, where it is hidden otherwise (`VoiceAxisEntryUITests`) |
| `-voiceCheck YES` | the voice check, on for one launch; it has no switch on the Voice page and a stored value is not read, so this is the only way to turn it on |
| `-voiceCheckReadiness ready`, `refused` or `unsupported` | the voice check's permissions and on-device recogniser, decided without a system prompt |
| `-voiceCheckHears <text>` | the voice check's recogniser hears that text at each listen, as a partial and then the final result, instead of the microphone |
| `-voiceControl YES` | voice fine control's switch, pinned on for one launch; UI tests never turn it in the app, so no other test launches with it saved. With `-voiceCheck YES` too, voice fine control is kept and the check is off |
| `-voiceContinuous YES` or `NO` | voice fine control's continuous listening, pinned for one launch; on by default. UI tests that expect one listen per press launch with `NO` |
| `-voiceControlReadiness ready`, `refused` or `unsupported` | the permissions and on-device recogniser of the one listener voice fine control and the voice check share, decided without a system prompt (`-voiceCheckReadiness` decides the same) |
| `-voiceControlHears <text>` | the shared listener's recogniser hears that text at each listen, as a partial and then the final result, instead of the microphone (`-voiceCheckHears` does the same) |
| `-voiceControlSilent YES` | the shared listener's recogniser reports that it listens and nothing else until it is stopped, so a continuous-listening session stays listening (`-voiceControlHears` wins when both are given) |
| `-voiceControlShows ready`, `listening`, `accepted`, `refused`, `not_understood`, `paused` or `listening_after_miss` | UI tests only: voice fine control's microphone shows that result in place of ready (refused: too far from the target; not understood and listening after a miss: 「網上一點」 heard), as practice cannot be too far from a target and a real listen ends by itself |
| `-voiceControlExample <index>` | the microphone's example stays at that one of the five (0 is 「前進一點」, 1 「往左兩公分」, 2 「再一點」, 3 「夾緊」, 4 「張開」) instead of changing every 4 s and at each listen |
| `-voiceCheckFinished YES` | the voice check starts already done, with a summary that has every line it can have (a redone wrong command, round 1 misses of both kinds, round 2 misses with text) |
| `-recordHaptics YES` | put the haptics the app asks for into a hidden element (`test.haptics`) that XCUITest can read |
| `-startConnected YES`, `-startBlocked YES`, `-startConnectionLost YES` | start marked connected, with commands blocked as on a slow link, or as a dropped link leaves things |

## The test plans

The scheme has four test plans (`TestPlans/`):

- **Default** runs every test in `TeleopTests` and `TeleopUITests` except `OperatorLiveTests` and
  `ServerMotionTests`. It needs no server: the tests that need one start the model on a local socket themselves.
  CI runs it every night.
- **Critical** runs the same `TeleopTests` and only the UI tests of the five journeys that, broken, leave the app
  useless. CI runs it on every push and pull request, so a run takes minutes instead of over an hour:
  1. first run, Connect through the tutorial to the operating screen
     (`ConnectFlowTests.testFirstRunWalksThroughTheTutorialToTheOperatingScreen`);
  2. a tap on the STOP band stops; a short press on Release keeps the stop, and a full hold on it leaves the stop
     (`OperatingTouchTests.testATapOnTheStopBandStopsAndAHoldOnReleaseLeavesTheStop`);
  3. a launch with a saved address reaches the local server and shows the guide (both `LocalServerUITests`);
  4. a failed connect says why and offers practice (`ConnectFlowTests.testConnectShowsWhyItFailedAndOffersPractice`);
  5. denied system prompts still reach the tutorial (`ManualCheckTests.testDenyingPromptsStillReachesTutorial`).

  Every other UI test runs only in Default. They pin layouts that change with the design (`OperatingScreenTests`),
  or take minutes each (`StopBandTests`), or cover screens still changing (Settings, practice, scheme B's hint).
  Add a test to Critical only for a journey of the same weight, and keep it to five journeys: each added UI test
  costs every push its run time.
- **AssistOff** runs the same tests of `TeleopTests`, not the UI tests, launched with the hands-free aids' master
  switch off (`-assist NO`), with `TELEOP_EXPECT_ASSIST_OFF` set so that `OffPlanTests` runs and fails if the
  switch did not reach them. It shows that every app test, those written for version 1.0.1 included, passes
  unedited with the aids off. It needs no server either. CI runs it after Critical or Default, and only when that
  plan passed.
- **Live** runs only `OperatorLiveTests` (three pick-and-place runs, the spoken pick and place and the direction check) and `ServerMotionTests`, which drive the arm in Isaac Sim or another real server.

Every plan sets the environment variable `OS_ACTIVITY_DT_MODE` to `NO`. Without it Xcode starts the tests with
`OS_ACTIVITY_DT_MODE=YES`, which copies every line any framework writes to the system log to the tests' console as
well. The networking threads behind the tests' real sockets write such lines on every connect and close, so when
whatever reads that console stalls for a few seconds, as it can on a CI runner, those threads wait inside the write,
the sockets stop, and a test that waits for a connection fails for a reason that has nothing to do with the app.
With `NO` those lines stay in the system log only. CI checks that the setting reached the unit tests (below).

The live tests move the arm in Isaac Sim on a machine other people use, so three things guard them:

1. They are in the Live plan only; the Default and Critical plans skip them by name.
2. They skip unless the test runner's environment has `TELEOP_MOTION` set, which `xcodebuild` passes on when the
   command line sets `TEST_RUNNER_TELEOP_MOTION=1`.
3. They connect to `127.0.0.1:8765` and skip if nothing answers there. That is the relay's port (below). To drive
   a server at another address, set `TEST_RUNNER_TELEOP_ADDRESS` on the command line, beside
   `TEST_RUNNER_TELEOP_MOTION`; the test runner sees it as `TELEOP_ADDRESS`. For example
   `TEST_RUNNER_TELEOP_ADDRESS=127.0.0.1:9100`.

Run them only when Isaac Sim is free and you mean to move its arm. They need the scene at its reset pose with nobody
else driving it. `OperatorLiveTests` may run in a recording session, where each success saves a take; it has not
been tried in one yet. Each test first resets the scene the way holding the top band does, which also releases an
emergency stop left latched.
Start the path to the server first, each in its own terminal:

    pip install websockets                 # once: dev_relay.py and trace_scenarios.py need it
    scripts/dev_tunnel.sh <user@host>      # an SSH tunnel from 127.0.0.1:8766 to port 8766 on Isaac Sim's machine
    python3 scripts/dev_relay.py           # listens on port 8765 and forwards each client to 127.0.0.1:8766

The tunnel forwards port 8766, the port the server listens on there, and reconnects when it drops. The relay
listens on 8765 on every network interface of the Mac, so a phone on the same network can connect to it too, and
gives each client its own connection upstream. `--listen` takes another port to listen on, and `--upstream` another WebSocket
URL to forward to, such as `ws://127.0.0.1:9000`. Then:

    TEST_RUNNER_TELEOP_MOTION=1 xcodebuild test -project Teleop.xcodeproj -scheme Teleop -testPlan Live \
      -destination "platform=iOS Simulator,name=$SIM"

### Counting live runs

A count of live runs is evidence for the release only when it is taken this way:

1. On a Mac that is doing nothing else: no build, no other test run, no other simulator in use. A busy Mac stalls
   the app's main thread and the relay, and the count then measures the Mac.
2. Each run's `PICK RUN` line is checked against the server's own log: a pass counts only when the server logged a
   success for that episode. On a success the server prints `S4 PICK_PLACE SUCCESS {'episode': N, ...}` to its
   console and writes a `task_success` event with the same episode to its JSON-lines log, then resets to episode
   N + 1; N is the left-hand number of the line's `episode N -> M`. A reset for any other reason
   (`S4 AUTO RESET ... reason=object_fallen`, or `reason=manual`) also starts a new episode and is no success. A run
   whose line says the link was lost is counted apart, as a lost link, with the time it happened.
3. Report how many runs were made in each scheme, how many passed by both the line and the server's log, how many
   lost the link, and the sum of the holds the server ended.

The spoken run (`testSpokenPickAndPlaceInOneSessionSchemeA`) is counted the same way, from its `SPOKEN PICK RUN` line
and the server's own success lines; its phrases, presses and session are the line's to say, the success is the
server's.

## The scripted operator and the server model

`Tests/TeleopTests/ScriptedOperator.swift` plays the operator's hand through the app's raw inputs only, the way a
person can: the volume keys down and up, touches on the operating screen, the phone's position and attitude as
ARKit would report them (`TestPose`), the pad's buttons, and waiting. It never sends a control action to the
session. It builds a real `AppModel` with the live link on and runs the main run loop, so the app's own timers and
sockets work. Its `pickAndPlace` script opens the jaws, goes to the grasp point the guide shows, closes, lifts,
carries the task object to the goal, lowers it and lets go, each with the chosen mode's own inputs.

The same script runs in two places:

- `LocalPickAndPlaceTests`, in every default run, once per control mode against a model that reports `tool_pos`
  and once against one that does not, against `LocalTeleopServer` stepping 60 times a second, with the script's waits shortened to match (`pace: 0.3`). The script fails if the arm cannot
  reach the grasp point, the jaws do not close on the object, or the object is not lifted or leaves the jaws on the
  way to the goal. A working link that goes down, an emergency stop (on the phone, or in the server's `state`), or
  the server's states stopping while the link stays up (none for 5 s) fails the run at that step, with the app's
  last log lines. The arm and the object are read from the newest `state` on either connection, less than a second
  old. It passes only on what the server reported after the jaws let go on the goal: a `state` with
  `task_success`, or a `state` arriving after the last wait with the object resting inside the goal and the jaws
  reported open. That state, and the control connection's echo of a probe sent after the wait, must both arrive, so
  a link that goes down during the wait fails the run. A new episode alone is no success, because the server
  also resets when the object falls off the table. The test then checks that a success was seen, that the server's
  episode count is 1 (the scene reset once, after the success) and that the server's last `state` has no emergency
  stop. One more test runs it with a recorder on and checks that the guide, the saved take and the server's Wait
  reach the operating screen.
- `OperatorLiveTests`, in the Live plan, once per control mode, against the real server in Isaac Sim at full waits,
  with the same rule for a pass. `ServerMotionTests` adds scripted hand movements, the wrist following the phone,
  and the pick-and-place after many holds.

Every run prints one line, for example:

    PICK RUN (screenTurns): episode 0 -> 1, success seen YES, holds ended by the server 0, link lost no, object in goal no, 24 s, recorder none: PASS

It names the scheme, the server's episode before and after the run, whether a `state` said `task_success` after the
jaws let go, how many holds the server ended while they were held (its watchdog, or a late refusal), whether the
link was lost and during which step, and whether the `state` that arrived after the last wait had the object resting
in the goal with the jaws open. Last comes what the app's own model holds for the recorder at that moment, as the
operating screen's REC line is built from it: its state, the recording session's name and the saved count, for
example `recorder armed (session s-0101, 4 saved)`; `none` when the server records nothing, `not reported` when it
does not say. In a recording session, check the saved count against the session's file. A success there is shown
while the take is saved, but the server's states and the echoes of the app's probes come from its socket side, so
the run's last wait (5 s) needs no extra time: a silence that long is a lost link at 3 s first. It ends in PASS only
when the run passed by the script's rule, FAIL otherwise, or SKIP when the server reports no task.
`testALinkCutAfterTheLiftFailsTheRun` cuts the network path while the object is carried and expects the run to fail
for that reason.

`spokenPickAndPlace` is the same task with voice fine control in one continuous-listening session. The hand is made
with the feature and continuous listening on and the stand-in recogniser (`ScriptedOperator.speakingStandIns`); the
repeat-back and the cues stay silent. By hand it opens the jaws and makes the approach to 3 cm above the object and
2 cm beside it, near enough for the door's near-target gate. Then it presses the microphone once, a touch going down
and lifting on the capsule where the screen draws it, through the capsule's own touch rules (`VoiceControlTouch`).
From then on it hands a phrase to the recogniser only while the app listens, as the final result of the listen that
runs, and waits for the session to listen again before the next, as a person waits for the tick. It speaks the
alignment across the table, the descent and 「夾緊」, each phrase chosen from what the server reports (the tool point
against the object); lifts and carries by hand while the session pauses and resumes by itself; then speaks the
lowering and the alignment over the goal and 「張開」. With an object held the app steers the arm's own point, and
the jaws, which reach further from the base, take the object further than that point goes. So the hand carries in up
to three moves, the first half the way and each later one scaled by how much further the object went than the arm's
point in the move before; the spoken lowering stops by the jaws' height over where they closed and picks each phrase
by the furthest a phrase has taken them so far; and the object is aligned over the goal a little above the table and
again once it is down. It passes only on the server's report, by the same rule as
`pickAndPlace`. A refusal, a phrase the door never answered or a session that did not listen again fails the run at
that step with the app's newest voice records: the script does not work around any of them. It also asserts one press,
one `voice_session started`, no session end before the success, and no phrase handed over while something was held.
Each phrase prints a `SPOKEN PHRASE` line, and each run one line, for example:

    SPOKEN PICK RUN (screenTurns): 1 press, 8 phrases said, 8 accepted, 0 refused, 0 not taken, 0 handed while held, 10 listens, pauses held 8, volume_key 1, session ended why=scene_reset after the success, episode 0 -> 1, success seen YES, holds ended by the server 0, link lost no, object in goal YES, 29 s, recorder none: PASS

After the counts of phrases and the listens the session started come its pauses by reason and what became of the
session: here the scene reset that follows the server's success ended it. The rest is read as on the `PICK RUN` line.
`LocalPickAndPlaceTests` runs it in scheme A and B, `OperatorLiveTests` in scheme A.

`LinkStallTests` puts a network path under both of the app's sockets that can hold every message back in both
directions and then deliver them together, as an ordinary wireless network was measured doing for up to 1.8 s. A
1.8 s stall during an arm, gripper or wrist hold must cost that hold and nothing else: the link stays up, the
server's watchdog ends the hold, the phone plays LETGO with "Link hiccup." and no refusal, and the next hold
works. A longer stall is a lost link 3 s after the control connection's last message, and STOP pressed during a
short stall reaches the server when the path comes back. A STOP the server has not confirmed when a longer stall
loses the link is owed: the operator hears "No link. Not stopped." after "Link lost.", the screen shows the lost
link, and after connecting again `estop` goes out first and the server is stopped. The same tests cover a confirmed
stop, a stop from the server, a restarted server, an owed STOP released before connecting, a state from before a
release that must not confirm the STOP pressed right after it, and a reset from the stop that the server carried out
but whose answer the lost link kept back.

Before the app connects again, and before a server stops, these tests wait until the local server has read the close
of every socket the app closed (`LocalTeleopServer.openSockets` back to 0). On a CI runner, closing a socket
sometimes held up all networking in the test process for several seconds (3.7 s and 6.4 s were seen), so a connect
made right after a close did not start in time; the server only reads such a close after the hold-up has passed.

`LocalOperatorTests` uses the same hand against the local server for single behaviours: the wrist following the
phone in each scheme, STOP during a hold, the two ways out of a stop, and the holds that end when Settings opens,
the app leaves the foreground or the camera stops.

`LocalAssistTests` does the same for the hands-free aids, with the gestures in `ScriptedOperator+Assist.swift`: a follow
latched by each lock variant in both schemes, and its endings, each heard once; a tap on the guide's view from above
that arrives, in both schemes; a tap in the view's margin, refused with no start; a move that a server with a smaller
box cuts short, heard once as stopped short, in both schemes: before any correction when the move follows the pinch
point the server reports, and after at least one correction and no more than the profile allows when the server
reports none; a stall of the network path during a move, heard once as no arm data; an object held in the
jaws carried by a move; a touch during a move that stops it and starts nothing else while that thumb stays down; a tap
made right after a hold, with the server's answer to its stop held back by a stalled path, refused with "Wait." and
nothing on the wire, after which, once the answer has come, a second tap at the same point goes and arrives; and the
same with that answer lost while the listening connection goes on reporting, where taps are refused until the link's
own wait for an answer has run out, and a tap then goes and arrives. A refused tap is dropped: in both, the tap that
goes is a new one. No view lays out the screen in the unit-test host, so for a tap the hand also reports where the
guide's view from above is drawn, as the operating screen does.

`LocalFollowTests` runs moves to a tapped point the same way against a server model whose pinch point turns with the
arm's posture (`ServerModelConfig.toolTurn`, below): from the reset pose a tap arrives within the profile's tolerance,
heard as GO and "Arrived." alone; on an arm folded so that its jaws go the other way from the gripper link, a tap where
they cannot reach stops short by itself, heard as GO and the stopped-short ending alone; and a server that stops
reporting the pinch point during a move ends it stopped short, the arm stops, and what the link is asked to send never
jumps on the way.

`TeleopServerModel` (`Packages/TeleopCore/Sources/TeleopServerModel`) is one deterministic type with time passed
in. It applies the server's WebSocket rules and runs its simulation loop over a small world. Every number it uses
is in `ServerModelConfig`, with where it came from. `LocalTeleopServer` (`Sources/TeleopServerHost`) serves it on a
real WebSocket at 127.0.0.1, on a port the system picks, in real time. Its default is 60 steps a second, Isaac
Sim's nominal rate, faster than the simulation's machine manages; the protocol timers (the 750 ms watchdog, the
200 ms state broadcast) keep their real lengths.

Three of the model's choices exist for tests of the simulation's stop. `ServerModelConfig.reportsLoopHealth`, off by
default, as the recordings carry neither, puts `sim_stalled` and `loop_age_ms` in every `state`;
`ServerModelConfig.loopStallSeconds` (1 s) is how old the loop's last pass may be before the model calls it stalled;
and `ServerModel.stallLoop()` stops the loop for good while the front end keeps answering. A stalled model refuses
a scene reset `sim_stalled`, and a start and a stop release too once the checks of the stop's state before them have
passed (with the stop latched, a start gets `estop_active` and a release with no stop on gets `estop_not_active`). A
command that was queued but never taken by the loop is refused `sim_stalled` and latches the stop (`StallRuleTests`).

Two of the model's choices exist for tests of a move that follows the pinch point. `ServerModelConfig.toolTurn`, nil
by default, makes the pinch point a point fixed to a gripper that tilts with the arm's posture, as the gripper in
Isaac Sim does near its reset pose; the tool point in `state`, the grasp and where the jaw tips stop on the table then
follow it. `ServerModel.reportsToolPoint` starts as the configuration says and, turned off during a run, makes the
next positions go out without `tool_pos`, as from a server that has stopped reporting one.

## How the conformance tests compare

Strictly: every ack (seq, status, reason, in the same order), whether a `state` came with each ack and that
state's `estop` and `ik`, every error and echo, no other `state` while the client keeps sending at least every
200 ms, the same `state` keys and JSON types (the recordings have no `tool_pos`, so the replay turns the model's
`reportsToolPoint` off), and the final `estop`, `ik`, `episode`, `gripper`, `step`,
`task_success` and recorder fields. Loosely, with the reason in the test's header: the number of states in a
silence, ack times, final positions and angles. Two stalls of the real server's event loop are exempt from the
timing rules (`Exclusion.all`). In s11 the real jaws came down on the cube and stopped a move; the replay puts an
obstacle at that height (`Replay.obstacles`) so the model fails the move the same way and the rest is compared.

No recording so far has the recorder on (`rec` is "none" throughout) or reaches a success, so the recorder, the
success rule and the tracking safety stop are checked only by the rule tests. A recording of a pick-and-place with
the recorder on would close that gap.

The 18 recordings come from two runs of one server on one day: s00 to s14 from the first (s14 on sockets of its
own), s15 to s17 from the second. They are replayed in that order, with the recording script's unrecorded steps
between them (`Replay.plan`), so each scenario has the history it had: the episode count, the fields earlier holds
added, the step size.

## Recording a new scenario

This moves the arm in Isaac Sim a few centimetres: do it only when nobody else is using it (needs the live
server, and the tunnel and the relay started as in the live tests above).

1. Write it as a function in `scripts/trace_scenarios.py` and add it to `SCENARIOS`.
2. Run `python3 scripts/trace_scenarios.py` with no names: it records the greeting and every scenario in order, in
   one server run, and writes the files into `Packages/TeleopCore/Tests/TeleopServerModelTests/Recordings`.
3. Add the name to `Replay.order` and make `Replay.plan` follow the order the files were recorded in.
4. Add a test method for it in `ConformanceTests` and run `swift test`. A mismatch is a finding: fix the model, or,
   if the recording shows something that should not be modelled, add an `Exclusion` that says what and why. Do not
   loosen a comparison to make it pass.

A single scenario can be re-recorded by name, but its episode numbers then continue from wherever the server was,
so the whole set is the safer unit.

## What the model does not simulate

On purpose, to stay small; every number it does use is in `ServerModelConfig`, with its source.

- The arm is one point that follows its commanded point at a bounded distance per step. It has no joints, does
  not sag under gravity or stop short, and wrist angles do not move it (on the real arm a few degrees of wrist pitch
  move the jaws further than the grasp tolerance, which is why the model grasps only near the start pitch,
  `graspFlexTolerance`). Shoulder and elbow joint commands change those joint angles but not the point.
- The `tool` frame of `jog_start` and `move_delta` is treated as `base`.
- The jaws are a pinch point. They stop on the table but pass through the cube unless they close around it, so
  lowering closed jaws onto the cube does not fail a move as it can on the real server. A test can put an
  obstacle under the arm (`World.obstacleUnderArm`) to get that failure.
- The cube is grasped only with the jaws side by side (wrist roll within 15 degrees of 90) and the wrist near its
  start pitch; front to back, where the real grasp worked 1 time in 16, it never holds. A held cube keeps its
  offset from the pinch point and drops straight down when let go. It never tips, slides or gets pushed.
- Measured jaw and wrist angles are their targets; only the cube stops closing jaws.
- The loop runs at a steady pace (17 steps a second for the conformance tests, 60 in the socket host). The real
  one varies with load and sometimes stalls for half a second.
- The recorder is its state machine and counters only: no files, no camera. It does not send `rec_session` and
  `rec_mode`.
- Not modelled at all: cameras, the WebSocket ping, and three settings of the real server's socket side (from its
  source, which is not in this repository): the 8192-byte frame limit, the four-message inbound queue, and the 50 s
  it waits for a one-shot command to finish. The model's `commandDeadline` (45 s) is a different rule: how soon the
  loop must take a one-shot command. Malformed payloads that crash the real handler (an
  array where a name is expected) are answered as invalid instead.

## What CI runs

`.github/workflows/ios.yml` runs on every push and pull request. A newer push to the same branch cancels the run
still going for the older one. `ci/ios.yml` must be an exact copy: the `checks` job fails when the two differ. Three
jobs run side by side, so the fast ones report in a few minutes instead of waiting for the UI tests:

1. `checks`, on Ubuntu: `python3 scripts/check-strings.py`, `python3 scripts/check-dead-buttons.py`,
   `python3 scripts/check-arm-constants.py`, the scripts'
   own unit tests (`python3 -m unittest discover -s scripts -p 'test_*.py'`), the copy check, and a gitleaks scan
   of the whole history for leaked keys and tokens (the gitleaks version is pinned in the workflow).
2. `core`, on GitHub's `macos-15` image with the Xcode that image ships: `scripts/check-format.sh`, which only
   reports (below), `swift test` in `Packages/TeleopCore`, and the session safety checker
   (`tools/session-safety/scripts/check.sh`).
3. `app`, on the same image: XcodeGen at the version pinned in the workflow, `xcodegen generate`, then the first
   available iPhone simulator, picked as above; it boots the device of that name on the newest iOS, the one
   `xcodebuild` takes for a destination given by name, and waits until it has finished booting. Then
   `xcodebuild test` with `CODE_SIGNING_ALLOWED=NO`: the Critical plan on a push or pull request, the Default plan
   in the nightly run (02:00 Asia/Taipei, on the default branch only), and either one when started by hand
   (Actions, ios, Run workflow), logged to `build/xcodebuild.log` with its result bundle, then
   `python3 scripts/check-test-console.py build/xcodebuild.log` (below). Then the AssistOff plan on the same
   simulator, logged to `build/xcodebuild-assist-off.log`, with the same check on that log; this step runs only
   when the first plan and its check passed. It uploads both xcodebuild logs, the screenshots the UI tests attach,
   and the first plan's result bundle as artifacts.

A second workflow, `.github/workflows/git-hygiene.yml`, runs `scripts/check-git-hygiene.py` on every push and on a
pull request when it is opened, edited, updated or reopened. It reads only the pull request's title and body, the
branch name and the new commits' messages, never the files, and fails on Chinese, Japanese or Korean characters (with
the punctuation that goes with them), on co-author trailers and on tool-attribution markers. It can also run as a commit-msg hook.

A failure in the nightly Default run does not block a merge, since the merge rules only see the Critical run of the
pull request. Read the nightly result before a release.

`scripts/check-test-console.py` fails when the system log was copied to the unit tests' console after all, which
means a test plan lost its `OS_ACTIVITY_DT_MODE=NO`. In the unit tests' part of the log it looks for the lines the
networking library writes to the system log: its function names, such as `nw_listener_socket_inbox_create_socket`,
and the names its connection log gives each connection, such as `[C1:2]`. XCTest, `xcodebuild` and the app never
write them, so they reach the console only through that copy. Its message names the test plan to fix. It runs also
when the tests failed, since with the copy on the local-server tests can fail on a stalled console. It reads a local
log the same way: `python3 scripts/check-test-console.py <log>`.

The layout check runs with `continue-on-error`, so a finding shows on the run but does not fail it. CI's Xcode is
older than the one the code was laid out with, and the two `swift format` versions lay out a few constructs
differently, so a file that passes here can be reported there. `.swift-format` names only the settings that differ
from swift format's defaults (four-space indents, 120 columns, no indent inside `#if`, every rewriting rule off), so
that the older version can read it too. The strict check that counts is a step of the release procedure
(`docs/RELEASING.md`), run with the current Xcode.

CI never runs the Live plan or the safety checker's mutation run (`tools/session-safety/scripts/mutants.py`).
Run the mutation run yourself after changing the checker or a guarded code path.

CI's iPhone simulator and Xcode can be older than a current Mac's, so a UI test that passes locally can fail
there. Two differences matter: on iOS 18 a system permission alert's buttons have no identifiers (the UI tests'
`answerSystemPrompts` in `SystemPrompts.swift` falls back to their order), and a SwiftUI control built from `Label`
exposes its icon as a second accessibility element unless it has `.accessibilityElement(children: .ignore)` and an
`.accessibilityLabel`.
