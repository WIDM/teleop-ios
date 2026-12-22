# Status

What the app does at version 1.12.1 (49), what is known not to work, and what version 1 leaves out. How each part works
is in `docs/ARCHITECTURE.md`; how it is tested is in `docs/TESTING.md`.

## Works, and the default tests cover it

- The robot profile: what the app must know about one robot setup (the six directions and the frames, the wrist, the
  jaw and its unit, the speeds, the server's stop distance and resync times, the scene, the numbers behind the
  feedback rules, the hands-free aids) is one strict JSON file in `App/Resources/Profiles/`, named by the build in
  `project.yml` (`TeleopRobotProfile`) or for one launch by `-robotProfile <id>`; a missing, misspelt or invalid file
  stops the launch with a sentence. The app ships one, the SO-101 in the S4 simulator, `so101-s4-sim.json`
  (`docs/PROFILE.md`). The default tests run a second, different arm, bench arm B (parallel jaws reading 0 to 40 mm, a
  base hanging over the table, a narrower turn and a wider tilt), through the whole pick and place in all three
  control modes with the same scripted operator, from its file alone, against the app's server model. The direction
  check (`DirectionCheckTests`) runs for both arms there.
- The operating screen in all three control modes (screen turns, key turns, buttons), driven through the input
  rules. A scripted pick-and-place in each mode, through raw inputs only, passes against the server model in every
  default run.
- The system corner on an iPhone Duo, a folding iPhone: the corner at the top right of both screens that the system
  keeps for its pill (the camera, the time, Wi-Fi). Nothing a finger can press comes within 8 pt of it, a touch that
  begins in it does nothing, and the STOP band on every screen reaches the right edge under it
  (`SystemCornerTests`, `SystemCornerLayoutTests`, `SystemCornerUITests`, `StopBandTests`). When the screen changes
  size, a fold or an unfold, every move ends with its stop, a held button counts as let go and voice listening stops
  (`OperatingLinkTests`, `AssistLinkTests`, `WristPanelTests`, `VoiceContinuousTests`). A phone without that corner
  is laid out as before (`docs/ARCHITECTURE.md`, "The operating screen").
- The iPhone Duo's inner screen in two halves: the buttons and the words on the side of the hand set in Settings, the
  guide on the other, in buttons mode too; one view in each half while the phone moves the arm. No button lies on the
  fold, and a thumb resting on the half for looking does nothing while the other half is for pressing, except that
  spoken commands are refused while it rests, as with any finger on the screen (`OperatingPanesTests`,
  `PanesLayoutTests`, `WristPanelTests`; `docs/ARCHITECTURE.md`, "Two halves"). A screen of 700 pt and under has no
  halves.
- Everything a finger presses on the operating screen has at least 44 by 44 pt that really answers, on the screen sizes
  of the iPhones the tests list, both screens of an iPhone Duo included (`PressReachTests`). The gear answers from the
  screen's left edge to at least 56 pt, less the 12 pt at the edge where every touch is dropped; on an iPhone Duo it is
  drawn past that strip and past the inner screen's rounded corner.
- While the phone's position is not known, a phone mode says why and what to do in the place of "Available", until the
  phone is tracked again: after 0.5 s when it is lost, after 2 s at a start, at once after a stopped camera or a press
  refused for it (`TrackingNoticeTests`, `TrackingNoticeModelTests`). It changes nothing the app sends.
- A camera session that fails ends every hold, follow and move, and the tracker runs it again by itself, at most three
  times in 60 s; after that, or without camera access, the screen says what to do (`CameraFailureTests`,
  `CameraFailureModelTests`, with a stand-in for ARKit).
- The link: two connections, holds, final acks, resets, the emergency stop and its two ways out, and a STOP pressed
  before the server's welcome or lost with the link before the server confirmed it. The server model it is tested against is
  checked against 18 recordings of the real server.
- The guide, in the phone modes on a real server: the arm from above and from behind, and the target and goal
  when the server reports them. The jaw marker is the server's `tool_pos` when it sends one, otherwise an estimate
  drawn as a hollow ring where it may be off. The phone plays the on-target haptic once per approach.
