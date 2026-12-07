import SwiftUI
import TeleopCore

/// Voice fine control on the operating screen: one capsule in the bottom row's left slot, the slot the voice check's
/// buttons use, with an icon and two lines. It takes its own touch, so the input rules never see it. The touch going
/// down is reported at once; only a touch that ends inside the capsule is a lift. A touch that ends outside it, one the
/// system cancels, or one left when the capsule goes away, starts nothing, and is reported as ended. For VoiceOver it is one button whose activation does what a touch
/// going down and a lift inside do.
struct VoiceControlMic: View {
    let model: AppModel
    let control: VoiceControlModel
    /// The control surface.
    let surface: SurfaceLayout.Rect

    static let rowHeight = 44.0
    /// The bottom row's top, above the control surface's bottom edge.
    static let rowTop = 52.0

    @GestureState private var pressing = false
    @State private var touch = VoiceControlTouch()

    /// Where the capsule is drawn: the left slot of the bottom row, left of Fine controls.
    static func rect(_ surface: SurfaceLayout.Rect) -> SurfaceLayout.Rect {
        SurfaceLayout.Rect(
            x: surface.x + 16, y: surface.maxY - rowTop, width: max(100, surface.width - 176), height: rowHeight)
    }

    var body: some View {
        let rect = Self.rect(surface)
        let result = control.result
        let first = VoiceControlWords.line1(result, voice: control.voice)
        let second = VoiceControlWords.line2(result, example: control.example)
        let listening = result.outcome == .listening || result.outcome == .listeningAfterMiss
        HStack(spacing: 8) {
            Image(systemName: listening ? "waveform" : "mic.fill")
                .font(.system(size: 17, weight: .semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: first)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityIdentifier("voice_control.line1")
                Text(verbatim: second)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityIdentifier("voice_control.line2")
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(TeleopColors.textPrimary)
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(width: rect.width, height: rect.height)
        .background(listening ? TeleopColors.statusAmber : TeleopColors.card, in: Capsule())
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($pressing) { _, state, _ in state = true }
                .onChanged { _ in
                    if touch.changed() { model.voiceControlDown() }
                }
                .onEnded { value in
                    if touch.ended(at: value.location, width: rect.width, height: rect.height) {
                        model.voiceControlLift()
                    } else {
                        model.voiceControlTouchEnded()
                    }
                }
        )
        // The gesture state also resets when the system cancels the touch: that is no lift, and the next touch going
        // down is reported again. Either way the touch has ended.
        .onChange(of: pressing) { _, isPressing in
            if !isPressing, touch.reset() { model.voiceControlTouchEnded() }
        }
        .onDisappear {
            if touch.reset() { model.voiceControlTouchEnded() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: first))
        .accessibilityValue(Text(verbatim: second))
        .accessibilityAction {
            model.voiceControlDown()
            model.voiceControlLift()
        }
        .accessibilityIdentifier("voice_control.mic")
        .place(rect)
    }
}

/// The capsule's touch rules, apart from the view so a test can drive them: the touch going down is reported once,
/// however often it moves; only a touch that ends inside the capsule's frame is a lift; a touch the system cancels, or
/// one left when the capsule goes away, is reset, which is no lift, and the next touch going down is reported again.
struct VoiceControlTouch: Equatable {
    /// A touch is down and its going down was reported.
    private(set) var touching = false

    /// The touch began or moved: true only when this is its going down, to be reported.
    mutating func changed() -> Bool {
        guard !touching else { return false }
        touching = true
        return true
    }

    /// The touch ended at `location`, in the capsule's own coordinates: true when it is a lift, inside the frame.
    mutating func ended(at location: CGPoint, width: Double, height: Double) -> Bool {
        touching = false
        return CGRect(x: 0, y: 0, width: width, height: height).contains(location)
    }

    /// The system cancelled the touch, or the capsule went away: no lift. True when a touch was down.
    @discardableResult
    mutating func reset() -> Bool {
        defer { touching = false }
        return touching
    }
}
