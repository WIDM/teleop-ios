# Architecture

The app turns the iPhone's volume keys, touches on the screen and the phone's own movement into commands for a
robot arm in Isaac Sim, a robot simulator, and turns the server's answers into vibrations, sounds and speech, so
the operator can work mostly without looking at the screen. This note says where each part lives and how the parts
talk. The messages themselves are in `docs/PROTOCOL.md`; the tests are in `docs/TESTING.md`.

A few words recur here. `docs/PROTOCOL.md` explains them in full under "Words used here".

- **Control mode**: screen turns (scheme A), key turns (scheme B) or buttons. The first two, the *phone modes*,
  move the arm with the phone itself; buttons mode uses on-screen buttons.
- **Hold**: a control the server runs from a start to a stop. The app sends a start when it begins, updates or
  keepalives while it lasts, and a stop when it ends. The server runs one hold at a time. Most holds run only while a
  key, a thumb or a button stays down. With the hands-free aids on, an arm hold can also be one nobody keeps down: a
  follow the lock latched, or a move to a point tapped on the guide. The input rules own every hold either way
  ("The hands-free aids" below).
- **Hands-free aids**: lock, tap-to-go, the guide's additions and the cue for a hold a slow link stops, all turned on
  and off by one master switch on the aids' page, which the Aids button in the Settings header opens. With the switch
  off, none of them acts and the phone modes, Fine controls and STOP work without them; the other features described here, Fine controls and the handling of a
  paused simulator among them, do not depend on it.
- **Fine controls**: a panel of direction, jaw and wrist buttons that the two phone modes open from the operating
  screen ("Fine controls" below).
- **Final ack**: the server's answer to a start once the hold it started has really ended. A new start or a reset
  waits for it, at most 800 ms.
- **Probe**: the `test` message the app sends twice a second; its echo times the round trip and shows the link is
  alive.
- **Resync**: during a long arm hold, ending the hold on the server and starting a new one from where the arm got
  to, so the server's target never runs too far ahead of the arm.
- **Take**: one attempt recorded by the server's recorder; it is kept as a demonstration if it ends in success.
- **Stop exits**: the ways out of an emergency stop that the screen offers: reset the scene, or release the stop
  and keep the scene.

```mermaid
flowchart LR
  keys[Volume keys] --> AM
  touches[TouchSurfaceView] --> AM
  arkit[PoseTracker / ARKit] --> AM
  pad[ButtonPadView] --> AM
  AM[AppModel] <--> OC["OperatingController<br/>(InputArbiter, ButtonArbiter)"]
  AM <--> S[TeleopSession]
  AM <--> L["LiveLinkController<br/>(two TeleopLinks)"]
  L <-->|WebSocket| SV[(Server)]
  AM --> CP["CuePlayer<br/>(CueScheduler, CueTable)"]
  CP --> out[Haptics, sounds, speech]
  AM -->|OperatingDisplay| OS[OperatingScreen]
```

## The layers

| Layer | Where | What it may use | Built and tested by |
|---|---|---|---|
| Core | `Packages/TeleopCore/Sources/TeleopCore` | Foundation and `simd` only: no UI, no sockets, no clock | `swift test` |
| Server model | `Packages/TeleopCore/Sources/TeleopServerModel` | Foundation only | `swift test` |
| Socket host | `Packages/TeleopCore/Sources/TeleopServerHost` | the server model and Network.framework | `swift test` on a Mac |
| App | `App/Sources` | SwiftUI, UIKit, ARKit, AVFoundation, Core Haptics, the core | Xcode |
| App tests | `Tests/TeleopTests` | the app, the core, the server model, the socket host | Xcode |
| UI tests | `Tests/TeleopUITests` | XCUITest, the server model, the socket host | Xcode |

The three package targets are one Swift package (`Packages/TeleopCore/Package.swift`). XcodeGen builds the Xcode
project from `project.yml` (`xcodegen generate`); the project is not committed. Every app file that names a core type
needs `import TeleopCore`.

Everything that decides something lives in the core, where it runs in seconds without an iPhone simulator or a phone. The
app target connects it to the device. Nothing in the core reads a clock: `TeleopLink(send:now:)` takes a clock
closure, and the input rules, the feedback and the recorder narration take the time on every call. So a test can
play ten seconds in a millisecond, and the same input always gives the same output. The device parts (haptics,
sound, speech, the socket, the camera session, the speech recognizer of the voice experiment) sit behind six small
protocols (`HapticsPlaying`, `SoundPlaying`, `SpeechPlaying`, `LinkTransport`, `CameraSession`,
`AxisSpeechRecognizing`) that tests replace, and the phone's pose comes in as a closure (`AppModel(pose:)`).

### The core package

| Folder or file | What it is for |
|---|---|
| `TeleopSession.swift`, `FakeTeleopState.swift`, `Route.swift`, `TeleopNavigator.swift`, `BackStackRules.swift`, `HeldControls.swift` | The session: what was asked for (`TeleopAction`), the state the screens and the link follow, and which screen is up. |
| `HapticPattern.swift` | `Haptic`, the vibration patterns the operator feels, and the session's own haptic requests (`HapticCue`, `HapticCommand`). |
| `Input/` | The input rules for the two phone schemes: `InputArbiter` decides what each key press, touch and phone turn means; `Engagement` says who drives the arm now; `SurfaceLayout` gives the screen's zones, `OperatingPanes` the two halves of a wide screen and `OperatingPlacement` where the operating screen's controls go; `SystemCorner` turns the side safe area and the system's bar region into the corner to keep clear of; `RotationMapper` turns the phone's rotation into a wrist angle; `ThumbSlide` judges a thumb slid up the glass; `TranslationAxis` is the movement axis the voice experiment can choose; `InputConstants` holds every threshold. |
| `Assist/` | The hands-free aids: `Assist`, their one configuration; `GoPanel`, the guide's view from above as a tap is judged against it; `GoMove`, the path of a move to a tapped point. |
| `Guide/` | `GuideProjection`, the guide's projection, which the drawing and the tap both use. |
| `Buttons/` | Buttons mode: `ButtonArbiter` (one button at a time), `ButtonRamp` (the target a held direction button moves), `ButtonPadLayout` (where each button sits), `OperatorDirection` (the six directions; which robot axis each one is comes from the profile's `Frames`), `WristButtons` (the Wrist page's four buttons, and `WristButtonRamp`, the angle a held one asks for). |
| `Link/` | `TeleopLink`, one conversation with the server: it builds every message, reads every answer and keeps the rules about holds, final acks and resets. `ServerState` reads a `state` message. `WristLeadBound` keeps a wrist command from running ahead of the measured wrist. `SimStall` (`SimStallDetector`) judges whether the simulation behind the server runs; `ObjectHold` knows whether the jaws hold an object and so which path a pad hold takes; `SessionDismissal` names why a server that keeps one phone per simulator let go of this phone. |
| `Feedback/` | `FeedbackMonitor` turns what the link hears into `FeedbackEvent`s for the hold the operator has engaged; `OnTargetCue` decides the on-target haptic; `WorkAreaCue` tells when the commanded place leaves the work area; `JawsClosedReminder` decides when to tell the operator to open the gripper first; `GraspHints` decides the three grasp hints; `ServerRefusalClass` sorts a server's refusal into what the operator can do about it; `CueTable` says how each event is felt, heard or spoken; `CueScheduler` decides what plays when two coincide. |
| `Recording/` | `RecorderNarrator` compares successive states and says what happened to each take; `StopExits` decides which ways out of an emergency stop to offer. |
| `Profile/` | `RobotProfile`, what the app knows about one robot setup, with its strict JSON form and its validation (`docs/PROFILE.md`); `Frames`, how the operator's view, the robot base, the link and the world relate. |

`FakeTeleopState` is the session's real state, despite its name. With `liveLink` set, the connection, the latency
and the emergency stop follow the server. With it off, the app runs **practice**: a built-in demo with no server,
where a press the session accepts goes live at once and no message is sent.

### The app target

| Folder | What it is for |
|---|---|
| `TeleopApp.swift`, `AppModel.swift` | The entry point and the one model object. `AppModel` owns the session, the operating controller, the link controller, the cue player and the recorder narrator. Every screen talks to it. |
| `Operating/` | The operating screen's logic: `OperatingController`, `OperatingRules`, `OperatingDisplay`, `GuidePicture`, and `OperatingFixtures` for UI tests, `SpokenHold` (a spoken hold's state, refusals and endings). `Operating/Views/` draws it: `OperatingScreen`, `OperatingWords`, `GuideView`, `GuideWords`, `GuideLayout` (the fixed slots of the control surface). |
| `Screens/` | `RootView` (picks the screen from `session.route`; there is no `NavigationStack`), `ConnectScreen`, `SettingsScreen` (with the aids' page and the Voice page), `TutorialScreens`, `PermissionsScreen`, `ButtonPadView`. |
| `Components/` | `StopBand` (the STOP band of the other screens), the button styles, `HoldButton`, `PracticeBanner`. |
| `Link/` | `LiveLinkController` (the two sockets and the 30 Hz timer), `LinkTransport` (one WebSocket), `ProfileLoader` (chooses and reads the robot profile file, `docs/PROFILE.md`), and `Guidance.swift`, which holds the profile's pinch-point helper, `PhoneAxes` and `PhonePosture`. |
| `VolumeKeys/` | The volume keys' raw press and release events. |
| `Input/` | `TouchSurfaceView`, a UIKit view that reports every raw touch with its radius and time. |
| `Pose/` | `PoseTracker`: the phone's position and attitude from ARKit world tracking. |
| `Diagnostics/` | `SessionRecord`, a record of events kept in `Documents/session.log` (below), which also makes the copy that Settings' Share log hands to the share sheet, `HingeReader` and `PhoneState`, the fold's state and the interface orientation for that record, and `ExperimentTiming`, the timing telemetry some servers ask for (`docs/PROTOCOL.md`, "Timing telemetry"). |
| `Voice/` | `AxisSpeechRecognizer`: on-device speech recognition, one vocabulary per instance: choosing a movement axis by voice, an unfinished experiment that shows only with the launch argument `-voiceEntry YES`, and the voice check's phrase table. `VoiceListener`: the one listen the voice check and voice fine control share (below). `VoiceCheckModel`, `VoiceCheckAccess` and `VoiceCheckWords`: the voice check behind Settings' test switch (below). `VoiceControlModel` and `VoiceControlWords`: voice fine control's switch, its listen, its hand-over to the spoken door, its result and its words (below). |
| `Haptics/`, `Audio/` | `CuePlayer`, and the players it drives: Core Haptics patterns, three synthesised sounds, and speech. The players play what they are told and decide nothing. |
| `Localization/`, `Permissions/`, `Theme/` | The in-app language choice, the camera permission request, colours and sizes. |
| `App/Resources/` | The string catalogs (`Localizable`, `Speech`, `Buttons`, `InfoPlist`), each in English and Traditional Chinese. |

The camera run starts a new attitude frame. A waiting touch anchors at the first tracked sample of that frame.
A wrist hold already committed to an axis ends on the frame change. If the app restarted the camera after its
interruption, a frame stamped after the restart clears the interruption notice even before normal tracking returns.

The diagnostic record receives the app's events on a background write queue. Nothing the app decides, sends, shows or
plays reads this record; its one reader is Settings' Share log (below).
It retains each touch's starting point and the zone it is in, the panel it began over, its duration, farthest travel and
widest contact, and whether the input rules dropped it (`InputArbiter.fate(ofTouch:)`, which only reads), along with
camera, slow-link, settings, screen and speech events, each new size of the operating screen with the one before it, the
readings behind every refusal or ending for how the phone is held (`PhonePosture.Tilt`, which the rule itself judges
by), the last speeds of a hold that ended as too fast, each press and release of a volume key with how long it was held,
and each new status of an iPhone Duo's fold, which is recorded and decides nothing. A press the system cancels ends like
a release; the record alone tells them apart. The camera events say how long each tracking state lasted, from ARKit's
own reports of a change, and sample what the camera saw while tracking was not normal; what the app does goes by each
frame's state instead (`PoseTracker`). Addresses are masked before writing. The record is `Documents/session.log`,
appended across launches and set aside as `session.1.log` when it reaches 2 MB (`SessionRecord`).

Share log. The About section of the Settings form holds the version and, under it, a Share log row; the section's
footer says what the log holds (the times of the tester's actions, where they touched and the words speech recognition
heard; no audio, no server address). A press asks `SessionRecord.copyForSharing`, which on the write queue adds the
line `share log` as the newest line, writes what has gathered, joins `session.1.log` and `session.log`, oldest first,
into `teleop-log-<date>-<version>.txt` in `shared-log/` of the temporary folder (after removing every earlier copy), and
calls back on the main queue. Only then does `RootView`'s `LogSharePresenter` open a `UIActivityViewController` on the
copy; `AppModel.logShare` (`idle`, `copying`, `showing`) holds where this stands. The copy is removed at the next share
and when the app next starts. If the copy cannot be made, no sheet opens and the footer says so.

The sheet is the one screen of the app that covers the STOP band, so the row can be pressed only while the arm cannot
move: in practice (there is no arm), while stopped, and while not connected or with the link lost. While the link is
connecting or the arm is connected the row is grey and the footer says to disconnect or tap Start practice first
(`AppModel.mayShareLog`, a `switch` over the operating states in which a new state is "no" until it is added). If the
state changes to one where the row is grey while the sheet is open, or Settings is left, `AppModel` puts `logShare`
back to idle in the same `refreshOperating()` and the presenter closes the sheet and everything the sheet opened on top
of itself, so the STOP band is uncovered again. The presenter does not rely on one callback: it compares the copy the
model wants with the sheet on screen after each change, each end of a presentation or dismissal, and each time the
sheet goes away. Only the pure decision (`LogSharePresenter.step`) has an automated test; closing the sheet itself
(including from a screen the sheet opened) is checked by hand.

The form scrolls on a small phone and its last screenful does not promise to hold the Recording section. What
`ShareLogUITests` measures, at 667 pt and at 874 pt, in practice, connected and stopped, in both languages, is that the
last screenful shows the Share log row and its whole footer under the title bar and above the STOP band, and that the
row is on screen at a place a touch reaches (while the arm is connected the row is grey and does not respond).

The fixed aiming layout reports the drawn rectangle of each view. A rear tap changes height while keeping depth.
Inside the column around the jaws it keeps both horizontal coordinates. During a tapped move, touching a view
holds the current command and lifting promptly retargets the existing hold. The arm may continue towards the
held command while the finger is down. A key, STOP, a touch outside the views, or a long or sliding contact ends
the move. The new path waits for a position measured after the change. These are the `views` aid (`ViewAim`): where the
rear view's top lies above the table (9 cm with the SO-101 profile) and how long a retargeted move may run (30 s, ended
as "Time is up."). A tap in the rear view's narrow column around the jaws that asks for less than the travel height, with the jaws
already at it, says "To lower further, hold the upper volume key." and moves nothing (`GoPanel.aimBehind`).

## The session and its routes

`TeleopSession` is a value type: the state, the screen stack and the pending haptic requests, changed only by
`perform(_:)`. A route is one entry of the screen stack. Its raw values (`Route.swift`) are identifiers only.

| Route | Drawn by | How the operator gets there |
|---|---|---|
| `s2_permissions` | `PermissionsScreen` | every launch until `p4_standby` has been reached once: the first launch after an install, and a launch after one that ended during the tutorial |
| `t1_tutorial` to `t3_tutorial` | `TutorialScreen` | Continue on the permissions screen: three pages on the controls of the mode chosen in Settings |
| `p4_standby` | `OperatingScreen` | every launch once it has been reached; Done in Settings; the end of the tutorial; leaving a stop |
| `p5_connection` | `OperatingScreen` | a connection made from Connect; Back on Connect |
| `p6_high_latency` | `OperatingScreen` | two slow round trips in a row while on `p4_standby` |
| `p7_keyboard` | `OperatingScreen` | only the launch argument `-startRoute` |
| `s4_estopped` | `OperatingScreen` | STOP, or an emergency stop the server reports |
| `s1_connect` | `ConnectScreen` | tapping "Not connected" on the operating screen; Disconnect in Settings; a working link lost on `p4_standby` or `p6_high_latency` while the robot is not stopped |
| `s6_settings` | `SettingsScreen` | a tap on the gear |

