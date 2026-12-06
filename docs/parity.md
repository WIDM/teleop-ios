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

## Not drawn yet: what version 1.1.0 adds

Version 1.1.0 adds the hands-free aids (`docs/ARCHITECTURE.md`, "The hands-free aids"). None of what they put on
the screen is drawn in the Figma file yet: the frames show the operating screen and the tutorial as they are with
the master switch off, and Settings without the Aids button in its header. The Settings form itself is unchanged.
Until frames are drawn, these screens and states differ from the file:

- Settings: the Aids button in the header, beside Done, and the aids' page it opens in the form's place, under the
  same header and above the same STOP band: the master switch with what Off turns off under it, a section headed
  Lock with one row per choice and where lock works under it, and the way back to the form in the title's place. No
  frame has them.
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

## The Voice page

The two voice switches have a page of their own (`docs/ARCHITECTURE.md`, "One listen for two users, and the two voice
switches"). Frames S7 and S7a draw it, as an iPhone frame and an Android frame each, in the aids' page's place under
the same header (the way back to Aids, Voice, Done) and above the same STOP band: "Voice fine control"
(語音微調) with its line under it and "Voice fine control (test)" with its line under it. S7 has voice fine control
on and ready, with the line about the phone call; S7a has both switches off. Not drawn yet:

- the aids' page: its last row, Voice (語音), which says which of the two voice switches is on, or Off, and opens the
  Voice page;
- the Voice page once a check has finished: the check's summary and round 2's phrasings that were not understood.

What the frames show differs from the app since continuous listening (`docs/ARCHITECTURE.md`, "Continuous
listening"):

- "Voice fine control (test)" and its line are no longer on the page; the check is turned on only by launch argument,
  and the aids' page's Voice row names it only then.
- With voice fine control on, the page goes on under its line: the setting 「連續聆聽」 ("Keep listening", on by
  default) with what it does under it, then the section 「可以說的話」 ("What you can say"), one row per meaning of the
  phrase table (the six directions with 「一點」 and this arm's distance, the first direction with one, two and three
  centimetres, 「再一點」 with its distance, and the jaws), each with the other words that mean the same. The page
  scrolls on a 667 pt screen.
- The ready line has two wordings: with 「連續聆聽」 on, one tap and it keeps listening until the next tap; off, each
  tap listens once (the wording S7 draws).

## Voice fine control's microphone

With "Voice fine control" on, the operating screen of a phone mode draws a microphone in the bottom row's left slot,
left of Fine controls (`docs/ARCHITECTURE.md`, "Voice fine control on the operating screen"). It is one capsule, an
icon at its left and two lines (15 pt semibold over 12 pt medium), with no card above the row. Frames O19, O19a and
O19b draw the operating screen in Screen turns with the state "Available" (可操作), as an iPhone, an Android and a
Traditional Chinese frame each:

- O19, ready: `mic.fill` on the card colour, 「按一下說話」 over 「例如「前進一點」」;
- O19a, listening: `waveform` on amber, 「請說」 alone;
- O19b, a command accepted: the sentence said back, 「前進 1 公分。」, over 「聽到「往前一公分」」.

A table beside them (node `413:248`) draws the capsule alone with every result, in the English interface and in
Chinese: ready, listening and accepted as above; a command refused, its reason, such as 「離目標太遠」, over what was
heard; not understood, 「沒聽懂」 over what was heard; nothing heard, 「沒聽到」 over the example; broke off, 「再說一次」;
could not start, 「語音不能用」, over 「請開啟 Siri 與聽寫」 when Siri and Dictation are off; something held, 「先放開」;
the gate, 「現在不行」; a move that stopped short, 「沒走完」 over what was heard.

Not drawn yet, since continuous listening:

- the second line names an example in more states, and the example changes: 「例如「<example>」」 under ready,
  nothing heard, listening and not understood, one of 「前進一點」, 「往左兩公分」, 「再一點」, 「夾緊」 and 「張開」 in
  turn, the next after 4 s or at a listen's start (O19a's listening line 2 is no longer empty);
- not understood is 「沒聽懂「<heard>」」 over the example (a heard text longer than 8 characters is cut and ends in
  「…」), no longer 「沒聽懂」 over what was heard;
- two states of a session: paused, 「暫停聆聽」 alone, drawn as ready (`mic.fill` on the card colour), while the app
  speaks, the arm moves or a hand is on the controls; and listening after a miss, drawn as listening (`waveform` on
  amber) with the not-understood line over the example;
- the GO tick has a second use: in a session it is felt when the app listens again after a pause.

`docs/figma-map.md` maps the file's older Mockup v2 frames, which show the screens the app had before 1.0.0.


## Additional operating words in 1.1.1

- With hands-free aids off, the phone modes show “Hands-free aids off: taps do nothing” under the operating state
  when the robot offers aids and the screen is not stopped. In Traditional Chinese it is 「免持輔助已關閉：點圖不會動」.
- A missed tap may show “Keep still”, “Tap and let go”, or “Tap the top view”. In Traditional Chinese the words
  are 「手指別動」、「點一下就放開」 and 「請點上面的圖」. These are refusals and use the existing refusal colour.
- The first quick second contact that stops a tapped move says “Stopped here. Tap once.” The tutorial's tap
  instruction also asks the operator to tap once and wait for the move to stop.
