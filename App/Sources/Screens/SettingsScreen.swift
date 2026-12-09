import SwiftUI
import TeleopCore

/// Settings (§7.3), the rows of version 1 and, under the version, Share log, with a STOP band pinned to the bottom
/// edge. The hands-free aids have a page of their own, opened from the header, which takes the form's place under the
/// same header and above the same band; the voice settings have a page of their own in turn, opened from the Aids
/// page's last row, which takes that page's place the same way.
struct SettingsScreen: View {
    @Bindable var model: AppModel
    /// Five taps on the version show the developer log.
    @State private var versionTaps = 0
    /// `model.stopEpoch` when the aids' page took the form's place; the page shows until the way back is taken or a
    /// stop begins. Settings opens on the form every time, and every stop leaves Settings. A STOP on this screen's band
    /// acts while the finger is still down, and SwiftUI then keeps the screen, this state with it, for the next
    /// opening, without telling it that it went or came back; so the stop itself closes the page.
    @State private var aidsOpenedAt: Int?

    /// `model.stopEpoch` when the Voice page took the aids' page's place; closed as that page is, by its way back, by
    /// the aids' way back or by a stop.
    @State private var voiceOpenedAt: Int?

    /// The aids' page is showing instead of the form.
    private var showsAids: Bool { aidsOpenedAt == model.stopEpoch }
    /// The Voice page is showing instead of the aids' page.
    private var showsVoice: Bool { showsAids && voiceOpenedAt == model.stopEpoch }

    /// Settings → Control → Smoothing: Off, Low and High (§7.3).
    static let smoothingSteps: [(key: LocalizedStringKey, value: Double)] = [
        ("settings.smoothing_off", 0), ("settings.smoothing_low", 0.3), ("settings.smoothing_high", 0.6),
    ]

    var body: some View {
        let practice = model.operating.practice
        VStack(spacing: 0) {
            PracticeBanner(practice: practice)
            if case .stopped = model.operating.state { stoppedBand }
            // A simulator that is paused or not responding takes the operating screen's words; the stop under it stays
            // shown, with a way out that can be taken then.
            if case .simulatorPaused(stopped: true) = model.operating.state { stoppedBand }
            if case .simulatorStalled(stopped: true) = model.operating.state { stoppedBand }
            header
                .padding(.horizontal, TeleopMetrics.margin)
            if showsVoice {
                voicePage
            } else if showsAids {
                aidsPage
            } else {
                // The form scrolls on a small phone and its last screenful does not promise to hold Recording. What
                // ShareLogUITests measures is that the last screenful shows the share row and its footer whole, above
                // the STOP band. The aids' settings, a later aid's included, go on their own page, not into the form.
                Form {
                    control
                    taskAid
                    recording
                    server
                    practiceSection
                    tutorial
                    language
                    about
                    if versionTaps >= 5 { developer }
                }
            }
            StopBand { model.send(.stop) }
        }
    }

