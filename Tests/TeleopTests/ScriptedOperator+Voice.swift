import simd
import TeleopCore
import XCTest
@testable import Teleop

/// What a speaking hand pressed and said in one run, and what the app recorded of its listening: the evidence the
/// spoken pick and place asserts and prints.
final class SpokenLog {
    /// Presses of the microphone.
    var presses = 0
    /// Every phrase handed to the recogniser, in order, with what became of it.
    var phrases: [(text: String, answer: String)] = []
    var accepted = 0
    var refused = 0
    /// Phrases handed over that the door neither accepted nor refused.
    var notTaken = 0
    /// Phrases handed over while something was held.
    var handedWhileHeld = 0
    /// How many listens had started when the newest phrase was handed over: the next phrase waits for a newer one.
    var startsAtLastPhrase = 0
    /// The direction of the newest spoken move since the hand last moved the arm: the way "a little more" goes.
    var lastDirection: VoiceDirection?
    /// The furthest a spoken move down has taken the jaws for each metre said: 1.3 from `SpokenMoveServerTests`, more
    /// once a phrase of this run went further. With an object held the app steers the arm's own point, and the jaws,
    /// which reach further out, can travel further than it.
    var downTravel = 1.3
    /// From the app's own records: `voice_session started`, each `ended` with whether the server had reported the
    /// success by then, each `paused` by its reason, and the listens a session started.
    var sessionStarts = 0
    var sessionEnds: [(why: String, afterTheSuccess: Bool)] = []
    var pauses: [String: Int] = [:]
    var sessionListens = 0
    /// Every event of the spoken door, in order.
    var door: [(kind: String, details: [String: Any])] = []
    /// The newest voice records, for a failure's message.
    private(set) var recent: [String] = []

    func note(_ record: String, _ kind: String, _ details: [String: Any]) {
        let fields = details.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " ")
        recent = Array((recent + ["\(record) \(kind) \(fields)"]).suffix(12))
    }

    var pausesText: String {
        pauses.isEmpty
            ? "none" : pauses.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }
}

extension ScriptedOperator {
    /// Voice fine control on with continuous listening, and the recogniser the hand speaks into, which hands each
    /// result over on a later turn of the main queue as the device's does. The repeat-back and every cue stay silent.
    static func speakingStandIns() -> VoiceStandIns {
        let ears = VoiceCheckEars()
        ears.laterTurn = true
        return VoiceStandIns(
            recognizer: ears, access: VoiceCheckGate(now: .ready), audio: VoiceCheckCategory(),
            repeatBackSpeech: { NoSpeech() }, controlOn: true, continuous: true)
    }

    /// The press of the microphone as the screen takes it: a touch going down on the capsule where the operating
    /// screen draws it and lifting inside it, through the capsule's own touch rules (`VoiceControlTouch`), once the
    /// capsule is drawn and the app may listen. False when it is not drawn or no listen started.
    func pressMicrophone() -> Bool {
        guard wait(TestWaits.serverMoves, until: { model.voiceControlDrawn && model.voiceListenAllowed }) else {
            return false
        }
        let placement = OperatingPlacement(layout: model.operating.layout ?? layout, plan: .init(buttonsMode: false))
        guard let capsule = placement.voiceRow else { return false }
        let middle = CGPoint(x: capsule.width / 2, y: capsule.height / 2)
        var touch = VoiceControlTouch()
        voiceLog.presses += 1
        if touch.changed() { model.voiceControlDown() }
        _ = wait(0.08, until: { false })
        if touch.ended(at: middle, width: capsule.width, height: capsule.height) {
            model.voiceControlLift()
        } else {
            model.voiceControlTouchEnded()
        }
        return wait(2, until: { model.voiceControl.listening })
    }

