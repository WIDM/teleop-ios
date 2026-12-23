# Figma parity

The app's screens at version 1.0.0 are drawn in the Figma file (key `inLwADDDptRo8qIw34DRqP`) on two pages.
"Mockup v3" (page `312:2`) holds every screen as an iPhone frame and an Android frame, the operating screen also
as a Traditional Chinese frame, with the app's own pictures beside them. "Mockup v3 · reference" (page `312:3`)
holds the rules a frame cannot show: the states, the words, the cues, the timings and the strings.
[`figma/mockup-v3-frames.tsv`](figma/mockup-v3-frames.tsv) lists every frame with its node. Open a node by
replacing the colon in its id with a hyphen:
`https://www.figma.com/design/inLwADDDptRo8qIw34DRqP/?node-id=314-2`.

The pages were drawn from the app's code at 1.0.0, and each of the 125 drawn frames was compared with the rule
and with the app's picture of that screen: the zone edges (top band, control surface, gap, STOP band and the
strip under it), the fill colours, and the two views of the guide. What differs, and why:

- The frames use Noto Sans TC and the app uses the system font. Word widths differ a little, some lines break one
  word earlier, and a Chinese read-out box is wider than in the app.
- The caption over each guide view is 18 pt high in the frames against about 16.5 pt in the app, so the view from
  behind sits up to 2 pt lower and is up to 2.7 pt less high than in the app.