- Fine controls, in the two phone modes: a button on the operating screen opens a pad of buttons that move the arm,
  open and close the gripper and turn the wrist, the arm at the fine speed (1 cm a second). Its Wrist page turns the
  wrist at 20 degrees a second and tilts it at 10, within the limits of the phone's wrist gesture, and the page
  switches only with no finger on a button. The panel opens only with the arm stopped and the server's word on that stop; with a follow or a move
  nobody holds running, the press stops it first and opens the panel once the stop is confirmed, or plays NO after
  1.5 s.
- Pad, panel and Up and Down holds follow the pinch point (the point between the jaws that is put on an object's
  centre) on a server that offers a calibrated one (one that lists it as a control point and names its calibration when
  the connection opens), with coordinated height for Up and Down on a server that offers that as well: the wrist moves
  with the arm so the jaws rise and fall on a vertical line with their direction kept. Once the server reports that the
  jaws closed on something, these holds go on the gripper link's path (the path of the origin of the arm's last link,
  which carries the jaws), without coordinated height, until the jaws open, the scene
  is reset, the link is made again or the grasp hints say "Not lifted." or "Dropped.".
- When a server refuses or ends a manual arm hold, the phone says what to do for three kinds of reason (the arm touched
  something, a joint is at its limit, the arm cannot get there along its path); other reasons keep the general words.
- A simulator that pauses behind the server: no new move, release or reset is sent and the screen says to wait; after
  15 s it says the simulator is not responding; any stop already on stays on, and Reconnect sends a stop first when
  none is on, waits up to 1 s for the server to confirm it, and opens Connect; a stop not yet confirmed is sent again
  on the next connection.
- A server that keeps one phone per simulator: Connect and the stopped and link-lost states say why it refused or let
  go of this phone.
- The connection's name carries an install code, eight random hex digits made when the app first starts, so the
  server's log can tell one install's sessions from another's.
- On the first move of an episode with the jaws shut and nothing held, the operating screen shows a line to open the
  gripper first. It is shown only, for 4 s: nothing is spoken or felt, and the move is not held back.
- A record on the phone, `Documents/session.log`, kept across launches and set aside as `session.1.log` at 2 MB, with
  server addresses written as `<server>`. It holds what a refused move is explained by: how the phone was held, the
  screen's size, the fold's status, the tracking states and their length, the volume keys, the touches and the last
  speeds (`docs/TESTING.md` lists the lines); none of these lines is sent to the server. Settings → About → Share log
  sends it out through the system share sheet (only while the arm is not connected, the robot is stopped or in
  practice); the app reads it for nothing else.