    /// The task with the scheme's own inputs and voice fine control in one listening session. By hand: open, and the
    /// approach to 3 cm above the object and 2 cm beside it along the operator's left-right axis, near enough for the
    /// door's near-target gate. Then one press of the microphone. Then spoken only, each phrase chosen from what the
    /// server reports, the tool point against the object: the alignment across the table, the descent and 「夾緊」. By
    /// hand, the session still on (a hold pauses it, it resumes by itself): the lift and the carry to the goal. Spoken
    /// again: the last alignment and lowering the object over the goal needs, and 「張開」.
    ///
    /// It passes only on what the server reported, as `pickAndPlace` does. A refusal, a phrase the door never
    /// answered or a session that did not listen again fails the run at that step with the app's voice records: none
    /// is worked around. It also asserts one press and one `voice_session started`, the session on from the press to
    /// the success, every phrase accepted or refused, and no phrase handed over while something was held. Each phrase
    /// prints a `SPOKEN PHRASE` line and the run one `SPOKEN PICK RUN` line, which says what became of the session once
    /// the server reset the scene after the success.
    func spokenPickAndPlace() throws {
        let started = Date()
        let episodeBefore = beginRun()
        let log = voiceLog
        listenToTheVoiceRecords()
        var inGoal = false
        var verdict = "FAIL"
        defer {
            if verdict != "SKIP" { assertOneSession() }
            let ended =
                log.sessionEnds.last.map { "ended why=\($0.why)\($0.afterTheSuccess ? " after the success" : "")" }
                ?? (model.voiceControl.sessionOn ? "still on" : "never started")
            print(
                String(
                    format:
                        "SPOKEN PICK RUN (%@): %d press, %d phrases said, %d accepted, %d refused, %d not taken, "
                        + "%d handed while held, %d listens, pauses %@, session %@, episode %@ -> %@, success seen %@, "
                        + "holds ended by the server %d, link lost %@, object in goal %@, %.0f s, recorder %@: %@",
                    mode.rawValue, log.presses, log.phrases.count, log.accepted, log.refused, log.notTaken,
                    log.handedWhileHeld, log.sessionListens, log.pausesText, ended, Self.text(episodeBefore),
                    Self.text(newestEpisode), successSeen ? "YES" : "no", holdsEndedByServer,
                    linkLostDuring.map { "YES, during \($0)" } ?? "no", inGoal ? "YES" : "no",
                    Date().timeIntervalSince(started), recorderHeld, verdict))
            print(
                "SPOKEN PICK PHRASES (\(mode.rawValue)): \(log.phrases.map { "「\($0.text)」" }.joined(separator: " "))")
        }
        guard ears != nil else {
            XCTFail("\(mode): the hand has no recogniser to speak into (`speakingStandIns`)")
            return
        }
        guard going() else { return }
        guard let objectStart = model.link.objectPosition, let goal = model.link.goalPosition,
            let armStart = model.link.armPosition
        else {
            verdict = "SKIP"
            throw XCTSkip("the server did not report the task object, goal and arm positions")
        }
        let up = SIMD3<Float>(frames.upVector)
        let lift = up * 0.03

        gripper(.open, seconds: 5)
        guard going() else { return }
        guard let object = reportedObject("before the approach") else { return }
        let grasp = profile.inBase(world: object) - profile.toolOffset
        let sideways = SIMD3<Float>(frames.baseVector(.left))
        let aside = sideways * (simd_dot(armStart - grasp, sideways) >= 0 ? 0.02 : -0.02)
        moveArm(to: grasp + lift + aside, "the approach above the object")
        guard going() else { return }

        step = "the press of the microphone"
        guard pressMicrophone() else {
            spokenHalt("the press of the microphone started no listen")
            return
        }
        let tolerance = profile.graspTolerance
        guard
            speakAcross(
                "align over the object", within: tolerance.x / 2,
                reading: {
                    guard let tool = toolPoint("align over the object"), let object = reportedObject("aligning")
                    else { return nil }
                    return (tool, profile.inBase(world: object))
                }),
            speakDown(
                "down to the object", until: tolerance.y / 2, slack: tolerance.y / 2,
                above: {
                    guard let tool = toolPoint("down to the object"), let object = reportedObject("descending")
                    else { return nil }
                    return frames.height(of: SIMD3<Double>(tool - profile.inBase(world: object)))
                }),
            spokenStep(.gripper(.close), "close the jaws by voice")
        else { return }
        _ = wait(3, until: { model.gripping })
        guard model.gripping else {
            XCTFail("\(mode): the jaws did not close on the object")
            return
        }

        log.lastDirection = nil
        guard let gripped = reportedArm("before the lift"), let grippedJaws = jawsPoint("before the lift")
        else { return }
        moveArm(to: gripped + lift, "lift 3 cm", maxHolds: 2)
        pump(1.0)
        guard let raised = reportedObject("after the lift") else { return }
        guard raised.z - object.z > 0.015 else {
            XCTFail("\(mode): the object was not lifted (rose \((raised.z - object.z) * 100) cm)")
            return
        }
        guard carryOverTheGoal(goal) else { return }
        guard let carried = reportedObject("after the carry") else { return }
        guard carried.z - object.z > 0.015 else {
            XCTFail("\(mode): the object left the jaws on the way to the goal (\((carried.z - object.z) * 100) cm up)")
            return
        }

        log.lastDirection = nil
        // The jaws' height over where they closed, not the object's over where it lay: the jaws can hold the object
        // higher than it lay, and then they reach the table first.
        let jawsAbove: () -> Double? = { [self] in
            jawsPoint("lowering onto the goal").map { frames.height(of: SIMD3<Double>($0 - grippedJaws)) }
        }
        let objectAndGoal: () -> (point: SIMD3<Float>, target: SIMD3<Float>)? = { [self] in
            guard let object = reportedObject("aligning over the goal") else { return nil }
            return (profile.inBase(world: object), profile.inBase(world: goal))
        }
        // Down to a little above the table, aligned there, then the rest of the way down and aligned again: the way
        // down can take the object sideways.
        guard
            speakDown("down to above the goal", until: 0.025, slack: 0, above: jawsAbove),
            speakAcross("align over the goal", within: 0.01, reading: objectAndGoal),
            speakDown("down onto the goal", until: 0.006, slack: 0, above: jawsAbove),
            speakAcross("align on the goal", within: 0.01, reading: objectAndGoal)
        else { return }
        countingSuccess = true
        guard spokenStep(.gripper(.open), "open the jaws by voice") else { return }
        // A success shows for a moment and refuses every press meanwhile ("Wait."), so lift away only without one.
        if !successSeen, let arm = reportedArm("lift away") {
            log.lastDirection = nil
            moveArm(to: arm + lift, "lift away", maxHolds: 1)
            guard going() else { return }
        }
        guard let rests = restsInGoalAfterTheRelease(goal: goal, objectStart: objectStart) else { return }
        inGoal = rests
        guard inGoal || successSeen else {
            XCTFail("\(mode): the server reported neither the object in the goal nor a success")
            return
        }
        verdict = "PASS"
        // What becomes of the session once the server resets the scene after its success, for the run's line.
        step = "waiting for the reset after the success"
        if successSeen, newestEpisode != nil, wait(TestWaits.linkUp, until: { newestEpisode != episodeBefore }) {
            pump(2)
        }
    }

