# How the app talks to the server

The app drives a simulated SO-101 robot arm. The simulation runs on the server's machine, and a small server inside
it takes commands over a WebSocket (one long-lived, two-way connection that carries text messages). This document is
the conversation between the two: what each side sends, when, and what the app does with each answer.

The app side lives in `Packages/TeleopCore/Sources/TeleopCore/Link/TeleopLink.swift` (the messages and their
rules, no sockets or timers) and `App/Sources/Link/LiveLinkController.swift` (the sockets, the timers and the two
connections). `TeleopServerModel` in the same package is a model of the server for tests; its rules and its
recordings of the real server back most of what is written here.

## Words used here

- **Hold**: a control the server runs from a start to a stop. The app sends a *start* when it begins, *updates* or
  *keepalives* while it lasts, and a *stop* when it ends. The server runs one hold at a time. Most holds run only
  while the operator keeps a key, a thumb or a button down. With the app's hands-free aids on, an arm hold can also be
  one the app makes and ends with no press held: a follow the lock latched, or a move to a point tapped on the guide
  (`docs/ARCHITECTURE.md`). The aids add no message and change none: such a hold is an ordinary arm hold, and the
  server cannot tell it from one a person keeps down.
- **Ack** (acknowledgement): the server's answer to one message, naming that message's sequence number.
- **Final ack**: the ack a start gets when the hold it started has ended, sent from the simulation loop and
  followed by a `state`. A scene reset gets one too, when the reset is done.
- **Immediate refusal**: the ack a start gets instead when the server refuses it on arrival (`busy`,
  `sim_not_ready`, `estop_active`, or a validation code such as `invalid_pose_start`). No `state` follows it, and no
  final ack comes later. Every start gets exactly one of the two.
- **E-stop** (emergency stop): a latched state in which the server refuses every motion until it is released.
- **Physics step**: one pass of the simulation loop. The simulation counts 60 steps per simulated second; the machine
  running it manages fewer than 60 per real second, so every server speed is slower in real time than its number says.
- **Base frame**: positions measured from the robot's base, in metres. +x points toward the goal (the operator's
  left), −y points forward onto the table, +z points up. **World frame**: the simulation's own origin; the base
  sits 5 cm above it, so a base-frame position is the world-frame one minus (0, 0, 0.05).