- Share log, a row under the version in Settings' About section. A press adds the line `share log` to the record,
  joins `session.1.log` and `session.log` into `teleop-log-<date>-<version>.txt` in a folder of its own in the
  temporary folder, and opens the share sheet on that copy. Its footer says what the log holds (the times of the
  tester's actions, where they touched, the words speech recognition heard; no audio, no server address). The row is
  grey while the arm is connected, with a line saying to disconnect or start practice; the sheet closes by itself if
  the arm could move. Nothing is uploaded by the app.
- The recorder: the REC line, Settings → Recording, and the spoken news of each take.
- A vibration, a sound or a spoken phrase for every feedback event (`CueTable`); every string in English and
  Traditional Chinese.
- Practice without a robot, marked on the operating screen, Connect, Settings and the tutorial.
- Every operating state drawn in both languages at two screen heights.
- The hands-free aids, behind one master switch on the aids' page that the Aids button in the Settings header
  opens, on by default; with it off, lock, tap-to-go and the guide's additions do nothing, a hold that a
  slow link stops is shown on the screen only, and the operating screen in a phone mode says "Hands-free aids off:
  taps do nothing". The app's unit tests pass unedited in a test plan that turns it off. The Settings form itself has
  no row for the aids; its About section holds the version and Share log.
- Voice fine control (語音微調), a switch on the Voice page that the aids' page's last row opens, off by default and
  offered only for a robot whose profile has a `voice` section; only one of it and the voice check can be on. On and
  ready, a phone mode draws a microphone in the bottom row's left slot (not with the fine panel open, the camera
  interrupted, the link down, stopped or with the simulator stalled or paused). With 「連續聆聽」 (on by default, under
  the switch) a press starts a session that listens again by itself after each phrase until the next press, pauses
  while the app speaks, the arm moves or a hand is on the controls, ticks (GO) when it listens again after a pause,
  and ends by itself after two minutes with no accepted command and no hand on the controls; with it off a press
  listens once. Under the setting the page lists what can be said, from the phrase table, with this arm's distances.
  The microphone's second line gives a changing example. Each listen is on the phone; a phrase of the table goes to the spoken door, a move it accepts is said back as it starts (「前進 1 公分。」,
  the distance from the profile) and its sentence is cut by any ending but arrived and unmeasured; a refusal, a phrase
  not understood, nothing heard or a listen that broke off is shown on the microphone's two lines and said. Every
  listen writes `voice_listen` lines, three of them as telemetry. The tests feed the recogniser text, in practice, on
  a scripted link and against the server model; continuous listening is tested in practice on the test's clock, and
  has not been tried on a real iPhone yet. On a simulated SO-101 arm (physics simulation), on 2026-12-06, "a little"
  (the profile's 1 cm) was given to the recogniser as text, with no real voice, ten times in each of the six
  directions: 59 of the 60 moves were measured, settled at 8.1 to 9.9 mm and all ended arrived, none at the time
  limit; the sixtieth ended early when the server refused it (Known not to work). From 1.10.0 a move the server stops
  for a contact or a joint limit is followed by a 1 cm lift on the body's path, said as 「換個方式移。」; it is tested on
  the scripted link with both test arm profiles and not yet run on the simulated arm (Known not to work). Aligning by spoken phrases and then
  picking and placing passed twice in that run, a third try was void when the network connection dropped, and an
  earlier trial run passed once more. On the same simulated arm, on 2026-12-07, a scripted operator pressed the
  microphone once, made the coarse moves by hand and gave the rest to the recogniser as text: the server counted the
  pick and place in four runs in a row, each with 9 to 13 phrases, all accepted. With the object held, the app steers
  the arm's own point and the jaws travel further than the phrase says; each passing run had a phrase that ended at
  its time limit. A run before the script's last change released the object 4 cm beside the goal; the app refused no
  phrase in it. The real microphone, the recognition rate, whether haptics are felt while the microphone is on, and
  whether the first sentence said back after opening the app comes late or not at all have not been tried on a real
  iPhone. Figma's Mockup v3 draws the microphone ready, listening, paused, listening after a miss and with a command
  accepted (frames O19 to O19d), every result in a table beside them, the aids' page with its Voice row (S6d), and the
  Voice page (S7, S7a, S7b); see docs/parity.md.
- A voice check, "Voice fine control (test)", turned on for one launch only by the launch argument `-voiceCheck YES`
  (its switch is no longer on the Voice page, and a stored value is not read); the master switch does not reach it. It only listens and moves nothing. On, it asks for the microphone and speech
  recognition; it never falls back to the network. The line that said whether it was ready and how to test left the
  page with the switch. The
  operating screen in the phone modes, practice included, then shows a mic button with redo and restart beside Fine
  controls and a card with the prompt above them. Each tap listens once, only while no input is held, nothing moves
  and no cue plays, for one of 21 fixed phrases: round 1 reads them three times each (63 tries), round 2 asks each
  meaning in the person's own words (21 tries). Every listen that ends is a try (one that could not start at all is
  not, and is counted apart), counted right (the same direction
  and distance as meant, so 一公分 answers 一點), wrong command, not understood, nothing heard or listening failed;
  how it ended comes from the recogniser, and the latency runs from the last change of the partial text before the
  final result to the final result. The sentence the later feature will say back ("前進 1 公分。") is spoken, on a
  speech player of its own, so cutting it never cuts a cue sentence. The audio
  session's category is chosen once, when the app is opened: with the check pinned on, the recording category, so the
  app's cues play in it, or playback if that cannot be set (then the check cannot be used in that run); off,
  playback as in 1.6.0. Nothing changes it later. Tries, listens that could not start, redos,
  restarts and the summary are written to `session.log` and sent as telemetry (`voice_check_try`, `_not_started`,
  `_redo`, `_restart`, `_summary`). The summary at the end names the gate: wrong command 0 over both rounds, round 1's misses
  at most a tenth of round 1, with redone wrong commands beside it; the Voice page shows the last summary and every
  round 2 phrasing not understood. The mic is not shown in buttons mode, so the check is done in a phone mode. The
  voice switches have a page of their own, so the aids' page's picture differs from 1.6.0 even with them off. The
  tests feed the recogniser text; the microphone, the on-device recogniser, the latency and the volume keys after a listen need a
  phone. The control is a test and will change in the next version, so it has no Figma frame.
  - Lock, chosen on the same page, in the two phone modes: a press of vol+, or a thumb slid up the glass while vol+ is
    held, keeps the arm following the phone with no key held, until any key or touch, STOP, the robot profile's time
    limit, lost tracking or a phone no longer held upright stops it.
  - Tap-to-go: a tap on the guide's view from above sends the jaws there, up or down to a travel height first and
    then level. A tap on the view from behind sets the left-right place and the height and keeps the front-back one;
    inside the narrow column around the jaws it changes only the height. A touch on a view while a move runs holds the
    move, and lifting it promptly aims the move at the new point. A move ends when the arm arrives, when it settles
    short, when no fresh arm position comes, at its time limit (worked out from the path's length and the move's speed, allowing for a slower start, pauses and a
    new aim point, and with the SO-101 profile 30 s from its start at most), or on any key, on STOP,
    on a touch outside the views, or on a contact that is long or slides. A limit the move meets, such as the edge of
    the work area or something in its path, is told by its ending alone. A tap made before the server has answered the
    last stop the phone sent is refused with "Wait." and dropped, until an arm position from after that answer has come
    (or, when the answer is lost, until the first arm position after the link's own 0.8 s wait for it), and no tap is
    taken while the camera is stopped.
  - With a server that reports where the jaws pinch (`tool_pos`), a move follows that point, which turns with the
    arm's posture. For the operator: moves are slower, more so near the robot's base; a move whose jaws leave its
    path, or whose server stops reporting that point, ends "Stopped here. Short of the target."; and a tap on a place
    the jaws cannot reach at the travel height is not refused beforehand: its move ends the same way, near the edge
    of reach. With a server that reports no such point, a move is as before.
  - Every start and ending of a follow or a move nobody holds is told once, and the screen shows "Locked on" or
    "Going", and afterwards why it ended when the operator did not end it and it did not arrive. The words of an
    ending are never dropped; a "Locked on." not yet said when the alarm, "Link lost." or any ending of that follow comes
    is dropped, since the follow is over and the latch was felt.
  - The guide's additions: the commanded place leaving the work area is felt, said with its side and shown under
    the guide; an arm that cannot go lower says "Can't go lower." and the guide marks the lowest height; a shadow
    under the jaws; Forward and Up arrows on the two views.
  - A hold the operator keeps down that a slow link stops lets go with a double long buzz and says "Slow link.".
  - The grasp hints, on the real server, with the aids' switch and the task aid on or off (they are the one aid the
    switch does not reach): the first close of an attempt with the jaws beside the object says "Off target." and which
    way to go in whole centimetres, and shows the same words under the state for 4 s in the phone modes; a close on the
    object that ends with neither contact nor empty jaws says to hold until the two strong pulses, once per attempt; the
    first time the jaws are 1 cm above where a close was let go, "Held." with the two strong pulses of contact when the
    object rose three quarters of that or more, else NO and "Not lifted."; and after "Held.", "Dropped." when the object
    leaves the closed jaws. Nothing is said during a stop; off target and the lift's verdicts also keep quiet while the
    jaws' position is a rough estimate. After "Not lifted." or "Dropped." the next close goes out again instead of
    being refused as a second close.
    The scripted runs check that a clean pick and place is told "Held." once and nothing else, in all three modes and
    on bench arm B, and that a close 4 cm behind the cube is told "4 cm forward.", its lift "Not lifted.", and the grasp
    after it "Held.".
    Against the real server in Isaac Sim, with a scripted live test run once outside the test plans, in screen
    turns: a clean pick and place was told "Held." once and the server reported the success; a close 4 cm in front of
    the cube was told "Off target." and back; the lift with empty jaws after it was told "Not lifted.". The
    centimetres spoken were not recorded.

