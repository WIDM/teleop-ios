import SwiftUI
import TeleopCore

/// The voice check on the operating screen, while Settings' test switch is on and the phone is ready: a card with
/// the prompt and the last result (or the summary at the end), and in the bottom row, where the hidden axis control
/// would be, the mic button, redo last and restart. Only the three buttons take touches; the card lets them through to
/// the control surface, so it is no dead area. The card sits just above the bottom row, in room the control surface
/// keeps free for it (`footerHeight`): the guide, its read-outs and the scheme's hint are laid out above that room.
struct VoiceCheckControls: View {
    let check: VoiceCheckModel
    /// What the card spans: the control surface, or the half the buttons are in (`OperatingPlacement.voiceColumn`).
    let column: SurfaceLayout.Rect
    /// The buttons' row (`OperatingPlacement.voiceRow`).
    let row: SurfaceLayout.Rect

    static let rowHeight = 44.0
    static let iconWidth = 44.0
    /// The bottom row's top, above the control surface's bottom edge.
    static let rowTop = 52.0
    /// Between the card and the bottom row.
    static let gap = 8.0

    /// The card's height for its lines: the first line larger, as drawn.
    static func cardHeight(lines: Int) -> Double {
        16 + 20 + Double(max(1, lines) - 1) * 16
    }

    /// The room at the bottom of the control surface that the drawing above keeps clear: the bottom row and the card
    /// as it is now, so the guide and its read-outs never lie under the card.
    static func footerHeight(_ check: VoiceCheckModel) -> Double {
        rowTop + gap + cardHeight(lines: cardLines(check).count)
    }

    var body: some View {
        let lines = Self.cardLines(check)
        let cardHeight = Self.cardHeight(lines: lines.count)
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: lines[0])
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityIdentifier("voice_check.prompt")
                ForEach(Array(lines.dropFirst().enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .accessibilityIdentifier("voice_check.line")
                }
            }
            .foregroundStyle(TeleopColors.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(TeleopColors.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 10))
            .allowsHitTesting(false)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("voice_check.card")
            .place(
                SurfaceLayout.Rect(
                    x: column.x + 16, y: row.y - Self.gap - cardHeight, width: column.width - 32,
                    height: cardHeight))
            HStack(spacing: 8) {
                Button {
                    check.tap()
                } label: {
                    Label {
                        Text(verbatim: L10n.string(check.listening ? "voice_check.listening" : "voice_check.listen"))
                    } icon: {
                        Image(systemName: check.listening ? "waveform" : "mic.fill")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        check.listening ? TeleopColors.statusAmber : TeleopColors.card, in: Capsule())
                }
                .disabled(check.check.finished)
                .accessibilityIdentifier("voice_check.mic")
                icon("arrow.uturn.backward", label: "voice_check.redo", id: "voice_check.redo") { check.redoLast() }
                    .disabled(check.listening || check.check.tries.isEmpty)
                icon("arrow.counterclockwise", label: "voice_check.restart", id: "voice_check.restart") {
                    check.restart()
                }
                .disabled(check.listening || check.check.tries.isEmpty)
            }
            .buttonStyle(.plain)
            .foregroundStyle(TeleopColors.textPrimary)
            .place(row)
        }
    }

    private func icon(
        _ symbol: String, label: String, id: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: Self.iconWidth, height: Self.rowHeight)
                .background(TeleopColors.card, in: Circle())
        }
        .accessibilityLabel(Text(verbatim: L10n.string(label)))
        .accessibilityIdentifier(id)
    }

    /// The prompt, then the result or a notice; at the end, the summary.
    static func cardLines(_ check: VoiceCheckModel) -> [String] {
        guard let prompt = check.check.prompt else { return VoiceCheckWords.summary(check.check.summary) }
        var lines = [VoiceCheckWords.prompt(prompt)]
        if let notice = check.notice {
            lines.append(VoiceCheckWords.notice(notice))
        } else if let last = check.lastTry {
            lines.append(VoiceCheckWords.result(last))
        } else {
            lines.append(L10n.string("voice_check.hint"))
        }
        return lines
    }
}