The five operating routes look the same: the screen shows the state, not the route. They differ only in what the
session does on them. A lost link opens Connect from `p4_standby` and `p6_high_latency` unless the robot is stopped;
otherwise the operating screen stays and shows Link lost, or STOPPED while the robot is stopped. The app does not
reconnect by itself.

The first time `p4_standby` is reached, the app saves `firstRunDone`, and every later launch opens there.
`-startRoute <raw value>` opens any route, for UI tests.

## The operating screen

`OperatingScreen` is the screen the operator holds while driving. It draws `AppModel.operating`, an
`OperatingDisplay`, and reads nothing else about the link. `AppModel.refreshOperating()` rebuilds that display
whenever something it depends on changes, and writes it only when it differs.

The screen is split into zones by `SurfaceLayout`, from the screen size and safe-area insets:

- **Top band**: the gear (opens Settings) at its left end, the REC line (what the server's recorder is doing), the
  link dot, the mode chip, "Hold to reset", and a countdown bar while the band is held. A touch that begins within
  12 pt of the left or right edge is dropped there (the edge-grip filter), so the gear answers over a wider area than
  it is drawn in (`SurfaceLayout.gearTouch`): from the left edge to at least 56 pt, which leaves 44 pt past that strip
  on every phone. Where that reaches the row beside the gear, on a screen as short as 667 pt, "Hold to reset" is
  drawn 12 pt further right. On an iPhone Duo the gear itself is drawn past the strip, and on its inner screen past
  the glass's rounded corner; the glass left of it is the gear's too, so a finger resting there starts no reset. The
  corner's radius, 55 pt, comes from the simulator's device file, as no public API gives it.
- **Control surface**: one state word in a state colour, with detail lines. In the phone modes it also holds the
  guide and the scheme's faint hints (scheme B's Open and Close at mid height, beside the guide); in buttons mode,
  a state strip and the button pad.
- **Gap**: a strip above STOP where a touch does nothing, so a resting thumb does not stop the robot.
- **Bottom band**: STOP 急停, in every state and every mode. It ends where the bottom safe area begins.
- **Bottom safe area**: the strip under STOP where the home indicator sits and the system's swipe home begins.
  It is drawn like the gap, and a touch that begins there does nothing, even when it slides up into the band. A
  phone without a home indicator has none, and its band reaches the bottom of the glass.
- **System corner**: on a phone with a side safe area (iPhone Duo), the corner the system keeps for its pill (the
  camera, the time, Wi-Fi) at the top of that safe area. `SystemCornerReader` reads it from UIKit: the side safe
  area's strip from the top of the screen to where the system's bar region on that side begins
  (`UIView.LayoutRegion.bar(onEdge:extent:)`, iOS 27.1). A touch that begins there does nothing, as in the gap. A
  phone without a side safe area, or an iOS without that region, has none, and nothing below changes.

Nothing a finger can press comes within 8 pt of the system corner. `OperatingPlacement` (core) decides where the
pressable parts go beyond the zones: the top row ends short of the corner, the lift column starts under it (Up and
Down share the rest of their column; where that rest is too short for two 60 pt buttons the column stays where it
was rather than run into the gripper row), and the wide release and reconnect buttons and the state
words keep the corner's width and margin from both sides where they are level with it, so what is centred stays
centred. The screen draws from it and `SystemCornerTests` checks every plan against the corner.

### Two halves

A screen wider than 700 pt, which is an iPhone Duo's inner screen (951 by 669 pt), is laid out in two halves
(`OperatingPanes`, core). The fold is its middle; each half keeps 8 pt from it, and `OperatingPlacement` puts every
button whole inside one half. Only the top band, STOP and the phone modes' gestures cross the fold. At 700 pt and
under there are no halves, and nothing is laid out differently.

- **The controls' half** is on the side of the hand set in Settings. It holds buttons mode's strip and pad, the fine
  panel, Release, Reconnect, the word that opens Connect, and the Fine controls button at the screen's outer edge.
- **The half for looking** holds the bottom row's other slot: the microphone, the voice check's buttons with their
  card, or the hidden axis control. While both views stand there, the slot is beside the Fine controls button instead.
- **The guide** (`OperatingPlacement.guidePlace`) has one view in each half while the phone moves the arm
  (`BothHalvesLayout`): the state and the view from above on the left, the view from behind and the read-outs on the
  right, for either hand, both on one scale. In buttons mode, with the fine panel open, and while the state takes
  several lines and no hold can start (`OperatingRules.stateNeedsRoom`), both views stand one over the other in the
  half for looking (`GuideSlots.looking`), and the controls' half has the words and the buttons.
- **Touches.** In buttons mode and with the fine panel open, a touch that begins on the half for looking, or on the
  strip along the fold, is ignored until it lifts (`OperatingController.restsOnLookingHalf`): it is the thumb that holds
  the phone, and it must not keep the wrist buttons dead as a finger on the pad does. For spoken commands it is a finger
  like any other: it ends a spoken hold, and the door refuses (`engaged`) while it rests. STOP is in neither half.

`OperatingPanesTests` (core) and `PanesLayoutTests` check the halves, for every plan, fixture and arm profile.

When the screen's width or height changes (folding or unfolding), every move ends with its stop, held or not, as on
leaving the app, a listen in progress ends uncounted as on a camera stop (a continuous-listening session ends with
it), and every pad button counts as lifted. Every touch down at that moment is forgotten, as on returning
to the app, and so is a finger on one of the fine panel's wrist buttons or one that slid off a button: the platform
may never end a touch on a screen that went dark, and an end that arrives later is ignored.
A volume key held across it stays dead until released. A new corner or new insets alone end nothing.

One `TouchSurfaceView` covers the whole screen, safe areas included, and everything drawn over it lets touches
through. The input rules hit-test the same `SurfaceLayout` rectangles the screen draws, so a band cannot be drawn
in one place and judged in another. Three controls take their own touches: the button pad, **Release, keep scene**
(a one-second hold, shown only in the stopped state when the stop exits offer it), and the "Not connected" word,
which opens Connect. The screen keeps the phone awake while it shows.

What it shows comes from two pure functions in `OperatingRules`:

- `state(_:)` picks one `OperatingState` from the `OperatingFacts` that `AppModel` gathers, highest first: the
  simulator behind the server not responding, then paused, while the link is up (`docs/PROTOCOL.md`, "When the
  simulation stops"); stopped; not connected, connecting or link lost; camera stopped; a take just saved (2 s); the
  hold engaged now (moving, locked on, going, turning, tilting, opening, closing); a refusal just heard, the server's
  kinds of refusal included, or why a follow or a move nobody held just ended, whichever is newest (1 s); the server
  resetting or saving; slow link; the phone's position not known, with its reason; ready.
  A STOP that has reached no server is not shown as stopped, nor as anything below the link's row: the link's state
  shows, also while Connect replaces a link that is up (see "From a press to a message").
  `OperatingWords` turns the state into the word, its details and its colour, in the app's language.
  The phone's position not known (`notTracking`) takes only the place of ready, in the phone modes with the fine panel
  closed, and stays until tracking is normal: the back camera sees too little, the phone moves too fast, or tracking is
  starting, each with what to do. The reason comes from each ARKit frame (`PoseTracker.onTrouble`,
  `AppModel.trackingChanged`) and only the screen goes by it: the input rules go by the pose. A loss is told after
  500 ms, a start after 2 s (`TrackingGap`), and at once when the camera was stopped during the gap or a press was
  refused for it. The off-target grasp hint's words take the line under it for their 4 s.
- `arm(_:commanded:gripping:profile:goTarget:commandOutside:lowestGripperZ:lowestPinchZ:)` builds an
  `ArmReading` from the newest server state and the robot profile: where the jaws pinch, where the arm is being sent
  during a move, how far the jaws are open, the wrist angles, and the target and goal when the server reports them.
  The last four arguments, nil by default, carry what the hands-free aids add: where a move to a tapped point is
  headed, the side the commanded place is outside the work area on, and the lowest heights a downward stall reached.
  Practice has no reading. The pinch point comes from `RobotProfile.pinchPoint`: the server's `tool_pos` when the
  state carries it, otherwise the reported arm point plus `toolOffset`, marked approximate where the profile's
  accuracy rule allows more than half the grasp tolerance of error.

Two lines can ride under a state's own lines (`OperatingWords.look`). With the aids off, in a phone mode on a real
server, the line "Hands-free aids off: taps do nothing" shows in every state except a stop and a simulator that is
paused while stopped or not responding. On the first translation of an episode that starts with the jaws shut and
nothing held, "Gripper is closed. Open it before moving in." shows for 4 s under a moving state
(`JawsClosedReminder`, `OperatingRules.openJawsFirstShownMs`): the server starts every episode with the jaws closed,
and opening them beside the object sweeps it away. That line is shown only, never felt or spoken, and the move is not
held back. It goes when the jaws open or hold something, and a scene reset, a new episode or a new connection arms it
again.

The **guide** is that reading as a picture: the workspace from above and from behind on one left-right axis, and a
few read-outs under it. `GuidePicture` works out every place and read-out as plain numbers, through one
`GuideProjection`, and `GuideView` draws them. `AppModel.refreshOperating` builds one picture per refresh into
`OperatingDisplay.guide`: the screen draws that picture and the on-target cue judges by it, so the two cannot
disagree. It is shown in the phone modes while Settings → Task aid is on and a reading exists. The target, the goal,
"On target" and "Holding" appear only when the server reports task objects. An approximate pinch point is drawn
as a hollow ring with no centre dot, an orange line says "Jaw position is approximate", and the guide never says
"On target" then. While a move to a tapped point runs, a white cross in both views marks where it is headed. The
guide's additions draw more when their aids are on ("The guide's additions" below).

`OperatingFixtures` holds a named `OperatingDisplay` for every state; `-operatingFixture <name>` shows one and
nothing overwrites it, so UI tests can photograph each state.

Connect, Settings, the tutorial and the permissions screen are ordinary SwiftUI screens. Each keeps `StopBand`, a
red STOP band that acts on touch-down, at its bottom just above the bottom safe area; the red ends with the band.
Settings shows a red STOPPED band at the top while the
robot is stopped.

## The input rules

Settings → Control → Mode picks one of three control modes (`ControlMode`), kept across launches:

| Input | Screen turns (A) | Key turns (B) | Buttons |
|---|---|---|---|
| vol+ held | the arm follows the phone | the arm follows the phone | changes the volume |
| vol− held | the jaws close | the wrist follows the phone's turn or tilt | changes the volume |
| a thumb on the control surface | held while the phone turns: the wrist follows; slid up 10 mm and held: the jaws open | held on the half under the thumb: the jaws close; on the other half: they open; the centre band does nothing | the pad: Forward, Back, Left, Right, Up, Down, Open, Close, and a Fine / Coarse switch |
| vol+ pressed, with lock set to press then press (aid) | the arm follows the phone with no key held, until any key or touch stops it | the same | changes the volume |
| a thumb slid up the control surface while vol+ is held, with lock set to hold then slide (aid) | the follow goes on with no key held, until any key or touch stops it | the same, the centre band included | nothing |
| a short, still tap on the guide's view from above or from behind (aid) | the jaws go to the point tapped, at a travel height above the table; a tap on the view from behind sets the left-right place and the height; not while the camera is stopped | the same; on a half the tap must lift before the half's dwell | nothing, also on a screen in two halves, which draws the guide |
| any key press or new touch while a follow or a move nobody holds runs (aid) | stops it, and does nothing else until released; with the `views` aid, a touch on a guide view during a move to a tapped point instead holds the move, and a prompt lift retargets it | the same | cannot happen |
| Fine controls while a follow or a move nobody holds runs (aid) | stops it, and opens the panel once the stop is confirmed (1.5 s at most, else no) | the same | cannot happen |
| Fine controls, Wrist page: Tilt up, Tilt down, Turn left, Turn right held | the wrist turns at 20°/s or tilts at 10°/s within the wrist gesture's limits until released | the same | cannot happen |
| the bottom band | STOP, at touch-down | STOP, at touch-down | STOP, at touch-down |
| a touch that begins in the bottom safe area, under the band | nothing | nothing | nothing |
| the top band held 2 s | reset the scene | reset the scene | reset the scene |
| a tap on the gear | Settings | Settings | Settings |

Settings → Hand says which hand holds the phone: scheme B closes on the half under that thumb, and the pad puts
Close on that side. One input at a time: a press that begins while another hold runs is dead until it is released.
A follow or a move nobody holds has no input to release, so for it the rule works the other way: the next key
press, or the next touch that passes the palm and edge filters on the control surface, the top band or the gear,
ends it, and that input is then dead and silent until it is released. With the `views` aid (the fixed aiming views of tap-to-go, "The hands-free aids" below) a move to a tapped point
differs: a touch that lands on a guide view holds the move and, lifted promptly, retargets it; a touch in the gap, a
palm or edge touch on the top band or the gear, and a touch on the surface off the views end it ("Tap-to-go" below).
Fine controls end it too, and the panel opens
on the condition it always needs, the arm stopped and the server's word on that stop, with no second press; if that
word does not come within 1.5 s the press plays no, and any other input, STOP, a lost or slow link, Settings, a scene
reset, a mode change or leaving the app meanwhile drops it. Inputs that were already down when such a
move began end nothing and stay silent. A wrist hold commits to one axis, turn or tilt, and follows the phone's
rotation on it from where the hold began, within per-hold limits (`InputConstants.rollClampDeg`, `tiltClampDeg`).

How the raw inputs arrive, all on the main queue:

- **Keys.** `VolumeKeyInput.swift` puts an `AVCaptureEventInteraction` (iOS 17.2 and later) behind the operating
  screen. vol+ is `InputKey.upper`, vol− `InputKey.lower`; began is a press, ended or cancelled a release. They go
  to `AppModel.keyEvent`. iOS delivers them only while the camera is in use, which `PoseTracker`'s ARKit session
  keeps in the phone modes. In buttons mode the camera is off and the keys change the volume.
- **Touches.** `TouchSurfaceView` reports each touch's phase, place, radius and `UITouch.timestamp` to
  `AppModel.touch(_:at:)`. The pad's buttons go to `buttonDown`, `buttonUp` and `selectSpeed`.
- **Phone motion.** `PoseTracker` hands every ARKit frame's camera transform and timestamp to
  `AppModel.poseFrame`, which passes the phone's attitude to the input rules. The link reads the phone's position
  through the `pose` closure for arm holds.
- **Interruptions.** ARKit stopping the camera (`PoseTracker.onInterruption`) and the app leaving the active state
  (`AppModel.activeChanged`) end every hold. While the camera is stopped no tap on the guide is taken either
  ("Tap-to-go" below).
- **Camera failures.** ARKit can also end the session with an error (`PoseTracker.failed`), after which it reports
  nothing until the session is run again. The tracker forgets the pose, and every hold ends as at an interruption
  (`onFailed`, `OperatingController.cameraFailed`). The tracker then runs the session again by itself after 1, 2 and
  4 seconds, at most three times in 60 seconds, and only while the app is active; the first frame of the new run shows
  the camera is back. An input held across the failure is dead until released, as after an interruption: its release
  may never have reached the app. The jaws need no camera, so a jaw hold can begin before the camera is back; the next
  failure ends it, and the next restart does when a volume key or a touch on the control surface holds it. Without
  camera access, or once the restarts are used up, the tracker waits: leaving the operating screen or the app and
  coming back tries again with a fresh count. `AppModel.cameraFailure` says which of these it is; the operating screen
  shows that the camera stopped and, when no restart comes by itself, what to do.

`OperatingController` is the only place where these become commands. It feeds keys, touches, attitude samples and a
30 Hz tick to `InputArbiter` (schemes A and B) and the pad to `ButtonArbiter`, each time with the facts of the
moment from `AppModel.inputFacts()`: whether a start may go out (stopped, no link, Settings open, slow link, server
busy), whether the phone is tracked (never while the camera is stopped) and held upright, whether the top band may
reset, whether the jaws grip, the measured wrist angles, and whether a STOP would reach a server (either connection
up, or practice). While tap-to-go is allowed (`assist.goTo`), they also carry the measured arm (`ArmFix`), from the
first arm position the server reports: the pinch point of the newest position either connection reported, its age,
whether the link is pausing the hold, whether a position from after the server finished the last hold this phone
ended has been heard, the gripper link point of the same position, and whether the server reported the pinch point
there (a usable `tool_pos`) or it is the profile's estimate. And they carry the guide's view from above as drawn
(`GoPanel`), only in a phone mode, while the guide is drawn and the camera is not stopped. In buttons mode the input
rules still judge the bands. Each command they return becomes a session action (`model.send`), a link call, or a cue
(`model.raise`).

Leaving the operating routes (Settings, Connect, the tutorial), the app leaving the active state, and an ARKit
interruption each end every hold with its stop. An input held across any of them stays dead until it is released.
Each tells the input rules why (`InputEvent.holdsEnded` with an `Interruption`): for a hold tied to an input every
reason does the same, and for a follow or a move nobody holds the reason picks the ending the operator hears.

## Fine controls

In the two phone modes, with the link up or in practice, a Fine controls button sits at the bottom of the control
surface. It opens a panel there (`OperatingScreen`, `OperatingController.precisionPanelOpen`): the pad's buttons at the
fine speed, 1 cm a second (`ButtonRamp`), under a bar whose left half is the Move / Wrist switch and whose right half is the way back ("Return to
phone control"). Buttons mode has the pad already and no such button. The panel does not depend on the aids' master
switch.

- **Move page.** The pad as buttons mode has it. Its holds are the pad's, on the path `ObjectHold` picks ("Which path
  a hold takes" below).
- **Wrist page.** The cross's four buttons become Tilt up, Tilt down, Turn left and Turn right (`WristButton`); Up,
  Down, Open and Close stay. A held wrist button sends the wrist hold the phone's rotation sends (`orient_start`,
  `orient_update`, `orient_stop`), with an angle that grows from the moment the start went on the wire: 20 degrees a
  second for turn, 10 for tilt (the profile's `wrist.turnRateDegS`, `tiltRateDegS`, with the same signs as the phone's
  turn and tilt), held to `RotationMapper.limits`, the range of the
  phone's own wrist hold, and sent through `WristLeadBound`. The long buzz at the end of the range plays once per hold
  (`OperatingController.claimWristLimitCue`). For a server that reports no wrist angles, the tilt a button
  asks for is added to the tilt commanded since the last reset (`InputArbiter.addPanelTilt`). A finger that slides off its button ends the hold and stays dead until lifted. The
  page switches only with no finger on a button; otherwise the press says "Let go first." A gear touch that begins
  during a wrist or pad hold is dead until lifted, with the same words.
- **Opening.** The panel opens only when nothing is held or moving: no key, touch or button down, no countdown, no
  hold of the arm, the gripper or the wrist, and, on a live link, an arm position that the server sent after the last
  stop has been heard (`OperatingController.panelMayOpen`). Otherwise the press says "Let go first." and the panel
  stays shut. While a follow or a move nobody holds runs, the press ends it as any key press would ("Stopped here.")
  and the panel opens once the stop is confirmed; if that takes 1.5 s (`panelAskWaitS`) the press plays NO and the panel
  stays shut, and any other input, STOP, a lost or slow link, Settings, a scene reset, a mode change or leaving the app
  meanwhile drops the request (`settleAskedPanel`).

## From a press to a message

A held vol+ in scheme A:

1. `AppModel.keyEvent(.upper, down: true)` → `OperatingController.key` → `InputArbiter` returns
   `.startTranslation`.
2. The controller calls `model.send(.holdArmStart)`. `TeleopSession.perform` decides: connected, not stopped, not
   blocked by a slow link? Then `armMoving` becomes true and any gripper or wrist hold ends, because the server runs
   one hold at a time. Otherwise the press is refused and the operator hears why.
3. `AppModel.driveLink` compares the state before and after and mirrors the change onto the link: the session
   decides, the link follows. Here it calls `LiveLinkController.startHold`, which notes where the phone is and calls
   `TeleopLink.poseStart`; the `pose_start` text goes to `WebSocketTransport.send`. If the link cannot start (no
   tracked pose, the phone held sideways, a reset pending), the session ends the hold again and the operator hears
   why.
4. `LiveLinkController.tick` runs 30 times a second. During an arm hold it reads the phone's position, smooths and
   scales the movement since the press, turns it into the server's axes and sends `pose_update`. It also keeps the
   point it is sending the arm to (`commandedArm`), which the guide's additions judge: where the arm stood when the
   server hold started plus the displacement sent. With any of the hands-free aids on, that start point is the newest
   arm position either connection has reported when the hold's start goes on the wire, at once or after it waited for
   the last hold's final ack; with the aids off it is the control connection's position at the press, as in version
   1.0.1. A hold on the pinch point (`control_point: "tool"`) starts from the newest pinch point either connection has
   reported, at the press, and with an aid on again when its start goes on the wire. A start re-sent by a resync takes it from the answer the resync waited for. The same tick sends keepalives
   during a gripper hold, the wrist target during a wrist hold, a probe twice a second, and anything held back that
   is now due.
5. Releasing vol+ gives `.stopTranslation` → `.holdArmEnd`; `driveLink` calls `endHold`, which sends `pose_stop`.

The other holds take the same path. A wrist hold sends `.wristStart`, then each new angle goes to
`LiveLinkController.setWristTarget`, and the tick streams it through `WristLeadBound`. A button hold calls
`AppModel.startButtonTranslation`, and the link streams `ButtonArbiter`'s ramp instead of the phone's movement. A
latched follow is the phone's arm hold that the key's release no longer ends. A move to a tapped point calls
`AppModel.startArmHold(.going)` and takes the button hold's path (`LiveLinkController.startButtonHold`), with
`OperatingController.goOffset()` streamed in place of the ramp.

STOP sends `.stop`: the session latches the emergency stop and ends every hold, and `driveLink` sends `estop` on
every connection that is up, even when the stop is already latched. `AppModel.pressedStop` holds where the STOP
that latched the stop stands until it is released: sent, confirmed or owed. It is confirmed by a `state` saying
stopped that the server wrote after reading its `estop` (`LiveLinkController.estopConfirmed`, from the `seq` the
server puts on every state). A reset asked for from the stop clears the server's stop as soon as the server reads
it, even one it refuses, so it puts a confirmed STOP back to sent, and nothing confirms it again; a STOP pressed again
starts over as sent and waits for its own confirmation. It is owed when, at the press, the control connection had not
had its `welcome` and the listening connection was not up (after the `welcome` the server reads it, though the first
`state` has not come), or when the link goes before it is confirmed. An owed STOP has reached no robot: the operator hears "No link. Not stopped." (after "Link lost."), the
screen shows the link's state instead of STOPPED, and `estop` goes out first after the next `welcome`, with the
alarm. Whenever the stop is latched at a `welcome`, `estop` goes out first, also for a confirmed stop or one the
server latched, then without a word: the server may have restarted.

The top band held 2 s calls `AppModel.runReset`. In the stop state it sends `reset_scene`, and the server's
confirmation releases the stop, unless STOP was pressed again since. **Release, keep scene** releases the stop and
sends `estop_reset`; it is offered, and accepted, only when `StopExits` allows it (no recorder, an unknown server,
or practice).

## The link

`LiveLinkController` keeps two WebSocket connections to the same address, each with its own `TeleopLink`:

- The **control connection** says `hello`, then carries every command: starts, updates, keepalives, stops, `estop`,
  `estop_reset`, `reset_scene`, and a `test` probe twice a second that measures the round trip and keeps the link
  counted as alive. The server sends it `state` only while it sends nothing, so it hears no `state` during a hold.
- The **listening connection** opens after the control connection's `welcome`, says `hello` and then only listens
  (it sends `estop` too when STOP is pressed). The server sends it `state` every 200 ms, holds included. It owns no
  hold, so its closing never stops the robot. If it drops, it opens again 2 s later without a word to the operator.

Every `state` from either connection goes to `FeedbackMonitor` and then to `AppModel` (a state that left the server
earlier than one already handled is dropped). `AppModel` keeps it as `serverState`, for the guide and the operating
state, and hands it to `RecorderNarrator`. Only a `state` on the control connection latches the emergency stop or ends a
resync, and only such a state ends a tap's wait for the server's answer to the last stop until the link's own wait for
that answer has run out ("Tap-to-go" below). The link counts as lost when the socket closes, when the link is not ready
(a `welcome` and a first `state`) within 5 s, when the control connection hears nothing for 3 s, or, while the listening
connection is up, when neither hears anything for 3 s (`TeleopLink.staleAfterMs`, `LiveLinkController.quietLinkMs`). An
ordinary wireless network was measured holding every message back for up to 1.8 s. During a hold the control connection
hears only the probe echoes, twice a second, so a stall of up to about 2.5 s keeps the link; one longer than 0.75 s ends
the hold in progress, by the server's own watchdog. The app does not reconnect after a lost link.

### Which path a hold takes

A pad, Fine controls or Up and Down hold takes the path `ObjectHold.padHoldPath` gives. With a tool calibration in
`welcome` and nothing held, it is the pinch point's (`control_point: "tool"`), and for Up and Down, where `welcome`
offers coordinated height, the coordinated one. Once the server has reported contact for a close and nothing has let go
since, it is the gripper link origin's, for every direction, with neither: carrying the simulator's cube on the pinch
point's path lifted it in 1 trial of 10, and on the gripper link's path it reached the goal in 9 of 10. `ObjectHold`
changes only on contact reported, an open sent or refused, a state showing the jaws opening, a scene reset (the
answer, or a state naming a new episode), a new control connection and the grasp hints' "Not lifted." or "Dropped."; an emergency stop changes nothing, since the
jaws stay shut on what they hold. A free phone move (no axis chosen) and a move to a tapped point always take the gripper link's path.
A hold on the pinch point caps its lead at 5 mm and resyncs after 0.5 s (`robot.motion.tool_max_lead_m` and `server.resync.tool_after_ms` in the profile; 5 mm and 0.5 s are the SO-101's); a
coordinated height hold keeps one server hold and one reference. `docs/PROTOCOL.md`, "Pinch-point holds and
coordinated height", has the messages.

### The simulation, a refusal and a dismissal

- **The simulation stops.** `LiveLinkController` feeds every `state`, every refusal, every stop it sends and every
  answer to it, and the clock, to a `SimStallDetector` (`Link/SimStall.swift`), pure like the rest of the core. Its
  level, running, paused or not responding, sets `TeleopLink.startsBlocked`, which keeps every start, reset and release
  off the wire and lets stops and the ends of holds through. `AppModel` turns a change of level into the operating
  state at the top of `OperatingRules.state` and, for some changes, a cue: a pause is only shown, not responding is
  announced once, and the simulator running again after not responding is announced, with a stop latched during the
  pause explained on its own. The not responding state offers **Reconnect**:
  `AppModel.reconnect` sends the stop first when none is latched (`stopBeforeReconnect`), keeps the connection until
  the server confirms it or `LiveLinkController.reconnectStopWaitMs` (1 s) has passed, then sends `.disconnect` and
  `.changeServer`, which opens Connect. A stop that is not confirmed is owed, like any STOP. `docs/PROTOCOL.md`, "When
  the simulation stops", has the signs and the levels.
- **A refusal's kind.** `ServerRefusalClass` sorts the reason of a server's refusal or ending of a manual arm hold
  into touching something, a joint limit, out of reach, the simulator's stop, or other. `FeedbackMonitor` raises
  `FeedbackEvent.serverRefusal` with the kind, and `CueTable`, the screen's words (`OperatingState.serverRefused`) and
  the speech say what to do. A start the link kept off the wire because the simulator stopped is told the same way, as
  a `sim_stalled` refusal.
- **A dismissal.** `TeleopLink` turns an `error` with the code `session_in_use`, `session_taken` or `idle_timeout`
  into `LinkEvent.dismissed`; `LiveLinkController` passes it on as the session action `.dismissed(reason)`;
  `FakeTeleopState.dismissal` keeps it until a new connection attempt, an explicit disconnect or leaving the session
  clears it, and Connect and the stopped and link-lost states say it (`OperatingWords.dismissal`).
- **The name.** `LiveLinkController.clientName` builds `teleop-ios/<version> (<build>) install=<code>`: the code is
  eight random hex digits made when the app first starts and kept in the app's settings (`installCodeKey`), so a phone
  restored from another phone's backup has that phone's code. `App/PrivacyInfo.xcprivacy` declares it as a device
  identifier, linked to the install, used for analytics and not for tracking.

## From an event to something felt or heard

Four parts raise `FeedbackEvent`s, all through `AppModel.raise`:

- `FeedbackMonitor`, inside the link controller, for the engaged hold: it went live, it was refused, it reached a
  limit, the jaws closed on something, the app or the server ended it, the scene was not reset. The link controller
  itself adds the work-area cue of the guide's additions, and turns the endings of a hold nobody holds into that
  move's own ending ("The hands-free aids" below).
- `RecorderNarrator`, from each `state`: a take saved or discarded, a success, ready, reconnected, the server
  restarted.
- `OperatingController`, for input decisions: a dead press, a refusal and its reason, a wrist limit, and how a
  follow or a move nobody holds ended or that a move arrived.
- `AppModel` itself: an emergency stop (from the session's own haptic request), a lost link, a press the session
  ignored, a practice hold going live at once, the latch of a follow nobody holds, and the on-target haptic, which
  `OnTargetCue` decides from what the guide shows: once as "On target" turns on with the jaws open, never while the
  marker is approximate, the stop is latched, the task aid is off or no real server is connected, and armed again
  after the pinch point leaves a window 1.5 times as large, a scene reset, a new target or a close that did not lift
  the target. The window is the one the guide judges "On target" in (`GuidePicture.onTargetWindow`). A change of the
  master switch that changes that window makes a new cue, armed as after a scene reset, so jaws already on target in
  the new window feel the cue once more; a change that leaves the window as it was keeps the cue.

`CuePlayer` asks `CueScheduler` what to play. The scheduler looks the event up in `CueTable` and resolves collisions:
one haptic channel with a fixed priority, one voice with levels, sounds at once. Two phrases still waiting for the voice
are dropped when what follows makes them untrue: the alarm drops a waiting "No link. Not stopped.", and the alarm, "Link lost." or any ending of the
follow drops a waiting "Locked on." and cuts it while it is spoken (the follow it announces is over; every ending is
still told). A waiting "Ready" is dropped after 2 s or when the link is no longer ready (`readinessMaxAgeMs`). A server
refusal is not told again within 3 s of one of the same kind, and a sentence that is being said or already waits is not
queued a second time (see "Words and sounds of voice fine control").
`CuePlayer` gives the result to `HapticsController`, `SoundPlayer` and `SpeechPlayer`. Spoken words come from the `Speech` string
table in the app's language. The players stay silent in the unit-test host and under the UI tests' `-quietCues YES`;
every cue is still recorded in `AppModel.cueLog`.

## The hands-free aids

Five aids change what the operator can do or is told: **lock** keeps the arm following the phone with no key held;
**tap-to-go** sends the jaws to a point tapped on either view of the guide; **the guide's additions** say more about
where the arm is and where it can go; **the slow-link cue** says why a hold the operator keeps down let go when the link
got too slow; **the grasp hints** say when a close missed the target, when a close has no contact reported yet, and
whether a lift took the target along. One master switch turns the first four on and off; the grasp hints run with it
off too, since they only speak and what they say holds whatever else is on. The lock choice picks how lock latches, or turns it off. Both are kept across launches (`AppModel.assistKey`, `lockChoiceKey`): the switch is on by default
and lock is off. Each change goes to the developer log, and either is refused with "Let go first." while anything is
engaged, as a change of mode is.

Both are on the aids' page. A button in the Settings header, Aids, beside Done, opens it in the form's place, under
the same header and above the same STOP band; the way back is in the title's place, and Done leaves Settings from
either. The page holds the master switch, with what Off turns off under it, and, when the robot allows lock, a
section headed Lock with one row per choice, disabled while the switch is off, with where lock works under it. The
Settings form itself has nothing of the aids, and a later aid's settings go on the
page too. Settings opens on its form every time, also after STOP was pressed on the aids' page. Last on the page, outside
the master switch, is the row Voice (語音), which says 語音微調 while voice fine control is on, the check's name while
the check is on (only a launch argument turns it on), or Off. It opens the Voice page in the aids' page's place, built
the same way: its title in the middle, the way back to the aids' page in the title's place, Done, and the same STOP
band; a stop closes it as it closes the aids' page. The Voice page holds voice fine control's switch with its line,
when the profile has a `voice` section; while that switch is on, the setting 「連續聆聽」 with what it does, and the
section 「可以說的話」 (both below, "Continuous listening"); last, once a check has finished in this run, the check's
summary (the next two sections). The check's own switch is not on the page. The voice settings have their own page
because the aids' page with them no longer fits above the STOP band on a 667 pt screen; the Voice page with the
feature on scrolls.

### The voice check (a test that listens only)

The voice check (`AppModel.voiceCheckOn`, 語音微調（測試）) is a check of on-device recognition of Taiwan Mandarin,
turned on for one launch only by `-voiceCheck YES` (or a switch a test hands in): its switch is not on the Voice page,
and the stored `voiceCheck` value is no longer read (it is left as it is). It moves nothing. On, `VoiceCheckModel` asks
`VoiceCheckAccessing` for the microphone and speech permissions not yet answered and for whether the phone recognises
`zh-TW` on the device; only a phone that is ready shows the mic. Nothing on the Voice page says which of ready,
refused or unsupported was found: the row that did, with how to run the check (`VoiceCheckWords.status`), left the
page with the switch. There is no network fallback: the request requires on-device recognition. The permissions are
read again whenever the app is active again (`appBecameActive`), so allowing them in the iPhone's Settings shows the
mic on coming back to the app, with no need to quit and start it again. The `settings` line of `session.log`
always carries `voiceCheck=`. Once a check
has finished in this run of the app, a section of the Voice page shows its summary (`VoiceCheckModel.lastSummary`, kept in memory only) and, in a section of its own, every
round 2 heard text that was not understood, one per row; the page scrolls.

On the operating screen, in the phone modes on the bottom row where the hidden axis control would be (not when
`-voiceEntry YES` shows that control), `VoiceCheckControls` draws the mic, redo and restart beside Fine controls, and
above them a card with the prompt and the last result; only the three buttons take touches. The control surface keeps
room at its bottom for the row and the card as it is now (`VoiceCheckControls.footerHeight`, passed to `GuideLayout`
as its footer and to the flowing layout as its bottom padding), so the guide, its read-outs and the hint lie above the
card. There is no mic in buttons mode, so the check is done in a phone mode. A tap starts one listen
through the shared `VoiceListener` (next section), with its `AxisSpeechRecognizer(vocabulary: .voiceCommands,
preparesAudio: false)`, only when `AppModel.voiceListenAllowed` holds: the app in front, an operating route, no cue
audio, and input idle as the hidden control needs it (no hold, no pad button, the panel closed, nothing moving). A
volume key, any input that is not idle, a cue, leaving the screen or the app, a scene reset (from the server or in
practice), the camera stopped, the screen changing size, or a second tap ends a listen uncounted. Otherwise it ends at a phrase of the table (`VoiceAxisEndpoint.phraseEndWait`,
0.5 s after a partial that is one), at the recogniser's final result, or after `listenLimit`, 6 s. The recogniser
reports which (`AxisSpeechEvent.ended(AxisSpeechEnd)`: `finalResult`, `phraseEnd`, `limit`, `noSpeech`, `cancelled`)
right after the final result, if one came; the voice check counts the try then. For the voice check's vocabulary it
also reports `reachedLimit` when the audio was ended at the limit, kept apart from how the recognition then ends: such
a listen counts as having reached the limit even if it ends in no speech or a failure. For the voice check's vocabulary,
`AxisSpeechRecognizer.completion(for:vocabulary:)` maps only "no speech detected" (kAFAssistantErrorDomain 1110) to
`noSpeech`, a system cancel (kLSRErrorDomain 301, kAFAssistantErrorDomain 216) to `cancelled`, and every other error
(203, a failed recognition, included) to a failure; the hidden axis control keeps its own mapping.

The script is `VoiceCheck` in the core: round 1 asks the 21 canonical phrases of `VoiceCommand` three times each in a
fixed shuffled order, round 2 asks each meaning once in the person's own words; each meaning, said as written in
Chinese, is a wording the table accepts for it. Every listen that ends is a try: the final text (or the last partial
when no final came) parsed by `VoiceCommand.parse`. It is right when the command resolves to the same direction and
distance as the prompt's on this arm (`VoiceCommand.sameMeaning` with the profile's `voice` section; on the SO-101
"a little" is `voice.little_m`, 1 cm, so 一公分 answers 一點, while the record keeps the amount word said; with
`voice` null only the same amount word answers), a wrong command when it resolves to another, not
understood when it parses to nothing; a listen with no text, or that the recogniser says heard no speech, is nothing
heard; any recogniser failure or system cancel is listening failed. A failure before the recogniser reported that it
is listening (no audio taken: Siri and Dictation off, no recogniser, the audio engine would not start) is no try:
the prompt stays, the gate counts nothing, the card says listening could not start, and `VoiceCheck.notStarted`
counts it apart. Its latency runs from the last change of the
partial text before the final result to the final result; the final never moves that start, and with no partial
before it the latency is null. A listen whose audio ran to the 6 s limit is counted as reaching it and not timed,
however the recognition then ended. Redo takes a try back and keeps it among `VoiceCheck.redone`.

The audio session's category is chosen once, at launch, as in 1.6.0: `CueAudioSession.activate` runs once, when the
players are made. `AppModel` makes the `VoiceListener` before the players; with either voice switch stored on, the
listener asks for recording (`VoiceCheckAudioSession.recordAtLaunch`, the device's `CueAudioSession.recordAtLaunch`).
The first
`activate` then sets `.playAndRecord` with the speaker as default output and makes the session active; if either call
throws, it sets 1.6.0's `.playback` and active in the same block, and tells the main queue that recording is not
available for this run (`VoiceListener.recordingAtLaunch`), whatever the permissions say. That fallback tries
playback, best effort as in 1.6.0: if playback's own calls throw too, they are ignored, as 1.6.0 ignores them. With the
switch stored off the calls are 1.6.0's. While cues are quiet (the unit-test host, and any launch with `-quietCues
YES`, the UI tests' argument) no player is made, nothing sets the session, and `QuietCueAudio` takes the recording
answer as set, so the mic can show there. After that nothing in the voice check or voice fine control sets a category: a listen, the switch, a cue and the
background change nothing, and the players call `activate` when they play, a no-op once it has run, as in 1.6.0. The
voice check's recogniser is made with `preparesAudio: false`; the hidden axis control's still sets `.playAndRecord` for
each of its listens, as before. So with the switch on at launch, the app's own cues and the repeat-back play in the
recording category, which is what the owner's loudness and volume-key check measures. The mic shows, and a listen can
start, only while the switch is on now, the launch asked for recording (`VoiceListener.recordingAsked`: either voice
switch was stored on), recording was set and the phone is ready (`showsMic`). Otherwise `VoiceCheckModel.reopen`
holds why (the check was turned on after the app was opened, or the microphone was not available at launch, for
example during a call); the row that asked the person to close the app and open it again left the page with the
switch. Turning the switch off hides the mic at once, ends a listen
uncounted and cuts a repeat-back; the session stays as it is until the app is next opened. A cue that starts during a listen
(`cueStarting`, from `onAudioWillPlay`) stops the recogniser at once.

A known limit of the launch-time rule, read from Apple's documents and not yet measured on a device: with the switch
on at launch the session stays in `.playAndRecord`, and a phone call taken after the launch interrupts it. Until the
call ends the players' `activate` is a no-op and the session is made active again only when the interruption ends
(`CueAudioSession.reactivate`), and Apple's documents read as if a recording category cannot be activated during a
call while 1.6.0's `.playback` with `.mixWithOthers` can. So for the length of the call the app's sounds and
speech, the STOP sentence and the link-lost tones included, may be silent where 1.6.0's would play. The commands
still go out: STOP
itself still stops the arm. The text under the switch says so and tells the person not to operate during a call; the
build makes no change of category when an interruption begins. The hand check on a phone needs no server for its
first part: switch on, the app closed from the app switcher and opened again, practice entered, a call from a second
phone answered, back in the app, STOP pressed: is the STOP sentence heard; then the call ended, the stop reset and
STOP pressed again: is it heard now; then all of it with the switch off. The link-lost tones need a connected
server and are checked the same way when one is at hand.

After a try `CuePlayer.sayVoiceCheck` says the repeat-back sentence at once (`VoiceCheckWords.repeatBack`, the
distances of "a little" and "again" shown as 1 and 0.5 cm until the profile holds them), on a speech player of its own
with its own synthesiser, made at the first repeat-back (never with the switch off). Any cue that plays cuts off a
repeat-back, and one handed to the synthesiser and not started yet is cut (`CuePlayer.cancelVoiceCheckSpeech`) when the
switch goes off, the screen or the app is left, or the check restarts. A cut stops only the repeat-backs' player:
stopping a synthesiser also drops what was handed to it in the same main-queue turn, so the cues' synthesiser is never
stopped for a repeat-back, and a cue sentence handed over at the moment of the cut is said whole.

Each event is written to `session.log` as `voice_check <event> ...`; each try, listen that could not start, redo,
restart and the summary are also telemetry, kinds `voice_check_try`, `voice_check_not_started`, `voice_check_redo`,
`voice_check_restart` and `voice_check_summary`
(`AppModel.voiceCheckTelemetry`), so the server's log alone can rebuild the check. The summary at the end gives the
counts per round, nothing heard and listening failed on lines of their own (with the listens that could not start),
the median and worst latency over tries
that parsed to a command (included in each the 500 ms end-of-phrase wait when the listen ended at a phrase), the listens that ran to the limit, the gate (wrong
command 0 over both rounds, round 1's not understood, nothing heard and listening failed at most a tenth of round 1;
round 2 has no miss limit) with the redone wrong commands beside it, and how many of round 2's heard texts were not
understood, with where the list is (Settings → Aids → Voice).

### One listen for two users, and the two voice switches

The "one listen" part of the voice check is a type of its own, `VoiceListener`, that the voice check and voice fine
control both use. `AppModel` makes one, before either model and before the players. It owns the one recogniser
(`AxisSpeechRecognizer(vocabulary: .voiceCommands, preparesAudio: false)`), the phone's readiness
(`VoiceCheckAccessing`), the launch's two facts (whether it asked for the recording category, `recordingAsked`, and
whether it got it, `recordingAtLaunch`, nil until the session answers) with the one registration `CueAudioSession`
allows, and the listen number, which only grows, whoever listens. One user listens at a time
(`VoiceListenUser.check` or `.control`). A listen hands back exactly one `VoiceListenResult`: `heard(text)` for the
endings `finalResult`, `phraseEnd` and `limit` (the final result, or with none the last partial, possibly empty),
`nothingHeard` for `noSpeech`, `brokeOff(partial)` for a system cancel and for a failure after audio was taken, and
`couldNotStart(failure)` for a failure before. Each of the first three carries the same `VoiceListenFacts` beside it,
whatever the ending: the latency, whether the audio reached the limit (and then no latency), how it ended (or none,
for a failure) and the failure (or none). A cancel by the app hands back nothing, and an event of an older number is
dropped. The check counts and records every result as before; voice fine control hands a heard phrase to the spoken
door (below). A user records its start once the listener has taken the listen (`VoiceListener.start`'s `onStart`), so
the start comes before anything the recogniser says, also a failure inside its start; while another user's listen
holds the listener a start returns nil and counts as could not start (`busy`).

Readiness is asked when a switch is turned on and it is unknown, read again when the app becomes active, set refused
when a listen fails for a permission, and forgotten when both switches are off once a change is complete. A permission
answer lands on the listener, never on the user that asked; whichever switch is on records it (`voice_check readiness`
or `voice_control readiness`), and one that arrives after both are off changes nothing.

Settings → Aids → Voice → "Voice fine control" (語音微調, `AppModel.voiceControlOn`, kept as `voiceControl`, off by
default, `VoiceControlModel`) is first on the Voice page, with its line under it, and only when the profile has a
`voice` section: without one the spoken door refuses every phrase, so there is no row, and a stored switch counts as
off. The stored test switch is never read as its value. Only one of the two switches can be on:
`AppModel.setVoiceSwitch` turns the other off first (its listen is cancelled), then this one on, as one change of the
listener (on a profile with no `voice` section turning voice fine control on does nothing, and the check stays on), so readiness is kept and nothing is asked twice; each switch records its own change (`voice_check switch`,
`voice_control switch`). A launch with voice fine control on and the check pinned on keeps voice fine control, before
either model is made, and writes nothing for the check. On a profile with no `voice` section the stored voice fine
control is settled as off first: it neither makes the launch ask for recording nor turns the check off. The `settings`
line of `session.log` carries `voiceCheck=`, `voiceControl=` and `voiceContinuous=`.

The launch rule holds with two switches: the launch asks for the recording category when voice fine control is stored
on or the check is pinned on.
A switch turned on in a run whose launch did not ask says to close and reopen the app (`reopen`,
`.turnedOnAfterOpening`); turned on in a run whose launch asked and got it, it is ready at once, so handing over from
one switch to the other needs no reopening; a launch that asked and did not get it says so (`.microphoneUnavailable`).
No listen and no switch sets a category. Voice fine control is ready to listen (`VoiceControlModel.readyToListen`)
only with a `voice` section, the switch on, recording asked and set at launch, and the phone ready. The line under its
switch says what it does while off (tap the microphone on the operating screen and say a command such as 「前進一點」,
phone modes only, recognised on the phone), asking, ready (in two wordings, by the continuous setting: one press
listens on until the next, or each press listens once), refused, unsupported, or one of the two reopen cases
(`VoiceControlWords.status`; a sentence word for word the check's uses the check's key). The hidden axis control
(`-voiceEntry YES`) is not touched: it still sets the category itself.

The cancels reach whichever user is listening: a cue about to play, a volume key going down, input no longer idle, the
screen left, the app inactive, a scene reset and the camera interrupted (both from the controller itself, beside the
hidden axis control's own stop for them, in `OperatingController.sceneReset` and `cameraInterrupted`, so every way to a
reset, the server's through `sceneWasReset` and the practice reset, passes through them), and that user's switch going
off. Voice fine control's listen also ends when its control stops being drawn (`control_gone`) and on a second press
(`tapped_again`).

### The spoken door

`OperatingController.spoken(_ command: VoiceCommand)` turns a parsed phrase into motion. It is queued like the other
inputs and returns nothing; what happened is one typed event, `SpokenEvent` (accepted, refused, ended), handed to
`AppModel.spokenRecord` synchronously on the main queue. From it come the record line, the tests' hook
`onSpokenEvent` and what voice fine control is told, so the three cannot disagree. Voice fine control's microphone
(next section) is the only caller on the screen.

The checks, in order; the first that fails refuses, with the reason the record writes (`SpokenRefusal.code`):

1. `not_available`: the profile has no `voice` section. `not_in_this_mode`: buttons mode, where the volume keys that
   end a spoken move change the system volume instead of reaching the app. `not_operating`: the app is not active, not
   on an operating route (practice is one), or the camera is interrupted (`isCameraStopped`: the volume keys that end
   a spoken hold reach the app only while the camera runs); felt as NO. A lost link leaves the operating screen, so it
   refuses here.
2. `engaged`: anything is engaged or held (`OperatingController.holdsAnything`, which voice fine control's press asks
   too): a phone hold, a countdown, a latched follow or a going move, a pad or wrist button or a key down, a finger
   resting on the control surface, the top band or the gear, a pending ask to open the panel, any arm, jaw or wrist
   hold, another spoken hold. The listen needs idle input, so this is a race; it is told as the pad's "Let go first."
3. `input_<reason>`: `InputFacts.refusal` as for a pad press, with the pad's words. With `-voiceEntry YES` the door
   refuses `input_wait` whether or not an axis is chosen: the two listens share one microphone and one idle rule.
4. The phrase on this arm (`VoiceCommand.resolved`): `say_direction_first` and `longer_than_largest_step`, each said
   in voice fine control's words, and `no_distance`, which no phrase says, silent; a close while the jaws grip,
   `already_gripping`, with the existing words. The door reads
   the real grip (`AppModel.gripping`), not the pad's view of it, which an arm with `reclose_loosens_grip` false clears
   so that a pressed close may squeeze again.
5. `too_far_from_target`, for a move: the pinch point of the newest state that reports `tool_pos` or `ee_pos` (its
   `tool_pos`, or estimated from `ee_pos` when it reports no tool point), when that state arrived within the blocked
   rule's freshness and reports a target, is farther than `voice.near_target_m` from that target across the table
   (the two base axes that are not up). A newer state with neither position does not replace it. No such state, no
   target in it, not fresh, or practice: no gate. The jaws are never gated. Said as "Too far from the target. Get closer
   by hand."
6. `wait`, said as the pad's "請稍等": on a live link the last stop has not been answered (`link.lastStopAnswered`),
   or the link has reported positions and none has been heard since that answer (`armHeardAfterLastStop`). On a link
   that has never reported a position the answer alone is the barrier. This is the barrier for spoken jaws too.
7. `not_started_<refusal>`: the session or the link did not start the hold; the link's refusal of a pad start
   (`padStartRefusal`: no link while it is being replaced, no fresh arm data on a calibrated server, a server still
   busy, a simulator that stopped) is told as for a pad hold. A jaw start the link cannot send leaves the session
   holding a press no finger will release, so the door ends it at once (`not_started_simulatorStalled`).

Not checked, on purpose: whether the fine panel is open, phone tracking with the camera running, the aids switch, and
which phone mode. The door accepts a spoken command with the panel open, but voice fine control's microphone is not
drawn then, so on the screen that case stays unused. The
pad's two panel guards (`OperatingController.press` refuses a pad start in a phone mode with the panel closed;
`AppModel.send` lets only the engaged pad button start with the panel open) are unchanged; `AppModel.send` lets a
spoken start through with the panel open only for its owner (`ArmSource.voice` with a spoken move held by the
controller; a jaw start whose target the controller's spoken jaw hold names).

**The move.** `SpokenMoveRun` holds the core's `SpokenStep` (the command `direction * min(distance, fine * t)` and the
verdicts). `AppModel.driveLink` starts it on the pad's path (`LiveLinkController.startPadHold`), vertical taken from the
spoken direction, the step's offsets as the target, always the profile's fine speed, and marks it loose
(`holdIsLoose`); `holdIsGoing` stays false, so the blocked, work-area and lowest cues are said as for a finger. The link
calls `onTranslationStartSent` when the first start goes on the wire (not a resync's): the step's start and its origin,
the steered point (the tool point on the tool path, the gripper link once an object is held) in the newest state then,
the same with the aids on or off. In practice the start is the session's acceptance and there is no origin. Each tick of
the controller judges the step on the newest arm state's steered point dated by its arrival (`link.steeredReading`);
the link's `onMonitorEvents` hands it the feedback monitor's events before a foreseen clamp becomes `commandOutside` or
a told clamp is dropped, and a blocked, work-area clamp or lowest event ends it `blocked`. "A little more" repeats the
last accepted move's direction (`rememberedDirection`) with `voice.again_m`; any other hold that starts, a spoken jaw
hold included, STOP, a scene reset, a lost link, leaving the operating routes and a mode change forget it.

**The jaws.** `SpokenJawRun` holds the core's `SpokenJaw`. The hold is the one the Close or Open button starts, with
the same message and the link's keepalive; while it runs it is marked loose and spoken (`holdIsLoose`,
`jawHoldIsSpoken`, both cleared in `stopGripper`), and the grasp hints' hooks run once each because the start and the
end go through the same session actions. Contact and the fully-open limit come from the same monitor events; jaw
readings are the newest state's `gripper_deg` dated by its arrival.

**The finger comes first.** While a spoken hold runs, a volume key going down, a touch beginning on the control surface,
the gear or the top band, a pad or wrist button, the panel's page and opening or closing the panel end it before any
other routing, and that press does nothing else until it lifts (the key in `precisionKeys`, the touch in `padTouches`, a
pad button left down and dead). STOP is STOP. The screen going away closes the panel as no one's press
(`AppModel.operatingScreenLeft`), so a spoken hold then ends for leaving the operating routes, not as an input; every
finger that screen saw is forgotten with it, since its touch surface is gone and their ends may never come, and no
touch on the next surface has an old one's id (`TouchSurfaceView`). A spoken hold ends by sending its own stop
(`pose_stop` or `gripper_jog_stop`) before the owner is forgotten, and the owner is cleared only once the session no
longer runs the hold. Everything that ends a pad hold ends a spoken one; nothing listens while one runs (`isEngaged`,
so `voiceInputIdle` is false).

**Endings and what is said.** The record's verdicts (`SpokenEnding.code`) and the cue each produces today, for a
spoken move and a spoken jaw hold alike unless the row names one:

| Verdict | Cause | Said or felt |
|---|---|---|
| `arrived`, `time_limit`, `unmeasured` (move) | the step's own verdict; the app sends the stop | nothing new |
| `blocked` (move) | a blocked, clamp or lowest event | that event's own cue, as for a finger (a foreseen clamp: the work-area side) |
| `contact`, `still`, `fully_open`, `time_limit` (jaws) | the jaw's own ending; the app sends the stop | contact's own cue, as for a finger; otherwise nothing new |
| `input` | a finger | nothing: the press is swallowed |
| `stop` | STOP, pressed or the server's | the alarm, as always |
| `link_lost` | the link went | the link-lost sound and words, as always |
| `slow_link` | the link stayed slow | nothing: the let-go words of a held hold are not said |
| `left_screen`, `app_inactive`, `camera_stopped`, `scene_reset`, `surface_resized` | the app ended it; it sends the stop | nothing new |
| `ended_by_link` | the server or the link ended it (watchdog, refusal, success, stopped simulator; for a move also a resync's timeout and the coordinated-height path without a fresh state) | the hold is loose, so the link tells it once as a move's own ending ("Stopped here." and why, or the server's ending of a move nobody holds), or not at all when the server's reason has another cue (`FeedbackMonitor.isToldElsewhere`: the alarm for a stopped robot, a success's narration; `LiveLinkController.toldOnce`, for a jaw hold only when it is spoken, `jawHoldIsSpoken`); never the let-go words; see "The lift after a refused move" for the two reasons that are followed by a lift |

**The lift after a refused move.** A spoken move that ends `ended_by_link` with a server reason of class
`ServerRefusalClass.contact` or `.jointLimit` (`liftsAfterSpokenMove`; for example `tool_measured_corridor`,
`tool_joint_limit`) is followed by a lift: 1 cm up (`OperatingController.liftM(voice:)`: the fewest centimetres a spoken distance can name, and never more than the
profile's `max_step_m`) at the profile's fine speed, as a
`SpokenMoveRun` with `liftTrigger` set, so it ends as a spoken step does (arrival, a block, its time limit, a finger,
STOP). It runs on the body's path (`LiveLinkController.startBodyHold`, `ArmSource.voiceLift`: the gripper link, never
the tool point, the path an object in the jaws takes), because the server accepted that path 15 times of 15 in the one
stuck pose measured, where the tool-point path was refused. The refusal counts whether it came at the start or midway;
a path out of reach (`.reach`), a stopped simulator, any other reason, STOP, a lost link, a finger, a button's hold, the
screen going away and a move that arrived start none. The link reports the server's reason
(`LiveLinkController.onHoldEndedByServer`) before the session hears of the end, and `finishSpokenMove` turns it into a
pending lift. The lift waits for the door's own conditions (`doorRefusal`: a phone mode, active, operating route, camera
running, nothing held, the input rules, and `lastStopUnanswered`) and, on an arm with a tool calibration, for the link's
own refusal of a pad button's start (`AppModel.liftStartRefusal`, `LiveLinkController.padStartRefusal`: a control the
server still runs, no fresh arm data), which it waits out quietly instead of starting into it; on an arm without a tool
calibration the pad's start has no such refusal either. It is given up after two seconds
(`liftWaitMs`) with an `abandoned` line saying what kept it. It is also given up at once, with its own reason, by STOP,
a lost link, leaving the screen, a scene reset, a change of mode, the app going to the background, a camera stop, and
by the operator starting a hold of their own (a button, a tap to move, the jaws, the wrist, or a spoken jaw hold):
whoever takes over asks for the lift again if they want it. A new spoken move drops it without a line, as it replaces it. One sentence lifts once: a lift that ends in any way starts no other, and "a little
more" still repeats the operator's direction, not the lift's. The rest of the sentence is not made up; the operator says
it again.

Speaking around the lift follows the rules of any spoken move. The lift counts as something held, so a
continuous-listening session is paused while it runs (`Blocker.held`; the line shows paused, drawn as ready), a listen
that was running when it starts is cancelled (a session pauses, a single press's listen ends), and the session listens
again after the lift's end once the last stop is answered and a position heard, whether it arrived, was blocked or ran
out of time. A command that still reaches the door during the lift is refused `wait` and told as a command before a
stop's answer is ("Wait."), never `engaged` ("Let go first.": nothing is in the operator's hand); the operator's own
move keeps `engaged` for the same command. A command accepted before the lift has started runs as usual and drops the
lift.

**Record.** `session.log` gets `voice_move accepted|refused|ended k=v...` and telemetry kinds `voice_move_accepted`,
`voice_move_refused` and `voice_move_ended` (`AppModel.spokenRecord`, docs/PROTOCOL.md). The lift writes the same
`accepted` and `ended` lines with `command=lift_after_refusal` and `trigger=<the server's reason>` (`AppModel.liftRecord`;
voice fine control is not told), and `voice_move abandoned command=lift_after_refusal trigger=… reason=… blocked_by=…`
when it is given up (`reason` is `timeout`, `stop`, `link_lost`, `left_screen`, `scene_reset`, `mode_changed`,
`app_inactive`, `camera_stopped`, `surface_resized`, `operator_input` or `not_started`; `blocked_by` is what last held it back, or `none`:
the door's refusal code as it is, or the link's own refusal of the start with the prefix `link_`, for example
`link_busy`, so the two cannot be mistaken). A lift whose hold the link cannot start writes `not_started` and nothing
else: no pad refusal is told, because no button was pressed.

### Voice fine control on the operating screen

With Settings → Aids → Voice → "Voice fine control" on, a phone mode draws one microphone, `VoiceControlMic`, in the
bottom row's left slot (`x+16, maxY-52, max(100, width-176) x 44` of the control surface, the slot of the voice check's
buttons and of the hidden axis control): a capsule with an icon and two lines. No card sits above the row, so the
guide, its read-outs and the scheme's hint keep the room they have with every voice switch off.

**When it is drawn** is one predicate, `AppModel.voiceControlDrawn` (the function `voiceControlDrawn(_:ready:...)`):
the feature ready to listen (a `voice` section, the switch on, the phone ready, the launch having got the recording
category), a phone mode, the link up, no release and no reconnect offered, the state not stopped, simulator stalled or
simulator paused, the camera not interrupted (the controller's mark `isCameraStopped`, nothing finer: a phone that only
lost tracking with the camera running keeps it), the fine panel closed, and no `-voiceEntry YES`. It is asked again
wherever the display is brought up to date (`refreshOperating`, which a lost link and the release and reconnect offers
pass through); when it turns false a listen in progress is cancelled (`control_gone`), whatever the view does.

**The press.** The capsule takes its own touch, so the input rules never see it. The touch going down is reported at
once; only a touch that ends inside the capsule while it is drawn is a lift. A touch the system cancels, or one left
when the capsule goes away, starts nothing. These rules are `VoiceControlTouch`, which the view only calls, so a unit
test drives them. Both go through the controller's queue (`voiceControlDown`, `voiceControlLift`):

1. Down during a spoken hold (a move or the jaws) ends it at once with the ending `input`, as a touch on the control
   surface does, and the rest of that press does nothing. A lift while a spoken hold is live does nothing either (a
   press begun during the listen and lifted after its own command was accepted).
2. A lift otherwise is judged in the step (`AppModel.judgeVoiceLift`): a listen in progress is cancelled
   (`tapped_again`); something held (`holdsAnything`) shows "Let go first."; the listen gate failing
   (`voiceListenAllowed`: the app in front, input idle, none of the app's own audio, an operating route) shows "Not
   now"; else a listen starts once the queue has drained, so nothing of the listener runs inside a step. The drawing
   predicate, the held test and the gate are asked again then; if one no longer holds nothing starts: the control
   gone shows and plays nothing (there is nothing on screen to refuse), something held shows "Let go first.", the
   gate "Not now". The two refusals of a press play NO; all three write `voice_listen not_now` with `why=held`,
   `gate` or `control_gone`. The gate counts the app's
   own speech, so a press while a refusal's words are still said gets "Not now".

For VoiceOver the capsule is one button whose activation does what a touch going down and a lift inside do; its
label is the first line and its value the second.

**From the text heard to the door.** Only `heard` can become a command. `nothingHeard`, `brokeOff` and
`couldNotStart` parse nothing, whatever partial text there was; a cancel of the app's hands back nothing at all. A
`heard` whose audio ran to the limit (the ending `limit`, or the flag beside another ending), or whose text is no
phrase of the table (`VoiceCommand.parse`), is not understood; an empty text is nothing heard. Otherwise the listen is
over (the recogniser stopped) before `controller.spoken(command)` is called, outside any step, and the door's answer
arrives through `SpokenEvent` before that call returns (`VoiceControlModel.doorSaid`). The hand-over checks that no
step runs (`OperatingController.runningAStep`): inside one the door would answer after the call returned, and the move
would run with no line and no sentence. Results arrive on later turns of the main queue, so this never fails; if it
did, a debug build stops (`assertionFailure`), and a release build hands nothing over, shows "Not now", plays NO and
writes `outcome result=not_now reason=inside_a_step`.

**Said as it starts.** On `accepted` for a move, and only then, the repeat-back (`VoiceCheckWords.repeatBack`: the
distance from the profile, never the amount word heard, so 「一點」 and 「一公分」 say the same) goes to the second speech
player (`CuePlayer.sayVoiceCheck`). The arm does not wait for it. A door refusal is never preceded by a repeat-back; a
server's refusal can still follow, and its ending's cue cuts the sentence. The sentence belongs to its move: left to
finish when the move ends `arrived` or `unmeasured`, cut at once (`cancelVoiceCheckSpeech`, also a sentence the
synthesiser holds and has not started) by any other ending of that move and by the switch going off. Nothing starts or
ends a move because of the sentence. The jaws are not said back: the grip haptic and the grasp hints say the rest.

**What it shows.** One result value, `VoiceControlResult` (an outcome and the text heard), gives both lines
(`VoiceControlWords.line1`, `line2`) and the VoiceOver label and value. Line 1 (15 pt semibold) is what the app does
or wants, line 2 (12 pt medium) what it heard; each one line, shrinking to 0.6 before truncating.

| Result | Icon, fill | Line 1 | Line 2 |
|---|---|---|---|
| Ready | `mic.fill`, card | 按一下說話 / Tap to speak | 例如「<example>」 / For example 「<example>」 |
| Listening | `waveform`, amber | 請說 / Speak now | the example |
| Listening after a miss (a session) | `waveform`, amber | as not understood | the example |
| Paused (a session) | `mic.fill`, card | 暫停聆聽 / Paused | empty |
| Accepted | `mic.fill`, card | the repeat-back, e.g. 前進 1 公分。 | 聽到「…」 / Heard 「…」 |
| Refused | `mic.fill`, card | the refusal's words (below) | 聽到「…」 |
| Not understood | `mic.fill`, card | 沒聽懂「<heard>」 / Not understood 「<heard>」; 沒聽懂 alone with no text | the example |
| Nothing heard | `mic.fill`, card | 沒聽到 | the example |
| Broke off | `mic.fill`, card | 再說一次 | empty |
| Could not start | `mic.fill`, card | 語音不能用 | 請開啟 Siri 與聽寫 for an unavailable recogniser, else empty |
| Something held | `mic.fill`, card | the words of `letGoFirst` | empty |
| The gate | `mic.fill`, card | 現在不行 | empty |
| A move that stopped short | `mic.fill`, card | 沒走完 | 聽到「…」 |

The text heard on the not-understood line is cut to its first 8 characters and 「…」 when longer. The example is one of
five commands (`VoiceControlModel.examples`: forward a little, left two centimetres, a little more, close, open),
shown in the table's own wording (`VoiceCommand.canonicalPhrase`), never typed as a string in the app. It moves on
when the control has shown one example for 4 s (`exampleShownMs`, asked at the refresh on the app model's clock) and
when a listen starts; `-voiceControlExample <index>` pins it for UI tests. The example stays the Chinese phrase in the
English interface (recognition is Chinese only); the repeat-back is in the app's language. A result that says to let go first (the press with something held, and the door's `engaged`) returns
to ready at the next refresh once nothing is held any more, the 30 Hz tick at the latest
(`VoiceControlModel.nothingHeld`). Every other result stays until the
next listen starts, a hold that is not a spoken one starts, the mode changes, the screen is left, the control stops
being drawn, or the switch goes off; there is no timer. A hold by hand clears a result as it starts, not while it
lasts, so the door's "Let go first." for a command that met a key's hold stays on the control while the key holds
(`AppModel.refreshVoiceControl`). Of an accepted hold's
endings (`VoiceControlModel.afterEnding`, a switch with no default), `arrived` and `unmeasured` of a move and every jaw
ending leave the line; a move's `time_limit` and `blocked` show 沒走完 and say nothing new; every other ending returns
the control to ready, as the state words and cues of those events already say what happened.

**Words and sounds of voice fine control.** A person who has spoken looks at the arm, so an outcome of a phrase that
leaves the arm still is spoken, with NO, at P2 (queued behind speech in progress). A person who presses looks at the
phone, so an outcome of the press alone is shown and felt. The new sentences are a feedback event of their own,
`FeedbackEvent.voiceControl(VoiceFeedback)`, not refusals: the state word stays and the three-second rule of refusals
does not hold them back. The door raises those that are its refusals; the model raises the rest, and the controller the
sentence of the lift (`VoiceFeedback.tryAnotherWay`). The server's refusal of the move, "碰到東西" for instance, is told
as before; a sentence already said or waiting is not queued again (`CueScheduler`), so two equal ones come out once.

| Outcome | Line 1 | Spoken | Haptic |
|---|---|---|---|
| Nothing heard | 沒聽到 | 沒聽到。 | NO |
| Not understood (the limit included) | 沒聽懂 | 沒聽懂。 | NO |
| Broke off | 再說一次 | 再說一次。 | NO |
| `say_direction_first` | 先說方向 | 先說方向。 | NO |
| `longer_than_largest_step` | 最多 N 公分, N from the profile | 距離太長。 | NO |
| `too_far_from_target` | 離目標太遠 | 離目標太遠，先用手靠近。 | NO |
| The lift after a refused move starts | none new | 換個方式移。 ("Trying another way.") | none: the server's refusal just played its own NO |
| `input_<reason>` | the pad's words for the reason | as for the pad | as for the pad |
| `wait` | the words of `notReady` | as today | as today |
| `already_gripping` | 已經夾住了 | as today | as today |
| `not_started_<refusal>` | the refusal's words; with none, 現在不行 | the link tells it, or nothing | as today |
| `engaged` | the words of `letGoFirst` | "Let go first.", raised by the door | NO |
| `not_operating` | 現在不行 | nothing | NO |
| `no_distance`, `not_available`, `not_in_this_mode` | 現在不行 | nothing | none |
| A move ended `time_limit` or `blocked` | 沒走完 | nothing new | none new |
| Something held, the gate, could not start (the press) | above | nothing | NO |

Spoken sentences carry no number; the number is on the screen. Listening has no sound of its own at its start or end.

**Record.** Every listen of voice fine control has the listener's number `n`: `voice_listen started`, `cancelled`
(with the reason), `not_started` (with the failure), `not_now why=held|gate|control_gone` (no number), `ended` (how, the text
heard, the parsed command or none, latency, the limit, the failure) and `outcome` (`accepted`, `refused` with the
refusal's code, `not_understood`, `nothing_heard`, `broke_off`, and `not_now` with `inside_a_step` should the
hand-over's check above ever fail). `not_started`, `ended` and `outcome` are also
telemetry (`AppModel.voiceListenTelemetry`). The door's `voice_move` lines are unchanged; the check's listens keep
their `voice_check` lines and write none of these (docs/PROTOCOL.md).

**Limits.** The volume keys reach the app from iOS 17.2 (`VolumeKeyInput.swift`) and the app runs from 17.0: on 17.0
and 17.1 a spoken move is ended by a touch, the microphone or STOP, as every hold is there. The same holds on a phone
whose camera never ran (camera access denied): the mark `isCameraStopped` is set only by an
interruption or by the failure of a session that ran.

### Continuous listening

Settings → Aids → Voice → 「連續聆聽」 ("Keep listening", `AppModel.voiceContinuousOn`, kept as `voiceContinuous`, on
by default, `VoiceControlModel.continuous`) sits under voice fine control's switch and shows only while that switch
is on. It counts only while voice fine control is on and available. On, a press of the microphone starts a
**session**: the app listens, hands each phrase to the door as above, and starts the next listen by itself until the
session ends. Off, each press listens once, as described above. Both modes use the same audio category, so the
setting needs no reopening; `-voiceContinuous YES|NO` pins it for one launch and the launch writes nothing (a change
made in the app during that launch is stored as usual, and the argument still wins at the next launch that carries
it). The `settings` line of `session.log` carries `voiceContinuous=` after `voiceControl=`, and a change writes
`voice_control continuous on=<bool>`.

**Starting and ending by tap.** The first press follows the press rules above (「先放開」, 「現在不行」); a lift that
starts a listen with the setting on starts the session too. With a session on, the controller's `.voiceLift` step is
always a cancel (`OperatingController`, the one change there): the lift ends the session (`tapped_again`), whatever is
held and whether or not a listen runs, also the lift of a touch that ended a spoken hold as it went down. The touch
going down still ends a spoken hold at once, and in a session it also cancels a running listen (`press`), so nothing
heard after the finger went down reaches the door. A touch that ends off the capsule, or one the system cancels,
reports `AppModel.voiceControlTouchEnded`: the press is over and the session stays on. Ending a session, for any
reason, forgets the direction 「再一點」 repeats (`OperatingController.forgetSpokenDirection`), so a bystander's
「再一點」 in a later session cannot move the arm the way of an earlier command.

**The loop.** After every event that may let the session listen again (a listen's result, a pausing cancel, the
door's answers, a cue starting or settling, and the 30 Hz refresh `AppModel.refreshVoiceControl`), the model asks
`resumeIfDue()`. The first look only schedules, and may run inside a controller step; the second look runs after the
delay on a later turn of the main queue (`AppModel.init(voiceLater:)`, the main queue in the app, a manual scheduler in
tests), asks the same conditions again and that no step runs (`runningAStep`), and only then starts the listen. The
conditions, asked in this order, are the control drawn, nothing held (`holdsAnything`), none of the app's audio
(`cues.hasAudio`), the rest of the listen gate, no press of the microphone in progress, and on a live link the last
stop answered with a position heard since (the door's own barrier). The first that fails is why the session is
**paused** (`held`, `audio`, `gate`, `press`, `stop_unanswered`; a cancel's reason `cue_audio`, `volume_key`,
`input`, `press` pauses it too). A pause is recorded once, with its first reason, until the next listen starts. In a
session a running listen is also cancelled (`input`) at a refresh where anything is held, such as a finger resting on
the gear.

A listen of a session starts no sooner than 1 s after the previous one started (`minStartSpacing`). The delays, each a
named constant of `VoiceControlModel`:

| The resume follows | Delay before the second look | Felt |
|---|---|---|
| a listen that heard nothing | only the spacing | nothing |
| a phrase not understood, or a listen that broke off | the NO pattern and 0.3 s (`afterNo`) | NO, from the miss |
| a refusal by the door | `afterNo` | NO, from the refusal |
| a pause | 0.3 s (`resumeAfterPause`) | GO (`.voiceControl(.listenAgain)`), then the listen 0.1 s after it played |

GO is raised on a resume if and only if the session was paused since its last listen ended: it says "you can speak
again" after the app spoke, a move ended or the hand let go, never between two listens of silence or after a miss.
The cue scheduler keeps it in a waiting slot of its own until the haptic channel is free (`goWaitMaxMs` at most) and
reports what became of it (`CueOutput.listenAgainSettled(played:)`, `CuePlayer.onListenAgainSettled`); a third look
asks the conditions again before the listen starts. A pause found while the tick waits, and the session ending, drop
it (`CueScheduler.dropListenAgain`).

**What pauses and what ends.**

| The cancel's reason, or the event | Session |
|---|---|
| `cue_audio`, `volume_key`, `input`, `press` | stays on, paused |
| `control_gone`, `left_screen`, `app_inactive`, `scene_reset`, `camera_stopped`, `surface_resized`, `switch_off`, the setting turned off, `tapped_again` | ends |
| 2 minutes with no accepted command and no hand on the controls (`idleLimitMs`; a refused command does not count) | ends, and says 「語音聆聽關了。」 (`.voiceControl(.sessionIdleEnded)`) |
| a listen that could not start | ends, showing 「語音不能用」, NO |
| three listens in a row that broke off | ends, showing 「再說一次」, NO |
| ten listens in a row that each heard nothing in under 1 s | ends, showing 「語音不能用」, NO |

A spoken hold's ending does not end the session by itself; the endings that come with an ending event (STOP, a lost
link, leaving the screen) end it through that event.

**What a result does in a session.** A command goes to the door as above, and the door's refusals are spoken as
above. Nothing heard shows nothing new and is neither said nor felt. A phrase not understood, and a listen that broke
off, are felt (`.voiceControl(.quietMiss)`, NO) and not said; the control shows the miss while it listens again. A
listen of a session uses its own timing (`VoiceAxisEndpoint.Timing.session`): up to 50 s of audio until any text is
heard (given up at 53 s, under Apple's one-minute limit), then 6 s from the first text; both cuts end as a limit, and
only the shortening after a partial that is a phrase of the table is a phrase end. The records are in
docs/PROTOCOL.md: `session=` on `voice_listen started`, `matched=` and an emptied `heard` for every listen of a
session whose command was not handed to the door, and the `voice_session` lines.

**What the control shows in a session.** Listening while a listen runs and through the spacing between two listens of
silence; after an accepted command, a refusal or a move that stopped short, the same line as outside a session, until the next
listen starts; listening after a miss (`.listeningAfterMiss`, drawn as listening) from a miss until the next result
or pause; and paused (`.paused`, 「暫停聆聽」 with nothing under it, drawn as ready) whenever the session is paused
and the control would otherwise show ready, listening or listening after a miss. A session that ended shows ready, or
the line of its failure.

**What you can say.** While voice fine control is on, the Voice page's section 「可以說的話」 lists the phrase table,
from `VoiceCommand.phraseRows` in the core package, made from the same tables `VoiceCommand.parse` uses: the six
directions with "a little", the first direction with each number of centimetres, 「再一點」, and the jaws; each row
says what its phrases do on this arm (the profile's `voice.little_m` and `voice.again_m`) and lists the table's other
words for the same meaning (`VoiceControlWords.phraseRow`). A core test checks that every phrase the list shows parses
to its row's command and that every word of the tables is in the list.

### One configuration, and off means no aid

`AppModel.assist` is an `Assist`, resolved by `Assist.resolve` from the two settings and the robot's share of the
aids, `RobotProfile.assist`. It is derived, never stored, so it cannot disagree with them. It has six members: one for
each of the five aids, `lock`, `goTo` (tap-to-go), `guide` (the guide's additions), `explain` (the slow-link cue) and
`grasp` (the grasp hints), and `views` (the fixed aiming views, which belong to tap-to-go and need a usable `goTo`). With the switch off every member is nil but `grasp`, which comes from the robot's share either way; for a robot
without grasp hints that is `Assist.off`, whose every member is nil. With the switch on, each aid is there only when the robot gives its
numbers, and lock only when a variant is chosen; a member whose numbers are unusable (not finite, or below their
bound) resolves to nil, so the rules trust what they get.

Three places read the aids, and each reads nil as no aid at all: the input rules (`lock`, `goTo`, `views`), `AppModel`
(`goTo` for the arm and the panel in the input facts, `views` for the second panel; `guide` for the picture, the
on-target window and the link's cues; `explain` for the slow-link cue; `grasp` for the grasp hints; whether the switch is on with any aid, for where the link
takes an arm hold's start point, `LiveLinkController.anyAidOn`) and the tutorial's last page. Everything else the aids add is
reached only through what those three produce. So with the switch off no aid acts, apart
from the grasp hints and the line on the operating screen that says taps do nothing; the features that are not aids, such as Fine controls and
the handling of a paused simulator, stay as they are; the aids' page still shows the switch, so it can
be turned back on. A test checks by reflection that `Assist.off` has every member nil, so a
new aid can only be added as a member that is nil when off; `docs/TESTING.md` says how the rest is held to 1.0.1.

`Assist` has no mode in it: in buttons mode no key reaches the input rules and they are given no guide to tap
(`AppModel.goPanel`), so nothing latches or is tapped there. The guide's cues follow translation holds in every mode,
the pad's included.

### Who holds a hold

`InputArbiter.engagement` says who drives the arm now, as one `Engagement`: `.held`, a hold that lasts while its
input is down; `.countdown`, the reset countdown; `.latched`, a follow nobody holds; `.going`, a move to a tapped
point. There is at most one. The last two carry no input, and every start and every ending of them is a change of
that one value, decided inside the pure input rules, which the generated tests drive end to end.
`InputArbiter.assist` changes only through `InputEvent.assistChanged`, which ends every hold first.

The session and the wire learn nothing new: no `TeleopAction`, no state, no message. A latched follow is the
session's ordinary arm hold, and a move to a tapped point is an arm hold on the pad's path; both end with the usual
`.stopTranslation` and `holdArmEnd`. The input rules record what each `.startTranslation` of a call was
(`InputArbiter.startsThisCall`, a list of `ArmSource`), and `OperatingController` carries each start by that record,
never by the engagement after the call: one call can hold a start and the STOP that ends it.

### Lock

Lock works in the two phone modes, practice included, when a variant is chosen and the robot allows it
(`RobotProfile.assist.lock`, which also gives its time limit).

- **Press then press** (`LockChoice.pressPress`): a press of vol+ that passes the usual key checks starts the
  follow at once, and its release does nothing. A press that is refused gets the refusal a held start would get.
- **Hold then slide** (`LockChoice.holdThenSlide`): while vol+ holds the arm, a thumb that lands anywhere on the
  control surface, scheme B's centre band included, and slides up the glass latches the follow, with no new start.
  The slide is `ThumbSlide`'s: 10 mm, more up than sideways, judged once the thumb's palm window is over. Once a
  slide is under way (`InputConstants.slideUnderWayMm` up the glass, mostly up), a NO that version 1.0.1 would play
  for that thumb waits, and plays if the slide ends without a latch. A thumb that does not slide gets its 1.0.1 cue
  at the 1.0.1 moment. An accepted STOP ends every slide in progress, and a NO a slide was holding back plays right
  after the STOP's own cues.

Latching plays LATCH (a long buzz, then a tick: the only pattern that is long then short) and "Locked on.". A "Locked
on." still waiting for the voice when the alarm, "Link lost." or any ending of the follow is raised is never said: the
follow has ended, the latch was felt at its moment, and the ending is told by its own cue. The follow then ends on the next input (see "The input
rules"), on STOP, when tracking is lost, when the phone is no longer held upright, at the lock's time limit, and in
every way a hold can end outside the input rules.

### Tap-to-go

A tap is a touch that begins inside the guide's view from above (or, with the `views` aid, the view from behind, which
`GoPanel.aimBehind` judges) with nothing engaged and lifts while still undecided (in scheme B, before a half's dwell, or anywhere in the centre band), within `InputConstants.tapMaxS` of
landing, never farther than `tapSlopMm` from where it landed, and narrower than a palm at its lift. Its point is
where it landed. The view's rectangle comes from SwiftUI's own layout: `GuideView` reports it as an anchor
(`GuidePanelBounds`), the operating screen resolves it in its own coordinates, which touches arrive in, and hands it
to `AppModel.guidePanelChanged`. `AppModel.inputFacts` gives it to the rules as a `GoPanel`, with the projection,
the work box and the table of the picture drawn there, only while the guide is drawn and the camera is not stopped.
While ARKit has the camera stopped (the app back from the background before the camera, or another app holding it),
the guide is still drawn, but no key reaches the app and the screen says the camera stopped, so a move started then
could be neither seen nor stopped with a key: no tap is taken, and a touch on the guide is what it is with tap-to-go
off. A move that runs when the camera stops is ended by the stop ("Stopped here. The camera stopped."). A touch
keeps the panel of its touch-down, so a tap is judged against what was drawn under it.

A tap is refused, with NO and the reason, in this order: for the session's facts (stopped, no link, Settings open,
slow link, the server not ready); for a STOP earlier in the same call; for a target outside the work box as drawn,
with no slack ("Outside the work area."); for no measured arm position fresher than
`FeedbackMonitor.freshStateMs`, or one that is not a finite point ("No arm data."); and last, until the link has
heard an arm position that the server sent after it finished the last hold this phone ended ("Wait.").
Tracking, posture and where a finite reading puts the arm are not reasons. A tap within the arrival tolerance of
where the jaws already are says "Arrived." and moves nothing. A touch that lands after a STOP in the same call and
lifts in a later call is not refused for that STOP: it becomes a tap only at its lift, and is then judged by the
facts of that later call (in the app they refuse it, since the robot is stopped).

The wait is there because a move's path starts at the newest reading, and the server starts it from where the arm
stands when it takes the start: a reading from before the last stop's answer would shift the whole path by what the
arm travelled since. Every hold the phone ends counts, the jaws' and the wrist's included, and so do the stop of a
resync and an emergency stop (`LiveLinkController.armHeardAfterLastStop`, carried as
`ArmFix.heardAfterLastStop`). The wait ends at the first `state` with an arm position on the control connection after
that hold's final ack (the server sends one right after it, and nothing it sent before can arrive after it on that
connection), or, after an emergency stop, at the first one there that the server wrote after reading the stop. Once
the link's own wait for a final answer (`TeleopLink.finishWaitMs`, 800 ms) has passed since the stop, any newly
arrived position from either connection ends it, so a lost answer never leaves taps refused; before that, a state
from the listening connection never does, since it may have been measured before the stop. A closed link ends it
too. A move that runs never reads it.

Otherwise the rules start a move, whose path is `GoMove`: from the measured pinch point straight up or down to the
travel height above the table, then level to the tapped point at that height, at the profile's speed, or slower for
a move that follows the reported pinch point (below). The level leg
starts only on measured positions, so the jaws never sweep low across the table while the arm lags. Once the command has
reached the travel height it never goes below it. `GoMove` is given the work box the tap was judged against, the
profile's box as drawn, and no commanded point of a move that starts inside it leaves it: a correction ends inside the
box, and a vertical correction's raise, which the level leg keeps, stops at the box's top. A move that starts outside
the box (a server whose box is larger lets the arm stand there) commands nothing farther out than its start on any axis:
its vertical leg keeps the start's place across the table, and its level leg heads into the box. A move that settles
short, with the remainder within reach, may aim again by what is still missing, as often as the profile allows.

The server moves the gripper link, and the pinch point is fixed to the gripper, which tilts as the arm moves: against
the gripper link the pinch point can move farther, less far, or near the robot's base the other way. So a move follows
the measured offset (the pinch point less the gripper link of the same state), but only when the reading at the tap
reported the pinch point (`ArmFix.pinchReported`, with `ArmFix.gripper`). The link is then sent the planned path less
a drift: at each fresh reading (a state not taken before, by when it was measured) the drift moves half way to that
reading's change of the offset since the tap, and the gripper link asked for is kept inside the move's box less the
tap's offset. The command starts at half the profile's speed. At each fresh reading after at least 2 mm of gripper-link
travel since the last such measure, the offset's change divided by that travel is its swing, and the command then
moves at the profile's speed times 0.25 over the swing, never faster than the speed and never under 0.15 of it; a new
pace within five percent of the one it has is not taken. So it slows where the offset swings by more than a quarter
of what the link moves, as it does near the base. A pace measured after a leg's command has reached its end applies
to the next leg, so the command never goes back along a finished leg. A fresh reading more than 2.5 arrive tolerances
off the leg ahead, or one that does not report the pinch point, ends the move stopped short: the jaws are not going
where they are sent (a place they cannot reach, a posture in which they move against the link, something in the way),
and nothing is steered on an estimate. While the newest reading is
older than `FeedbackMonitor.freshStateMs`, the command waits where it is and goes on from there at the next fresh
reading. With no pinch point reported at the tap the move follows nothing: it is planned as if the pinch point moved
with the gripper link, as before. A tap on a place the jaws cannot reach at the travel height is not refused
beforehand: a following move to it stops short near the edge of reach.

A move ends on measured positions (arrived; settled short of the target; for a following move, a reading off the leg
ahead or without the pinch point; no fresh position for the profile's timeout) or at its deadline, which grows with
the path's length and with each correction, and for a following move with the slow start, each slow-down measured
while a leg's command is still moving and each wait for a fresh reading; a pace measured after a leg's command has
reached its end is kept for the next leg and adds nothing. A move does not watch the phone: tracking, posture and the
phone's speed do not end it, the phone does not steer it, and the link starts it without a pose. The link streams its
offset through the same lead cap and re-sent start as every arm hold.

The operator steers nothing during a move, so a limit the move meets is told once, by its ending. While it runs,
the link plays none of the work-area cue, the server's clamp END, "Blocked." and "Can't go lower.", and the guide
draws no line for a command outside the work area (`LiveLinkController.holdIsGoing`, set beside `holdIsLoose`). The
feedback monitor still keeps the lowest height the arm stood at, so the guide's lowest line is drawn as after a told
"Can't go lower.". A latched follow and a held hold keep all four, since the operator steers them.

### Every ending is told once

Each way a follow or a move nobody holds ends stops the session's hold exactly once and plays one cue, queued and
never dropped (`DriveCue`, `DriveEnd`, and their rows of `CueTable`):

| How it ended | What the operator gets |
|---|---|
| a key press or a new touch | END and "Stopped here." |
| the move arrived | END and "Arrived." |
| STOP | the emergency stop's alarm alone |
| a lost link | its own cue alone: LETGO, its sound and "Link lost." |
| a start the session or the link refused | that refusal alone; nothing moved |
| the server's success | its sound and narration alone |
| the robot stopped (an emergency-stop reason in the server's answer, or `estop_active` after the hold was accepted) | the alarm alone |
| the time limit, lost tracking, the phone not upright, short of the target, no arm data, the app left, the camera stopped, the screen left, a slow link, the phone too fast, the arm not answering, a link hiccup, the server refusing or busy | LETGO, "Stopped here." and why, for example "Stopped here. Time is up." |
| a reason nobody named | LETGO and "Stopped here." |

Three parts know of endings, and each tells only its own. The input rules end the move for an input, for STOP and
for what they watch, and play the cue of each but STOP. The link knows its hold is one nobody holds through
`LiveLinkController.holdIsLoose`, which `AppModel` sets when the rules latch or start a move and the link clears when
the hold ends; while it is set, the link's let-go and refusal events become the move's own ending, through
conversions that name every reason (`DriveEnd(byLink:)`, `DriveEnd(refused:)`), and each place that ends the hold
records whether the operator has been told, which `AppModel` reads once (`takeLooseEnding`).
`OperatingController.sessionChanged(told:)` gives the rules the reason: a new stop or a lost link has been told;
else what `AppModel` knows (the link's record, or a start the session or the link refused); else a new slow link, or
leaving the operating screen; else none. A path that names no reason is heard as "Stopped here.", never taken for
one already told. As a last resort, the rules also end a follow or a move when the session's facts come to refuse a
hold (stopped, no link, Settings open, slow link), heard as "Stopped here."; the session's own ending for those
normally comes first. The server's wait never ends one in the rules: the server ends that hold itself.

The operating screen says "Locked on" or "Going" in the moving colour, with "Any key or touch stops it", and hides
the scheme's hints, whose touches would stop the move. After an ending that plays LETGO and "Stopped here." (the last
two rows of the table), "Stopped here." and the reason, when one was named, stand where a refusal's word stands, for
as long, in the words spoken (`OperatingState.ended`). In a phone mode the tutorial's last page has a line for the
lock chosen and, with the task aid on as well, a line for the tap.

### The guide's additions

`Assist.guide` is a `GuideAids`, one flag per addition.

- **The work area** (`workAreaWords`). `WorkAreaCue` judges the gripper-link point the link commands, on every tick of a
  translation hold, against the profile's box less the tool offset: the server keeps the gripper link in that box, and
  the guide draws the ring and the box moved by the same measured offset, so this is what the picture shows. A point
  more than `WorkAreaCue.slackMeters` past a face is outside, on the side whose face it is farthest past. The cue is END
  and the side spoken ("Too far forward."), and a line under the guide names the side while the point is out; neither
  comes during a move to a tapped point ("Tap-to-go" above). Each side is told once, then again only after the point has
  been back inside that face by `rearmMeters`, or at a new press. Within one press two cues are at least `minimumGapMs`
  apart, and a cue the gap holds back plays on the first tick after it if the point is still out on a side not yet told;
  a new press ends the gap. A start the link re-sends inside one press is not a new press.
- **The server's clamp, with the work area watched.** The server clamps at the face itself, so a slow push can be
  clamped before it is past the slack. A clamp with the point past a watched face is that crossing: the rule tells it,
  and the server's END for the clamp does not play. A clamp with the point past no face of the profile's box (a server
  whose box differs) plays the server's END, as in 1.0.1, but only until the rule has told a side in that press: from
  then on no clamp END plays in it, whatever the clamp. When the box's floor lies below the table and the lowest rule is
  on, the floor is not watched: the table stops the arm first, and the lowest rule tells that push, so the server's END
  for a point past the floor alone does not play either. With the lowest rule off the floor is watched like the other
  faces. While a move to a tapped point runs, the server's clamp END does not play at all ("Tap-to-go" above).
- **Blocked.** (`FeedbackMonitor.isNotFollowing`) With the guide's additions on and a profile that sets
  `usesDirectionalBlockedFeedback`, the profile's gripper-link box (`RobotProfile.gripperWorkspace`) goes to the monitor
  as `blockedWorkspace`, and "Blocked." is told by what is asked of the arm. With the SO-101's numbers (`response.blocked`
  in its profile): over a second of regularly arriving states, the command, cut to that box, stays at least 10 mm ahead of the arm in one direction, the arm makes progress along it of less than 2 mm and less than a
  tenth of the lead (the smaller of the two) and moves under 4 cm in all, and has not followed at least half of any
  movement of the command itself. A stall that the box's face or the server's clamp explains is not told. A hold on the
  pinch point is always judged this way, on the pinch point and with no box. A hold on the gripper link origin is
  judged this way only with the aids on and the flag set; otherwise the 1.0.1 rule judges: a command 10 mm or more
  ahead and the arm within 2 mm over the second.
- **The lowest height** (`lowestCue`, which sets `FeedbackMonitor.reportsLowest`). An arm on a table slides along it and
  is never still in all three directions, so this rule judges height, not position: the pinch point's height when the
  state carries `tool_pos` (on a table it stays put whatever the arm's posture), else the gripper link's. During a
  translation hold other than a move to a tapped point ("Tap-to-go" above) it plays END and "Can't go lower." in place
  of "Blocked." when, with the SO-101's numbers (`response.lowest` in its profile), the newest state was sent at least 10 mm lower, every state of the last second at least 5 mm lower,
  and the height stayed within 2 mm over that second; or, back within 2 mm of the lowest height already found, when
  every state of the last 0.3 s was sent at least 5 mm lower and the height stayed within 1 mm. Each state is judged by
  the command held when it arrived, and a window counts only when no two of its states arrived more than
  `response.blocked.arrival_gap_ms` apart, so states held back and delivered together cannot make a stall out of an arm
  that was moving, and neither stall is told while the height judged is still falling by 0.5 mm a second or more over its
  window (`isComingDown`, `response.lowest.descent_mps`): a slow simulator can bring an arm down by under 2 mm a
  second. A state that arrives between a resync's stop and its re-sent start adds no sample and is not judged
  (`FeedbackMonitor.resyncBegan`): the link stopped the arm to learn where it got to, which says nothing about where it
  can go. The samples from before that pause are kept. An arm held short at the lead cap is no such pause: standing
  against a command held there is exactly a push into the table. "Can't go lower." plays once per approach (again after
  the arm has risen 10 mm), also after a clamp in the same hold, and counts as that hold's "Blocked." too. "Blocked."
  stays silent while the operator asks for lower: while any state of its second was sent at least 10 mm lower, or while
  the command now lies 10 mm under the newest state's gripper link. The lowest heights found, of the pinch point and of
  the gripper link (`lowestPinchSeen`, `lowestSeen`), are kept until the next `welcome`, and forgotten as well when the
  lowest rule is turned off.
- **The drawing.** From behind, a dashed line across the box marks the lowest height: the pinch point's when the
  server reported it at the stall, else the gripper link's plus the newest reading's offset to the pinch point. The
  height read-out adds "lowest" while the pinch point is within 2 mm of it (`lowestCue`). A shadow lies under the
  pinch point in both views, wider and fainter the higher the jaws are (`shadow`). An arrow at the top of each view
  says "Forward" from above and "Up" from behind, and the views' accessibility labels say the same
  (`directionLabels`); in a phone mode with the task aid on, the tutorial's on-target line then adds that the arrows
  are true for the picture, not for the hand.
- **On target** (`widerOnTarget`). "On target" and its cue use `RobotProfile.onTargetWindow` when the profile gives
  one, else the grasp tolerance, as in 1.0.1. The level word keeps the grasp tolerance either way.

### The slow-link cue

`Assist.explain` is an `ExplainAids`. With `slowLinkLetGo` on, which the SO-101 profile does, a hold the operator keeps
down, of the arm, the gripper or the wrist, that a newly slow link ends (`TeleopSession.perform` of `linkLatency`: two
round trips in a row of 400 ms or more) plays LETGO and says "Slow link."; a follow or a move nobody holds already ended
that way. Without it, such a hold ends and the screen shows the slow link, and nothing is said (`AppModel.perform`).

### The grasp hints

`Assist.grasp` is a `GraspHintRules`, the profile's `assist.grasp`: a switch for each hint and three numbers. `AppModel`
keeps one `GraspHints`, a pure rule judged in the operator's frame (right, forward, up) from the same reading the guide
draws, and plays what it returns as `FeedbackEvent.grasp`. It runs only on the real server and connected, with the aids
switch and the task aid on or off: the operator may be watching the simulator rather than the guide. It says nothing
while the stop is latched or the server reports one. Off target and the lift's
verdicts also keep quiet while the pinch point is only roughly estimated (`PinchSource` approximate), the condition
that keeps the on-target cue silent. No contact yet needs a reported target and a pinch point that is not approximate at
the attempt's first close, which decides whether the attempt began on the target; after that the no-contact hint no
longer depends on the estimate.

An attempt runs from a close press with none running to the next open press, scene reset or new connection, or until
the hints can no longer run (off the real server, the link lost, or new grasp rules).

- **Off target** (`offTarget`). At an attempt's first close, the pinch point more than half the target's size
  (`RobotProfile.targetSize`) from the target's centre across the table, and within `nearM`: it says "Off target." and
  each way to go, right or left and forward or back, in whole centimetres, a way that rounds to 0 left out, the larger
  first. The same words show under the state for 4 s (`OperatingRules.graspAimShownMs`) in the phone modes, and never
  over a stop, a stalled simulator, a lost link or a refusal. Height is not judged: in the records the plan was made
  from, 3 closes in 75 were more than 8 mm off in height.
- **No contact yet** (`noContact`). Once per attempt whose first close began on the target, when one of its closes
  ends with neither the GRIP cue nor "Empty." (`FeedbackMonitor.closeOutcome`, `unconfirmed`): "No grip reported yet.
  Hold until two strong pulses." It says nothing about the grip itself: the server's contact report misses some grips.
- **Held, not lifted, dropped** (`liftCheck`). After each close is released, until the next gripper press, at the first
  look where the pinch point is `liftRiseM` above where it was at the release: GRIP (the contact cue's two strong
  pulses, since the server's contact report misses some real grips) and "Held." when the target rose `followShare` of
  the pinch point's rise, else NO and "Not lifted.". After "Held." no other verdict comes in the
  attempt; while the jaws stay closed, a target that leaves the pinch point by more than its size says "Dropped.".
  "Not lifted." and "Dropped." also end the grip, since the target is not in the jaws (for "Not lifted.", the server
  reports contact as soon as one jaw lags the close, so that contact was no grip): the jaws count as holding nothing
  (`FeedbackMonitor.targetLeftJaws`, `ObjectHold.Change.targetLeftJaws`), and the next close goes out instead of being
  refused as a second close while gripping.

The hints are spoken at voice level P2 (`SpeechLevel.p2`: queued, never cutting in), kept while they still hold. A newer
hint drops one still waiting for the voice and lets one being spoken finish; a stop, a lost link, a scene reset, a new
connection or the hints turned off drops one waiting or being spoken (`CueScheduler.dropGraspHints`), and the off-target
words come down with it. The contact cue drops the no-contact hint, waiting or being spoken. An open of the jaws drops
every hint but the off-target one, which it neither drops nor cuts off: the pinch point has not moved, so the way to the
target it names still holds, and its words stay written. Each phrase that carries a number takes the event's next one
(`FeedbackEvent.numbers`, `CueTable.phrases`).

## Practice

Practice (Connect → "Practice without a robot", or Settings → Practice) runs the session with `liveLink` off:
nothing is sent to any server, a press the session accepts goes live at once, there is no guide, and the operating
screen, Connect, Settings and the tutorial show purple stripes and PRACTICE 練習. It is never saved: every launch is
on the real server. `AppModel.startPractice` and `leavePractice` are the only ways in and out, and both are refused
while the emergency stop is latched. Lock works in practice, so its gestures can be learnt without a robot; endings
that need the link do not occur there. Tap-to-go cannot happen, since practice draws no guide.

## The safety checker

The safety checker in `tools/session-safety/` imports the real `TeleopCore`, starts from every way
the app can open, and tries every action in every reachable state of `TeleopSession`. It checks a list of
promises, for example: the emergency stop stays latched until it is released on purpose or a reset asked for in the
stop state is confirmed; the arm, the gripper and the wrist move only while connected, not stopped and not blocked
by a slow link; releasing a control always stops it; at most one hold is active; while stopped, every screen the
operator can be on shows it. One set of promises (S) must hold for any sequence of actions; another (U) for the
actions the shipped screens can send, which `ui-map.tsv` lists per route. Its `README.md` lists every promise and
what is left out.

It models what a server can cause on a live link from any route, among them the three dismissals of a server that keeps
one phone per simulator (`dismissed`, kept in the state as `dismissal` until a live Connect forgets it, as
`AppModel.connect` does). It also models what the operating screen's own controls send: the wrist button's
`wristStart`, and Reconnect's `stop`, `disconnect` and `changeServer`. It does not model the simulator's pause (the
session never sees it; `SimStallDetector` and the link hold the starts back) or who holds a hold.

Run it from the repository root:

    tools/session-safety/scripts/check.sh

It needs `swift` and `python3`. Exit 0 means every promise holds (or is a listed known finding); 1 a new violation,
a stale known finding or drift between the checker's tables and the code; 2 that `swift` is missing (a skip, not a
pass). For a violation it prints the shortest sequence of actions from launch that breaks the promise.

Update it before a change counts as safe. The checker's tables are in
`tools/session-safety/checker/Sources/SafetyCheck/main.swift`, and the screens' actions in
`tools/session-safety/ui-map.tsv`:

- when a `TeleopAction` is added: add it to `actionTable` in `main.swift` and, if a screen sends it, to
  `ui-map.tsv`;
- when a stored field is added to `FakeTeleopState`: add it to `StateKey` in `main.swift`, or to the "Not in key"
  comment there if no action changes it;
- when a screen gains or loses a control that sends an action: update its row in `ui-map.tsv`;
- when a covered file changes: read the change, confirm the checker still describes the code, and move the sync
  commit in its `README.md`, which lists the full steps.

`drift.py`, run by `check.sh`, fails when one of the first three is forgotten. For the fourth, `check.sh` prints a
`REVIEW` line for each covered file that differs from the sync commit. That is a reminder, not a failure: it
stays until someone has read the change and moved the sync commit.

## Where robot and task numbers live

`RobotProfile` (`Packages/TeleopCore/Sources/TeleopCore/Profile/`) holds what the app must know about one robot setup.
It is read from a JSON file bundled with the app; `docs/PROFILE.md` gives the file's keys, units and the SO-101's
values, and how a build chooses its file. The fields:

| Field | What it is |
|---|---|
| `toolOffset` | from the point the server reports for the arm to where the jaws pinch, in the robot base frame; used when a state has no `tool_pos` |
| `estimateBound` | how far a pinch point estimated with `toolOffset` may be off, per centimetre the arm has moved from where the offset was measured and per degree of wrist; past half the grasp tolerance the estimate is approximate |
| `frames` | `Frames`: which base axis is forward, left and up (`robot.directions`), how the link's offsets are signed against the base's (`server.link_signs`), and where the base sits in the world frame and which world axis each base axis lies along (`base_in_world_m`, `scene.base_axes_in_world`). `baseInWorld` is its shift |
| `graspTolerance` | how close the pinch point must be to the target's centre to count as on target |
| `targetSize`, `goalSize` | the task object's and the goal area's size across, for drawing them true to size |
| `gripper` | `GripperProfile`: the jaw's unit (`deg` or `mm`), the two readings the opening share is drawn between, the readings that count as a jaw reading, and the readings that count as fully open and as closed on nothing (`fullyOpenAt`, `emptyAt`) |
| `workspaceMin`, `workspaceMax`, `tableHeight` | the box the server keeps the pinch point in, in the base frame, and the table's height over the base origin along up, for the guide |
| `wrist` | `WristProfile`: the roll and tilt windows and per-hold limits, the centre of the tilt window, one pair of signs for the phone and the wrist buttons (both +1 until a check on the live robot sets them), the buttons' rates, and the lead bound's four numbers (`WristLeadLimits`) |
| `motion` | `MotionProfile`: the Fine and Coarse button speeds and the two caps on how far a translation command may run ahead of where the server's hold began (`maxLeadM` on the gripper link's path, `toolMaxLeadM` on the tool point's) |
| `server` | `ServerProfile`: the server's stop distance (each cap must be under it), the resync times (`ResyncTimes`), the point that holds a gripped object (`HeldObjectPoint`) and whether the app watches for a stopped simulation loop (`StallDetection`) |
| `blocked`, `lowest` | `BlockedRule` and `LowestRule`: the numbers the feedback monitor judges "Blocked." and "Can't go lower." by |
| `recloseLoosensGrip` | a second close while gripping is refused, because on this robot it loosens the grip |
| `usesDirectionalBlockedFeedback` | this profile's gripper-link box (`gripperWorkspace`: `workspaceMin` and `workspaceMax` moved back by `toolOffset`) has been checked against the workspace in the server recordings, so with the guide's additions on "Blocked." is told by the direction asked ("The guide's additions") |
| `assist` | which hands-free aids this robot allows, with their numbers (`AssistProfile`, below); `.none` allows none and needs no code path of its own |
| `onTargetWindow` | a wider window for the guide's "On target" and its cue, across and in height, used when the guide's aids ask for it; nil uses `graspTolerance`, which keeps its other jobs |

`AssistProfile` holds the aids' share:

| Field | What it is |
|---|---|
| `lock` (`LockLimits.timeLimitS`) | how long a latched follow may run, counted from the latch; a robot allows lock exactly when it gives this |
| `goTo.travelHeightM` | the pinch point's height above the table for the level leg of a move to a tapped point |
| `goTo.speedMps` | the top speed of the commanded pinch point along the path; a move that follows the reported pinch point starts at half of it and goes at 0.15 to 1 of it |
| `goTo.arriveToleranceM` | a fresh measured pinch point this close to the target has arrived; one no lower than the travel height less this starts the level leg; a following move stops short at a fresh reading more than 2.5 times this off the leg ahead |
| `goTo.corrections`, `goTo.correctionReachM` | how many times a move that settled short may aim again, and the longest remainder it aims again by |
| `goTo.settleS` | how long fresh measured positions must stay within 2 mm, with the command at its leg's end, to count as settled |
| `goTo.timeFactor`, `goTo.allowanceS` | the deadline: the path's length over the speed, times the factor, plus the allowance; each correction adds its own share, and so do a following move's slow start, each slow-down measured while a leg's command is still moving and each wait for a fresh reading; a pace measured after a leg's command has reached its end is kept for the next leg and adds nothing |
| `goTo.armDataTimeoutS` | no measured position younger than this ends the move ("No arm data.") |
| `goTo.startGraceS` | no stall is judged from positions measured this soon after the start, or after the end of the hold's last pause if that is later, unless the arm has already moved 2 mm |
| `goTo.pacing` | `GoToPacing`: how a move follows the arm's actual pace (the share of each reading's offset change taken off the command, the pace gain, the slowest and the start share, the path watch's tolerances, the freshness time, the still distance and the pace change share) |
| `guide` | which of the guide's additions run (`GuideAids`) |
| `explain` | what the phone says about its link beyond 1.0.1's words (`ExplainAids.slowLinkLetGo`: a hold a slow link stops says "Slow link."); a robot that sets it also sets `guide` |
| `views` | the fixed aiming views (`ViewAim`): `behindTopAboveTableM`, the height of the rear view's top above the table, which must reach the travel height, and `maxRetargetedMoveS`, how long a retargeted move may run |

### The wrist and the jaw

`WristProfile` and `GripperProfile` (`Profile/`) are pure values inside the profile. The wrist's numbers reach the rules
through `InputConstants(wrist:)`, which has no default wrist, through `WristButton.degreesPerSecond(in:)` and
`WristButtonRamp(button:range:wrist:)`, through `WristLeadBound(limits:)` and, for the tilt window's centre, through
`WristProfile.tiltCentreDeg(measuredAfterReset:)`. The jaw reaches them as `GripperLimits` (from
`GripperProfile.limits`),
`GripperProfile.opening(at:)` for the share the guide draws, and `jawReadings` of `ServerState` and `TeleopLink`, the
readings that count as a jaw reading; the wrist joints keep their own bound of ±360 degrees.
`scripts/check-arm-constants.py`
refuses a wrist or jaw number written in code again (see `docs/TESTING.md`).

### Motion, server and response

`MotionProfile`, `ServerProfile`, `BlockedRule`, `LowestRule` and `GoToPacing` are pure values inside the profile.
`ButtonRamp(motion:)` and `ButtonArbiter(frames:motion:)` take the button speeds (`ButtonSpeed.metresPerSecond(in:)`);
`LiveLinkController(profile:)` takes the lead caps, the resync times and the stop distance's caps from it, gives
`ObjectHold(heldObjectPoint:)` the held-object point and `SimStallDetector(detection:)` the stall choice, which with
`.none` reads nothing; `FeedbackMonitor(limits:frames:blocked:lowest:)` and `GoMove` (through `GoToLimits.pacing`) judge
by the profile's numbers. None of them has a default. The timed rules of the stall detector (2, 3 and 3 seconds) stay
in code, since they describe the S4 server's loop. `scripts/check-arm-constants.py` refuses the removed statics and a
number written in code again (see `docs/TESTING.md`).

### Frames

`Frames` (`Profile/Frames.swift`) is a pure value inside the profile. Three relations, each a quarter turn or a shift:
operator to base (which base axis, and which way, is forward, left and up; right is the opposite of left), base to
link (one sign per axis: the frame a translation hold's offset is sent in is the base frame with some axes mirrored)
and world to base (the base's place in the world and which world axis each base axis lies along). It converts both
ways and gives "height", the part of a vector along up. It can be written and read back (`Codable`), an axis as its
text, and `faults()` says in one sentence each what cannot be used: three directions that are not a turn, a sign other
than 1 or -1, link signs, a world turn that is not a turn, and an `up` that is not the base axis the world turn puts
along world +z. Rules ask `Frames` and never read an axis by name: the buttons' ramps, the
voice axes, the phone's motion, the guide's projection and a tap on it, a going move's legs and corrections, the
work-area cue's sides, the blocked and lowest rules' heights and the link's mirrored axis all ask `Frames`, and it
travels inside the values that carry the profile's numbers (`GuideProjection`, `ButtonArbiter`, `GoMove`,
`FeedbackMonitor`, `WorkAreaCue`, `LiveLinkController`). There is no global and no default: `scripts/check-arm-constants.py`
refuses a `Frames` held in a static or built outside the core's `Profile` folder and the tests.

The in-app server model (`ServerModelConfig`) takes the same three relations as plain numbers (`baseInWorld`, which
way each base axis points in the world, `linkSigns`); its table rule and its grasp window go by the base axis that lies
along world z. They are set together through `settingFrames`, and the turning pinch point (`ToolTurn`, written for a
base whose z is up) through `settingToolTurn`; each throws a `Refusal` with one sentence per fault (an axis that is not
a quarter turn, two base axes on one world axis, a mirror image, link signs other than 1 or -1, a shift that is not
finite, a turning pinch point on a base whose up is not along world +z), whichever order they are set in. The tests that
build it from the profile pass the profile's frames to `settingFrames`. Heights the guide keeps
(`lowestGripperZ`, `lowestPinchZ`, the table) are along up, which is the base's z only where z is up.

The direction check (`Tests/TeleopTests/DirectionCheck.swift`) is the test-side guard on these three relations. A
`ScriptedOperator` in the buttons mode presses the pad's six direction buttons once each for about 1 cm on the Fine
speed and reads back the point the buttons drive (`tool_pos` when the link has a tool calibration, else `ee_pos`) from
the server's state. `DirectionCheck.fault` judges each move as it is read and the run stops at the first fault: the move
must lie within 30 degrees of the base axis `Frames.axis(for:)` names, the named way. The distance (usually 0.5 to
1.5 cm) is only a warning, and a warning also says when the work box lies clearly behind the base along forward. The check
neither resets the scene nor releases a stop. It checks that what the app sends (the directions and the link signs) and
what the server does with it agree; it cannot say which way forward points in the room, since the app sends what the
profile says. `DirectionCheckTests` runs it in the Default plan against the server model set up for the SO-101 and for
the second test arm, on both control-point paths, with planted wrong link signs and a server frame with swapped axes that
must fail it; `OperatorLiveTests.testEveryDirectionGoesTheNamedWay` runs it against a real server in the Live plan.
`docs/PROFILE.md` ("Before the first move on a new arm") says how to run it and what each failure means.

`RobotProfileAssistTests` holds the shipped profile to what these numbers must satisfy: the travel height inside the
box, the arrival tolerance under the blocked rule's 10 mm, an allowance of at least 3 s that leaves room for one
re-sent start on the longest path in the box.

The SO-101 simulator's file (`App/Resources/Profiles/so101-s4-sim.json`) is the one profile the app ships;
`ProfileLoader` reads the file the build names, and nothing else in the app names a profile. The input rules'
thresholds are in `InputConstants` (`profile.inputConstants` adds the profile's wrist); the aids' thumb gestures add
`slideUnderWayMm`, `tapMaxS` and `tapSlopMm`, the last parameters of its initializer. What stays in code is about the
hand, the phone, the screen, the network or the protocol every server speaking it shares, not about an arm: the
ranges the server accepts for `pose_start` (`PoseParams`), the work-area cue's slack and re-arm distance
(`WorkAreaCue`, 2 mm and 5 mm, which suit work boxes of about 16 cm), the stall detector's timed rules, and the
thumb and screen constants of `InputConstants`. `scripts/check-arm-constants.py` fails when an arm's number is
written in code again.

## The server model used by tests

`TeleopServerModel` is a deterministic model of the server: its message rules and a small simulated world (the arm
as a point, the task object, the goal, the table), with time passed in. `ServerModelConfig` holds every number it
uses, each with its source. `LocalTeleopServer` (`TeleopServerHost`) serves the model on a real WebSocket at
127.0.0.1, at a port the system picks, so app and UI tests connect the real app to it.
`Tests/TeleopTests/ServerModelProfileTests.swift` fails when the model and the robot profile disagree on the
numbers both have (the tool offset, the base position, the grasp tolerance, the object and goal sizes, and a start
with the jaws side by side). `docs/TESTING.md` says how the model is checked against recordings of the real server, and which of its options let a
test stop the simulation loop (`reportsLoopHealth`, `stallLoop()`) or make the pinch point turn with the arm.