## Only a person can check

The tests cannot press the volume keys, move a real phone, touch the glass with a real thumb, or feel and hear the
cues. Those need a person with a phone. The `Live` test plan runs on a simulator against the real server in Isaac
Sim; it needs that server running, and a pass is checked against the server's own log.

Measured with a person's hand on an iPhone 17: the phone reports how wide a touch is in steps of about 12 pt. In its
first 100 ms a thumb pad pressed, held or slid on the glass was at most 85 pt wide, a tap 24 to 61 pt, and the base
of the hand pressed on the glass 97 pt or more. The rule that ignores a palm everywhere but on the STOP band
(`InputConstants.palmRadiusPt`, 91 pt) sits between them. On the same phone every swipe home began in the lowest
34 pt, under the home indicator. The STOP band ends above that strip and a touch that begins in the strip does
nothing, so none of those swipes stops the robot. One press aimed at scheme B's lower left corner landed on the STOP
band; scheme B's words sit halfway up the screen, away from the band. Not yet checked on a phone: other hands, the
12 pt edge rule, a swipe home that begins above the home indicator, and how often a press on scheme B's halves lands
on the STOP band with the words halfway up.

The hands-free aids are not yet checked on a phone with a person's hand: how the latch's pattern feels beside GO
and END; the lock's slide (`InputConstants.slideUnderWayMm`) and the tap's limits (`tapMaxS`, `tapSlopMm`), which
no hand traces have set yet; whether the robot profile's numbers for the lock and for a move to a tapped point
(`RobotProfile.assist`) suit a real arm's lag; and the lowest rule's numbers (`FeedbackMonitor`). How a move follows
the reported pinch point has been run only against the server model, in the tests: not yet in Isaac Sim, and not by
hand.

