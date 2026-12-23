# Changelog

What each version of the iOS app does. The version shows in Settings, in the About section.

Rules: every build installed on a phone gets a new version here first. `0.x.0` adds or changes behaviour;
`0.x.y` only fixes. From 1.0.0 on the same holds one place up: `1.x.0` adds or changes behaviour, `1.x.y` only
fixes. `MARKETING_VERSION` in `project.yml` is the single place the number lives, and each
version is tagged `vX.Y.Z` on the commit that carries it.

## 1.12.1 (2026-12-23)

The operating screen no longer says "Available" while the phone's position is not known, the gear can be pressed over
its whole size, tracking starts again after the camera fails, and the phone's record says why a move was refused.
Checked by tests and on iPhone simulators, which have no camera; nothing here has been tried on a phone yet.

- **The screen says why the phone is not tracked, for as long as it lasts.** A refused press showed the reason for one
  second and the screen went back to a green "Available", though every later press was refused too. In the phone modes
  the screen now says in amber "Back camera can't see", "Moving too fast" or "Finding the phone", with what to do under
  it, until the phone is tracked again. It is shown only: nothing new is spoken or felt, and what moves the arm has not
  changed. Buttons mode and the Fine controls panel need no phone position and do not show it.
- **The gear answers over at least 44 by 44 pt on every iPhone.** A touch that begins within 12 pt of the screen's left
  or right edge is dropped, and the gear sits on the left one, so as little as 32 pt of it answered. Its touch area now
  reaches further right. On an iPhone Duo the gear is also drawn further in: 12 pt on the outer screen, and clear of the
  glass's rounded corner on the inner one. There a short tap up to 83 pt from the left edge opens Settings, and a hold
  that far in no longer starts a reset. On a screen as short as 667 pt "Hold to reset" is drawn 12 pt further right.
- **When the camera session fails, the arm stops and tracking starts again by itself.** The app used to ignore such a
  failure. Now every hold, follow and move ends as when the system takes the camera, and the app tries again after 1, 2
  and 4 s, at most three times in 60 s. After that, or without camera access, "Camera stopped" says what to do; opening
  and closing Settings, or leaving the app and coming back, tries again. A key held through the failure has to be
  pressed again. The jaws need no camera and can be moved meanwhile; if the camera fails again, that move ends too.
- **The record on the phone says more**, for finding out why something was refused: how the phone was held at each "Hold
  the phone upright", each size of the operating screen, each change of the fold's status, how long tracking was in each
  state and what the camera had to go by (a count of points, the light, the exposure; no picture), how long each volume
  key was held and whether the system took it back, every touch with its zone and whether it was dropped, and the last
  speeds of a hold that ended as too fast. `docs/TESTING.md` lists the lines. None of them is sent to the server; they
  leave the phone only through Share log.
- **The rule for holding the phone upright and the directions the arm moves in are unchanged.**
- **Limits.** Why the inner screen of an iPhone Duo refuses a phone move with "Hold the phone upright" is not known
  yet; this version only records the numbers. "Available" can still show for a moment without tracking: up to 2 s as it
  starts and up to 0.5 s when it is lost midway. A phone laid on the table shows "Back camera can't see" although taps
  on the guide, the jaws and spoken moves still work. A touch within 12 pt of the screen's edge, about 2 mm, still does
  nothing, on the gear too. The restart after a camera failure has not been seen on a phone, where a failure cannot be
  brought about on purpose. If a restart is followed by neither a picture nor another failure, the screen stays at
  "Camera stopped": the app itself runs the camera again only after leaving the operating screen and coming back, as
  opening and closing Settings does. A jaw move with a volume key or a touch on the control surface, or a reset
  countdown, begun while the camera is stopped ends each time the camera is started again by itself: let go and press
  again. The fold's status is only recorded: the arm still stops when the screen changes size, not when the fold begins
  to move. Two layout faults in buttons mode are known and left: on the inner screen Fine and Coarse reach 4.4 pt into
  the gap above STOP while the robot is stopped and the line about recording shows, and on a 320 by 568 pt screen they
  cover part of STOP while the release or the Reconnect button shows (`STATUS.md`).

## 1.12.0 (2026-12-17)

On an iPhone Duo's inner screen the operating screen is laid out in two halves, one to look at and one to press,
instead of the outer screen's layout stretched wide. Checked on the iPhone Duo simulator only, not on a phone.

- **Buttons mode shows the guide.** The two views and the read-outs stand in one half, the state, the pad, Release and
  Reconnect in the other, on the side of the hand set in Settings. The buttons have the sizes of the reference phone.
  The guide is for looking: a tap on it sends nothing in this mode.
- **The phone modes put one view in each half**: from above on the left, where a tap still sends the jaws, and from
  behind on the right with the read-outs. Both are about 350 pt wide, against about 200 pt on the outer screen. Every
  gesture works on both halves as before; in Key turns the line between Open and Close is the fold.
- **With the Fine controls panel open**, and while the state needs several lines (stopped, not connected, the link
  lost, the simulator stalled or paused), the guide moves to one half and the other holds the panel or the words and
  their buttons.
- **A thumb resting on the half for looking does nothing** in buttons mode and with the panel open: the buttons, the
  Wrist page included, work as if it were not there. The strip along the fold counts with that half. Spoken commands
  are the exception: as with any finger on the screen, coming down it ends a spoken move, and while it rests they are
  refused. If it is still down when the panel closes it moves nothing until it lifts.
- **The first touch on STOP always counts after leaving the operating screen.** A finger left on the screen while the
  other hand opened Settings, and lifted there, could make the next first touch on the operating screen do nothing,
  STOP included; the second one worked. This could happen on every phone, in earlier versions too.
- **The guide's direction labels show on the inner screen** for an arm whose profile asks for them without aiming the
  views. No arm in the app leaves that out.
- **No button lies on the fold.** Every button keeps 8 pt from it. The microphone and the voice check's buttons are in
  the half without the Fine controls button, or beside that button while the guide has the half. The top band and STOP
  run across both halves.
- **Other screens are unchanged**: the two halves are used only where the operating screen is wider than 700 pt, so
  the Duo's outer screen and every other iPhone look and behave as in 1.11.1.
- **Limits.** Settings, Connect and the tutorial still stretch across the inner screen. A half-folded phone gets no
  layout of its own.

## 1.11.1 (2026-12-12)

On an iPhone Duo the operating screen keeps clear of the corner the system takes for its pill (the camera, the time
and Wi-Fi), and folding or unfolding the phone stops the arm. Checked on the iPhone Duo simulator only, not on a
phone.

- **Nothing to press under the pill.** The pill sits in the top right corner of both screens, 84 pt wide, down to
  174 pt on the outer screen and 124 pt on the inner one. The link dot and the mode chip now end left of it, and the
  rest of the top band still resets. In buttons mode Up starts 8 pt under the pill and Up and Down share the rest of
  their column, about 103 pt each on the outer screen (125 pt before); the Fine controls panel does the same. The
  release and reconnect buttons and the state words keep 92 pt from both sides where they are level with the pill, so
  they stay centred.
- **A touch that begins in the pill's corner does nothing**, in all three modes, as the strip above STOP does.
- **STOP on Connect, Settings, the tutorial and Permissions reaches the right edge**, under the pill's side, as on the
  operating screen.
- **Folding or unfolding stops every move**: a held button or key, a wrist turn, and a follow or a move to a tapped
  point that runs on its own. A button held through it counts as let go. Voice listening stops too, so words said
  just before the fold start nothing; continuous listening has to be turned on again.
- **Other iPhones are unchanged**: with no pill the layout is the same as in 1.11.0.
- **Limits.** The inner screen still shows the outer screen's layout stretched wide. Only the simulator was used: the
  corner's size is what the iOS 27.1 simulator reports.

## 1.11.0 (2026-12-11)

Settings has a Share log row, so a tester can send the record the app keeps on the phone without a computer.

- **Where it is.** In Settings, in the About section, in the row under the version. Under the section a small text says
  what the log holds: the times of the tester's actions, where they touched, and the words speech recognition heard.
  It holds no audio and no server address.
- **When it can be pressed.** While the arm is not connected, while the robot is stopped, and in practice. While the
  arm is connected or the link is connecting the row is grey and the text under the section says to disconnect or tap
  Start practice first. The share sheet covers the STOP band, which is why it is offered only while the arm cannot
  move. If the state changes to one where the row is grey while the sheet is open, or Settings is left, the app closes the sheet itself.
- **What a press does.** It adds the line `share log` to the record, joins `session.1.log` and `session.log` into one
  file named `teleop-log-<date>-<version>.txt`, and opens the system share sheet on it. If the file cannot be made, no
  sheet opens and the text under the section says so.
- **How long the copy stays.** The copy lies in the temporary folder, apart from the record. It is removed at the next
  share and when the app next starts. The record itself is not changed or cleared.
- **No upload.** The app sends nothing anywhere; the tester chooses where the file goes in the share sheet.

## 1.10.1 (2026-12-09)