    /// Says `command` as a person does in a session: waits for the app to listen again after the newest phrase, as a
    /// person waits for the tick, then hands the phrase to the recogniser as the final result of the listen that runs,
    /// and waits for the door's answer and, once accepted, for the hold's ending. False, after failing the run with
    /// the app's voice records, when the session did not listen again, the door neither accepted nor refused the
    /// phrase, it refused it, or the hold never ended.
    func spokenStep(_ command: VoiceCommand, _ name: String) -> Bool {
        step = name
        guard let ears else { return false }
        let log = voiceLog
        let control = model.voiceControl
        let text = command.canonicalPhrase
        let listening = wait(TestWaits.serverMoves) {
            linkLostDuring != nil
                || (control.sessionOn && control.listening && ears.starts.count > log.startsAtLastPhrase
                    && ears.listening == ears.starts.last?.epoch)
        }
        guard going() else { return false }
        guard listening else {
            spokenHalt(
                "the session did not listen again before 「\(text)」 (session on \(control.sessionOn), "
                    + "paused \(control.pauseReason.map { "\($0)" } ?? "no"))")
            return false
        }
        if model.controller.holdsAnything { log.handedWhileHeld += 1 }
        let mark = log.door.count
        log.startsAtLastPhrase = ears.starts.count
        ears.hear(text, final: true)
        let answered = wait(3) { log.door.dropFirst(mark).contains { $0.kind != "ended" } }
        guard answered, let answer = log.door.dropFirst(mark).first(where: { $0.kind != "ended" }) else {
            log.notTaken += 1
            log.phrases.append((text, "not taken"))
            printPhrase(text, name, "neither accepted nor refused")
            spokenHalt("the door neither accepted nor refused 「\(text)」")
            return false
        }
        if answer.kind == "refused" {
            let reason = answer.details["reason"] as? String ?? "none given"
            log.refused += 1
            log.phrases.append((text, "refused \(reason)"))
            printPhrase(text, name, "refused \(reason)")
            spokenHalt("the door refused 「\(text)」: \(reason)")
            return false
        }
        log.accepted += 1
        log.phrases.append((text, "accepted"))
        if case .move(let direction, _) = command { log.lastDirection = direction }
        let ended = wait(TestWaits.serverMoves) { log.door.dropFirst(mark).contains { $0.kind == "ended" } }
        guard ended, let ending = log.door.dropFirst(mark).first(where: { $0.kind == "ended" })?.details else {
            printPhrase(text, name, "accepted, never ended")
            spokenHalt("the hold 「\(text)」 started never ended")
            return false
        }
        printPhrase(
            text, name,
            "accepted, ended \(ending["verdict"] ?? "?"), measured \(ending["measured_mm"] ?? "none") mm, "
                + "\(ending["duration_ms"] ?? "?") ms")
        return going()
    }