On the iPhone Duo's iOS 27.1 simulator, with the corner's size as that simulator reports it (84 pt wide, down to 174 pt
on the outer screen and 124 pt on the inner one), folded against the local server model with a finger holding Up, the
arm stopped with the fold, and the finger, down for 20 s more, started nothing. Version 1.12.0 was then used once on a
real iPhone Duo with iOS 27.3. Folded, the arm followed the phone three times, for 8.6 s in all, and then ARKit
reported too little to see to track by. Unfolded, every phone move was refused as not held upright (Known not to work).
On one fold the app went to the background half a second after the screen changed, which closed the link; why is not
known. Not yet checked on a phone: the corner's size there, how a thumb reaches the buttons beside it and those of the
inner screen's halves, and what a real fold does with a finger that is on the glass.

Nothing new in 1.12.1 has been tried on a phone: which reason ARKit gives for a covered lens and how soon, whether
tracking really comes back after a camera failure, the gear under a thumb, and the record's real numbers (how the phone
is held, the fold's status and angle, the light and the points the camera finds, how long a volume key is held and
whether the system cancels it). The simulator has no camera, and its hinge has only been seen reporting closed.

The Live test plan has no test of the Wrist page or of coordinated height. The app tests that cover them use scripted
fake transports, and the Wrist page's UI tests also use the local server model.

Bench arm B is a test arm: no second real arm has run under the app. Its pass says the app's rules and the server
model agree with its file, not that a real arm's numbers (speeds, lag, the response numbers) would. Before a new arm's
first move, the direction check against its server and a person watching the six directions are still needed
(`docs/PROFILE.md`, "Before the first move on a new arm"). The Live plan's direction check (`OperatorLiveTests`)
passed once against the real server in Isaac Sim with the SO-101: every step went along the named axis the named way. Of the
1 cm asked, the forward step moved 0.4 cm and the up step 0.3 cm, which the check prints as warnings; the other four
moved 0.6 cm to 0.9 cm. `DirectionCheckTests` runs the same check against the app's server model.

## Known not to work

