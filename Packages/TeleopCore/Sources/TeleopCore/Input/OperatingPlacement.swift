/// Where the operating screen puts what a finger can press, beyond the zones: the state strip and the pad in buttons
/// mode, the fine panel and its pad, the wide release or reconnect button, the bottom row's buttons, and how far the
/// state words keep from the sides. The screen draws from these rectangles and the tests check them, so a control
/// cannot be drawn in one place and checked in another. All in the operating screen's coordinates.
///
/// On a screen in two halves (`OperatingPanes`) all of it goes into the half with the controls, laid out there as on a
/// phone of that width, but for the voice row: it takes the other half's bottom edge while a hold can start.
public struct OperatingPlacement: Equatable, Sendable {
    public typealias Rect = SurfaceLayout.Rect

    /// The wide button under the state: one or the other, never both.
    public enum WideButton: Equatable, Sendable, CaseIterable { case release, reconnect }

    /// Where the guide's two views go. It changes only on a screen in two halves.
    public enum GuidePlace: Equatable, Sendable {
        /// Under the state words, one view over the other: every phone held upright.
        case column
        /// One over the other in the half for looking, while the other half is for pressing or for reading what to do.
        case looking
        /// One view in each half, from above on the left: the phone itself moves the arm and no control is in the way.
        case bothHalves
    }

    /// What the screen shows, as far as it decides where things go.
    public struct Plan: Equatable, Sendable {
        public var buttonsMode: Bool
        /// Buttons mode: the state strip's height, before it is cut to the control surface.
        public var stripHeight: Double
        public var wideButton: WideButton?
        /// The phone modes: the fine panel is open. Ignored while reconnect is offered, which is drawn above it.
        public var precisionPanelOpen: Bool
        /// The phone modes: the link is up, so the bottom row (the fine panel's entry button) shows.
        public var linkUp: Bool
        /// The phone modes: the hidden axis control (`-voiceEntry YES`) is drawn in the bottom row.
        public var voiceEntry: Bool
        public var nearSideIsRight: Bool
        /// The phone modes: the state takes several lines and the arm cannot be moved (stopped, not connected). On a
        /// screen in two halves the words then get the controls' half and the guide leaves it.
        public var stateNeedsRoom: Bool

        public init(
            buttonsMode: Bool, stripHeight: Double = 0, wideButton: WideButton? = nil, precisionPanelOpen: Bool = false,
            linkUp: Bool = true, voiceEntry: Bool = false, nearSideIsRight: Bool = true,
            stateNeedsRoom: Bool = false
        ) {
            self.buttonsMode = buttonsMode
            self.stripHeight = stripHeight
            self.wideButton = wideButton
            self.precisionPanelOpen = precisionPanelOpen
            self.linkUp = linkUp
            self.voiceEntry = voiceEntry
            self.nearSideIsRight = nearSideIsRight
            self.stateNeedsRoom = stateNeedsRoom
        }
    }

    /// One thing a finger can press, named for a failure message.
    public struct Target: Equatable, Sendable {
        public var name: String
        public var rect: Rect

        public init(name: String, rect: Rect) {
            self.name = name
            self.rect = rect
        }
    }

    public let layout: SurfaceLayout
    public let plan: Plan
    /// The screen's halves, or nil where it is one column.
    public let panes: OperatingPanes?
    public let guidePlace: GuidePlace
    /// Buttons mode: the state strip at the top of the control surface (§3.2).
    public let strip: Rect?
    /// The pad's space: under the strip in buttons mode, the fine panel in the phone modes; nil when neither shows.
    public let pad: Rect?
    /// The pad's controls, in the pad's own coordinates.
    public let padLayout: ButtonPadLayout?
    /// The fine panel, while it is open in a phone mode.
    public let precisionPanel: Rect?
    public let wideButton: Rect?
    /// The phone modes' bottom row: the fine panel's entry button, and the hidden axis control.
    public let precisionOpen: Rect?
    public let voiceAxis: Rect?
    /// The bottom row's other slot, beside the fine panel's entry button: voice fine control's microphone, the voice
    /// check's buttons or the hidden axis control, whichever shows. Nil while the bottom row does not show.
    public let voiceRow: Rect?
    /// What the voice check's card spans above that row: the control surface, or the half the row is in.
    public let voiceColumn: Rect
    /// The space the state words are laid out in, from its top.
    public let stateWords: Rect
    /// How far the state words keep from each side of it: 16 pt, or clear of the system's corner when they start
    /// level with it.
    public let stateWordsInset: Double