- **After "Not lifted." or "Dropped." the next close goes out.** The server reports contact as soon as one jaw lags
  the close, so a jaw that only touched the top edge of the cube counted as a grip: the phone pulsed twice and refused
  every later close with "Already touching. Lift to check." until an open or a reset, even after its own lift check
  had said "Not lifted.". The same refusal followed a cube that fell out after "Held.". Both verdicts now end the
  grip, in every mode and for a spoken close too, and a pad hold goes back to the path for empty jaws. Before the lift
  a second close is still refused, since on the SO-101 it loosens a real grip.

## 1.10.0 (2026-12-08)

A sentence that repeats is said once, and a spoken move the server stops for a contact or a joint limit is followed by a
1 cm lift.

- **A repeated sentence is said once.** A server refusal is held back for 3 s like the app's own refusals, by its kind
  (touching something, a joint limit, out of reach), so presses refused one after another no longer queue the same
  reason for many seconds after they stop. A sentence that is being said or already waits is not queued again, so two
  equal sentences in a row come out once.
- **A spoken move the server stops for touching something or for a joint limit is followed by a 1 cm lift.** When the
  server ends a voice move for a path that touched something (for example `tool_measured_corridor`) or a joint at its
  limit (`tool_joint_limit`), at the start or midway, the app lifts the arm 1 cm on the body's path, the one the server
  accepted where the tool-point path was refused, says 「換個方式移。」 ("Trying another way.") as it starts, and waits for
  you to say the move again; the rest of it is not made up. It starts once the app is ready for a voice move and is
  given up after 2 s if it never is. A path out of reach, STOP, a finger, a lost link and the buttons start no lift,
  and one sentence lifts once. 「再一點」 still repeats your direction, not the lift's. The phone's record shows the
  lift as `voice_move` lines with `command=lift_after_refusal` and the server's reason as `trigger`. Speaking around the
  lift works as around any voice move: listening pauses while it runs and comes back after it, and a command heard
  during it is answered 「請稍等」 ("Wait."), not "Let go first."; the lift also waits out a moment when the server
  still runs a control, instead of starting into a refusal. A lift still waiting is given up, with the reason in the record, when you take over with a
  button, a tap, the jaws, the wrist or a spoken close or open, and when the scene is reset, the mode changes, the app
  goes to the background or the camera stops. It is never longer than the arm's largest voice step.

## 1.9.0 (2026-12-07)

Voice fine control listens continuously, and the Voice page shows what you can say. The voice check's test switch
leaves the page.

- **Continuous listening, a setting 「連續聆聽」 ("Keep listening") under "Voice fine control", on by default.** One
  press of the microphone starts a session that listens again by itself after each phrase, until the next press. It
  pauses while the app speaks, the arm moves, a hand is on the controls or the last stop is not yet answered, and
  plays a short tick (GO) when it listens again after a pause. A phrase not understood is felt (NO), not said; silence
  is neither said nor felt. The session ends with another press, when the microphone goes away, after two minutes with
  no accepted command and no hand on the controls (the app says 「語音聆聽關了。」 once; a refused command does not keep
  it alive), or after three listens in a row that broke off or ten quick silences in a row. A session's listen waits
  up to 50 s for a first word. The direction 「再一點」 repeats is forgotten when a session ends, so a later 「再一點」
  needs a direction first. Off, each press listens once, as in 1.8.0; `-voiceContinuous YES|NO` pins it for a launch.
- **The microphone's lines.** Under ready, listening, nothing heard and not understood, the second line gives an
  example, 「例如「前進一點」」, which changes every 4 s and at each listen among five commands. Not understood shows what
  was heard on the first line, 「沒聽懂「網上一點」」 (cut after 8 characters), over the example. In a session the
  microphone shows 「暫停聆聽」 ("Paused") while it waits, and after a miss it keeps listening (amber) with the
  not-understood line.