- The 1 cm lift after a contact or a joint-limit stop was measured in one stuck pose only (the server accepted the
  body's path 15 times of 15 there), and has not been run on the simulated arm. Its tests use the scripted link and the
  SO-101 and bench arm B profiles. Whether 1 cm frees the arm in other poses is unknown.

- With a server that reports no pinch point, the lift is not judged in the scripted runs: the estimate is rough away
  from the grasp point, and the grasp hints keep quiet then. The thresholds of the grasp hints come from one operator's
  30 attempts on the simulator; they are in the profile so they can be set again from more people's records.
- On an iPhone Duo's inner screen only the operating screen is laid out for it: Settings, Connect and the tutorial are
  stretched wide, and a half-folded phone gets no layout of its own.
- On a real iPhone Duo's inner screen, in 1.12.0, all 11 phone moves tried were refused with "Hold the phone upright"
  while tracking was normal. The cause is not known. The inner screen turns with the phone, which the rule does not
  expect; that would explain 3 of them, not the 8 on the wide screen. 1.12.1 changes neither the rule nor the
  directions; it records the numbers the rule read.
- "Available" can show for a moment while the phone is not tracked: up to 2 s as tracking starts, up to 0.5 s when it is
  lost midway. A press in that time is refused, and the reason then stays on the screen.
- A phone that lies on the table in a phone mode shows "Back camera can't see" although taps on the guide, the jaws and
  spoken moves still work.
- Without camera access the screen says "Available" in the phone modes, though the phone cannot move the arm. "Camera
  stopped" shows only when a camera that ran stops or fails. Under it "Allow the camera in iOS Settings" goes back to
  the ordinary line, "Volume keys change the volume", once the app's own Settings has been opened and closed.
- A touch that begins within 12 pt of the left or right edge (about 2 mm) does nothing on the gear, the top band or the
  control surface, so that a hand round the phone presses nothing.
- In the record on the phone, a touch dropped for beginning at the screen's edge is written `drop=palm`, not
  `side_edge`, when it grew as wide as a palm before it lifted. Its `x`, where it came down, tells the two apart.
- As the operating screen opens on an iPhone Duo's outer screen, the gear is drawn at the left edge until the system has
  reported the corner it keeps, and then 12 pt further in. The area that answers is the same before and after.
- The fold's status is recorded and stops nothing. The arm stops when the screen changes size, which comes after the
  phone began to fold; a follow goes on until then.
- In buttons mode Fine and Coarse can reach too far down. On an iPhone Duo's inner screen, while the robot is stopped
  with the release button and the line about recording showing, they end 4.4 pt into the 12 pt gap above STOP;
  `PressReachTests` lists this and fails on any other. On a 320 by 568 pt screen (an iPhone SE with Display Zoom) they
  cover the top of STOP's 47 pt: 13 pt while the release button shows, 39 pt with the line about recording as well, 27 pt
  in practice, and 13 pt while the Reconnect button of a simulator that is not responding shows, when the robot may
  not be stopped yet. The numbers are the layout's; it has not been tried on such a phone, and no test covers that
  size.
- A new arm still needs code for: a third wrist direction, a base mounted at an angle that is not a quarter turn,
  grippers that are not two jaws, objects that are not a box, and tasks that are not pick and place. The loader refuses
  a direction file the app cannot express with a sentence that says so.

- The app does not reconnect by itself after a lost link: the operating screen shows "Link lost" with "Connect again
  in Settings", and the operator connects again from Settings → Server. On `p4_standby` and `p6_high_latency` a lost
  link opens Connect instead.
- A failed connection gets no specific reason, except from a server that keeps one phone per simulator and says why
  it refused or let go of this phone. On Connect, a refused connection, a timeout and an unreadable address all read
  "Could not connect to that address."; the operating screen says only "Not connected".
- Practice shows no guide: the practice link has no arm to report.
- A touch 91 pt wide or wider when it lands or in its first 100 ms, about 30 mm across, is taken for a palm and
  ignored without a sound: a thumb laid flat on the glass can be that wide. The STOP band is the exception: any
  touch there stops the robot.
- A press on the strip below the STOP band, where the home indicator sits, does not stop the robot.
- A whole press, move and release that falls inside one stall of the network plays the start's tick, moves the arm
  a few millimetres at most (the held messages reach the server together), and ends without a word: a start gets
  no acknowledgement of its own.
- For a moment after a stall the screen can say Slow link, because the probes sent during the stall come back
  late, and a press in that moment is refused with "Slow link.".
- A server that has gone silent is noticed after 3 s, but only after tens of seconds while the app's own main
  thread stalls on every tick: each late tick counts as the app not running, not as silence.
- Nothing ends the holds when the phone overheats.
- Which way a turn or a tilt of the phone, and the Wrist page's buttons, move the wrist (`robot.wrist.roll_sign`,
  `tilt_sign` in the profile file) is +1 for both on the SO-101, the value the file keeps until a check on the live
  robot sets it.
- An ending of a follow that comes within about 0.36 s of its latch has no vibration of its own, because the
  latch's pattern is still playing; its words still play.