    public init(layout: SurfaceLayout, plan: Plan) {
        self.layout = layout
        self.plan = plan
        let panes = OperatingPanes(layout: layout, nearSideIsRight: plan.nearSideIsRight)
        self.panes = panes
        let cs = panes?.controls ?? layout.controlSurface
        let scale = layout.height / 874
        let wideHeight = Self.wideButtonHeight(scale: scale)
        var strip: Rect?
        var pad: Rect?
        var panel: Rect?
        var wide: Rect?
        var precisionOpen: Rect?
        var voiceRow: Rect?
        if plan.buttonsMode {
            let s = Rect(x: cs.x, y: cs.y, width: cs.width, height: min(plan.stripHeight, cs.height))
            strip = s
            pad = Rect(x: cs.x, y: s.maxY, width: cs.width, height: cs.maxY - s.maxY)
            if plan.wideButton != nil {
                wide = layout.row(in: cs, y: s.maxY - 8 * scale - wideHeight, height: wideHeight, inset: 16)
            }
        } else if plan.wideButton == .reconnect || (plan.wideButton == .release && !plan.precisionPanelOpen) {
            // Reconnect is drawn above the fine panel too: it is the one way on while the simulator is not responding.
            wide = layout.row(in: cs, y: cs.maxY - 10 * scale - wideHeight, height: wideHeight, inset: 16)
        } else if plan.precisionPanelOpen {
            let height = min(400.0, cs.height - 64)
            panel = Rect(x: cs.x, y: cs.maxY - height, width: cs.width, height: height)
            pad = panel
        } else if plan.linkUp {
            // At the screen's outer edge, where the holding hand's thumb is.
            let openX = panes?.controlsOnRight == false ? cs.x + 16 : cs.maxX - 144
            precisionOpen = Rect(x: openX, y: cs.maxY - 52, width: 128, height: 44)
            if let panes, !plan.stateNeedsRoom {
                voiceRow = Rect(x: panes.looking.x + 16, y: cs.maxY - 52, width: panes.looking.width - 32, height: 44)
            } else {
                let rowX = panes?.controlsOnRight == false ? cs.x + 160 : cs.x + 16
                voiceRow = Rect(x: rowX, y: cs.maxY - 52, width: max(100, cs.width - 176), height: 44)
            }
        }
        self.strip = strip
        self.pad = pad
        precisionPanel = panel
        wideButton = wide
        self.precisionOpen = precisionOpen
        self.voiceRow = voiceRow
        voiceAxis = plan.voiceEntry ? voiceRow : nil
        voiceColumn = plan.stateNeedsRoom ? cs : panes?.looking ?? cs
        padLayout = pad.map { pad in
            ButtonPadLayout.make(
                width: pad.width, height: pad.height, nearSideIsRight: plan.nearSideIsRight,
                keepOut: layout.cornerKeepOut.map {
                    PadRect(x: $0.x - pad.x, y: $0.y - pad.y, width: $0.width, height: $0.height)
                })
        }
        var words = strip ?? cs
        if let panes {
            let pressing = plan.buttonsMode || panel != nil || wide != nil || plan.stateNeedsRoom
            guidePlace = pressing ? .looking : .bothHalves
            if !pressing { words = panes.left }
        } else {
            guidePlace = .column
        }
        stateWords = words
        stateWordsInset = layout.sideInset(in: words, from: words.y, to: words.maxY, atLeast: 16)
    }

    /// The release and reconnect buttons' height: a hold the operator needs while stopped, never under 60 pt.
    public static func wideButtonHeight(scale: Double) -> Double { max(60, 60 * scale) }

    /// The not-connected word's button, which opens Connect (§7.2), around where the words are drawn.
    public func connectButton(around words: Rect) -> Rect {
        let height = max(60, words.height + 16)
        return layout.row(
            in: panes?.controls, y: words.y + words.height / 2 - height / 2, height: height, inset: 16)
    }

    /// Everything a finger can press that this placement decides, in the screen's coordinates, and the column the
    /// state words are laid out in. `words`: where the not-connected word is drawn, when it shows.
    public func targets(words: Rect? = nil) -> [Target] {
        var all = [
            Target(name: "gear", rect: layout.gear),
            Target(name: "top row (REC line, reset hint, link dot, mode chip)", rect: layout.topRow),
        ]
        all.append(
            Target(
                name: "state words",
                rect: Rect(
                    x: stateWords.x + stateWordsInset, y: stateWords.y,
                    width: max(0, stateWords.width - 2 * stateWordsInset), height: stateWords.height)))
        if let words { all.append(Target(name: "connect word", rect: connectButton(around: words))) }
        if let wideButton {
            all.append(Target(name: plan.wideButton == .reconnect ? "reconnect" : "release", rect: wideButton))
        }
        if let precisionOpen { all.append(Target(name: "fine panel entry", rect: precisionOpen)) }
        if let voiceRow { all.append(Target(name: "voice row", rect: voiceRow)) }
        if let pad, let padLayout {
            func onScreen(_ r: PadRect) -> Rect {
                Rect(x: pad.x + r.x, y: pad.y + r.y, width: r.width, height: r.height)
            }
            let area = precisionPanel == nil ? "pad" : "fine panel"
            for button in ButtonID.allCases {
                if let rect = padLayout.buttons[button] {
                    all.append(Target(name: "\(area) \(button)", rect: onScreen(rect)))
                }
            }
            if precisionPanel == nil {
                all.append(Target(name: "pad Fine | Coarse", rect: onScreen(padLayout.speedSwitch)))
            } else {
                all.append(Target(name: "fine panel page switch", rect: onScreen(padLayout.fineSegment)))
                all.append(Target(name: "fine panel close", rect: onScreen(padLayout.coarseSegment)))
            }
        }
        return all
    }
}