- **Gripper link origin**: the point the server reports for the arm (`ee_pos`). It is not where the jaws close.
- **Pinch point**: where the jaws close. A server can report it as `tool_pos`, the grasp point: the point to put on
  an object's centre before the jaws close. Without it the app estimates the pinch point as the gripper link origin
  plus a fixed offset (the robot profile's `scene.tool_offset.offset_m`, `docs/PROFILE.md`), which holds while the
  gripper keeps the direction it had where the offset was measured: the gripper tilts as the arm moves, and as the
  wrist turns.
- **Wrist roll** turns the jaws about the forearm; **wrist pitch** (the server says *flex*) tips them toward or
  away from the table. **Jaws** are the two fingers of the gripper.
- **Clamp**: the server cuts a target short at a limit, for example the edge of the box the arm must stay in. The
  arm goes as far as it may and no further; the phone tells the operator "as far as it goes".
- **`ik`**: a field of `state`, named after *inverse kinematics* (working out the joint angles that put the gripper
  at a given point). It reports what the server is doing, for example `pose_tracking` or `resetting`.
- **Recorder, take, demonstration**: the server can record what the arm does while a person works the task, so
  examples of the task done by hand can be collected. The *recorder* is that part of the server. A *take* is one
  recorded attempt, from the first command after a reset to the end of the attempt. A take that ends in success is
  kept as a *demonstration* in the server's output file; any other take is thrown away.
- **STOP** is the red band along the bottom of every screen: it latches the emergency stop at touch-down.
  **Reset** is holding the top band of the operating screen for 2 seconds: it asks the server to put the scene
  back as it started (below). **Release, keep scene** is a one-second hold button that appears in the stopped state
  when that way out is offered (below).
- **The guide** is the operating screen's drawing of the arm from above and from behind: where the jaws pinch, and
  the task object (the *target*) and the goal when the server reports them.

## The envelope

Every message in both directions is one JSON object with five keys:

```json
{"v": 1, "type": "pose_stop", "ts": 1794378689520, "seq": 66, "payload": {}}
```

| Key | Meaning |
|---|---|
| `v` | Protocol version. The app always sends 1. The server accepts 0 or 1 and fixes the version for the connection at its first message. |
| `type` | What the message is. |
| `ts` | The sender's clock, in milliseconds since 1970. The server does not compare it with anything. |
| `seq` | A number that must grow with every message on one connection. The app starts at 1 and adds 1 each time. The server drops a message whose `seq` is not larger than the last one, without a word. |
| `payload` | An object with the message's own fields; `{}` when there are none. |

The app writes keys in sorted order. Its JSON encoder may print a decimal such as 0.3 as `0.29999999999999999`;
the server reads both as the same number.

The example above, and every other example in this document, is copied from the recordings of the real server in
`Packages/TeleopCore/Tests/TeleopServerModelTests/Recordings` (the file is named with each; this one is from
`s02_pose_hold`). The client in those
recordings is `scripts/trace_scenarios.py`, which speaks the same protocol as the app but writes keys in its own
order. Where the app's own payload differs, the text says so. Names and the server's session id are replaced by
placeholders.

In a server message, `seq` is the client message it answers, or the newest one it has seen. For an `ack` the app
reads the acknowledged number from `payload.seq`. A `test` echo is the probe's own text sent back, so there the app
reads the top-level `seq` to find which probe came back. In a `state` it reads `seq` to tell whether the server wrote
that state after it read the app's `estop` (see the emergency stop). In every other server message it ignores `seq`.

## Starting a conversation

The first message on a connection must be `hello`, with exactly these two fields:

```json
{"v": 1, "type": "hello", "ts": 1794378668949, "seq": 1, "payload": {"client": "phone", "name": "<client name>"}}
```

(`s00_hello`.)

`name` is how the server's log names the connection. The app names its control connection
`teleop-ios/<version> (<build>) install=<code>`, from the bundle's version and build numbers and eight random hex
digits made when the app first starts and kept until the app is deleted (`LiveLinkController.clientName`), and its
listening connection the same followed by ` observer`. The code tells one install's sessions from another's in the
log (a phone restored from another phone's backup keeps that phone's code); nothing in it comes from the phone or the
person. Any other field in the payload, or any other message
before `hello`, is answered with an `error` message.

The server answers with `welcome`, then a first `state` (described below):

```json
{"v": 1, "type": "welcome", "ts": 1794378668966, "seq": 1,
 "payload": {"session": "<uuid>", "config": {"coarse_cm": 2.0, "fine_cm": 0.5}}}
```

(`s00_hello`.)

`session` names the server run: it changes only when the server restarts. The app keeps it to notice a restart
across a reconnect (the scene then starts over). It ignores `config`. It also reads `control_points`,
`tool_calibration_id` and `tool_motion_modes` (pinch-point holds, below) and `telemetry_version` (timing telemetry,
below); the recording above carries none of them.

The link is usable once `welcome` and a first `state` have arrived (`TeleopLink.ready`). Until then the app sends
no commands but `estop` on a STOP and `estop_reset` when the operator releases the stop (see "The emergency stop").
If the link is not ready within 5 seconds, the app drops the socket and reports the link lost.

## What the app sends

| Message | When | Payload the app sends | Answer |
|---|---|---|---|
| `hello` | first, on each connection | `client`, `name` | `welcome`, then `state` |
| `test` | twice a second while the link is up | `{}` | the same text echoed back at once |
| `pose_start` | an arm hold begins (vol+, or a direction button in buttons mode) | see below | a final ack when the hold ends |
| `pose_update` | 30 times a second during an arm hold | the displacement asked for | none |
| `pose_stop` | the arm hold ends | `{}` | an ack at once |
| `gripper_jog_start` | a gripper hold begins | `action`, `step` | a final ack when the hold ends |
| `jog_keepalive` | every 133 ms during a gripper hold | `{}` | none |
| `gripper_jog_stop` | the gripper hold ends | `{}` | an ack at once |
| `orient_start` | a wrist hold (turn or tilt) begins | see below | a final ack when the hold ends |
| `orient_update` | 30 times a second during a wrist hold | the rotation asked for | none |
| `orient_stop` | the wrist hold ends | `{}` | an ack at once |
| `estop` | every STOP, also when the stop is already latched; on both connections when both are up; first on a new control connection whenever the stop is latched at its `welcome` | `{}` | an ack at once |
| `estop_reset` | Release, keep scene is held for 1 s | `{}` | an ack at once |
| `reset_scene` | Reset: the top band is held for 2 s | `{}` | an ack when the reset has finished |
| `clock_probe`, `telemetry` | only when the server turned timing telemetry on in `welcome` (below) | see below | `clock_reply`, `telemetry_ack` |

The server also accepts messages the app does not send: `mode`, `move_delta`, `jog_start`, `jog_stop`,
`joint_jog_start`, `joint_jog_stop`, `joint_delta` and the one-shot `gripper`. The one-shot `gripper` is avoided on
purpose: in Isaac Sim one such command kept every other command waiting for tens of seconds.

### `test`: the round trip and the heartbeat

```json
{"v": 1, "type": "test", "ts": 1794378679453, "seq": 3, "payload": {}}
```

(`s01_idle`, sent and echoed.) The server echoes the text unchanged. The app times the echo (`.latency`). Two round trips of 400 ms or more in a
row block commands and end anything held, until a faster one comes (`TeleopSession`, `linkLatency`). The echo is
also what keeps the link counted as alive during a hold, when the server sends nothing else on this connection.

### `pose_start`, `pose_update`, `pose_stop`: moving the arm

```json
{"v": 1, "type": "pose_start", "ts": 1794378687456, "seq": 5,
 "payload": {"frame": "webxr_local", "rate_hz": 30, "control_mode": "translation", "gain": 1.0, "deadband_deg": 2.5, "smoothing": 0.3}}
{"v": 1, "type": "pose_update", "ts": 1794378688418, "seq": 34,
 "payload": {"p_rel_m": [0.0, 0.0097, 0.0], "q_rel": [0, 0, 0, 1], "gripper_delta": 0}}
{"v": 1, "type": "pose_stop", "ts": 1794378689520, "seq": 66, "payload": {}}
```

(`s02_pose_hold`.) The app sends the same `pose_start` with `deadband_deg` 0, `gain` from Settings → Arm speed
(0.5 to 2) and `smoothing` from Settings → Smoothing (Off 0, Low 0.3, High 0.6). A button hold, and a move to a
point tapped on the guide, send gain 1 and smoothing 0.

`p_rel_m` is the displacement asked for since the hold began, in metres, rounded to 0.1 mm: the hand's movement
during a vol+ hold, or, in buttons mode, a target that moves from the press in the button's direction at 1 cm/s
(Fine) or 4 cm/s (Coarse) for as long as the button is held (`ButtonRamp`), or, for a move to a tapped point, the
path the app plans (`GoMove`) to that point from where the arm was measured, in a reading the input rules accept
(rule 3 of "A hold from start to final ack"). When that reading carried `tool_pos`, the path is sent less a drift that
follows how `tool_pos − ee_pos` has changed since, and kept so that the gripper link asked for stays inside the box
the move was given less that reading's offset (`docs/ARCHITECTURE.md`, "Tap-to-go"). It is an absolute target within
the hold, not a speed: the server sends the arm to where it was at the start plus that displacement. The server turns
`[a, b, c]` into a base-frame move of `[a, b, −c]` (the SO-101 server's mapping; the signs are the profile's
`server.link_signs`, `docs/PROFILE.md`). So the app sends the operator's right as −x, forward as −y and up as −z
(`Frames.linkOffset`).

The server requires `frame`, `rate_hz` (exactly 30), `gain` (0.1 to 2), `deadband_deg` (0 to 15) and `smoothing`
(0 to 0.95), and then ignores the last three in translation mode. `frame` is a fixed name, not a choice: `pose_start`
must say `webxr_local` and `orient_start` `phone_body`, and the server refuses any other value
(`invalid_pose_frame`, `invalid_orient_frame`). The app applies gain and smoothing to the hand
itself and sends `deadband_deg` 0. In translation mode the server also ignores `q_rel`, so the app sends no
rotation, and `gripper_delta` is always 0 (the jaws do not move during an arm hold).

Each server hold is limited to 8 cm from where the arm was when it started, because the server E-stops when its
target gets more than 10 cm ahead of the arm (`pose_tracking_safety_stop`). When more is asked for, the app ends
the server hold and starts a new one from where the arm really got to, every 1.5 s, for as long as the hold goes
on (a *resync*, `LiveLinkController.maxLeadMeters` and `resyncAfterMs`).

### Pinch-point holds and coordinated height

A server that lists `"tool"` in `control_points` and gives a `tool_calibration_id` in `welcome` can move the pinch
point itself. The app then adds `control_point: "tool"` and `calibration_id` (the id `welcome` gave) to the
`pose_start` of a pad or Fine controls direction button, while the jaws hold nothing, and of a phone hold on an axis
chosen by voice (an unfinished experiment, shown only with `-voiceEntry YES`). A free phone move and a move to a
tapped point send neither field. Without the two fields in `welcome`, every hold is on the gripper link origin's
path, as before. A hold on the pinch point asks for at most 5 mm of displacement from where the arm was when its current segment began
and, when more is asked for, resyncs after 0.5 s (the next segment then starts from a fresh measurement), where a hold
on the gripper link origin caps at 8 cm and resyncs after 1.5 s (`LiveLinkController.toolMaxLeadMeters`,
`toolResyncAfterMs`). A coordinated height hold (below) does not work this way: it judges each state's fresh measured
height and keeps one server hold.

A calibrated server may also advertise `tool_motion_modes: ["coordinated_height"]` in `welcome`, alongside its
`tool_calibration_id`. This is a capability, not the default controller. A height hold explicitly adds
`tool_motion: "coordinated_height"` to the translation `pose_start`, together with `control_point` and
`calibration_id`. The server refuses unsupported modes or incompatible control points before queuing movement.
Omitting `tool_motion` preserves ordinary translation. Updates cannot change the mode selected by the start.

The Up and Down buttons of the pad and of the Fine controls panel select this mode only when the server advertises
it, and so does a phone hold on a height axis chosen by voice. A server that does not advertise it keeps the
existing controls and is not treated as supporting coordinated height.

The server coordinates wrist flex with the arm to keep the actual pinch point on its original vertical line and
preserve gripper world orientation. The App sends zero X/Y displacement and at most 5 mm of height lead from the
fresh measured pinch point toward the operator's request. It retains one hold and its original reference; the
ordinary tool-path resynchronization does not reset a coordinated height hold's reference.
Release and all existing freshness, stop, workspace and joint limits remain effective.

During an active coordinated hold, state includes `tool_control_mode: "coordinated_height"`,
`tool_world_quat` and `tool_joint_pos_rad`. These fields are cleared when the hold ends or ordinary movement
starts, so a previous hold cannot label a subsequent XYZ movement. Motion records pair tool intent and applied
targets with `tool_base`; generic link-origin measurements must not be compared against pinch-point targets.

**A held object.** Once a state says `ik: gripper_contact` for a close, the app counts the jaws as holding an object,
and the pad, Fine controls and Up and Down holds go back on the gripper link origin's path, with no `control_point`
and no `tool_motion`, for every direction. The carry goes on after an emergency stop, since the jaws stay shut on what
they hold. It ends when a state shows the jaws opening after an open went out, when the scene is reset (the answer
to `reset_scene`, or a state naming a new `episode`) and when the control connection is made again
(`Packages/TeleopCore/Sources/TeleopCore/Link/ObjectHold.swift`). The reason is measured: carrying the simulator's
cube on the pinch point's path lifted it in 1 of 10 trials, and on the gripper link's path it reached the goal in 9 of
10.

### `gripper_jog_start`, `jog_keepalive`, `gripper_jog_stop`: the jaws

```json
{"v": 1, "type": "gripper_jog_start", "ts": 1794378699557, "seq": 100, "payload": {"action": "open", "step": "coarse"}}
{"v": 1, "type": "jog_keepalive", "ts": 1794378700699, "seq": 102, "payload": {}}
{"v": 1, "type": "gripper_jog_stop", "ts": 1794378701687, "seq": 110, "payload": {}}
```

(`s03_busy_handoff`.)

`action` is `open` or `close`. The jaws move until the stop. Closing on something does not end the hold: the
server stops squeezing harder, holds what it has, and reports `ik: gripper_contact` in `state`. The server expects a
keepalive every 150 ms and ends the hold 750 ms after the last one; the app sends one every 133 ms.

### `orient_start`, `orient_update`, `orient_stop`: the wrist

```json
{"v": 1, "type": "orient_start", "ts": 1794378790763, "seq": 274,
 "payload": {"frame": "phone_body", "rate_hz": 30, "gain": 1.0, "deadband_deg": 0.0, "smoothing": 0.0}}
{"v": 1, "type": "orient_update", "ts": 1794378791761, "seq": 304, "payload": {"q_rel": [0, -0.087156, 0, 0.996195]}}
{"v": 1, "type": "orient_stop", "ts": 1794378792827, "seq": 335, "payload": {}}
```

(`s10_orient_hold`; the app sends the same `orient_start`.)

`q_rel` is a quaternion (four numbers `[x, y, z, w]` that describe a rotation; their squares add up to 1). The
server reads the rotation about y, negated, as a change of wrist roll, and the rotation about x as a change of
wrist pitch, both measured from the wrist as it was when the hold began. It clamps them to 60 degrees of roll and
35 degrees of pitch per hold. The example asks for 10 degrees of roll. A positive pitch points the jaws more toward
the table.

The app moves one axis per hold, and the angle it asks for follows the phone. The input rules commit the hold to
turn (roll) or tilt (pitch) from the phone's first clear rotation; from then on the angle is the phone's rotation on
that axis since the input began (the thumb's touch-down in scheme A, the vol− press in scheme B), times
`rollSign` or `tiltSign` from the robot profile (`RotationMapper`). It is held to these limits, which are the profile's
`robot.wrist` numbers (the SO-101's are given here):

- at most 55 degrees of turn and 20 degrees of tilt per hold (`roll_clamp_deg`, `tilt_clamp_deg`);
- the roll asked for stays within 150 degrees either way of zero, judged from the measured roll, and the flex within
  25 degrees of the tilt window's centre, which is the flex measured after the last reset unless the profile gives a
  fixed one (`roll_window_deg`, `tilt_window_deg`, `tilt_centre_deg`); for a server that reports no wrist angles, the
  tilt commanded since the last reset counts instead;
- the commanded angle never leads the newest measured angle by more than 2 degrees plus 10 degrees for each second
  of that state's age, and with no state younger than 400 ms it does not move further from the wrist
  (`WristLeadBound`; `lead.lead_deg`, `lead.rate_max_deg_s`, `lead.fresh_state_ms`). The server keeps moving its
  target toward a blocked wrist, and the wrist would jump by that
  lead once it is free. A server that reports no wrist angles gets the angle unbounded.

The operator feels a long buzz at a limit. If the start waited behind a finishing hold, the rotation made meanwhile is
dropped. Releasing leaves the wrist where it got to. Each update is also the hold's keepalive.

The Wrist page of the Fine controls panel sends the same three messages with no phone involved. A held button asks
for an angle that grows from the moment `orient_start` went out: 20 degrees a second for Turn left and Turn right
(roll, left negative) and 10 degrees a second for Tilt up and Tilt down (pitch, up negative, so Tilt down points the
jaws toward the table), the profile's `turn_rate_deg_s` and `tilt_rate_deg_s` for the SO-101 and its signs, the same
pair the phone's hold uses (`roll_sign`, `tilt_sign`), held to the same range as the phone's hold
(`RotationMapper.limits`) and sent through the
same lead bound. The long buzz plays once per hold, at the end of the range (`WristButton`, `WristButtonRamp`).

## What the app receives

| Message | What the app does with it |
|---|---|
| `welcome` | marks the connection welcomed, keeps `session`, opens the listening connection (below) |
| `state` | the first one makes the link ready; every one updates the guide, the operating screen's state, the feedback and the spoken narration of the recorder; on the control connection, `estop: true` latches the emergency stop on the phone; on either connection, `estop: true` in a state written after the server read the app's `estop` confirms a STOP pressed on the phone |
| `ack` | matched to the message it names (below) |
| `test` | the echo of a probe: one round-trip time |
| `error` | with the code `session_in_use`, `session_taken` or `idle_timeout`, the reason a server that keeps one phone per simulator refused or let go of this phone (below); any other error is ignored |
| `clock_reply`, `telemetry_ack` | only when the server turned timing telemetry on in `welcome` (below) |

### `error`

The answer to a message the server cannot take, here one of an unknown type (`s12_invalid`):

```json
{"v": 1, "type": "error", "ts": 1794378841695, "seq": 369, "payload": {"code": "unknown_type", "msg": "unsupported type=no_such_type"}}
```

The app should never get one for a message it sent, and ignores it if it does. The exception is three codes a server
that keeps one phone per simulator may send just before it closes the connection
(`SessionDismissal`, `TeleopLink.receive`):

| `code` | Meaning | What the phone says |
|---|---|---|
| `session_in_use` | another phone holds this simulator | "Someone is using this simulator. Pick another one, or try again later." |
| `session_taken` | this phone was silent long enough that another phone took the simulator | "Another phone took this simulator while yours was away. Pick another one, or try again later." |
| `idle_timeout` | no operation for longer than the server allows | "No operation for over 10 minutes, so the connection was closed. Connect again to go on." |

The words show on Connect and on the stopped and link-lost states, and stay until a new connection attempt, an explicit disconnect or leaving the session clears them. The
connection's closing is still a lost link, told as usual.

### `ack`

```json
{"v": 1, "type": "ack", "ts": 1794378689529, "seq": 5, "payload": {"seq": 5, "status": "ok", "reason": "pose_stopped"}}
```

(`s02_pose_hold`: the final ack of the `pose_start` above.)

`status` is `ok` or `rejected`, or `clamped` for messages the app does not send: a `jog_start` hold that reached
the edge of the box, and a one-shot `move_delta`, `joint_delta` or `gripper` whose target was cut short. `reason`
says why. A final ack is followed by a `state` on the same connection. So is the ack of a stop, an `estop` or an
`estop_reset`, except a stop refused `estop_active` and a message whose payload was invalid. An immediate refusal
is not. The ones that matter:

| Ack | Reason examples | What the app does |
|---|---|---|
| a stop's own ack, at once | `pose_stop_requested`, `gripper_jog_stop_requested`, `orient_stop_requested` | nothing; the hold has not finished yet |
| a final ack, `ok` | `pose_stopped`, `gripper_jog_stopped`, `orient_stopped` | the hold is over; a start kept back for it goes out now |
| a final ack, `ok`, with no stop sent | `task_success` | the task was done while the hold ran; the hold is over, and it is not a refusal |
| an immediate refusal of a start | `busy`, `sim_not_ready`, `estop_active`, a validation code such as `invalid_pose_start` | the press did nothing: the operator feels the refusal and the hold ends on the phone |
| a final ack, `rejected` | `pose_watchdog_timeout`, `gripper_jog_watchdog_timeout`, `estop` | the server ended a hold the operator still holds |
| `reset_scene` | a final ack `ok scene_reset`; an immediate refusal `busy` or `sim_not_ready` | the reset is done, retried once, or reported as not done |
| `estop`, `estop_reset` | `ok estop_engaged`, `ok estop_reset`, `rejected estop_not_frozen` | a refusal is logged; the phone follows `state.estop` |

Only an ack that names the running hold's start ends it on the phone. A late refusal of an earlier press does not
cancel the hold that runs now (`TeleopLink.endActive`).

**What the phone says about a refusal.** When the server refuses a manual arm hold at its start, or ends one the
operator still holds with a `rejected` final ack, the phone sorts the `reason` into a kind and says what to do
(`ServerRefusalClass`, `FeedbackMonitor`). For a refused start the screen shows the short form for a second and the
voice says the long one. When the server ends a hold that was accepted and is still held, the phone gives the let-go
haptic and the voice says the long form, and the screen's short form is not shown.

| Kind | Reasons | Screen | Voice |
|---|---|---|---|
| contact | `tool_measured_corridor`, `tool_wrist_unsettled`, `tool_wrist_changed`, `tool_roll_changed`, `tool_orientation_changed`, `tool_joint_step`, `tool_gravity_offset_unsettled` | "Touching something" | "Touching something. Open the gripper or lift." |
| joint limit | `tool_joint_limit`, `tool_actuator_joint_limit` | "Arm at its limit" | "Arm at its limit. Move the other way." |
| reach | `tool_no_converged_path`, `tool_path_corridor`, `tool_origin_workspace` | "Can't reach that way" | "Can't reach that way. Back off a little." |
| simulator stopped | `sim_stalled` | the simulator's own line (see "When the simulation stops") | none per refusal |
| any other reason, or one the app does not know | | "The server refused that move" | the general words |

The seven contact reasons all mean the arm was pushed, turned or twisted off its path. Touching something is the
likeliest cause, so the phone says so, but it does not know. The hold still ends and nothing restarts by itself. At a
start, `busy`, `sim_not_ready` and `estop_active` keep their own words; a `_watchdog_timeout` and, for a hold already
live, any reason of the last row are told as a let-go. A server's success and its emergency-stop reasons (`estop`, `disconnect_estop`, `pose_tracking_safety_stop`,
`tracking_safety_stop`, `pose_nonfinite_ik`, `pose_wrist_invalid_input`, `pose_wrist_nonfinite_state`) are told by their
own cues, the success narration and the alarm, and never as a refusal. `estop_active` means the stop is on: a start
refused with it is told as the stop refusing it (NO and "Stopped."); a hold already accepted that the server ends with
it, while someone still holds the control, gets the general let-go; for a move nobody holds its own ending cue is left
out, because the alarm tells the stop.

## A hold from start to final ack

This is an arm hold as the recorded server answered it (recording `s02_pose_hold`, times in seconds from the start):

| Time | Direction | Message |
|---|---|---|
| 0.000 | app → server | `pose_start`, seq 5 |
| 0.000 to 2.030 | app → server | `pose_update`, seq 6 to 65, one every 33 ms; no answer to any of them |
| 2.064 | app → server | `pose_stop`, seq 66 |
| 2.079 | server → app | `ack` seq 66, `ok pose_stop_requested`, then a `state` |
| 2.094 | server → app | `ack` seq 5, `ok pose_stopped`, then a `state` |

Three rules follow from this:

1. **No ack says a start was accepted.** Silence means it was. A refusal comes back within tens of milliseconds,
   so the app treats a start as live when no refusal has come within a short wait (100 to 300 ms, from the measured
   round trip; `FeedbackMonitor.acceptMinMs`, `acceptMaxMs`). Only then does the operator feel the "your hold is
   live" tick.
2. **The final ack carries the start's seq, not the stop's.** It comes one or two physics steps after the stop,
   when the server has really finished the hold.
3. **A start or a reset sent before that final ack is refused `busy`.** The server keeps one command at a time.
   Recording `s03_busy_handoff` shows it: a gripper start sent right behind a `pose_stop` was refused 18 ms later.
   So `TeleopLink` keeps the next start back until the final ack of the hold just stopped, or for at most 800 ms
   (`finishWaitMs`), and then sends it; if it is still too early, the server's `busy` reaches the operator as a
   refusal. A stop for a start that was kept back sends nothing, because nothing was started. With tap-to-go on, a
   tap waits too, for the `state` after that final ack: a move's path starts from the newest arm position, and the
   server starts it from where the arm stands when it takes the start, so a position from before the stop's answer
   would shift the whole path. Until an arm position arrives that the server sent after it finished the last hold the
   phone ended (any hold, the jaws' and the wrist's included, and a resync's), a tap is refused "Wait." and dropped;
   nothing keeps it for later. The first `state` with `ee_pos` the app takes on the control connection after that
   final ack ends the wait, since nothing the server sent before it can arrive after it there (a state that left the
   server earlier than one already taken is dropped, "The second, listening connection"); after an `estop`, the
   first one there that the server wrote after reading it. With no such state, the first arm position that arrives
   on either connection once `finishWaitMs` has passed since the stop ends it, so an answer that never comes keeps
   taps waiting only until a position arrives after that.

### The watchdog

The server ends a hold 750 ms after its last update or keepalive (`pose_update` for an arm hold, `orient_update`
for a wrist hold, `jog_keepalive` for a gripper hold; a keepalive does not keep an arm or wrist hold alive). The
final ack is `rejected pose_watchdog_timeout` (or the gripper or wrist equivalent), `state.ik` becomes `stopped`,
and it is not an emergency stop. The app sends updates and keepalives well inside that time, so a watchdog end
means the phone stopped sending: the app was suspended, the radio stalled, or the network dropped messages.

## The emergency stop

STOP sends `estop`. The server answers at once with `ok estop_engaged` and a `state` with `estop: true`; the hold
that was running ends with a final ack `rejected estop`. From `s06_estop_in_hold`, the stop and, two seconds later,
its release (the server's clock runs a few milliseconds behind the client's):

```json
{"v": 1, "type": "estop", "ts": 1794378738294, "seq": 210, "payload": {}}
{"v": 1, "type": "ack", "ts": 1794378738290, "seq": 210, "payload": {"seq": 210, "status": "ok", "reason": "estop_engaged"}}
{"v": 1, "type": "estop_reset", "ts": 1794378740297, "seq": 213, "payload": {}}
{"v": 1, "type": "ack", "ts": 1794378740290, "seq": 213, "payload": {"seq": 213, "status": "ok", "reason": "estop_reset"}}
```

While the stop is latched, the server answers every start, stop and keepalive with `rejected estop_active` and
ignores updates. The arm holds its last commanded position.

The app sends `estop` on both connections when both are up (the server takes it from either), and on every STOP,
even when the stop is already latched: a reset asked for from the stop may have cleared the server's stop meanwhile.

A STOP pressed on the phone counts as confirmed only when a `state` saying `estop: true` arrives on a connection that
carried its `estop`, with a `seq` at least that `estop`'s own. The server numbers each `state` with the newest `seq`
it has read on that connection (a command's final ack and the `state` after it carry that command's own, smaller
`seq`), so a state written before the `estop` arrived cannot confirm it, however late it arrives. Until then the
STOP is only sent. A `reset_scene` sent from the stop clears the server's stop as soon as the server reads it, even
when it then refuses the reset, so it makes a confirmed STOP only sent again, and nothing confirms it after that; the
reset's `ok` releases the stop. A STOP pressed after the control connection's `welcome` counts as sent even before
the first `state`: the server reads what follows the `welcome`. If STOP is pressed before that `welcome` with the
listening connection not up (the server may still refuse the `hello`; the `estop` goes out behind it anyway), or the
link is lost before the STOP is confirmed, nothing is known to have reached the robot: the phone says "No link. Not
stopped." (after "Link lost." when the link has just gone), shows the link's state instead of STOPPED (also while
Connect replaces a link that is up), and sends `estop` first thing after the next `welcome`, with the alarm. A STOP
released before that is no longer sent.

Whenever the stop is latched at the control connection's `welcome`, whatever latched it, `estop` goes out first on
that connection: a server restarted meanwhile has forgotten the stop. The listening connection opens only after that,
and only while the control connection is up, so it sends no `estop` at its own `welcome`. A server that is still
stopped answers it with `ok estop_engaged` and stays as it was; the take the first stop discarded is gone already.
The only other effect: until the simulation has held the arm for one more step, it refuses `estop_reset` with
`estop_not_frozen`, as after any stop. That `estop` comes with no alarm and no refusal when the stop was confirmed or
came from the server.

The server engages the stop by itself too, and the app learns of it only from `state.estop`:

- the connection that owns a running hold closes (the phone's socket dropped mid-hold); a new connection then finds
  `estop: true` in its first `state`. The phone gives the cause as "The link dropped during a move" when one of its
  holds was engaged at the loss, and as "The robot was already stopped" when none was, or after a fresh launch;
- the arm falls more than 10 cm behind its target (`pose_tracking_safety_stop`); the final ack with that reason
  comes just before the `state`, and the phone names it as the cause (the arm fell behind);
- another client sent `estop`.

There are two ways out. `StopExits` (`Packages/TeleopCore/Sources/TeleopCore/Recording/StopExits.swift`) decides
which the phone offers, from the newest recorder fields:

- **`reset_scene`** clears the stop and resets the scene in one go; the server accepts it during a stop. Holding the
  top band for 2 seconds sends it, on every server. The phone releases its own stop when the `ok scene_reset` comes
  back, but only for a reset asked for in the stop state with no STOP pressed since; it sends no `estop_reset`
  after it.
- **`estop_reset`** releases the stop and leaves the scene as it is. On a recording server it would leave the
  recorder off, so the next success would not be saved: there the phone does not offer it and refuses it if asked.
  It is offered (the **Release, keep scene** button) for a server that reports no recorder (`rec: none`), and for
  an unknown server (no `rec` key) with the line "Recording, if any, stays off until a reset." The server refuses it
  with `estop_not_frozen` if it comes before the simulation has held the arm for one step, and with
  `estop_not_active` if there is no stop. A `state` sent before the server handled the release can still say
  `estop: true`; the app ignores those for 2 seconds after it sent the release. If the release was refused, the next
  `state` still says `estop: true` and the phone latches the stop again.

## The scene reset

`reset_scene` puts the robot back in its start pose and the task object back on the table. The answer comes only
when the reset has finished, about 1.7 s later on the recorded server; meanwhile `state.ik` is `resetting`. Afterwards
`episode` has gone up by one, `gripper` says `closed`, `task_success` is `false`, and a recording server is ready
for a new take.

```json
{"v": 1, "type": "reset_scene", "ts": 1794378712724, "seq": 145, "payload": {}}
{"v": 1, "type": "ack", "ts": 1794378714464, "seq": 145, "payload": {"seq": 145, "status": "ok", "reason": "scene_reset"}}
```

(`s04_stop_then_reset`. A first `reset_scene`, seq 144, sent right behind a `pose_stop`, had been refused `busy`.)

How the app sends it (`AppModel.runReset`, `TeleopLink.resetScene`):

- Refused on the phone while anything is held: the operator lets go first ("Let go first."). The top band does not
  count down while a hold runs, while there is no link, or while the server is showing a success or resetting.
- A reset right behind a stop would be refused `busy`, so it waits for that hold's final ack, at most 800 ms, like
  a start.
- A `busy` answer gets one retry 300 ms later. A second refusal, or `sim_not_ready` (another reset is running, or a
  success is being shown), is told to the operator: the scene was not reset.
- Every start is refused on the phone from the moment the reset is asked for until the answer comes (at most 10 s).

The server also resets by itself: after a success has been shown, and when the task object falls off the table
while no command runs. During those resets, and while a success is shown, starts are refused `sim_not_ready`.

## The second, listening connection

The server sends `state` to a connection only after 200 ms in which that connection sent nothing, and then every
200 ms until it sends again. During a hold the app sends an update every 33 ms, so while the operator moves, the
control connection hears only the echoes of its own probes: not where the arm is, not a clamp, not contact.

So after the control connection's `welcome`, the app opens a second connection to the same address. It says
`hello` (named like the control connection, followed by ` observer`) and then sends nothing but `estop` on a STOP,
so the server sends it a `state` every 200 ms, holds included. It owns no hold, so its closing can never stop the
robot. Its states feed the guide, the operating screen's state, the feedback and the narration, like the control
connection's; a state that left the server earlier than one already handled is dropped
(`LiveLinkController.stateArrived`). This is what lets the phone tell the operator, during the hold, that the arm is
blocked, that the jaws closed on something, or that the arm reached the edge of its box. Only a `state` on the
control connection latches the emergency stop or ends a resync (`LiveLinkController.handle`), and until
`finishWaitMs` has passed since the last stop, only such a state ends a tap's wait for the server's answer to that
stop (rule 3 of "A hold from start to final ack"): a listening connection's state may have been measured before the
stop.

If it drops, the app opens it again 2 s later without telling the operator. The link counts as lost when the
control connection has heard nothing for 3 s or, while the listening connection is up, when neither has heard
anything for 3 s. During a hold the control connection hears only the echoes of the app's `test` probes, twice a
second, so a stall of the network path of between 2.5 and 3 s can end the link. A shorter stall ends at most the
hold in progress: the server's watchdog finishes it 0.75 s after the last update it received, so a stall under
0.75 s costs nothing.

## The `state` message

From `s00_hello`, the first `state` after `welcome`:

```json
{"v": 1, "type": "state", "ts": 1794378668967, "seq": 1, "payload": {
  "ee_pos": [0.020616760477423668, -0.14141811430454254, 0.15998485684394836],
  "gripper": "closed", "step": "coarse", "ik": "ok", "estop": false,
  "object_pos": [0.00499999662861228, -0.20000001788139343, 0.10249999910593033],
  "goal_pos": [0.075, -0.2, 0.1035], "task_success": false, "episode": 0,
  "wrist_flex_deg": 40.24, "wrist_roll_deg": 90.0, "gripper_deg": 0.0,
  "rec": "none", "rec_saved": 0, "rec_discarded": 0, "rec_samples": 0}}
```

The app reads it in `ServerState(payload:)`. A field that is missing or of the wrong type counts as missing.

| Field | Meaning | What the app does with it |
|---|---|---|
| `ee_pos` | the gripper link origin, base frame, metres | the arm in the guide (plus the tool offset when the state has no `tool_pos`); "blocked" when it stops following during a hold; where a resync continues from; where the point the app commands in an arm hold starts: with the hands-free aids on, the newest `ee_pos` from either connection when the hold's start goes out, with them off the control connection's at the press; which state a move to a tapped point is planned from (the newest with `ee_pos`, from either connection); with `tool_pos` of the same state, the offset such a move follows (the `tool_pos` row); on the control connection after a final ack, the end of a tap's wait (rule 3 of "A hold from start to final ack") |
| `tool_pos` | the grasp point: the point to put on an object's centre before the jaws close; three finite numbers, base frame, metres; `null` or missing when the server does not report it. A held object does not stay at this point: the jaws squeeze it a little way up into them | the guide's jaw marker, its "On target" and the on-target cue use it as it is, never as approximate; the commanded ring and the workspace box are moved by `tool_pos − ee_pos` of the same state, which is exact only while the gripper keeps its direction. It is the point a move to a tapped point starts from; when the state the move starts from carries it, the move follows `tool_pos − ee_pos` of each new state (`docs/ARCHITECTURE.md`, "Tap-to-go"), and a new state during that move without a usable `tool_pos` ends the move "Stopped here. Short of the target." Missing, `null`, not three numbers, not finite, or beyond the range of a 32-bit float: the app estimates the point for that state as `ee_pos` plus the profile's tool offset |
| `gripper` | the label of the last gripper command, not a measurement: `closed` after start or reset, `open` or `close` after a command | the phone's gripper state; the app reads `closed` and `close` the same |
| `step` | `coarse` or `fine`, the step size of jog and move commands | not used |
| `ik` | what the server is doing: `ok`, `stopped`, `pose_tracking`, `pose_clamped`, `orienting`, `orient_clamped`, `gripper_jogging`, `gripper_contact`, `resetting`, `task_success`, and labels of commands the app does not send | a clamp label is "as far as it goes"; `gripper_contact` is "the jaws closed on something"; during `resetting` and `task_success` the screen says Wait and every start is refused |
| `estop` | the emergency stop is latched | on the control connection, latches the stop on the phone; confirms a STOP pressed on the phone (see the emergency stop) |
| `object_pos`, `goal_pos` | the task object's centre and the goal's centre, **world** frame, metres | the guide's target and goal, moved into the base frame (`RobotProfile.baseInWorld`) |
| `task_success` | true from the moment the task counts as done until the automatic reset | told to the operator; the screen says Wait (Saving) meanwhile |
| `episode` | counts scene resets of this server run | a change means the scene started over: the jaws hold nothing, and the wrist's tilt limit counts from the new start |
| `wrist_flex_deg`, `wrist_roll_deg`, `gripper_deg` | measured wrist pitch and wrist roll, degrees, and the jaw reading in the unit of the profile's `robot.gripper.unit` (degrees for a hinged jaw, millimetres for parallel jaws; the field keeps the name `gripper_deg` so existing servers and recordings stay valid; the example below is the SO-101's, in degrees); `null` when a measurement is not a number. A wrist angle outside ±360 and a jaw reading outside the profile's `valid_min` to `valid_max` count as not sent | "fully open" when opening, "closed on nothing" when closing; the guide's jaw and wrist read-outs; the wrist limits above. Without the wrist angles, the angle the operating screen shows during a turn or tilt is marked "estimated" |
| `rec` | the recorder: `none` (started without recording), `off` (recording, but nothing is captured: after an emergency stop until a reset, and after a success until the automatic reset), `armed` (the take starts at the next command), `capturing` | the REC line (below), what the operator hears per take, and which ways out of a stop are offered |
| `rec_saved` | demonstrations in the output file, including earlier server runs | a rise is a saved take: "Saved N" on the operating screen for 2 s, and spoken; the count in the REC line and in Settings → Recording |
| `rec_discarded` | takes thrown away since the server started | a rise is a discarded take, spoken; the count in the REC line and in Settings → Recording |
| `rec_samples` | samples in the current take, 30 per simulated second | the take's length in the REC line while capturing |
| `rec_session`, `rec_mode` | the recording session's name and mode label; missing, as in the example above, or `null` when the server was started without recording (`rec: none`) | read, not used; missing and `null` count the same |
| `timing` | `captured_monotonic_ns` (when the server last wrote the state) and `sent_monotonic_ns` (when this copy left it), on the server's monotonic clock; the simulation loop writes the state about 60 times a second | the age of a state when it was sent tells whether the loop runs (below); read apart from the rest of the state, so a state that says nothing new stays equal to the one before. Missing, or of the wrong type, counts as missing |
| `sim_stalled`, `loop_age_ms` | the server's own judgement that its simulation loop has stopped (`true`), and how long since its last pass, milliseconds; a server that does not send them counts as sending neither | the first makes the simulator count as paused, and with a `loop_age_ms` of 15000 or more, as not responding (below) |
| `orient_deg`, `gripper_delta` | appear after the first wrist or arm hold | not used |

The REC line in the top band, and the first row of Settings → Recording, say what the recorder is doing
(`OperatingWords.recLine`):

| `rec` | The REC line says |
|---|---|
| `none` | "Not recording" |
| `armed` | "REC armed · 3 saved · 1 discarded" |
| `capturing` | "● REC 0:12 · 3 saved", with the take's length |
| `off`, while a success is shown or waits for its automatic reset | "REC waiting · 3 saved · 1 discarded" |
| `off`, otherwise | "REC off: reset to record" |
| no `rec` key | nothing; Settings says "The server has not said whether it records." |

In practice it says "Practice: nothing is recorded".

**A server that reports `tool_pos` sends it in every `state` that carries `ee_pos`, on both connections.** A state
without it makes the app estimate the point for that state: the jaw marker and the box jump between the two, and
the on-target cue can be felt again when `tool_pos` returns. During a move to a tapped point that follows `tool_pos`,
such a state ends the move "Stopped here. Short of the target." JSON has no NaN or Infinity: a server that writes one
(Python's `json.dumps` does by default) sends a message the app cannot read at all, and every other field of that
`state`, `estop` included, is lost with it. Send `null` instead.

**A state without the key `rec` comes from an unknown server, never from one without a recorder.** The phone then
shows no REC line and says nothing about takes, and in a stop it offers both ways out, with the warning that
recording, if any, stays off until a reset.

When `state` arrives: right after `welcome`; after a final ack and after the ack of a stop, `estop` or
`estop_reset` (not after an immediate refusal); and after every 200 ms of silence from the client.
On the control connection that means about five times a second when idle and never while a hold streams; on the
listening connection, five times a second all the time.

## When the simulation stops

The simulation loop behind the server can stop, for seconds or for good. Measured on the server: 5.1 s during a scene
reset, 4.6 s while stopped, 0.8 s during a move, and in a 30-minute run pauses of 4.5 to 8.7 s that all recovered. So
the app tells two levels apart (`SimStallDetector` in `Link/SimStall.swift`, one per connection, starting afresh with
each, since a reconnect may reach a restarted server):

- **Paused**: a sign of a stopped loop. While it lasts, no start of any control, no scene reset and no stop release
  goes on the wire, and one that was waiting behind a finishing hold ends as the server's `sim_stalled` refusal would
  end it (`TeleopLink.startsBlocked`). Stops, the end of a hold and `estop` always go out. The screen says to wait
  ("Simulator paused. Please wait."); nothing is spoken.
- **Not responding**: paused for 15 s, or a `state` saying `sim_stalled` with a `loop_age_ms` of 15000 or more. The
  screen says "Simulator not responding", the phone says once what to do (the server has to be restarted, with the stop
  on; or, when no stop is on yet, to press Reconnect first), and the operating screen offers **Reconnect**: it sends `estop` first when none is latched, waits up to
  1 s for the server to confirm it, closes the connection and opens Connect. A stop not confirmed by then is owed, as
  any unconfirmed STOP is. When the simulator runs again after not responding the phone says so once, and a stop the
  server latched during a pause is explained once the simulator runs again.

Paused is entered by the first of these signs:

| Sign | Holds when |
|---|---|
| the server's flag | a `state` says `sim_stalled: true` |
| the server's refusal | any request is refused `sim_stalled` |
| frozen time | three states in a row are each older than 2 s when sent and older than the one before |
| busy | moves have been refused `busy` for over 3 s with no stop answered |
| an unanswered stop | a stop this phone sent has had no final answer for 3 s |
| a refused release | a stop release is refused `estop_not_frozen` while the newest state is older than 2 s, a move was refused `busy` since the last stop answer, or a stop has waited for its answer longer than 800 ms |

The last four are the app's own judgement, and count only once a state with its `timing` has come on that connection,
so from a server that sends no timing the app is paused only by the flag or a refusal. Both levels clear on three
healthy states in a row, judged by what the states carry: with timing, a state whose captured time moved on, that is
younger than 2 s when sent and that does not say `sim_stalled`; with only `sim_stalled`, one that says false with no
`loop_age_ms` or one of at most 2 s; and on a connection that has never carried timing or `sim_stalled`, any state, so
that a pause entered by a `sim_stalled` refusal still clears. Neither level is entered during a scene
reset, for at most 12 s: while the newest state's `ik` is `resetting`, or after a reset this phone asked for. Time the
app spends in the background counts toward no wait.

## Timing telemetry

A server that wants to measure how long its states take to reach the operator can switch this on in `welcome`, with
`telemetry_version: 1`, a `server_clock_id` and a `connection_id`, and then put `timing.state_id` (and, if it has one,
`study.trial_id`) in its states. For the app to measure a state's age, the state's `timing` also needs
`captured_monotonic_ns`, `sent_monotonic_ns` (not earlier than the captured time) and a `server_clock_id` equal to the
one in `welcome`; without them the app records a measurement error for that state. The `welcome` fields alone switch
on these two messages, on the control connection
(`ExperimentTiming`, `TeleopLink.sendDiagnostic`); a server that does not takes no part and sees none. Nothing in them
changes what the operator feels or hears.

- `clock_probe`, with `probe_id` and `client_send_ns`, about every 5 s. The server answers `clock_reply` with the same
  `probe_id` and `client_send_ns`, its `server_clock_id`, and `server_receive_ns` and `server_send_ns`. From a reply
  whose round trip was under 2 s the app keeps bounds on the offset between the two monotonic clocks, for 15 s.
- `telemetry`, with an `event_id`, the phone's `client_clock_id` and `client_monotonic_ns`, a `kind` and its `details`,
  and the `source_state_id` and `trial_id` when the event is about a state: among them each state
  received (with bounds on its age), each cue decision, each stage of a spoken phrase (submitted, started, ended,
  cancelled), volume-key edges, the app being suspended, a bound on the clock offset (`clock_bound`) or a rejected clock
  probe, the committing of a state to the app's model, the voice events of the unfinished voice experiment (`voice.*`), each try of the voice check (`voice_check_try`: round, index, the command meant, the text heard, the command parsed or `none`, the outcome, `latency_ms` from the last change of the partial text before the final result to the final result, or null when no partial came before it, no final came or the listen ran to its 6 s limit, `reached_limit`, and `on_device`; the outcome is `right`, `wrong_command`, `not_understood`, `nothing_heard` or `listening_failed`, with `failure` and `ended_by`), each listen of the voice check that could not start, which is not a try (`voice_check_not_started`: `failure`, the running `not_started` count, and the round and index whose prompt stays), each redo of the voice check (`voice_check_redo`: the try taken back, marked `redone`, and the number of tries left), each restart (`voice_check_restart`: `tries_dropped`, `redone_dropped` and the round and index it was at), the voice check's summary at its end (`voice_check_summary`: every count per round, `median_latency_ms`, `worst_latency_ms`, `reached_limit`, `end_wait_ms`, `redone_wrong_command`, `own_missed_heard`, `not_started` and `gate_passed`), each event of the spoken door, which voice fine control's microphone calls (`voice_move_accepted`: `hold`, `move` or `jaws`, the `command` code and, for a move, `metres`; `voice_move_refused`: the `command` code and the `reason`; `voice_move_ended`: `hold`, `command`, the `verdict`, `commanded_mm`, `measured_mm` or `none`, `duration_ms` and `readings`; the reasons and verdicts are listed in docs/ARCHITECTURE.md, "The spoken door"; the lift the app makes after the server stopped a move for a contact or a joint limit writes `voice_move_accepted` with `command` `lift_after_refusal` and `trigger`, the server's reason, `voice_move_ended` with the same two fields, and `voice_move_abandoned`: `command`, `trigger`, `reason` (`timeout`, `stop`, `link_lost`, `left_screen`, `scene_reset`, `mode_changed`, `app_inactive`, `camera_stopped`, `surface_resized`, `operator_input` or `not_started`) and `blocked_by` (the door's refusal code, the link's own refusal with the prefix `link_`, or `none`)), each listen of voice fine control that could not start (`voice_listen_not_started`: the listen's number `n`, or null when another listen held the listener, and the `failure`, `busy` then), each of its listens that ended (`voice_listen_ended`: `n`, `ended_by`, the text `heard`, `parsed` as the command code or `none`, `latency_ms` or null, `reached_limit`, and `failure` or null; a system cancel and a failure after the start included, with their partial text as `heard`) and its outcome (`voice_listen_outcome`: `n`, `result` `accepted`, `refused`, `not_understood`, `nothing_heard` or `broke_off`, and `reason`, the door's refusal code for `refused`, otherwise `none`; `not_now` with `reason` `inside_a_step` only should a command ever reach the hand-over inside a controller step, which docs/ARCHITECTURE.md says cannot happen; inside a continuous-listening session, which one press starts and which listens again by itself until it ends, `voice_listen_ended` also has `matched`, the command code the text or partial text matches or `none`, and `heard` is empty with the text's length as `heard_chars` unless the text was handed to the door, and a listen that heard nothing, empty text included, writes its `voice_listen_ended` and `voice_listen_outcome` to `session.log` only), each session's start (`voice_session_started`, no fields) and end (`voice_session_ended`: `why`, one of `tapped_again`, `control_gone`, `left_screen`, `app_inactive`, `scene_reset`, `camera_stopped`, `surface_resized`, `switch_off`, `setting_off`, `idle`, `could_not_start`, `broke_off` or `no_audio`, `listens` and `commands`), (voice fine control's switch and readiness, `voice_control switch on=…` and `voice_control readiness readiness=…`, and its listens' `voice_listen started n=…`, `voice_listen cancelled n=… reason=…` and `voice_listen not_now why=held|gate|control_gone` (`control_gone`: the control went away before the listen its press deferred could start), with `session=true|false` on `voice_listen started`, the continuous-listening setting's `voice_control continuous on=…`, a session's pauses and resumes, `voice_session paused why=…` (its first reason: `held`, `audio`, `gate`, `press` or `stop_unanswered`, the last stop not answered or no arm position heard since, found before a listen starts; or `cue_audio`, `volume_key`, `input` or `press`, the reason of the cancel that paused it) and `voice_session resumed after_ms=…`, and the launch's `audio haptics_while_recording ok=…`, go to the phone's `session.log` only and are not telemetry, as the voice check's `switch` and `readiness` are not; the check's own listens write `voice_check` lines and none of these),
  the measurements the app cannot make (`measurement_capabilities`) and the report of events dropped
  (`telemetry_gap`, below).
- When `welcome` also says `telemetry_acknowledgements: true`, an event stays pending until a `telemetry_ack` with
  `status: "persisted"` and its `event_id` comes. A pending event is sent again after 1 s, at most three times in all;
  at most 128 are pending. What was dropped is reported in a later `telemetry_gap` event, which says the delivery is
  unknown, not that it failed.

## What ends a hold besides the operator

On the server:

- the watchdog, 750 ms after the last update or keepalive;
- an emergency stop, from any of the causes above;
- the task succeeding while the hold runs (final ack `ok task_success`);
- an immediate refusal of the start itself: `busy`, `sim_not_ready`, `estop_active`, `sim_stalled`, or a validation
  code.

On the phone (`LiveLinkController.tick`, `OperatingController`, `TeleopSession`):

- ARKit loses the phone's position during an arm or wrist hold, or the phone moves faster than 0.8 m/s between two
  samples during an arm hold; neither ends a move to a tapped point, which does not follow the phone;
- ARKit stops the camera, or its camera session fails;
- the app leaves the active state (the home screen, a call, Control Center);
- the operating screen goes away: Settings, Connect or the tutorial opens;
- in buttons mode, the finger slides more than 20 pt off its button;
- the round trip is slow twice in a row (400 ms or more);
- the link is lost: the socket closed, no `welcome` and first `state` within 5 s, or the silence above;
- a resync that does not finish within 1.5 s: in that time the old hold's final ack and then a `state` without
  the emergency stop must both arrive, or the hold ends; a resync that finds the simulator stopped does not restart
  the hold, which ends as the server's `sim_stalled` refusal would end it;
- with the hands-free aids on, for a follow the lock latched: the phone no longer held upright, or the lock's time
  limit; for a move to a tapped point: the arm arriving, the arm settling short of the point, no fresh arm
  position, the move's own time limit, and, for a move that follows `tool_pos`, a new state far off the path ahead
  or without `tool_pos`, told as short of the target. The operator ends either with any key press or new touch
  (`docs/ARCHITECTURE.md`, "The hands-free aids");
- STOP.

## Limits the server enforces without saying so

- **The workspace box.** The server keeps the arm's target inside a box 8 cm either way, on each axis, of the gripper
  link origin's start position: in the base frame x from −0.059 to 0.101 m, y from −0.221 to −0.061 m and z from 0.080
  to 0.240 m (`ServerModelConfig.armStart`, `workspaceHalfSize`). A hold asking for more just stops there; the only sign
  is `ik: pose_clamped` in `state`, which the control connection sees only after the hold. With the guide's aids on, the
  app tells the crossing itself, from the point it commands and the box in the robot profile, and plays no second cue
  for the server's clamp of it. A clamp the profile's box did not foresee, from a server whose box differs, plays as
  without the aids until the app has told a side; from then on the app plays no clamp END for any clamp, such a
  clamp included, until the next arm hold starts (the new server hold of a resync does not count;
  `docs/ARCHITECTURE.md`, "The guide's additions"). During a move to a tapped point the app plays neither its own cue
  nor the server's clamp: the move's ending tells what happened.
- **Directions the arm cannot go from its start pose.** Measured in Isaac Sim: from the reset pose the arm
  moves no more than about 1.9 cm toward the robot base, and it does not move straight down. The server model does
  not have this limit. The server says nothing; the arm simply stops following. The app notices from the listening
  connection's positions (the target at least 10 mm ahead and the arm moving less than 2 mm in 1 s,
  `FeedbackMonitor`) and tells the operator the arm is blocked. With the guide's aids on, an arm that stays at one
  height while the operator asks for lower is told "Can't go lower." instead (`FeedbackMonitor.reportsLowest`).
  During a move to a tapped point neither is said: the move's ending tells what happened.
- **One hold at a time.** The arm, the wrist and the gripper cannot move together. On the phone, starting one
  ends the one running: `TeleopLink` sends its stop first, then keeps the new start back for the final ack.
- **Speeds.** Every speed limit is per simulated second, and the machine running the simulation is slower than real time, so the
  arm and the wrist often lag the hand. Releasing early leaves them short of where the hand went.
- **The tracking stop.** A target more than 10 cm from the arm engages the emergency stop; the app's 8 cm cap per
  server hold keeps clear of it.

## What the app needs from the server, and what happens without it

The app is built for a server that does everything in the left column. Against one that does not, the app still
works, with the effect in the right column.

| The app expects | Without it |
|---|---|
| `welcome` names the server run (`session`) | a reconnect cannot be told from a new server run: the wrist's tilt limit keeps counting from the last reset seen, and "The server restarted." is never said |
| `state` carries `rec`, with `rec_saved`, `rec_discarded` and `rec_samples` | the server counts as unknown: no REC line, no take narration, and both ways out of a stop are offered, with a warning |
| `state` carries `wrist_flex_deg`, `wrist_roll_deg` and `gripper_deg` | no "fully open" and no "closed on nothing"; no jaw or wrist read-out in the guide; the angle shown during a turn or tilt is marked "estimated"; wrist commands go out without the lead bound, and the tilt limit counts the tilt commanded since the last reset |
| `state` carries `ee_pos`, `object_pos` and `goal_pos` | without `ee_pos` there is no guide, no "blocked", no tap-to-go, and Moving says "No arm data"; without the object and the goal the guide shows the arm alone |
| a connection that sends nothing gets `state` every 200 ms, holds included | the phone learns where the arm is only between holds: no "blocked", "Can't go lower.", clamp or contact during a hold, and a move to a tapped point ends with "No arm data." |
| `state` carries `tool_pos` | the jaw marker is estimated from `ee_pos`, the profile's tool offset and the measured wrist angles. Where the profile's accuracy rule (`RobotProfile.estimateBound`) says the estimate may be off by more than half the grasp tolerance, the marker is a hollow ring, the guide says "Jaw position is approximate", never says "On target", and the on-target cue does not play. Without `wrist_flex_deg` and `wrist_roll_deg` as well, that is everywhere. With the guide's aids on, "Can't go lower." judges and remembers the gripper link's height, which on a table changes with the arm's posture, so it is told less reliably and the guide's lowest line is drawn less exactly. A move to a tapped point follows nothing: it is planned as if the pinch point moved with the gripper link |
| `welcome` lists `"tool"` in `control_points` and gives a `tool_calibration_id` | the pad's and the Fine controls panel's directions go on the gripper link origin's path, with its 8 cm cap per hold and 1.5 s resync, instead of the pinch point's with 5 mm and 0.5 s |
| `welcome` lists `coordinated_height` in `tool_motion_modes` | Up and Down are ordinary holds on the pinch point's path (or the gripper link origin's, with no calibration), without the wrist coordination |
| `state` carries `timing`, and `sim_stalled` and `loop_age_ms` when the loop stops | the phone notices a paused simulator only by the server's `sim_stalled` refusal or flag; its own four signs count only after a state with `timing` has come |
| a close that meets an object gives `ik: gripper_contact` | the phone never knows the jaws hold something, so the pad's and the panel's holds stay on the pinch point's path while they carry it |
| a server that keeps one phone per simulator says why with `session_in_use`, `session_taken` or `idle_timeout` before it closes | the phone says only that the link was lost |
| the scene starts with the wrist rolled 90 degrees, jaws side by side | without `tool_pos`: `RobotProfile.toolOffset` is measured for that pose, so the estimated pinch point and "On target" are off until the profile has an offset for the other one |
| a take starts at the first command of any kind | nothing changes on the phone; a take that starts only at the first gripper, jog or move command misses the approach |
| a `reset_scene` sent behind a stop is refused `busy`, and the stop still lands | nothing changes: the app waits for the final ack before it resets |
| a hold that ends (by a stop or the watchdog) keeps the arm where it was commanded | nothing changes in the protocol; an arm whose targets are set back to the measured angles when a hold ends sinks about half a centimetre, and a held object can shake loose |