    /// Spoken moves across the table until `reading`'s point is within `tolerance` of its target, both base frame and
    /// read anew before each phrase: on the axis with the larger remainder the phrase that leaves the least, else on
    /// the other axis. It stops when no phrase helps or after ten phrases; the run goes on either way, and the server
    /// judges what follows. False when the run cannot go on.
    private func speakAcross(
        _ name: String, within tolerance: Float, reading: () -> (point: SIMD3<Float>, target: SIMD3<Float>)?
    ) -> Bool {
        step = name
        var said = 0
        while true {
            pump(2)
            guard let now = reading() else { return false }
            var across = SIMD3<Double>(now.target - now.point)
            across[frames.up.axis.index] = 0
            let remainder = simd_length(across)
            guard remainder > Double(tolerance), said < 10, let command = phraseAcross(across) else {
                print(
                    String(
                        format: "SPOKEN %@ (%@): %.1f mm across after %d phrases", name, mode.rawValue,
                        remainder * 1000, said))
                return true
            }
            guard spokenStep(command, name) else { return false }
            said += 1
        }
    }

    /// The phrase that brings a point nearest to `across` away (base frame) on the axis that has the larger share of
    /// it, else on the other; nil when none leaves less than it found.
    private func phraseAcross(_ across: SIMD3<Double>) -> VoiceCommand? {
        let axes: [(VoiceDirection, VoiceDirection)] = [(.forward, .back), (.left, .right)].sorted {
            abs(simd_dot(across, frames.baseVector(OperatorDirection($0.0))))
                > abs(simd_dot(across, frames.baseVector(OperatorDirection($1.0))))
        }
        for (positive, negative) in axes {
            let component = simd_dot(across, frames.baseVector(OperatorDirection(positive)))
            let need = abs(component)
            let candidates = movePhrases(component >= 0 ? positive : negative)
            if let best = candidates.min(by: { abs(need - $0.metres) < abs(need - $1.metres) }),
                abs(need - best.metres) < need
            {
                return best.command
            }
        }
        return nil
    }

    /// Spoken moves down until `above` (metres, read anew before each phrase) is at most `until`: the longest phrase
    /// whose travel, at the furthest a phrase has gone for each metre said (`SpokenLog.downTravel`), stays within
    /// `slack` below the aim. At most six phrases; the run goes on either way. False when the run cannot go on.
    private func speakDown(_ name: String, until aim: Float, slack: Float, above: () -> Double?) -> Bool {
        step = name
        let log = voiceLog
        var said = 0
        var newest: (from: Double, metres: Double)?
        while true {
            pump(2)
            guard let height = above() else { return false }
            if let newest { log.downTravel = min(max(log.downTravel, (newest.from - height) / newest.metres), 3) }
            let fitting = movePhrases(.down).sorted { $0.metres > $1.metres }.first {
                log.downTravel * $0.metres <= height + Double(slack)
            }
            guard height > Double(aim), said < 6, let phrase = fitting else {
                print(
                    String(
                        format: "SPOKEN %@ (%@): %.1f mm above the aim after %d phrases", name, mode.rawValue,
                        height * 1000, said))
                return true
            }
            guard spokenStep(phrase.command, name) else { return false }
            newest = (height, phrase.metres)
            said += 1
        }
    }