    /// The title and Done, with the way to the aids' page beside Done; on that page, the way back to the form in the
    /// title's place and the page's own title in the middle; on the Voice page, the way back to the aids' page and the
    /// Voice page's title. Done leaves Settings from any of them.
    private var header: some View {
        HStack {
            if showsVoice {
                Button {
                    voiceOpenedAt = nil
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").fontWeight(.semibold)
                        Text("settings.assist")
                    }
                }
                .buttonStyle(TextActionStyle(color: TeleopColors.primary))
                .accessibilityLabel(Text("settings.voice_back"))
                .accessibilityIdentifier("settings.voice_back")
            } else if showsAids {
                Button {
                    aidsOpenedAt = nil
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").fontWeight(.semibold)
                        Text("settings.title")
                    }
                }
                .buttonStyle(TextActionStyle(color: TeleopColors.primary))
                .accessibilityLabel(Text("settings.aids_back"))
                .accessibilityIdentifier("settings.aids_back")
            } else {
                Text("settings.title").font(.system(size: 20, weight: .bold))
            }
            Spacer()
            if !showsAids {
                Button {
                    aidsOpenedAt = model.stopEpoch
                    voiceOpenedAt = nil
                } label: {
                    Text("settings.assist")
                }
                .buttonStyle(TextActionStyle(color: TeleopColors.primary))
                .accessibilityIdentifier("settings.aids")
            }
            Button {
                model.send(.settingsDone)
            } label: {
                Text("common.done")
            }
            .buttonStyle(TextActionStyle(color: TeleopColors.primary))
            .accessibilityIdentifier("settings.done")
        }
        .overlay {
            if showsVoice {
                Text("settings.voice")
                    .font(.system(size: 20, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("settings.voice_title")
            } else if showsAids {
                Text("settings.assist")
                    .font(.system(size: 20, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("settings.aids_title")
            }
        }
    }

    /// While the robot is stopped, Settings says so above everything and where the way out is, as the operating screen
    /// does: the stop is never hidden behind Settings.
    /// The stopped band's line under STOPPED, with the way out the operator can take now; nil when no stop is shown.
    /// While the simulator is paused or not responding a reset is refused, so the band does not offer it then: a pause
    /// is waited out, and a simulator that is not responding needs Reconnect or the server restarted. Shown only where
    /// the operating screen shows the stop too: a stop that reached no server is not.
    static func stoppedBandDetail(_ state: OperatingState) -> String? {
        switch state {
        case .stopped: return "settings.stopped"
        case .simulatorPaused(stopped: true): return "settings.stopped_sim_paused"
        case .simulatorStalled(stopped: true): return "settings.stopped_sim_stalled"
        default: return nil
        }
    }

    private var stoppedBand: some View {
        VStack(spacing: 2) {
            Text("state.stopped")
                .font(.system(size: 20, weight: .heavy))
            Text(LocalizedStringKey(Self.stoppedBandDetail(model.operating.state) ?? "settings.stopped"))
                .font(.system(size: 15, weight: .semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, TeleopMetrics.margin)
        .background(TeleopColors.stateRed.ignoresSafeArea(edges: .top))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.stopped")
    }

    private var control: some View {
        Section {
            Picker(selection: $model.controlMode) {
                ForEach(ControlMode.allCases, id: \.self) { mode in
                    Text(verbatim: OperatingWords.modeName(mode)).tag(mode)
                }
            } label: {
                Text("settings.mode")
            }
            .pickerStyle(.inline)
            .accessibilityIdentifier("settings.mode")
            VStack(alignment: .leading, spacing: 6) {
                Text("settings.hand")
                Picker(selection: $model.hand) {
                    Text("settings.hand_right").tag(Hand.right)
                    Text("settings.hand_left").tag(Hand.left)
                } label: {
                    Text("settings.hand")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("settings.hand")
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("settings.arm_speed")
                    Spacer()
                    Text(verbatim: String(format: "%g×", model.session.state.sensitivity))
                        .font(.system(size: 15, design: .monospaced))
                }
                Slider(value: $model.session.state.sensitivity, in: 0.5...2, step: 0.25)
                    .accessibilityLabel(Text("settings.arm_speed"))
                    .accessibilityValue(Text(verbatim: String(format: "%g×", model.session.state.sensitivity)))
                    .accessibilityIdentifier("settings.arm_speed")
                Text("settings.arm_speed_help")
                    .font(.system(size: 12))
                    .foregroundStyle(TeleopColors.textSecondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("settings.smoothing")
                Picker(selection: smoothing) {
                    ForEach(Self.smoothingSteps.indices, id: \.self) { index in
                        Text(Self.smoothingSteps[index].key).tag(index)
                    }
                } label: {
                    Text("settings.smoothing")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("settings.smoothing")
            }
        } header: {
            Text("settings.control")
        }
    }

    /// The step nearest the stored smoothing.
    private var smoothing: Binding<Int> {
        Binding(
            get: {
                let value = model.session.state.smoothing
                return Self.smoothingSteps.indices.min {
                    abs(Self.smoothingSteps[$0].value - value) < abs(Self.smoothingSteps[$1].value - value)
                } ?? 1
            },
            set: { model.session.state.setSmoothing(Self.smoothingSteps[$0].value) }
        )
    }

    private var taskAid: some View {
        Section {
            Toggle(isOn: $model.taskAid) { Text("settings.task_aid_show") }
                .accessibilityIdentifier("settings.task_aid")
        } header: {
            Text("settings.task_aid")
        } footer: {
            Text("settings.task_aid_help")
        }
    }

    /// The aids' page: their master switch, with what Off turns off under it, and, when the robot allows lock, lock's
    /// choices under their own header, with where lock works under them; last, the row that opens the Voice page. Off
    /// makes the operating screen, its cues and its guide those of version 1.0.1, so the choices are disabled while the
    /// switch is off; the page stays reachable then, since the switch is turned on here again. The voice switches are
    /// outside the master switch and do not follow it.
    private var aidsPage: some View {
        Form {
            Section {
                Toggle(isOn: $model.assistOn) { Text("settings.assist_on") }
                    .accessibilityIdentifier("settings.assist")
            } footer: {
                Text("settings.assist_off_help")
            }
            if model.offersLock {
                Section {
                    lockChoice(.off, "settings.lock_off")
                        .accessibilityIdentifier("settings.lock.off")
                    lockChoice(.pressPress, "settings.lock_press_press")
                        .accessibilityIdentifier("settings.lock.press_press")
                    lockChoice(.holdThenSlide, "settings.lock_hold_slide")
                        .accessibilityIdentifier("settings.lock.hold_slide")
                } header: {
                    Text("settings.lock")
                } footer: {
                    Text("settings.lock_help")
                }
            }
            voiceRow
        }
    }

    /// The Aids page's last row: the Voice page's name and which of the two voice switches is on, or Off, read as one
    /// element with that as its value. The check's name shows only while the check is on, which only a launch argument
    /// does.
    private var voiceRow: some View {
        Section {
            Button {
                voiceOpenedAt = model.stopEpoch
            } label: {
                HStack {
                    Text("settings.voice")
                        .foregroundStyle(TeleopColors.textPrimary)
                    Spacer(minLength: 8)
                    Text(voiceRowValue)
                        .foregroundStyle(TeleopColors.textSecondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TeleopColors.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("settings.voice"))
            .accessibilityValue(Text(voiceRowValue))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("settings.voice")
        }
    }

    /// Which voice switch is on; at most one is.
    private var voiceRowValue: LocalizedStringKey {
        if model.voiceControl.on { return "settings.voice_control" }
        if model.voiceCheck.on { return "settings.voice_check" }
        return "settings.voice_off"
    }

    /// The Voice page: voice fine control's switch with its line under it (what it does while off; once on, what it can
    /// do on this phone now), only with a profile that has a `voice` section; while that switch is on, the continuous
    /// setting with what it does, and what the operator can say, from the phrase table and this arm's distances; last,
    /// once a check started by launch argument has finished in this run of the app, its summary.
    private var voicePage: some View {
        Form {
            if model.voiceControl.available {
                Section {
                    Toggle(isOn: $model.voiceControlOn) { Text("settings.voice_control") }
                        .accessibilityIdentifier("settings.voice_control")
                } footer: {
                    Text(
                        verbatim: VoiceControlWords.status(
                            on: model.voiceControl.on, readiness: model.voiceControl.readiness,
                            reopen: model.voiceControl.reopen, continuous: model.voiceControl.continuous)
                    )
                    .accessibilityIdentifier("settings.voice_control_status")
                }
                if model.voiceControl.on {
                    Section {
                        Toggle(isOn: $model.voiceContinuousOn) { Text("settings.voice_continuous") }
                            .accessibilityIdentifier("settings.voice_continuous")
                    } footer: {
                        Text("settings.voice_continuous_help")
                            .accessibilityIdentifier("settings.voice_continuous_help")
                    }
                    if let voice = model.voiceControl.voice { voicePhrases(voice) }
                }
            }
            if let summary = model.voiceCheck.lastSummary { voiceCheckSummary(summary) }
        }
    }

    /// 「可以說的話」: one row per meaning of the phrase table (`VoiceCommand.phraseRows`), its phrases, what they do on
    /// this arm, and the other words that mean the same.
    private func voicePhrases(_ voice: VoiceProfile) -> some View {
        Section {
            ForEach(VoiceCommand.phraseRows, id: \.meaning) { row in
                let words = VoiceControlWords.phraseRow(row, voice: voice)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: words.phrases)
                        .accessibilityIdentifier("settings.voice_phrases.\(row.meaning.rawValue)")
                    Text(verbatim: words.meaning)
                        .font(.footnote)
                        .foregroundStyle(TeleopColors.textSecondary)
                        .accessibilityIdentifier("settings.voice_phrases.\(row.meaning.rawValue).meaning")
                    if let others = words.others {
                        Text(verbatim: others)
                            .font(.footnote)
                            .foregroundStyle(TeleopColors.textSecondary)
                            .accessibilityIdentifier("settings.voice_phrases.\(row.meaning.rawValue).others")
                    }
                }
            }
        } header: {
            Text("settings.voice_phrases")
        }
    }

    /// The last finished check's summary, one line per row, then each of round 2's misses as heard on
    /// a row of its own, however many; the page scrolls.
    @ViewBuilder
    private func voiceCheckSummary(_ summary: VoiceCheck.Summary) -> some View {
        Section {
            ForEach(Array(VoiceCheckWords.counts(summary).enumerated()), id: \.offset) { _, line in
                Text(verbatim: line)
                    .font(.footnote)
                    .accessibilityIdentifier("settings.voice_check_summary")
            }
        } header: {
            Text("settings.voice_check_summary")
        }
        if !summary.ownWordsMisses.isEmpty {
            Section {
                ForEach(Array(summary.ownWordsMisses.enumerated()), id: \.offset) { _, heard in
                    Text(verbatim: VoiceCheckWords.quoted(heard))
                        .accessibilityIdentifier("settings.voice_check_miss")
                }
            } header: {
                Text("settings.voice_check_misses")
            }
        }
    }

    /// One of lock's choices as a row of its own rather than a system picker's, so that on every system version each
    /// choice has its own identifier, the chosen one carries a mark and the selected trait, and lock's word is the
    /// section's header, not a row that reads as a fourth choice. The system greys it while the switch is off, when no
    /// choice can be made.
    private func lockChoice(_ choice: LockChoice, _ sentence: LocalizedStringKey) -> some View {
        let chosen = model.lockChoice == choice
        return Button {
            model.lockChoice = choice
        } label: {
            HStack {
                Text(sentence)
                    .foregroundStyle(TeleopColors.textPrimary)
                Spacer(minLength: 8)
                if chosen {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(TeleopColors.primary)
                }
            }
            .contentShape(Rectangle())
            // Read as the sentence alone: the selected trait says what the mark shows.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(sentence))
        }
        .disabled(!model.assistOn)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var recording: some View {
        let display = model.operating
        return Section {
            Text(verbatim: OperatingWords.recLine(display)?.spoken ?? L10n.string("settings.rec_unknown"))
                .accessibilityIdentifier("settings.rec_status")
            if !display.practice, let saved = display.recorder.saved {
                LabeledContent {
                    Text(verbatim: "\(saved)")
                } label: {
                    Text("settings.rec_saved")
                }
            }
            if !display.practice, let discarded = display.recorder.discarded {
                LabeledContent {
                    Text(verbatim: "\(discarded)")
                } label: {
                    Text("settings.rec_discarded")
                }
            }
        } header: {
            Text("settings.recording").accessibilityIdentifier("settings.recording_header")
        }
    }

    private var server: some View {
        let practice = model.operating.practice
        return Section {
            TextField(text: $model.session.state.serverAddress, prompt: Text(verbatim: "192.168.0.10:8765")) {
                Text("connection.server_address")
            }
            .font(.system(size: 16, design: .monospaced))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.numbersAndPunctuation)
            .accessibilityIdentifier("settings.address")
            if practice {
                // In practice Connect would only reconnect the demo, whatever the address says.
                Text("settings.practice_no_server")
                    .foregroundStyle(TeleopColors.textSecondary)
                    .accessibilityIdentifier("settings.server_practice")
            } else {
                HStack(spacing: 8) {
                    Button {
                        model.connect()
                    } label: {
                        Text("connect.connect")
                    }
                    .buttonStyle(FilledButtonStyle())
                    .accessibilityIdentifier("settings.connect")
                    Button {
                        // Disconnect goes back to Connect, with no error (§7.3).
                        model.send(.disconnect)
                        model.send(.changeServer)
                    } label: {
                        Text("connect.disconnect")
                    }
                    .buttonStyle(OutlineButtonStyle())
                    .accessibilityIdentifier("settings.disconnect")
                }
            }
        } header: {
            Text("settings.server")
        }
    }

    private var practiceSection: some View {
        // Practice cannot start or end while the stop is latched (AppModel.startPractice): say so.
        let stopped = model.session.state.emergencyStop
        return Section {
            if model.operating.practice {
                Button {
                    model.leavePractice()
                } label: {
                    Text("settings.leave_practice")
                }
                .disabled(stopped)
                .accessibilityIdentifier("settings.leave_practice")
            } else {
                Button {
                    model.startPractice()
                } label: {
                    Text("settings.start_practice")
                }
                .disabled(stopped)
                .accessibilityIdentifier("settings.start_practice")
            }
            if stopped {
                Text(model.practiceBlockedReason)
                    .foregroundStyle(TeleopColors.textSecondary)
                    .accessibilityIdentifier("settings.practice_stopped")
            }
        } header: {
            Text("settings.practice")
        }
    }

    /// The first-run tutorial, again. Not while the stop is latched: the tutorial pages do not show it (safety
    /// property U1).
    @ViewBuilder private var tutorial: some View {
        if !model.session.state.emergencyStop {
            Section {
                Button {
                    model.send(.replayTutorial)
                } label: {
                    Text("settings.replay_tutorial")
                }
                .accessibilityIdentifier("settings.replay_tutorial")
            }
        }
    }

    private var language: some View {
        Section {
            Picker(selection: $model.language) {
                ForEach(AppLanguage.allCases, id: \.self) { language in
                    if let name = language.nativeName {
                        Text(verbatim: name).tag(language)
                    } else {
                        Text("settings.language_system").tag(language)
                    }
                }
            } label: {
                Text("settings.language")
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("settings.language")
        }
    }

    private var about: some View {
        Section {
            // Which version is on the phone: installs happen often, and the icon does not change.
            Text(verbatim: String(format: L10n.string("settings.version"), Self.version, Self.build))
                .foregroundStyle(TeleopColors.textSecondary)
                .contentShape(Rectangle())
                .onTapGesture { versionTaps += 1 }
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("settings.version")
            // Its own row, so the five taps above stay on the version's text alone.
            Button {
                model.shareLog()
            } label: {
                Text("settings.share_log")
            }
            .disabled(!model.mayShareLog || model.logShare != .idle)
            .accessibilityIdentifier("settings.share_log")
        } header: {
            Text("settings.about")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if !model.mayShareLog {
                    Text("settings.share_log_while_connected")
                        .accessibilityIdentifier("settings.share_log_while_connected")
                }
                if model.shareLogFailed {
                    Text("settings.share_log_failed").accessibilityIdentifier("settings.share_log_failed")
                }
                Text("settings.share_log_help").accessibilityIdentifier("settings.share_log_help")
            }
        }
    }

    // Raw protocol lines stay out of the normal screens; five taps on the version show them.
    private var developer: some View {
        Section {
            if model.debugLog.isEmpty {
                Text("settings.log_empty")
                    .foregroundStyle(TeleopColors.textSecondary)
                    .accessibilityIdentifier("settings.log")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(model.debugLog.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line)
                    }
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(TeleopColors.textSecondary)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings.log")
            }
            Button {
                model.clearLog()
            } label: {
                Text("settings.clear_log")
            }
            .accessibilityIdentifier("settings.clear_log")
        } header: {
            Text("settings.developer")
        }
    }

    private static let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    private static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
}
