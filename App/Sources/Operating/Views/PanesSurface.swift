import SwiftUI
import TeleopCore

/// The phone modes' control surface on a screen in two halves (`OperatingPanes`). While the phone moves the arm, one
/// view of the guide stands in each half. While the fine panel is open, or the state needs several lines and no hold
/// can start, the controls' half has the state words and the buttons, and the guide goes to the other half.
struct PanesSurface: View {
    let display: OperatingDisplay
    let placement: OperatingPlacement
    let panes: OperatingPanes
    let look: OperatingWords.Look
    let scale: Double
    /// The voice check's room at the bottom, while it shows (`VoiceCheckControls.footerHeight`).
    var voiceCheckFooter: Double?

    /// The bottom row's room, kept whether or not it shows, so the guide does not move.
    static let bottomRowHeight = 52.0

    var body: some View {
        ZStack(alignment: .topLeading) {
            if placement.guidePlace == .bothHalves {
                bothHalves
            } else {
                StateWords(
                    look: look, practice: display.practice, wordSize: PhoneSurface.wordSize(scale),
                    detailSize: max(15, 20 * scale)
                )
                .padding(.horizontal, placement.stateWordsInset)
                .frame(width: placement.stateWords.width)
                .offset(x: placement.stateWords.x, y: 10 * scale)
                LookingGuide(display: display, layout: placement.layout, panes: panes, scale: scale)
            }
        }
        .frame(
            width: placement.layout.controlSurface.width, height: placement.layout.controlSurface.height,
            alignment: .topLeading)
    }

    private var bothHalves: some View {
        let picture = display.taskAid ? display.guide : nil
        let slots = BothHalvesLayout(
            placement: placement, panes: panes, aboveAspect: picture?.aboveAspect ?? 1,
            behindAspect: picture?.behindAspect ?? 1, practice: display.practice,
            footerHeight: max(Self.bottomRowHeight, voiceCheckFooter ?? 0))
        let hintsHidden = OperatingRules.hidesSchemeHints(display.state)
        let ink = PhoneSurface.hintInk(look)
        return ZStack(alignment: .topLeading) {
            if display.mode == .keyTurns {
                SchemeBHints(
                    display: display, layout: placement.layout, scale: scale, ink: ink, wordsHidden: hintsHidden)
            }
            FixedStateWords(look: look, scale: scale, slots: slots.state)
            if let picture { GuideView(picture: picture, scale: scale, layout: slots.guide) }
            if display.mode == .screenTurns {
                SchemeAHint(scale: scale, ink: ink, hidden: hintsHidden).place(slots.hint)
            }
        }
        .foregroundStyle(look.darkText ? TeleopColors.textPrimary : .white)
    }
}

/// The guide in the half for looking: both views, one over the other, and the read-outs. Nothing is drawn, and nothing
/// else moves, while there is no guide to show.
struct LookingGuide: View {
    let display: OperatingDisplay
    let layout: SurfaceLayout
    let panes: OperatingPanes
    let scale: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            if display.taskAid, let picture = display.guide {
                GuideView(
                    picture: picture, scale: scale,
                    layout: .looking(
                        panes, surface: layout, aboveAspect: picture.aboveAspect, behindAspect: picture.behindAspect))
            }
        }
        .frame(width: layout.controlSurface.width, height: layout.controlSurface.height, alignment: .topLeading)
    }
}