    /// By hand, as an operator does by eye: carries the held object to over the goal in up to three moves, looking
    /// after each. The hand steers the arm's own point, and the jaws, which reach further from the base, take the
    /// object further across the table than that point goes. So the first move goes half the way, and each later one
    /// divides what is left by how much further the object went than the arm's point in the move before it. False
    /// when the run cannot go on.
    private func carryOverTheGoal(_ goal: SIMD3<Float>) -> Bool {
        let up = SIMD3<Float>(frames.upVector)
        var further: Float = 2
        for move in 1...3 {
            guard let arm = reportedArm("the carry"), let object = reportedObject("during the carry")
            else { return false }
            let left = SIMD3(goal.x - object.x, goal.y - object.y, 0)
            guard simd_length(left) > 0.01 else { break }
            moveArm(
                to: arm + acrossTheTable(left) / further, move == 1 ? "to the goal" : "object over the goal",
                maxHolds: 1)
            guard going() else { return false }
            guard let armNow = reportedArm("the carry"), let objectNow = reportedObject("during the carry")
            else { return false }
            let armWent = (armNow - arm) - up * simd_dot(armNow - arm, up)
            let objectWent = SIMD3(objectNow.x - object.x, objectNow.y - object.y, 0)
            if simd_length(armWent) > 0.01 {
                further = min(max(simd_length(objectWent) / simd_length(armWent), 1), 3)
            }
        }
        return true
    }

    /// The phrases of the table that move `direction`, with how far each goes on this arm: "a little", two and three
    /// centimetres, and "a little more" only when the newest spoken move went that way.
    private func movePhrases(_ direction: VoiceDirection) -> [(command: VoiceCommand, metres: Double)] {
        guard let voice = profile.voice else { return [] }
        var phrases = [VoiceAmount.little, .centimetres(2), .centimetres(3)].map {
            (command: VoiceCommand.move(direction, $0), metres: voice.metres(for: $0))
        }
        if voiceLog.lastDirection == direction { phrases.append((.again, voice.againM)) }
        return phrases
    }

    /// The tool point the server reports, base frame; without a tool calibration, the arm's point and the profile's
    /// tool offset.
    private func toolPoint(_ name: String) -> SIMD3<Float>? {
        guard let reported = reportedControlledPoint(name) else { return nil }
        return reported.kind == .tool ? reported.point : reported.point + profile.toolOffset
    }

    /// The jaws' point the server reports, base frame, whichever point the app steers (the arm's own once an object is
    /// held); without one, the arm's point and the profile's tool offset.
    private func jawsPoint(_ name: String) -> SIMD3<Float>? {
        guard freshState() else { return nil }
        if let tool = model.serverState?.toolPoint { return SIMD3(Float(tool.x), Float(tool.y), Float(tool.z)) }
        return reportedArm(name).map { $0 + profile.toolOffset }
    }

    private func printPhrase(_ text: String, _ name: String, _ answer: String) {
        print("SPOKEN PHRASE (\(mode.rawValue)) \(voiceLog.phrases.count) 「\(text)」 during \(name): \(answer)")
    }

    /// Fails the run at this step with the app's newest voice records.
    private func spokenHalt(_ what: String) {
        halt("\(what). The newest voice records:\n\(voiceLog.recent.joined(separator: "\n"))", during: step)
    }

    /// Keeps the app's session, listen and door records in the log, beside whoever else listens.
    private func listenToTheVoiceRecords() {
        let log = voiceLog
        let session = model.onVoiceSessionEvent
        model.onVoiceSessionEvent = { [unowned self] kind, details in
            log.note("voice_session", kind, details)
            switch kind {
            case "started": log.sessionStarts += 1
            case "ended": log.sessionEnds.append((details["why"] as? String ?? "none", successSeen))
            case "paused": log.pauses[details["why"] as? String ?? "none", default: 0] += 1
            default: break
            }
            session?(kind, details)
        }
        let listen = model.onVoiceListenEvent
        model.onVoiceListenEvent = { kind, details in
            log.note("voice_listen", kind, details)
            if kind == "started", details["session"] as? Bool == true { log.sessionListens += 1 }
            listen?(kind, details)
        }
        let door = model.onSpokenEvent
        model.onSpokenEvent = { kind, details in
            log.note("voice_move", kind, details)
            log.door.append((kind, details))
            door?(kind, details)
        }
    }

    /// One press, one session, on from the press to the success, every phrase answered, none handed over while held.
    private func assertOneSession() {
        let log = voiceLog
        XCTAssertEqual(log.presses, 1, "\(mode): one press of the microphone")
        XCTAssertEqual(log.sessionStarts, 1, "\(mode): one voice_session started")
        XCTAssertEqual(
            log.sessionEnds.filter { !$0.afterTheSuccess }.map(\.why), [],
            "\(mode): the session stayed on from the press to the success")
        XCTAssertEqual(log.notTaken, 0, "\(mode): every phrase accepted or refused")
        XCTAssertEqual(log.handedWhileHeld, 0, "\(mode): no phrase handed over while something was held")
    }
}