- The status bar and the home indicator are not drawn, and the gear is drawn as an outline.
- The Android frames use 36 pt and 24 pt as stand-ins for the system's top and bottom insets.
- Frame S6 draws the checkmark of the chosen row in another blue (#0088FF) than the app's primary blue (#2563EB).

## Not drawn yet: what version 1.1.0 adds

Version 1.1.0 adds the hands-free aids (`docs/ARCHITECTURE.md`, "The hands-free aids"). Of what they put on the
screen, only the aids' page is drawn in the Figma file (below): the other frames show the operating screen and the
tutorial as they are with the master switch off, and Settings without the Aids button in its header. The Settings
form itself is unchanged. Until frames are drawn, these screens and states differ from the file:

- Settings: the Aids button in the header, beside Done.
- The operating screen's two new states, "Locked on" and "Going", each with "Any key or touch stops it" and no
  scheme hint.
- The amber "Stopped here" with the reason, when one was named, on the line under it, shown for a second after a
  follow or a move ended for a reason the operator did not give, other than an arrival or an ending told by its own
  cue alone (STOP, a lost link, a robot that stopped itself, a success, a refused start), and the two new refusals
  of a tap ("Outside the work area", "No arm data").
- The guide's additions: the Forward and Up arrows on the two views, the shadow under the jaws, the dashed lowest
  line from behind with "lowest" on the height read-out, the line that names the side the commanded place is
  outside the work area on, and the white cross where a move to a tapped point is headed.
- The tutorial's last page: the line for the lock chosen, the line for the tap, and the sentence about the guide's
  arrows.
- The reference page: its states, words, cues and strings are those of 1.0.0, without the latch's pattern, the
  spoken endings and the new strings.

## Share log

Share log is part of the Settings form (`docs/ARCHITECTURE.md`, "Share log"). Frames S6a, S6b and S6c draw it, as an
iPhone frame and an Android frame each:

- The About section holds a second row under the version, Share log, and a footer under it saying what the log holds.
- While the arm is connected the row is grey and the footer starts with a line saying to disconnect or tap Start
  practice first (S6b); in practice and while stopped the row can be pressed and there is no such line (S6a, S6c).
- The form scrolls to the footer on every screen height; its last screenful holds the footer, not the Recording section.

The frames still show version 1.0.0 (build 13) and no Aids button in the header, as the other Settings frames do. The
Android frames keep their 380-point cards, so the footer wraps one word differently from the iPhone frames.

## The aids' page

Frame S6d, "Settings · aids", as an iPhone frame and an Android frame, draws the page the Aids button opens, in the
form's place under the same header (the way back to Settings, Aids, Done) and above the same STOP band: the master
switch, on, with what Off turns off under it; the section Lock with one row per choice, "Press, then press to stop"
chosen, and where lock works under it; and last the row Voice (語音), with Off and the arrow that opens the Voice
page. A note beside it says what the Voice row shows when a voice switch is on, that the Lock section is there only
for an arm that allows lock, and that its choices are disabled while the master switch is off. Its checkmark is the
app's primary blue.

## The Voice page

Voice fine control has a page of its own (`docs/ARCHITECTURE.md`, "One listen for two users, and the two voice
switches"). Frames S7, S7a and S7b draw it, as an iPhone frame and an Android frame each, in the aids' page's place
under the same header (the way back to Aids, Voice, Done) and above the same STOP band:

- S7, "Voice fine control" (語音微調) on and ready: its line under it, in the wording for 「連續聆聽」 on (one tap and
  it keeps listening until the next tap), with the line about the phone call; the setting 「連續聆聽」 ("Keep
  listening"), on, with what it does under it; and the start of the section 「可以說的話」 ("What you can say");
- S7b, the same page scrolled to the end of 「可以說的話」: one row per meaning of the phrase table (the six
  directions with 「一點」 and this arm's distance, the first direction with one, two and three centimetres, 「再一點」
  with its distance, and the jaws), each with the other words that mean the same;
- S7a, the switch off: "Voice fine control" alone, with its line under it.

Not drawn yet:

- the ready line's other wording, with 「連續聆聽」 off: each tap listens once;
- the Voice page once a voice check has finished (the check is turned on only by launch argument): the check's
  summary and round 2's phrasings that were not understood.

## Voice fine control's microphone

With "Voice fine control" on, the operating screen of a phone mode draws a microphone in the bottom row's left slot,
left of Fine controls (`docs/ARCHITECTURE.md`, "Voice fine control on the operating screen"). It is one capsule, an
icon at its left and two lines (15 pt semibold over 12 pt medium), with no card above the row. Frames O19 to O19d
draw the operating screen in Screen turns with the state "Available" (可操作), as an iPhone, an Android and a
Traditional Chinese frame each:

- O19, ready: `mic.fill` on the card colour, 「按一下說話」 over 「例如「前進一點」」;
- O19a, listening: `waveform` on amber, 「請說」 over the example;
- O19b, a command accepted: the sentence said back, 「前進 1 公分。」, over 「聽到「往前一公分」」;
- O19c, a session paused: 「暫停聆聽」 alone, drawn as ready (`mic.fill` on the card colour), while the app speaks,
  the arm moves, a hand is on the controls or the last stop is not yet answered;
- O19d, a session listening after a miss: drawn as listening (`waveform` on amber), 「沒聽懂「網上一點」」 over the
  example.

The second line's example, 「例如「<example>」」, stands under ready, listening, nothing heard and not understood. It is
one of 「前進一點」, 「往左兩公分」, 「再一點」, 「夾緊」 and 「張開」 in turn, the next after 4 s or at a listen's start; a
frame draws one of them. In the English interface the app shrinks a first line that does not fit, so the frames draw
"Not understood 「網上一點」" at about 12 pt.

A table beside them (node `413:248`) draws the capsule alone with every result, in the English interface and in
Chinese: ready, listening, paused, listening after a miss and accepted as above; a command refused, its reason, such
as 「離目標太遠」, over what was heard; not understood, 「沒聽懂「<heard>」」 over the example (a heard text longer than 8
characters is cut and ends in 「…」); nothing heard, 「沒聽到」 over the example; broke off, 「再說一次」; could not start,
「語音不能用」, over 「請開啟 Siri 與聽寫」 when Siri and Dictation are off; something held, 「先放開」; the gate,
「現在不行」; a move that stopped short, 「沒走完」 over what was heard. Two notes beside the table say in a few lines
what 1.8.0 (node `413:454`) and 1.9.0 (node `421:871`) add.

What no frame shows: in a session the GO tick is also felt when the app listens again after a pause.

## The iPhone Duo's outer screen

On an iPhone Duo the system keeps the top right corner of the screen for its pill, and the operating screen keeps
clear of it (`docs/ARCHITECTURE.md`, "The operating screen", the system corner). Frames D1 to D4 draw the outer
screen, 466 by 678 pt with the corner 84 pt wide and 174 pt high, as an iPhone frame and a Traditional Chinese
frame each: D1 Screen turns, "Available" (可操作); D2 Key turns while turning; D3 Buttons, ready; D4 stopped, with
reset only.

- The corner is drawn as a dashed box with the pill in it. The system draws the pill; the app draws nothing there.
- The link dot and the mode chip end left of the corner, and the state words keep 92 pt from both sides where they
  are level with it.
- In Buttons, Up starts 8 pt under the corner and shares the rest of its column with Down.
- STOP runs to both edges of the screen.
- The gear is drawn 12 pt in from the left edge, past the strip where a touch is dropped, with "Hold to reset" beside
  it, in the frames as in the app.
- The line about recording, centred in the room right of the gear, is about 5 pt further left in the frames than in the
  app.

The positions were measured on the app's pictures of these four states on the iPhone Duo simulator (iOS 27.1). A note
beside the frames (node `435:920`) gives the frame's size, the corner's size and the rules above, and says that a
touch that begins in the corner does nothing and that folding or unfolding ends every move.

Not drawn: Android frames (the note asks the Android build to read from its own system which part of the screen is
kept, instead of copying the pill) and the app's pictures beside the frames.

## The iPhone Duo's inner screen

Frames E1 to E5 draw the inner screen, 951 by 669 pt with the corner 84 pt wide and 124 pt high, as an iPhone frame
and a Traditional Chinese frame each: E1 Screen turns, "Available" (可操作); E2 Key turns while turning, for the left
hand; E3 Buttons, ready; E4 Fine controls open on Move; E5 stopped, with the release offered.

- The screen is two halves with the fold between them. One half holds what a finger presses, on the side of the hand
  set in Settings; the other is for looking.
- While the phone moves the arm, each half has one view: from above on the left, from behind on the right, for either
  hand.
- In Buttons and with Fine controls open, both views are on the half for looking, and a touch there does nothing,
  except that it ends a spoken move and spoken commands are refused while it rests.
- While stopped, not connected or with the link lost, both views are on the half for looking, and the words and the
  button are on the other.
- The top band and STOP run across both halves.
- The gear is drawn 39 pt in from the left edge, clear of the glass's rounded corner, with "Hold to reset" beside it,
  in the frames as in the app.
- The line about recording, centred in the room right of the gear, is about 18 pt further left in the frames than in
  the app.

The positions were measured on the app's pictures on the iPhone Duo simulator (iOS 27.1). A note beside the frames
(node `439:1484`) gives these rules and what the Android build should ask its own system.

Not drawn: Android frames, the Wrist page, and the voice row on this screen.

`docs/figma-map.md` maps the file's older Mockup v2 frames, which show the screens the app had before 1.0.0.


## Additional operating words in 1.1.1

- With hands-free aids off, the phone modes show “Hands-free aids off: taps do nothing” under the operating state
  when the robot offers aids and the screen is not stopped. In Traditional Chinese it is 「免持輔助已關閉：點圖不會動」.
- A missed tap may show “Keep still”, “Tap and let go”, or “Tap the top view”. In Traditional Chinese the words
  are 「手指別動」、「點一下就放開」 and 「請點上面的圖」. These are refusals and use the existing refusal colour.
- The first quick second contact that stops a tapped move says “Stopped here. Tap once.” The tutorial's tap
  instruction also asks the operator to tap once and wait for the move to stop.

## The phone's position not known, in 1.12.1

While the phone's position is not known, the phone modes say why and what to do in the place of "Available" (可操作), in
the amber of a refusal, until it is known again. Frames O20 to O20b draw the three reasons, and O20c and O20d the
stopped camera that does not start again by itself, as an iPhone, an Android and a Traditional Chinese frame each:

- O20, the back camera sees too little; O20a, the phone moves too fast; O20b, tracking starts or finds its place again:
  the word and the line under it from the table below, on amber, above the guide;
- O20c, "Camera stopped" once the restarts are used up, with "Open and close Settings to retry";
- O20d, "Camera stopped" when the app may not use the camera, with "Allow the camera in iOS Settings".

| Why | Word | Line under it |
|---|---|---|
| The back camera sees too little | Back camera can't see 「後鏡頭看不到東西」 | Uncover it or aim at objects 「別擋住鏡頭，對著有東西的地方」 |
| The phone moves too fast | Moving too fast 「手機動太快」 | Hold it still for a moment 「先拿穩一下」 |
| Tracking starts or finds its place again | Finding the phone 「正在找手機位置」 | Move the phone slowly 「請稍等，慢慢移動手機」 |

- A loss shows after half a second, a start after two seconds. Both show at once when the camera was stopped just before,
  or when a press was refused because the phone could not be tracked.
- Every other state comes before it, the ones that show for a second included. The words of an off-target grasp hint
  take the line under it for their 4 s.
- Buttons and the fine controls need no phone position and never show it.
- When the camera stopped and does not start again by itself, "Camera stopped" (相機停了) keeps its word, and the line
  under it says "Open and close Settings to retry" (開設定再關，會再試一次), or "Allow the camera in iOS Settings" (到 iOS 設定允許使用相機)
  when the app may not use the camera.
- An Android build says the same words for as long, for its own tracking's reasons.

What differs between these frames and the app: they have no Fine controls button, the line with the scheme's hint sits
lower, and O20b draws the target object, which the app's picture of that state does not show. The English word of O20b
is drawn a little smaller than the others, to fit. The Android frame of O20d has the app's words, "iOS Settings"
included. The reference page's note on states and colours (node `323:507`) does not list the three reasons under amber.