- The ending heard when the app leaves the foreground during a follow or a move ("Stopped here. You left the app.")
  is raised as the app goes, and may not be heard.
- When the server goes quiet during a move to a tapped point, the operator hears "Stopped here. No arm data." and
  about a second later "Link lost.": two cues for one cause.
- "Can't go lower." stays quiet on a link whose states arrive more than 0.4 s apart (`response.blocked.arrival_gap_ms` in the profile; 0.4 s for the SO-101),
  and a first stall on top of an object leaves the remembered lowest height there until a stall lower down.
- The robot profile gives no wider on-target window yet (`RobotProfile.onTargetWindow` is nil), so "On target" uses
  the grasp tolerance with the aids on as well.
- A turn or a tilt of the wrist, by the Wrist page or by the phone, moves the pinch point too: the jaws' position has to
  be checked after it.
- "Touching something. Open the gripper or lift." may not mean the arm touched anything. The server gives seven
  reasons for an arm pushed, turned or twisted off its path, and the phone says this for all of them; touching
  something is the likeliest cause, not a certain one.
- A simulator that is not responding is not brought back by the phone; the server has to be restarted. Reconnect sends
  a stop first when none is on, waits up to 1 s for the server to confirm it, then opens Connect; a stop not yet
  confirmed is sent again on the next connection.
- From a server that sends no timing in its `state`, the phone learns that the simulator has paused only from the
  server's own `sim_stalled`. The four signs the phone judges itself (three states in a row that were each over 2 s old
  when the server sent them and older each time, moves refused "busy" for over 3 s, a stop with no final answer for
  3 s, and a release refused `estop_not_frozen` while the newest state is over 2 s old, a move was refused "busy"
  since the last stop answer, or a stop has waited over 0.8 s for its answer) count only after a state with its timing
  has come on that connection.
- The install code is kept in the app's settings, so a phone restored from another phone's backup has that phone's
  code, and the server's log cannot tell the two apart.
- A spoken move can end early. On the simulated SO-101 arm on 2026-12-06, one move of "a little" in 60, a "back",
  stopped after 4.4 mm: the server refused one of the short holds a spoken move is made of. The app then says
  "Stopped here. The server refused that move." (「停在這裡。伺服器拒絕了這個動作。」) with the LET GO haptic, and the
  microphone goes back to "Tap to speak" (「按一下說話」), not to "Did not get all the way" (「沒走完」), which is only
  for the time limit and a blocked move. The app does not carry on by itself, except that a move the server stops for a contact or a joint limit is followed by a
  1 cm lift (see Works, voice fine control); the operator says the command again.
  "Back" from the start pose is the move nearest its time limit: 2.5 to 2.9 s of the 3 s allowed. "A little
  more" (5 mm) stopped at 3.4 to 5.0 mm, which counts as arrived since the arrive tolerance is 2 mm; "a little
  more" down, said after a move down, travelled only 1.4 mm (0.5 mm in an earlier trial run) and ended at the time
  limit both times it was tried.

## Left out of version 1

- A screen to choose or import a robot profile, and a server that sends its own: one build drives one arm, chosen when
  the build is made.
- Voice beyond voice fine control's fixed phrases (above). There is no spoken stop: a spoken move is ended by a touch,
  a key, the microphone or STOP. The wrist has no spoken command; the phrases move the arm in the six directions, ask
  for "a little more" and close or open the jaws. The phrases are a fixed Taiwan Mandarin table recognised on the
  phone: there are no English commands, and a phrase inside a longer sentence is not taken. There is no wake word:
  voice fine control and the voice check start listening only with a press of the microphone. There is no microphone
  in Buttons or with Fine controls open. Choosing the movement axis by voice is an unfinished experiment, shown only
  when the app is launched with `-voiceEntry YES`; neither the voice check's microphone nor voice fine control's is
  shown then, and the spoken door refuses every phrase.
- Wrist buttons in buttons mode. They exist only on the Wrist page of Fine controls in the phone modes.
- Distribution through TestFlight is handled in App Store Connect, outside the repository. The repository has what an
  upload needs (the privacy manifest `App/PrivacyInfo.xcprivacy`, which declares the install code as a device
  identifier used for analytics, linked to the install and not used for tracking, and the encryption declaration in
  `project.yml`); the steps only the Apple account holder can take are in `docs/RELEASING.md`.