- **The Voice page.** With "Voice fine control" on, the page shows 「連續聆聽」 with what it does, and a section
  「可以說的話」 ("What you can say") that lists the phrases from the phrase table: the six directions with 「一點」
  (this arm's distance), one, two or three centimetres, 「再一點」 (its distance) and the jaws, each with the other words
  that mean the same. The ready line under the switch has two wordings, by the setting.
- **The voice check's test switch, "Voice fine control (test)", is no longer on the Voice page.** The check is turned
  on only by the launch argument `-voiceCheck YES`; a value stored by an earlier version is no longer read. The Aids
  page's Voice row names the check only while it is on.
- **Haptics may play while recording.** At launch, with the recording audio category, the app now also asks that
  haptics and system sounds may play during recording, in both modes; whether it was granted is written to
  `session.log` (`audio haptics_while_recording ok=`).

## 1.8.0 (2026-12-06)

Voice fine control: with its switch on, say a short command such as 「前進一點」 on the operating screen and the arm moves
1 cm. The voice switches move to a page of their own; with the switch off, that page, the Aids page (no test switch,
one row that opens the Voice page), the two permission texts and when the voice check's listen ends are what differ
from 1.7.0.

- **The voice switches move to a page of their own, Voice (語音).** The Aids page loses the test switch, its line and
  the check's summary, and gains one row at its end, Voice, which says which voice switch is on, or Off, and opens
  the Voice page: same header, same STOP band, the way back to the Aids page. Everything moves to it unchanged. The
  Aids page with the new switch no longer fitted above the STOP band on a 667 pt screen.
- **The voice check now also ends a listen when the camera is interrupted or the scene is reset** (the welcome of a new
  run included): that listen ends uncounted, the card says it stopped, and the record writes `listen_cancelled` with
  `camera_stopped` or `scene_reset`.
- **A switch, "Voice fine control" (語音微調), on the Voice page, directly above the test switch; off by default.** Shown
  only for a robot whose profile has a `voice` section. Its line says what it will do (tap the microphone on the
  operating screen and say a command such as 「前進一點」, in Screen turns or Key turns, recognised on the phone), and
  once on, whether the phone is ready, a permission was refused, this iPhone cannot recognise Taiwan Mandarin on the
  device, or the app must be closed and opened again. Only one of the two voice switches can be on: turning one on
  turns the other off, and a launch that finds both on keeps "Voice fine control". The app asks for the recording audio
  category at launch when either switch is on, so handing over from one switch to the other needs no reopening. The
  microphone and speech-recognition permission texts now say what they are for: a short spoken command heard after a
  tap on the operating screen, which moves the arm only while "Voice fine control" is on. With the switch off,
  everything but the Voice page, the Aids page's row that opens it, these two texts and the check's listen ending on a
  camera interruption or a scene reset is as in 1.7.0. While either voice switch is on, the app's sounds and speech
  may be silent during a phone call (the STOP sentence and the link-lost tones included): do not operate during a
  call. STOP itself still stops the arm. This follows from Apple's documents and has not been measured on a phone yet.
- **With "Voice fine control" on, a microphone on the operating screen.** In Screen turns and Key turns, left of Fine
  controls, with two lines: what the app does or wants, and what it heard. A tap listens once; say a command such as
  「前進一點」 and the arm moves, while the app says what it is doing (「前進 1 公分。」: the distance is the arm's, so
  「一點」 and 「一公分」 say the same). The jaws are not said back. If it does not move, the microphone says why and the
  app says it too: nothing heard, not understood, say it again, say a direction first, too long, too far from the target
  (move closer by hand first). A tap while something is held says let go first; a tap while the app is speaking says
  not now. Tapping the microphone, any key or touch, or STOP ends a spoken move at once, and its sentence is cut. No
  microphone with the fine panel open, in Buttons, without a link, while stopped, or while the camera is interrupted.
- **A spoken command is refused while the camera is interrupted**, as the volume keys that end a spoken move only
  reach the app while the camera runs.
- **Known limits of voice fine control.** A spoken move can end early when the server refuses it: the app says "Stopped
  here. The server refused that move." with the LET GO haptic, the microphone goes back to "Tap to speak", and the app
  does not carry on by itself, so say the command again. "A little more" (0.5 cm) may end up to 2 mm short of it, and "a
  little more" down, said after a move down, may hardly move and end at the time limit; finish that one by hand. For
  maintainers: on a simulated SO-101 arm (physics simulation), on 2026-12-06, with each command given to the recogniser
  as text and no real voice, 59 of 60 moves of "a little" (1 cm), ten in each direction, settled at 8.1 to 9.9 mm and
  ended arrived, none at the time limit; the sixtieth, a "back", stopped after 4.4 mm because the server refused one of
  the short holds a spoken move is made of. "Back" from the start pose takes 2.5 to 2.9 s of its 3 s time limit, the
  nearest of the six. "A little more" stopped at 3.4 to 5.0 mm; down after down travelled 1.4 mm (0.5 mm in an earlier
  trial run). Not yet tried on a real iPhone: the real microphone, the recognition rate, whether haptics are felt while
  the microphone is on, and whether the first sentence said back after opening the app comes late or not at all.

## 1.7.0 (2026-12-04)

A test build to find out, on the owner's iPhone, whether on-device recognition of Taiwan Mandarin is good enough for
spoken fine moves. Nothing moves by voice in this version.

What a person using the app notices:

- **A test switch, "Voice fine control (test)" (語音微調（測試）), last on the Aids page.** The Aids page gains this
  section, so that page looks different even with the switch off; everything else is as in 1.6.0 while it is off.
  Turning it on asks for the microphone and speech recognition, and the row then says the check is ready, that a
  permission was refused and where to allow it, or that this iPhone cannot recognise Taiwan Mandarin on the device.
  Recognition stays on the phone; it never uses the network. When ready, the row says how to test, in short lines: in
  Screen turns or Key turns (there is no mic in Buttons); every listen counts as a try unless it is stopped, so redo
  is only for a false start; in round 2 say the meaning your own way; the guide is smaller while the switch is on;
  the switch takes effect the next time the app is opened; that the app's sounds may be silent during a phone call;
  and what each summary line means, latency measured from the last change of the heard text, with the app's 500 ms
  wait only when the listen ended at a phrase.
- **When ready, a mic button on the operating screen, in the phone modes and in practice,** with redo and restart
  beside Fine controls and a card with the prompt above them; the guide and its read-outs move up and get smaller to
  make room, so the card covers nothing. One tap listens once, only while nothing is held or moving and the app is
  quiet. Round 1 asks the 21 fixed phrases (such as 前進一點, 往左兩公分, 再一點, 夾緊) three times each; round 2 asks each meaning
  in your own words, worded so that saying it as written is a phrase the table accepts. Every listen that ends is a
  try, unless it could not start at all (then the card says so and nothing is counted). After each try the card shows
  what was heard, what it means, whether that was right, a wrong command, not understood, nothing heard or listening
  failed, and the time to the final result; the phone says the sentence the real feature will say (前進 1 公分。). The arm
  does not move. A try is right when it would do what was meant: 往前一公分 answers 「往前，一點」, since both are 1 cm. A redone
  try is kept and marked. At the end a summary shows the counts per round, nothing heard and listening failed on lines
  of their own (with how many listens could not start), the median and worst latency with the app's own 500 ms
  end-of-phrase wait named, how many listens ran to the 6 s limit, whether the gate passed (wrong command 0 over both
  rounds, round 1's misses at most a tenth of round 1) with the redone wrong commands beside it, and how many of round
  2's phrasings were not understood.
- **The Aids page shows the last finished check** under the switch: its summary and every round 2 phrasing that was
  not understood, one per line. It is kept until the app quits.
- **With the switch on when the app is opened, the app's sounds and speech play with the microphone's audio setting**
  (the speaker as output), so the loudness and the volume keys are checked as they will be with voice control. The
  switch takes effect the next time the app is opened: turned on later, the row says to close the app (swipe it up in
  the app switcher) and open it again; turned off, the mic goes at once and the audio setting stays until the app is
  next opened. If the microphone cannot be had when the app opens (for example during a call), the check cannot be
  used in that run, the row says so, and the cues play as in 1.6.0. While the switch is on, the app's sounds and
  speech may be silent during a phone call (the STOP sentence and the link-lost tones included): do not operate
  during a call. STOP itself still stops the arm. This follows from Apple's documents and has not been measured on a
  phone yet.
- **The phrase table also takes 一公分 and 1公分** as one centimetre, and reads cm, CM and ㎝ as 公分.
- **The microphone and speech permission texts** now cover speaking commands, not only choosing an axis.

What a maintainer needs to know:

- `VoiceCommand` (TeleopCore) is the phrase table and its parser: the whole utterance must be one wording once spaces,
  punctuation and full-width digits are normalised; it yields the amount word's meaning (`.little`,
  `.centimetres(1)`, `.centimetres(2)`, `.centimetres(3)`, `.again`), not distances; 一公分 and 1公分 are accepted and
  not canonical, so the check still asks 63 and 21. Its contextual strings (47) come from the table. The score uses
  `VoiceCommand.sameMeaning`: the same direction and resolved distance (`VoiceAmount.littleCentimetres`, 1 cm in this
  build); the record keeps the amount word said.
  The old `VoiceAction` lists are untouched and still feed only the hidden axis control; `VoiceAxisEndpoint` takes a
  vocabulary, the axis control's by default.
- `VoiceCheck` (TeleopCore) is the script: the fixed shuffled order, the outcome of a try, redo, restart and the
  summary. `VoiceCheckModel` (app) runs it behind `AxisSpeechRecognizing` and `VoiceCheckAccessing`, so tests feed text
  and decide permissions; UI tests use `-voiceCheckReadiness` and `-voiceCheckHears`.
- The audio session's category is chosen once, at launch, when the players are made (`CueAudioSession.activate`), as
  in 1.6.0. With the switch stored off the calls are 1.6.0's. With it stored on, `VoiceCheckModel`, made before the
  players, asks for recording (`CueAudioSession.recordAtLaunch`): the first `activate` sets `.playAndRecord` with the
  speaker as default output and makes the session active; if either call throws, it sets 1.6.0's `.playback` and
  active in the same block, and the check cannot be used in that run (`VoiceCheckModel.recordingAtLaunch`, `reopen`).
  Whatever the permissions say, the fallback tries playback, best effort as in 1.6.0 (if playback's own calls throw
  too, they are ignored, as in 1.6.0). While cues are quiet (the unit-test host, and any launch with `-quietCues YES`,
  the UI tests' argument) no player is made and nothing sets the session; `QuietCueAudio` takes the recording answer
  as set there. After that nothing in the voice check sets a category: a listen, the switch, a cue or the background
  changes nothing, so with the switch on the app's cues and the repeat-back play in the recording category, which is
  what the owner's loudness and volume-key check measures. The mic shows only while the switch is on, was on at launch, recording was set and the
  phone is ready. The hidden axis control still sets `.playAndRecord` for each of its listens and leaves it, as before.
- The repeat-back is said on a speech player of its own (`CuePlayer`'s second `SpeechPlayer`, made at the first
  repeat-back, never with the switch off). Any cue cuts it off at once, and cutting it never stops the cues'
  synthesiser, so a cue sentence handed over at the same moment, the stop's included, is said whole.
- How a listen ended comes from the recogniser (`AxisSpeechEvent.ended(AxisSpeechEnd)`): its final result, the end of
  a phrase, the 6 s limit, no speech, or a cancel by the system. A listen whose audio ran to the limit is counted as
  reaching it, and not timed, whatever the recogniser says afterwards (final result, no speech or a failure;
  `AxisSpeechEvent.reachedLimit`). Only "no speech detected" (error 1110) counts as nothing heard; error 203, a failed
  recognition, and any other failure, a system cancel included, are tries counted as listening failed, a round 1 miss
  for the gate. The hidden axis control keeps its own error rule.
- A listen that fails before the recogniser takes any audio (Siri and Dictation off, no recogniser, the audio engine
  would not start) is not a try: the prompt stays, the gate counts nothing, the card says listening could not start
  (naming Siri and Dictation only when the recogniser is not available), and the event is recorded and sent as telemetry kind `voice_check_not_started`, with its own count on the summary's
  listening-failed line. A failure after listening started stays a try.
- Latency runs from the last change of the partial text before the final result to the final result; null with no
  partial before it or no final. Median and worst are over tries that parsed to a command.
- A repeat-back handed to the speech synthesiser and not started yet is cut when the switch goes off, the screen or
  the app is left, or the check restarts (`CuePlayer.cancelVoiceCheckSpeech`).
- New telemetry kinds `voice_check_try` (round, index, meant, heard, parsed, outcome, failure, ended_by, latency_ms,
  reached_limit, on_device), `voice_check_not_started`, `voice_check_redo`, `voice_check_restart` and
  `voice_check_summary` (every count, the gate, end_wait_ms, redone_wrong_command, round 2's misses, not_started);
  every voice check event is written to `session.log` as `voice_check ...`. The `settings` line of `session.log` gains
  ` voiceCheck=true|false` at every launch, switch on or off.
- Settings re-reads the permissions when the app is active again. The last summary is kept in memory only
  (`VoiceCheckModel.lastSummary`). UI tests also use `-voiceCheckFinished YES`, a check already done.

## 1.6.0 (2026-12-03)

An operator who watches the simulator rather than the phone is told the truth about a grasp, whatever the aids'
switch and the task aid say.

What a person using the app notices:

- **The grasp hints no longer depend on the aids' switch or on the task aid.** "Off target.", "No grip reported yet.",
  "Held.", "Not lifted." and "Dropped." are said, and the off-target words written in the phone modes, with the aids
  off or the task aid off too. Lock, tap-to-go, the guide's additions and the slow-link cue still go off with the
  switch, and the on-target vibration still needs the task aid.
- **"Held." comes with the two strong pulses of contact.** A lift that took the object along is felt the way contact
  is, also when the server reported no contact.
- **A close after contact no longer claims a hold.** A second close while the jaws touch something is still refused
  where the robot's profile says it loosens the grip, but the phone now says "Already touching. Lift to check." instead of
  "Already gripping.": the server's contact report can come at a light touch, with the object not held.

What a maintainer needs to know:

- `Assist.resolve` gives the grasp rules with the master switch off too; everything else it resolves is still nil
  then. `LiveLinkController.anyAidOn`, which decides where an arm hold's start point is taken, still needs the switch.
  `OffEqualsVersion101Tests` passes the input rules the aids as the switch off leaves them, grasp hints included.
- The key `say.already_gripping` keeps its name with the new words.

## 1.5.0 (2026-12-02)

The phone now says when a grasp went wrong, so the operator does not have to look closely to find out.

What a person using the app notices:

- **A close beside the object says which way to go.** At the first close of an attempt, with the jaws more than half
  the object's size away from its centre, the phone says "Off target." and how far to move, for example "2 cm to the
  right. 1 cm forward." The same words show under the state for 4 seconds in the two phone modes. The jaws still
  close; nothing is held back.
- **A close with no grip reported yet says to hold on.** When a close on the object ends with neither the two strong
  pulses nor "Empty.", the phone says "No grip reported yet. Hold until two strong pulses." once per attempt.
- **A lift says whether the object came along.** After a close, once the jaws are 1 cm higher, the phone says
  "Held." or, with the NO vibration, "Not lifted." While the jaws stay closed after "Held.", an object that leaves them
  says "Dropped."
- All three are part of the hands-free aids: the aids' switch turns them off with the rest. They run on the real
  server with the task aid on and say nothing during a stop; the off-target words and the lift's verdicts also keep
  quiet while the jaws' position is only a rough estimate. A hint still waiting for the voice is dropped once it no
  longer holds: after a stop, a lost link, a reset or a newer hint. Opening the jaws drops all but the off-target hint,
  which is still true then and is neither cut off nor taken off the screen.

What a maintainer needs to know:

- The rule is `GraspHints` (`Packages/TeleopCore/Sources/TeleopCore/Feedback/GraspHints.swift`), judged in the
  operator's frame from the reading the guide draws. `FeedbackMonitor.closeOutcome` says how each released close
  ended. The profile's `assist` section gains `grasp`, with a switch per hint and three numbers (`docs/PROFILE.md`);
  every profile file must now carry the key, `null` for none.
- The server model now reports the cube in every state that reports the arm, as the lab server samples both in one
  capture. Before, a held cube was reported from the top of the simulation pass and trailed the jaws by up to 1 cm
  during a fast lift.

## 1.4.0 (2026-11-28)

Changing to another robot arm needs a profile file, not code. For the SO-101 in the S4 simulator, this version
behaves as 1.3.0 did.

What a person using the app notices:

- Nothing changes on the SO-101: every button, key, gesture, speed, word, vibration and limit is as in 1.3.0. The
  only thing in the app that says anything new is Settings → About, which shows 1.4.0.

What a maintainer, or someone bringing another arm, needs to know:

- **The robot profile file.** What the app must know about one robot setup is one JSON file in
  `App/Resources/Profiles/` (`docs/PROFILE.md`). It holds the six directions (which way of the arm is forward, left and
  up, how the link's offsets are signed, where the base sits in the world), the wrist (turn and tilt windows, the limit
  per hold, the signs, the wrist buttons' rates and the lead bound), the jaw (its unit, `deg` or `mm`, the two readings
  the opening is drawn between, the readings that count as a jaw reading, and the readings that count as fully open and
  as closed on nothing), the button speeds and how far a command may run ahead, the server's stop distance, resync
  times and stall watching, the scene (work box, table, object and goal sizes, where the jaws pinch), the numbers
  behind "Blocked." and "Can't go lower.", and the hands-free aids the arm allows with their numbers. The file is
  strict: every key must be there, an unknown or doubled key is refused, and a value that cannot be right (a limit
  above its window, a mirror image, an empty jaw above its fully open reading) is refused with a sentence that names
  the key. The SO-101's file is the model for another arm's; its page in the guide says how each number was found.
- **A build chooses its profile in `project.yml`** (`TeleopRobotProfile`); the launch argument `-robotProfile <id>`
  overrides it for one launch. There is no screen to choose one: one build drives one arm. A missing, misspelt or
  invalid file stops the launch with the reason; the app never falls back to another arm's numbers. A check
  (`scripts/check-arm-constants.py`) fails when code names a profile, holds one in a static, or keeps one of the
  removed numbers or direction tables.
- **The jaw reading keeps the message field `gripper_deg`** and carries the reading in the profile's unit: degrees
  for a hinged jaw, millimetres for parallel jaws. The record on the phone says which unit it was.
- **Bench arm B is the proof that a second arm runs from its file alone.** It is a test-only profile (`Tests/TeleopTests/Profiles/bench-arm-b.json`)
  for an arm unlike the SO-101: its base hangs over the table with its z axis pointing down, its world is turned a
  quarter turn, its jaws are parallel and read 0 to 40 mm, and it turns less and tilts more. The same scripted
  operator that picks and places on the SO-101 does the whole task on B, in all three control modes, with and without
  a reported tool point, and passes on the server model's own success report (20 runs in a row of all six variants,
  120 passed). Nothing in the test asks which arm it is. This ran against the app's own server model, not a real
  arm; no second arm was available to try.
- **The direction check, and a person watching, before a new arm's first move.** The check presses each of the six
  directions once for about 1 cm, reads where the arm's point went, and stops at the first direction that did not go
  the way the file names, with a sentence that starts with that direction. Against a real server it is the Live test
  `OperatorLiveTests.testEveryDirectionGoesTheNamedWay`. It cannot tell which way forward points in the room: after it passes, a
  person watches the arm and presses the six buttons once each (forward away, left to the left, up up). The guide
  says how to run it and what each failure means. `DirectionCheckTests` runs it in every
  default test run against the app's server model, for the SO-101 and for B, which is how the check itself is tested.
- **What a new arm still cannot do without code:** a third wrist direction (the app turns and tilts the wrist; a
  6-axis arm's third direction is not driven from the phone); a base mounted at an angle that is not a quarter turn;
  grippers that are not two jaws; a task that is not picking a box up and putting it on a goal; and a server that sends
  its own profile or a screen to import one.
- The wrist buttons on the Wrist page now use the same two signs as the phone's wrist gesture. On the SO-101 both are
  +1, so nothing changes there; on an arm whose signs are not +1, the buttons and the gesture agree.

## 1.3.0 (2026-11-25)

- Build 36 (1.3.0): Fine controls has two pages, switched at the bottom: Move, as before, and Wrist, where the
  cross's four buttons become Tilt up, Tilt down, Turn left and Turn right. Hold one to turn the wrist at 20 degrees
  a second or tilt it at 10, let go to stop; the limits of the phone's wrist gesture apply, with the long buzz at the
  end. Up, Down, Open and Close stay on both pages. The pages switch only with no finger on a button. The jaws' point
  moves when the wrist does, so check the jaws' position after.
- Build 36 says why a server that keeps one phone per simulator refused or let go of this phone: "Someone is using
  this simulator", "Another phone took this simulator while yours was away", or "No operation for over 10 minutes,
  so the connection was closed", on Connect and on the stopped and link-lost states.
- Build 36 names itself to the server with an install code, `teleop-ios/1.3.0 (36) install=<8 hex digits>`, made
  at random when the app first starts and kept until the app is deleted, so the server's log can tell one install's
  sessions from another's (a phone restored from another phone's backup keeps that phone's code). Nothing in it comes
  from the phone or the person; the privacy manifest declares it as a device identifier used for analytics, linked to
  the install and not used for tracking.

## 1.2.0 (2026-11-21)

- Build 35 (1.2.0): "Fine controls" now stops a follow nobody holds, a lock follow or a move to a tapped point,
  as any key or touch already did ("Stopped here."), and opens the panel once the stop is confirmed, with no
  second press. If the stop is not confirmed within 1.5 s it plays NO and the panel stays closed. STOP, any other
  key or touch, a lost or slow link, Settings, a scene reset, a mode change or leaving the app in the meantime
  drops the request. A follow held by the upper key is still refused until the key is released, and the panel
  opens on the same condition as before: the arm has stopped and the server has confirmed it.

- Build 34 removes the unfinished one-shot voice actions; choosing an axis by voice is unchanged. A free phone
  move is not started without a link, with the simulator not running, or during a scene reset or a shown success, and
  its resync restarts only on an arm position reported after the stop was answered.

- Build 33 shows a line when the operator moves in with the gripper still shut. Servers start an episode with the
  jaws closed, and opening them beside the object sweeps it away. On the first move of an episode with the jaws
  closed and nothing held, the operating screen shows "Gripper is closed. Open it before moving in." for 4 seconds.
  It is shown only: nothing is spoken or felt, and the move is not held back. The line goes as soon as the jaws open
  or hold something. A scene reset, a new episode or a new connection arms it again.

- Build 32 moves the arm differently while the jaws hold something. Once the server reports that the jaws closed on
  something, the pad's and the fine panel's directions, Up and Down included, go on the gripper link's path instead of
  the pinch point's (the point between the jaws), until the jaws really open, the scene is reset or the link is made
  again. A stop keeps what the jaws hold. Carrying the simulator's cube on the pinch point's path lifted it in 1 of
  10 trials; on the gripper link's path (the path of the origin of the arm's last link, which carries the jaws) it
  reached the goal in 9 of 10. Build 32 also corrects three alerts: a pad button may start after a hold that ended
  clamped, "Empty." is told only after a close that ended without contact, and "Can't go lower." is not told while
  the arm is still coming down.

- Build 31 tells the operator when the server's simulator pauses, and never leaves them stuck. While it is paused,
  no new move, release or reset is sent, and the screen says "Simulator paused. Please wait."; STOP and the end of a
  hold always go out. A pause that lasts 15 seconds, or a server that says its simulator has been stopped that long,
  makes the screen say "Simulator not responding", says so once aloud, and offers Reconnect: it leaves the server
  stopped (sending the stop first if none is on), waits up to 1 s for the server to confirm it, drops the connection
  and opens Connect. A stop the server latched during a pause is explained once the simulator runs again.

- Build 30 carries the words of build 29's refusal kinds to the phone; build 29 as first installed had only the
  free phone move and the hidden voice control.

- Build 29 no longer offers the voice control on the operating screen. Voice input is an unfinished experiment;
  with it switched on, every move by the volume key was refused with "Wait." until an axis had been spoken. The
  control appears only when the app is launched with `-voiceEntry YES`.

- Build 29 says what to do when the server refuses or ends a manual arm hold because the arm touched something
  ("Touching something. Open the gripper or lift."), reached a joint's limit ("Arm at its limit. Move the other
  way.") or cannot get there along its path ("Can't reach that way. Back off a little."), instead of "The server
  refused that move." A refused start shows a short form on the screen, such as "Touching something". Other reasons keep the general words. The hold still ends
  and nothing restarts by itself.

- Build 28 reports a server refusal received during manual-motion resynchronization immediately, instead of
  later misreporting a response timeout. Released holds and delayed responses from older holds remain inert.

- Build 27 is the frozen manual-control MVP candidate. Existing up/down controls select calibrated coordinated
  height when the server advertises support, preserving one orientation reference through a continuous hold.
  Ordinary XYZ control is unchanged. Tool resynchronization preserves valid control-socket stop confirmations.
  A previous refusal no longer cancels a fresh reverse hold before tracking starts. Fresh server failures use
  refusal feedback even when their state arrives before the acknowledgement; missing or stale data still stops
  with no-response feedback. Tool and link-origin measurements remain separate in diagnostics.
  Scope and acceptance are in `docs/MVP-1.1.1.md`; phone acceptance remains pending.

- Build 18 shows the rear view's height-only touch column. At the minimum automatic height, a lower tap explains
  how to descend with the upper volume key instead of reporting arrival or an unrelated work-area error.
- Adds bounded manual-motion diagnostics for comparing requested, transmitted and measured motion. Manual gain,
  smoothing and the minimum automatic height are unchanged.

## 1.1.1 (2026-11-18)

- Clears the camera interruption notice when a fresh frame arrives after the app restarts tracking. Wrist input
  starts from the new tracking frame, so the phone does not carry its old angle into the next turn.
- Explains when a touch moved sideways, lasted too long, or missed the top view. A tap tolerates up to 4 mm of
  travel. The first quick second contact that stops a move also says to tap once.
- Shows when hands-free aids are off and says when a slow link ends a held move when the robot enables the cue and
  the operator has the aids on.
- Keeps a bounded diagnostic record in the app's local storage across launches, with server addresses removed.

## 1.1.0 (2026-11-17)

Hands-free aids: lock keeps the arm following with no key held, a tap on the guide sends the jaws there, and the
guide says more; one switch on the aids' page in Settings turns them all off.

What a person using the app notices:

- **Hands-free aids**, turned on and off by one master switch, on by default. The switch and the lock choices are
  on the aids' page, which the Aids button in the Settings header opens; the Settings form keeps the rows of 1.0.1,
  and Settings opens on its form every time, also after STOP was pressed on that page. With the switch off the app
  works exactly as 1.0.1 did, apart from that button and its page. A change of the switch or of the lock choice is
  refused with "Let go first." while anything is held.
- **Lock**, off by default, works in the two phone modes, practice included. Press then press: a press of vol+
  starts the follow, and its release does not stop it. Hold then slide: while vol+ is held, a thumb slid up the
  control surface, anywhere on it (scheme B's centre band included), latches the follow. The phone plays a long buzz
  then a tick and says "Locked on." (not said if the alarm or "Link lost." comes first); the screen says "Locked on"
  and "Any key or touch stops it", and hides the scheme's hints. Any key press or touch stops the follow, and so do
  STOP, lost tracking, the phone no longer held upright and the robot profile's time limit, counted from the latch
  (30 s with the SO-101 profile).
- **Tap-to-go**: on a real server, in the phone modes with the task aid on, a short, still tap on the guide's view
  from above sends the jaws to that point: straight up or down to a travel height above the table (5 cm with the
  SO-101 profile), then level; from an arm inside the work area the tap was judged against, the move commands no
  place outside it. The screen says "Going", a white cross in both views marks where the jaws are going, and
  "Arrived." says they got there, at once for a tap where they already are. A tap is refused with "Outside the work
  area." outside it; with "No arm data." without a fresh arm position that is a real point; and with "Wait." until
  an arm position from after the last hold ended has come. A refused tap is dropped, and no tap is taken while the
  camera is stopped. Any key press or touch stops the move; the phone does not steer it, so turning or lowering the
  phone does not stop it.
- **A move follows the jaws.** On a server that reports where the jaws pinch, a move follows that point, which
  turns with the arm's posture. It sets off at half the robot profile's speed, then goes at the full speed, except
  where the jaws swing about the arm by more than a quarter of the distance the arm moves, most near the robot's
  base; there it slows, never under 0.15 of the speed. So moves take longer. Where the jaws cannot follow its path
  or cannot reach the tapped place at the travel height, or the server stops reporting where they pinch, the move
  stops by itself with "Stopped here. Short of the target."; the app does not refuse such a tap beforehand. A tap on
  the part of the view from above nearest the robot's base usually cannot be reached at the travel height and ends
  that way. On a server that reports no pinch point, a move is planned as if the jaws moved with the arm.
- **Every ending is told once.** A follow or a move you end plays the end buzz and says "Stopped here."; an arrival
  plays the end buzz and says "Arrived.". A lost link, STOP or a robot that stopped itself, a success, and a start
  that was refused are each told by their own cue alone. Any other ending plays the let-go buzz and says "Stopped
  here." and why, when a reason was named ("Stopped here. Time is up."), and the screen shows the same words for a
  second. While a move to a tapped point runs, none of the work-area cue, the server's clamp buzz, "Blocked." and
  "Can't go lower." plays: its ending alone tells what happened.
- **The guide says more.**
  - Each time the place you are commanding leaves the work area: a long buzz, the side spoken ("Too far
    forward."), and a line under the guide naming the side while it stays out. The server's own buzz for the same
    crossing no longer plays as well. That place starts from the arm's newest reported position when the hold
    starts, so a quick second press no longer starts it where the first hold began.
  - When the arm cannot go lower: "Can't go lower." in place of "Blocked.", a dashed line in the view from behind at
    the lowest height reached, and "lowest" on the height read-out while the jaws are back there. The pause in
    which the app checks where the arm got to during a long hold is not taken for it. Where the robot profile's work
    area reaches below the table, as the SO-101's does, a push of the arm into the table gives "Can't go lower."
    alone: the server's own buzz for that push no longer plays as well.
  - A shadow under the jaws in both views, wider and fainter the higher they are.
  - "Forward" and "Up" arrows on the two views, and the same in their accessibility labels.
- **The tutorial's last page**, in the phone modes, has a line for the lock chosen; with the task aid on, a line for
  the tap; and where the guide draws its arrows, a sentence saying that they are true for the picture, not for your
  hand.

What a maintainer needs to know:

- `Assist` (in `TeleopCore`) is the aids' one configuration, resolved by `Assist.resolve` from the master switch,
  the lock choice and `RobotProfile.assist`. `Assist.off` has every member nil, and every place that reads the aids
  reads nil as 1.0.1. The two settings are saved under `assist` and `lockVariant`, and `-assist` and `-lockVariant`
  pin them for one launch. `RobotProfile` gains `assist` (the lock's time limit, the numbers of a move to a tapped
  point, the guide's additions) and `onTargetWindow` (nil, so "On target" keeps the grasp tolerance).
- `InputArbiter.engagement` (`Engagement`) owns every hold, held or not: a latched follow and a move to a tapped
  point start and end there, and `InputArbiter.startsThisCall` says what each start was. No new `InputCommand`,
  `TeleopAction`, session state or message: the session and the server see ordinary arm holds.
  `InputEvent.endAllHolds` is now `holdsEnded(Interruption)`, and `endAllHolds` stays as the name of
  `holdsEnded(.unnamed)`. A tap has two new refusals, `InputRefusal.outsideWorkArea` and `.noArmData`, and waits
  with `.wait` while `ArmFix.heardAfterLastStop` is false (`LiveLinkController.armHeardAfterLastStop`); `ArmFix`
  also carries the gripper link of its state (`gripper`) and whether the server reported the pinch point there
  (`pinchReported`).
- A move to a tapped point (`GoMove`) runs on the pad's path through `AppModel.startArmHold(.going)`. From a reading
  that reported the pinch point it follows the measured offset (pinch point less gripper link): the link is sent the
  planned path less a drift that each fresh reading moves half way to the offset's change since the tap, the gripper
  link asked for stays inside the box less the tap's offset, the command starts at half speed and slows where the
  offset swings more than a quarter of the link's travel (to no less than 0.15 of the speed), waits while the newest
  reading is stale, and a reading more than 2.5 arrive tolerances off the leg ahead or without the pinch point ends
  the move stopped short. The time limit grows with the slow start, each slow-down measured while a leg's command is
  still moving and each wait; a pace measured after a leg's command has reached its end is kept for the next leg and
  adds nothing. The guide's view from above reports its rectangle (`GuidePanelBounds`, `AppModel.guidePanelChanged`),
  and the input rules judge a tap against it as a `GoPanel`, through the guide's own `GuideProjection`.
- The link tells the endings it causes of a hold nobody holds as that move's own (`LiveLinkController.holdIsLoose`,
  `takeLooseEnding`), and `OperatingController.sessionChanged(told:)` names the reason for the others. With any aid
  on (`LiveLinkController.anyAidOn`), a translation hold's start point is the newest arm position either connection
  reported when its start goes on the wire. `FeedbackMonitor.resyncBegan()` keeps a resync's pause out of the lowest
  rule, and `CueScheduler` drops a waiting "Locked on." at the alarm or "Link lost.". New cues: `Haptic.latch`,
  `FeedbackEvent.drive` (`DriveCue`, `DriveEnd`), `FeedbackEvent.commandOutside` and `Limit.lowest`. `WorkAreaCue`
  and `FeedbackMonitor.reportsLowest` are the guide's two cue rules.
- Tests: a third test plan, AssistOff, runs the app's unit tests with the switch off, and CI runs it after Default.
  Frozen copies of 1.0.1's input rules and feedback monitor in the core tests (`InputArbiter101`,
  `FeedbackMonitor101`) hold today's code with the aids off to 1.0.1; `AssistPropertyTests` generates cases with
  the aids; each aid's rules have core tests of their own (`GoMoveFollowTests` and `GoingFollowTests` for the
  following); app tests cover the aids' wiring and endings, and `LocalAssistTests` and `LocalFollowTests` drive lock
  and taps through raw inputs against the local server; four UI test classes cover the aids' page, states, guide
  and taps. The server model has two options for tests: a pinch point that turns with the arm's posture
  (`ServerModelConfig.toolTurn`), and one that stops being reported during a run (`ServerModel.reportsToolPoint`).
  App tests that turn the aids' settings remove both saved keys afterwards, and UI tests pin both at launch.
- `docs/parity.md` lists what the Figma file does not draw yet: every screen and state the aids add.

## 1.0.1 (2026-11-15)

A scene reset no longer releases an emergency stop it never saw, and odd joint readings no longer crash the app.

What a person using the app notices:

- Fixed: STOP pressed while the top band counts down to a reset, even in its first moment, cancels the reset.
  Before, the countdown ran on and its reset released the stop and drove the arm back to the reset pose with no
  deliberate release.
- Fixed: a stop from somewhere else (another client's STOP, or the server's own safety stop) while a reset counts
  down or waits to go out cancels that reset. Before, the reset could clear that stop while the phone showed
  STOPPED. When that stop comes while the phone's reset is already on its way, an estop follows the reset, so the
  server ends stopped.
- A reset begun after the stop still releases it, as before. A reset held down in the moment before a report of a
  stop arrives is dropped with "Not reset."; holding the top band again resets.
- Fixed: a joint angle no joint can reach from the server (for example `1e20`) is ignored instead of crashing the
  guide.

What a maintainer needs to know:

- The rule: a reset may release only a stop that began before it was asked for. `AppModel.stopEpoch` counts each
  STOP press and each stop the server begins on either connection (`LiveLinkController.observeStop`, every state
  saying stopped after one saying not stopped, deliberately without telling repeats apart). A countdown dates from
  its own top band touch (`InputArbiter.countdownTouchID`); its reset, a waiting or retried reset in `TeleopLink`
  (`noteStopSeen`) and a reset's confirmation are all dropped once a stop began since; a reset already sent gets an
  `estop` behind it on the control socket. A step carrying STOP drops a `fireReset` from the same step.
- `docs/parity.md` says where the app's screens at 1.0.0 are drawn in the Figma file (the pages Mockup v3 and
  Mockup v3 · reference) and how those frames differ from the app; `docs/figma/mockup-v3-frames.tsv` lists the
  frames with their nodes.

## 1.0.0 (2026-11-13)

One operating screen, held rather than looked at, takes the place of every control screen, and everything the
design mock-up only pretended to do is gone.

What a person using the app notices:

- **One operating screen.** Standby, the camera view and its handles, the high-latency screen, the fallback screens
  and the stop screen are one screen. A red STOP band runs along the bottom and stops at touch-down. On a phone
  with a home indicator it ends above the strip where the indicator sits: that strip belongs to the system's swipe
  home, and a touch there, a swipe home included, does nothing. On a phone without one the band reaches the bottom
  edge. The top band holds the gear (Settings), the REC line, the link dot and the mode chip; holding it for 2
  seconds resets the scene. The middle shows one word in a colour (Ready, Moving, Turning, Closing, Wait, Slow
  link, STOPPED, Link lost and others) with a line or two under it. The phone stays awake while it shows.
- **Three control modes**, in Settings → Control → Mode, and Settings → Hand for the hand that holds the phone:
  - Screen turns (A): hold vol+ and the arm follows the phone; hold vol− to close the jaws; hold a thumb on the
    glass and turn the phone to turn or tilt the wrist; slide the thumb up and hold to open the jaws.
  - Key turns (B): hold vol+ and the arm follows the phone; hold vol− and turn the phone to turn or tilt the wrist;
    hold the half of the screen under the thumb to close the jaws, the other half to open them. The words Open and
    Close sit halfway up the screen, at the outer side of each half, away from STOP.
  - Buttons: hold Forward, Back, Left, Right, Up, Down, Open or Close; Fine and Coarse set the speed. The phone's
    movement is not used, and the volume keys change the volume.
- **The wrist follows the phone** while its input is held: one axis per hold, up to 55 degrees of turn or 20 of
  tilt, and never more than about 2 degrees ahead of the measured wrist. The Turn and Tilt handles are gone.
- **One thing at a time.** A press made while another control is held does nothing until it is let go, and the
  phone signals that it did nothing. Every hold ends, with its stop sent, when the app leaves the foreground, when
  Settings or Connect opens, and when the camera stops; a key or a thumb held across that stays dead until it is
  released.
- **Closing again while the jaws hold something is refused** ("Already gripping."), because a second close
  loosens the grip.
- **The upright prompt no longer buzzes as the phone moves.** A vol+ press with the phone held sideways or face down
  is refused with "Hold the phone upright."
- **You hear and feel what happened** without looking: a vibration pattern for each kind of event, three sounds,
  and spoken reasons, limits, stops and recorder news in English or Traditional Chinese. The tutorial teaches them.
- **On target is felt.** When the open jaws come onto the target the server reports (where the guide says "On
  target"), the phone plays one tick and then a short soft swell, once per approach; no sound, no speech. It plays
  in Buttons too, where no guide is drawn. It stays silent while the jaw position is approximate, while the robot is
  stopped, with the task aid off, when no target is reported, and in practice.
- **The recorder shows.** The REC line says whether the server records and whether it is armed, capturing,
  waiting or off, with the take's length and the saved and discarded counts. A saved take shows "Saved N" for
  2 seconds and is spoken. Settings → Recording repeats the counts.
- **Leaving a stop.** Holding the top band for 2 seconds resets the scene and, once the server confirms it,
  releases the stop. **Release, keep scene** (hold 1 second) is offered only in practice and when the server
  reports no recorder or does not say. Every STOP is sent to the server, also when the robot is already stopped.
  A STOP pressed with no link goes out after the next connection; until then the screen shows the link's state,
  not STOPPED. Settings shows a red STOPPED band while the robot is stopped.
- **The guide**, drawn in the two phone modes, shows the work area from above and from behind: where the jaws
  pinch, where the arm is being sent, the height above the table, how far the jaws are open, the wrist's turn and
  tilt, and, when the server reports a task, the target, the goal, "On target" and "Holding". It works for any arm
  and replaces the guide drawn for the cube task. It is on by default (Settings → Task aid). Buttons shows the pad
  in its place.
- **Where the jaws close.** When the server reports its grasp point (`tool_pos`), the guide's jaw marker is that
  point. Otherwise the app estimates it from the arm's position and the wrist angles; where the estimate may be
  off by more than half the on-target window, the marker is a hollow ring with no centre dot, an orange line says
  "Jaw position is approximate", and the guide never says "On target".
- **Practice without a robot** takes the place of the Real server switch: Connect → "Practice without a robot", or
  Settings → Practice. Purple stripes and PRACTICE 練習 mark it, nothing is sent or recorded, and every launch is
  on the real server. It cannot start or end while the robot is stopped.
- **Connect** opens from a tap on "Not connected", and says "Connection lost. The arm stopped." after a lost link.
  The address field starts empty.
- **Settings** has Mode, Hand, Arm speed (in place of Sensitivity), Smoothing (Off, Low, High), Task aid,
  Recording, Server, Practice, Replay tutorial, Language and About; five taps on the version show the developer
  log.
- **First launch** asks for the camera only, then shows three tutorial pages for the control mode; once the
  operating screen has been reached, launches open on it and connect to the saved server. Settings → Replay
  tutorial shows the pages again; it is hidden while the robot is stopped, because the tutorial pages do not show
  the stop.
- **The tutorial's last page** says what the on-target cue means, in every mode. Only in the two phone modes does
  it also say to keep holding and keep still until the arm stops: in Buttons a held arrow keeps moving the arm.
- Fixed: on a busy phone a press could end at once with "Too fast." although the hand moved slowly, when two
  readings of the phone's position came a millisecond apart. The speed is now measured over at least 16 ms.
- Fixed: when the phone stalled for more than a second, the app said "Link lost." and closed the connection,
  although the server had kept sending. Silence is now counted only while the app is running.
- Fixed: a short stall of an ordinary wireless network ended the session. The link now counts as lost only after
  3 seconds in which the server answers nothing, so a stall of up to about 2.5 s no longer ends the session. One
  longer than 0.75 s costs the hold in progress (the server's own watchdog ends it, and the phone says "Link
  hiccup."), and the next press works.
- Fixed: a STOP pressed while the network stalled was never sent again when the stall then lost the link, and the
  phone showed STOPPED although the robot was not stopped. Until the server confirms a STOP, a lost link now says
  "No link. Not stopped." after "Link lost.", and the STOP goes out first after connecting again; the same when
  the link goes before a reset asked for from the stop is answered. A latched stop is sent again on every new
  connection, so a server that restarted is stopped too.
- **Link lost** on the operating screen now says "Connect again in Settings": the app does not reconnect by itself.
- Gone, because they only pretended: the mode choice and cloud mode, base mode, the Record, Save and Discard
  screens, the "Recent" servers, the errors screen, the connection details sheet with its fixed heartbeat line, the
  faked latency and its debug sheet, the Motion permission, the Deadband slider, the Developer switch and
  "Send hello".
- Every screen keeps its own colours on a phone in dark mode.

What a maintainer needs to know:

- The input rules are in `TeleopCore`: `InputArbiter` (schemes A and B), `ButtonArbiter`, `SurfaceLayout`,
  `RotationMapper` and `InputConstants`. `OperatingController` is the one place where keys, touches, the phone's
  attitude and the pad become commands. `OperatingRules` works out the screen's state and the arm reading, and
  `GuidePicture` the guide, as pure functions. The width at which a touch counts as a palm
  (`InputConstants.palmRadiusPt`, 91 pt) was measured on a phone; `STATUS.md` has the numbers.
- Feedback: `FeedbackMonitor`, `CueTable` and `CueScheduler` decide every cue; `RecorderNarrator` speaks for the
  recorder; `StopExits` chooses the ways out of a stop; `WristLeadBound` bounds wrist commands. The players for
  haptics, sounds and speech decide nothing.
- A second, listening connection receives `state` during holds. The app names itself
  `teleop-ios/<version> (<build>)` in `hello`. The link counts as lost after 3 s with nothing on the control
  connection, or on either connection while the listening one is up (it was 2 s and 1.2 s).
- Session: `wristStart`, `wristEnd`, `sceneResetDone` and `switchLink` are new. The jaw turn (`turnStart`,
  `turnEnd`) is gone, and so are the routes of the removed screens, with their actions: the mode choice and cloud
  mode (`p1_mode_select`, `p2_cloud_pass`, `p3_cloud_fail`), recording and base mode (`s3a_recording`,
  `s3b_record_end`, `s3m_base`), the fallback screens (`s5_fallback`, `s5a_fallback_recording`) and the errors
  screen (`s7_errors`). `TeleopAction.replayTutorial` is sent from Settings, never while the stop is latched.
  `FakeTeleopState.resetClearsStop` records a reset asked for in the stop state. Practice starts and ends only
  through `AppModel.startPractice` and `leavePractice`.
- Tests: `TeleopServerModel`, checked against 18 recordings of the real server, and `LocalTeleopServer`, which serves
  it on a local socket. `ScriptedOperator` presses raw inputs only, and `LocalPickAndPlaceTests` runs a whole
  pick-and-place in each control mode in every default run; a run passes only on the server's own report of the
  object in the goal or of a success, and a link that goes down fails it. `LinkStallTests` stalls the network path
  under the app against the local server. The scheme has a Default and a Live test plan; the Live plan holds
  `OperatorLiveTests` and `ServerMotionTests`.
- UI tests launch silent (`-quietCues YES`) and draw every operating state from `OperatingFixtures`, in both
  languages and at two screen heights (`-screenFrame`).
- `scripts/check-strings.py` checks all four string catalogs in both languages, their format specifiers and the
  Chinese punctuation; `scripts/check-dead-buttons.py` fails on a button with an empty action.
- `RobotProfile` holds the object and goal sizes, the workspace box, the table height, the wrist signs and whether
  a second close loosens the grip; `ServerModelProfileTests` holds the server model to the same numbers.
- The session safety checker covers the new routes and state. Its promise that every screen shows a latched stop
  (U1) names the one exception: a STOP that reached no server.
- `AppModel.pressedStop` holds a pressed STOP as sent (its `estop` went out after the control connection's
  `welcome`, or on the listening connection while it was up), confirmed or owed; only a `state` the server numbered
  at or after the `estop`'s `seq` confirms it (`TeleopLink.estopConfirmed`). "No link. Not stopped." is queued, not
  dropped, while another phrase plays. The safety checker's drift script now watches every path a coverage line
  names.
- The guide's pinch point comes from `RobotProfile.pinchPoint`: the server's `tool_pos` when a state carries it,
  else the gripper link origin plus `toolOffset`, approximate where `estimateBound` allows more than 3 mm of error.
  The server model reports `tool_pos` unless `ServerModelConfig.reportsToolPoint` is off, and the pick-and-place
  runs against both. `OnTargetCue` decides the on-target haptic.
- An upload to App Store Connect has what the repository can give it: a privacy manifest
  (`App/PrivacyInfo.xcprivacy`: user defaults for the app's own settings, the system uptime for timing events, no
  tracking, no collected data) and `ITSAppUsesNonExemptEncryption` set to false. `docs/RELEASING.md` lists the
  steps only the Apple account holder can take.
- The maintenance tools are in `tools/`: the session safety checker in `tools/session-safety` and the app check
  scripts in `tools/app-checks`, each with a README.
- `SurfaceLayout.bottomSafeArea` is a zone of its own: the STOP band is `bottomBandPt` high and ends where the
  bottom safe area begins, and the input rules ignore a touch that begins under it. `StopBand` on the other screens
  ends there too, and its red no longer runs into the safe area.
- CI builds with Xcode 16.4 again: it could not type-check two long expressions in time. The developer log's line
  for a link that never got ready says "no welcome or first state from server".
- `.swift-format` holds the layout the Swift code is written in, and all of it is laid out so.
  `scripts/check-format.sh` checks it strictly; it is a release step, and CI runs it only as a report.
- `docs/ARCHITECTURE.md`, `docs/PROTOCOL.md`, `docs/TESTING.md` and `docs/RELEASING.md` describe the app as it is.

## 0.10.0 (2026-11-11)

The wrist can tilt, and the guide shows how high the jaws are.

- Two new hold-to-tilt handles sit under the two Turn handles: Tilt down points the jaws more toward the table,
  Tilt up lifts them away from it. They work like Turn: one press tilts by up to 10 degrees from where the wrist
  was when the press began, and it stays there on release. Press again to tilt further.
- The guide now has two views, one under the other, lined up left to right and at the same scale. "From above" is
  the map you had, with a small grey square for the robot base so you can tell which side the arm is on. "From
  behind" shows the table as a line, the cube sitting on it, the goal on the table, the ring at the height of the jaw
  tips with a pair of jaws above it, and one number: how far the jaw tips are above or below the cube's centre, for
  example "2.1 cm above", "0.6 cm below" or "level". While you carry the cube it measures to the goal's height. The
  old height bar is gone.
- After you tilt the wrist the map no longer shows where the jaw tips are, because it was measured at the start
  tilt. The guide stops saying "On the cube" and says so instead. Press Reset to use it again.
- On a scene that starts with the jaws already side by side (a start wrist roll of 90 degrees), the caption
  "Jaws sideways first" no longer shows and nothing has to be turned before a grasp. The app shows that caption
  only for a setup whose scene starts the jaws front to back.
- Known limit: the app expects the arm's targets to stay as commanded when a hold ends. Then, through the app's
  own code, no cube was dropped and the task succeeded 10 times in 10 (seven plain runs and three after a dozen
  extra holds). Without it, when the measured arm and gripper angles are copied into their targets at that moment,
  the arm sinks about half a centimetre and bounces, and a cube held at the jaw tips is shaken out: the cube was
  dropped in 3 of 6 runs and the task succeeded 1 time in 4.
- Why: in a hand test the jaws were closed 1 to 2 cm from the grasp point and not side by side, because
  nothing on the screen showed how high they were, the turn had to be remembered after every Reset, and the
  wrist tilt could not be moved at all. The cube, wedged between the jaws and the table, trembled by 4 to 7 mm.

## 0.9.1 (2026-11-11)

Two fixes to the held controls.

- Fixed: pressing Turn twice in a row, or going from the Open handle to vol−, or from the gripper to the arm
  hold, no longer needs a pause. The server takes a moment to finish the control you just let go of and refuses
  a new one until then, so the second press could be refused and nothing moved. The app now holds the new
  press back until the server says the old one is done (at most 0.8 s), then starts it.
- Fixed: letting go of one control no longer stops another. With one finger on Turn and a second finger taking
  over on the other Turn handle, lifting the first finger used to stop the turn the second was still holding.
  The same went for the Open handle and vol−. A release now only ends the hold that its own control started.

## 0.9.0 (2026-11-11)

The jaws can turn now, so the cube can be held.

- Two new hold-to-turn handles sit under Open on the left edge of the camera view: counterclockwise and
  clockwise. The jaws turn while a handle is held and stay where they are on release. The server reports no
  wrist angle, so there is no readout: watch the video. One press turns the jaws by up to 45 degrees from
  where they were when the press began, so hold until they stop, and press twice for sideways jaws.
- Why: with the jaws as they start (open front to back) a scripted, position-exact grasp lifted the cube 1
  time in 19 and never placed it. With the jaws turned 90 degrees (side by side) it lifted the cube 8 times
  in 10, and the server counted the task done 6 times in 10. `scripts/sim_pick_place.py` repeats the
  measurement.
- The map's grasp point is now the sideways-jaw one, measured on the simulator: 0.7 cm left, 3.6 cm
  ahead and 8.8 cm below the point the server reports. From the start pose the cube is 2.3 cm right, 2.3 cm
  ahead and 2 cm down. A caption under the map says "Jaws sideways first: hold Turn until it stops, twice" while the cube is
  the target.
- The whole task now passes end to end through the app's own code against the simulator
  (`ServerMotionTests.testPickAndPlaceByScript`, 135 s): open, two presses of Turn, two holds to the grasp
  point, close, lift, carry, lower, open.
- Known limit: the app expects the wrist target to stay as commanded when a hold starts and stops. Then the
  wrist stays within 0.2 degrees over 12 holds, and `ServerMotionTests.testPickAndPlaceAfterManyHolds` passes.
  Without it, when the measured, sagged wrist angle is copied into the wrist target at every hold start and stop,
  every hold lets the wrist droop a little more, about 0.2 to 0.5 degrees a hold (3 to 6 degrees over the 9 to
  35 holds of a hand-driven attempt), and the jaw tips sit up to a centimetre behind where the map shows them.
  Then reach the cube in few holds, and Reset if it took many.
- Only one of the arm hold, the gripper hold and the jaw turn runs at a time, as on the server: starting one
  ends the other, and a turn is refused while the arm is held.
- The turn handles are not on the fallback screens (no volume keys) yet.
- Fixed: the on-screen gripper button is one accessibility element, so it can be pressed in the iOS 18
  simulator (it exposed its icon as a second one).
- Fixed: the UI tests' helper that answers the system permission prompt works on iOS 18.

## 0.8.0 (2026-11-11)

The map pointed at the wrong place. Now the ring is where the jaws close.

- Two things were wrong in how the app read the server's state, and together they put the cube about 8 cm
  from where the map drew it. The point the server reports for the arm is the gripper link origin, while the
  jaws pinch 6.6 cm ahead of it and 8.65 cm below. And the arm is reported in the robot base frame while the
  cube and goal are in the world frame, with the base 5 cm above the world origin.
- `RobotProfile` carries those two facts per robot setup (tool offset, base position). The SO-101 simulator
  profile was measured by grasping the cube in Isaac Sim; the robot's USD model predicts 5.8 cm and 8.9 cm.
- From the start pose the cube is nearly under the jaws: 1.6 cm right, 0.7 cm back, 2.1 cm down. Earlier
  versions sent the operator 6 cm forward, onto the cube.
- The ring turns green and the caption says "On the cube. Hold vol− to grasp." when the pinch point is within
  6 mm of the cube across the table and 8 mm in height.
- Known limit: in this simulator a grasp at the start wrist angle is fragile. Of about fifteen scripted
  attempts around the measured pose one lifted the cube; the others pushed it or squeezed it out. The app has
  no wrist control yet (the server's `wrist` control mode), which is the likely way to a square grasp.

## 0.7.0 (2026-11-10)

A picture instead of numbers.

- The centre of the camera view is a top-down map of the task: a white ring for the gripper, a red square
  for the cube, a dashed green square for the goal. Up on the map is the operator's forward. A bar beside
  it shows height: the ring comes down toward the red mark. The map zooms to keep all three in view, and a
  held cube travels with the ring.
- The numeric offsets of 0.5.0 are gone from the screen. Nobody read them while moving the phone.
- `-demoGuidance YES` shows the map without a server, for screenshots and UI tests.

## 0.6.0 (2026-11-10)

Directions were skewed by 45 degrees; now they are straight.

- ARKit's camera axes are fixed to the sensor, which sits landscape. The app had read them as if they were
  the edges of a portrait phone, so with the phone upright "forward" pointed 45 degrees to the right of
  where the operator faced. Right, forward and up now come from the phone's real edges (`PhoneAxes`).
- The same mistake had the upright prompt backwards in 0.5.1: it showed for an upright phone and cleared
  for a flat one. It now shows only when the phone is sideways, facing the floor or upside down.
- The prompt is felt as well as seen: two short buzzes when the phone goes wrong, one when it is right
  again, with a 10 degree margin so it does not chatter at the limit. Silent while E-stop is latched.

## 0.5.1 (2026-11-10)

- "Hold the phone upright" was nearly impossible to clear: it fired past 35 degrees of any tilt, and a phone
  held to be read leans back 40 to 60 degrees. It now fires only for what breaks the direction mapping:
  sideways by more than 40 degrees, the screen turned toward the floor by more than 30, or upside down.
  Leaning back is fine all the way to flat.

## 0.5.0 (2026-11-10)

Guidance for the pick-and-place task, and no more safety stops from a fast hand.

- The centre of the camera view says where the cube is from the gripper, in cm right or left, forward or
  back, up or down. Once the gripper is closed on the cube it says where the goal is. It updates during a
  hold from where the arm is being sent.
- "Hold the phone upright" replaces everything in the centre when the phone is tilted more than 35 degrees.
- One server hold never asks for more than 8 cm. When the hand wants more, the app ends the server hold,
  reads the arm's real position, and starts the next one from there, about every 1.5 s. This replaces the
  arm-speed estimate of 0.4.0, which still tripped the server when the arm was stuck.
- "The arm is at the edge of its range this way" appears when the arm did not move during one of those
  stretches. The simulator limits the arm to 8 cm either way from where it started on each axis.
- Shorter hints ("Hold vol−: close. Left edge: open"), and the Open handle sits 20 pt lower so the latency
  banner does not cover it.
- `ServerMotionTests` drives the real app code with scripted phone motion against the server:
  `TEST_RUNNER_TELEOP_MOTION=1 xcodebuild test ... -only-testing:TeleopTests/ServerMotionTests`.

## 0.4.0 (2026-11-10)

Why E-stop happens, and fewer of them.

- S4 says what latched E-stop: STOP pressed, the arm fell more than 10 cm behind the phone, the robot was
  already stopped when the app connected, or the server's own reason code.
- The command never leads the estimated arm position by more than 8 cm, under the server's 10 cm trip
  (`pose_tracking_safety_stop`). Past that the command waits for the arm and the screen says
  "Arm is catching up. Slow down."
- The arm speed behind that estimate starts at 1.5 cm/s and is corrected after each hold from where the
  server says the arm ended, by 30% at most per hold.
- Settings shows the version.

## 0.3.0 (2026-11-10)

First version driven by hand against Isaac Sim (SO-ARM101).

- Gripper moves only while held. vol− closes; a left-edge Open handle opens (P4, P6, S3a, S3m). S5 and S5a
  have Hold: close and Hold: open buttons. The one-shot toggle blocked the simulated arm for about 30 s.
- Phone offset is sent as right, forward and up as the operator sees them at the start of the hold, upright
  or flat. Raw ARKit axes had sent the arm backward when the phone went up.
- Sensitivity and smoothing now take effect: they are applied in the app, since the server ignores them in
  translation mode. Deadband still has no effect on translation.
- During a live hold the centre of the camera view shows the commanded offset in cm.

## 0.2.0 (2026-11-10)

Real server link.

- Settings > Real server swaps the built-in demo for a WebSocket to the teleop server (hold protocol,
  envelope v1). Off by default.
- Hold streams the ARKit offset at 30 Hz; STOP, release and Reset map to `estop`, `estop_reset` and
  `reset_scene`. A lost link opens S7, or keeps S4 if latched.
- Round trip is measured twice a second; two slow samples in a row block commands.
- S3m shows the "Gripper aim" label like P4.

## 0.1.0 (2026-11-10 and before)

Built-in demo only, no networking.

- All 20 screens of Mockup v2 iOS, in English and Traditional Chinese with an in-app language switch.
- Volume keys: vol+ hold moves the arm, vol− toggles the gripper. Haptics for gripper, blocked commands and
  E-stop.
- Camera and motion permission prompts from S2. ARKit world tracking on control screens.
- Reset scene, switch mode back to mode select, developer mode with an action log.
