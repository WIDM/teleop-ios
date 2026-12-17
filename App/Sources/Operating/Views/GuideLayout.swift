import TeleopCore

/// Where the state word and its one detail line go at the top of a column, in the control surface's coordinates.
struct StateSlots: Equatable {
    let practice: SurfaceLayout.Rect?
    let word: SurfaceLayout.Rect
    let detail: SurfaceLayout.Rect

    init(x: Double, width: Double, scale: Double, practice: Bool) {
        let practiceHeight = practice ? max(18, 22 * scale) : 0
        let top = 10 * scale
        self.practice = practice ? .init(x: x, y: top, width: width, height: practiceHeight) : nil
        word = .init(x: x, y: top + practiceHeight, width: width, height: max(30, 44 * scale) * 1.194)
        detail = .init(x: x, y: word.maxY + 4, width: width, height: max(15, 20 * scale) * 1.194)
    }
}

/// Where the guide's two views and their read-outs go, in the control surface's coordinates.
struct GuideSlots: Equatable {
    let above: SurfaceLayout.Rect
    let behind: SurfaceLayout.Rect
    let readout: SurfaceLayout.Rect

    /// Between the views, and between a view and the read-outs.
    static let gap = 6.0

    /// The three rows of read-outs.
    static func readoutRows(_ scale: Double) -> Double { 3 * max(13, 15 * scale) * 1.45 }
}

/// Fixed slots within the control surface. Readings and cue text cannot move the guide under a finger.
struct GuideLayout {
    let state: StateSlots
    let guide: GuideSlots
    let hint: SurfaceLayout.Rect

    var practice: SurfaceLayout.Rect? { state.practice }
    var word: SurfaceLayout.Rect { state.word }
    var detail: SurfaceLayout.Rect { state.detail }
    var above: SurfaceLayout.Rect { guide.above }
    var behind: SurfaceLayout.Rect { guide.behind }
    var readout: SurfaceLayout.Rect { guide.readout }

    init(
        surface: SurfaceLayout, aboveAspect: Double, behindAspect: Double, practice: Bool, footerHeight: Double = 0
    ) {
        let scale = surface.height / 874
        let contentWidth = max(0, surface.width - 32)
        // The state words keep clear of the system's corner as the flowing layout's do.
        let wordsInset = OperatingPlacement(layout: surface, plan: .init(buttonsMode: false)).stateWordsInset
        let surfaceHeight = max(0, surface.controlSurface.height - footerHeight)
        let top = 10 * scale
        state = StateSlots(
            x: wordsInset, width: max(0, surface.width - 2 * wordsInset), scale: scale, practice: practice)
        let hintHeight = max(14, 18 * scale)
        hint = .init(x: 16, y: surfaceHeight - top - hintHeight, width: contentWidth, height: hintHeight)

        let readoutHeight = GuideSlots.readoutRows(scale) + (footerHeight > 0 ? 0 : 8)
        let gap = GuideSlots.gap
        let viewTop = state.detail.maxY + 8 * scale
        let room = hint.y - 8 * scale - viewTop - readoutHeight - 2 * gap
        let heightPerWidth = 1 / aboveAspect + 1 / behindAspect
        let width = max(0, min(surface.width - 112, room / heightPerWidth))
        let x = (surface.width - width) / 2
        let above = SurfaceLayout.Rect(x: x, y: viewTop, width: width, height: width / aboveAspect)
        let behind = SurfaceLayout.Rect(x: x, y: above.maxY + gap, width: width, height: width / behindAspect)
        guide = GuideSlots(
            above: above, behind: behind,
            readout: .init(x: 16, y: behind.maxY + gap, width: contentWidth, height: readoutHeight))
    }
}

extension GuideSlots {
    /// One view over the other and the read-outs under them, in the half for looking. The height decides their size;
    /// on the corner's side they keep clear of it.
    static func looking(
        _ panes: OperatingPanes, surface: SurfaceLayout, aboveAspect: Double, behindAspect: Double
    ) -> GuideSlots {
        let scale = surface.height / 874
        let pane = panes.looking
        let top = 10 * scale
        let readoutHeight = readoutRows(scale) + 8
        let room = pane.height - 2 * top - readoutHeight - 2 * gap
        let side = surface.sideInset(in: pane, from: pane.y + top, to: pane.maxY, atLeast: 16)
        let width = max(0, min(pane.width - 2 * side, room / (1 / aboveAspect + 1 / behindAspect)))
        let x = pane.x + (pane.width - width) / 2
        let above = SurfaceLayout.Rect(x: x, y: top, width: width, height: width / aboveAspect)
        let behind = SurfaceLayout.Rect(x: x, y: above.maxY + gap, width: width, height: width / behindAspect)
        return GuideSlots(
            above: above, behind: behind,
            readout: .init(x: pane.x + 16, y: behind.maxY + gap, width: pane.width - 32, height: readoutHeight))
    }
}

/// The phone modes on a screen in two halves while the phone moves the arm: the state and the view from above in the
/// left half, the view from behind and the read-outs in the right one, whichever hand holds the phone. Both views are
/// equally wide, on one scale, and start level, under the system's corner. Fixed, as `GuideLayout` is.
struct BothHalvesLayout {
    let state: StateSlots
    let guide: GuideSlots
    let hint: SurfaceLayout.Rect

    /// `footerHeight`: the bottom row's room, or the voice check's, whichever is more.
    init(
        placement: OperatingPlacement, panes: OperatingPanes, aboveAspect: Double, behindAspect: Double,
        practice: Bool, footerHeight: Double
    ) {
        let surface = placement.layout
        let scale = surface.height / 874
        let left = panes.left, right = panes.right
        let top = 10 * scale
        let gap = GuideSlots.gap
        state = StateSlots(
            x: left.x + placement.stateWordsInset, width: max(0, left.width - 2 * placement.stateWordsInset),
            scale: scale, practice: practice)
        let bottom = max(0, left.height - footerHeight)
        let hintHeight = max(14, 18 * scale)
        hint = .init(x: left.x + 16, y: bottom - top - hintHeight, width: left.width - 32, height: hintHeight)

        let underCorner = (surface.cornerKeepOut?.maxY ?? 0) - left.y
        let viewTop = max(state.detail.maxY + 8 * scale, underCorner)
        let readoutHeight = GuideSlots.readoutRows(scale) + 8
        let aboveRoom = hint.y - 8 * scale - viewTop
        let behindRoom = bottom - 8 * scale - viewTop - gap - readoutHeight
        // Scheme B's Open and Close stand in the outer margins, so the views leave as much there as on a phone.
        let width = max(0, min(left.width - 112, aboveRoom * aboveAspect, behindRoom * behindAspect))
        let above = SurfaceLayout.Rect(
            x: left.x + (left.width - width) / 2, y: viewTop, width: width, height: width / aboveAspect)
        let behind = SurfaceLayout.Rect(
            x: right.x + (right.width - width) / 2, y: viewTop, width: width, height: width / behindAspect)
        guide = GuideSlots(
            above: above, behind: behind,
            readout: .init(x: behind.x, y: behind.maxY + gap, width: width, height: readoutHeight))
    }
}
