/// The operating screen's zones in points (§2.2), from the screen size and safe-area insets. Origin top left, y down.
/// The views should draw exactly these rectangles and the input rules hit-test exactly these, so a band cannot be
/// drawn in one place and judged in another.
public struct SurfaceLayout: Equatable, Sendable {
    public struct Rect: Equatable, Sendable {
        public var x, y, width, height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        public var maxX: Double { x + width }
        public var maxY: Double { y + height }
        public func contains(x px: Double, y py: Double) -> Bool { px >= x && px < maxX && py >= y && py < maxY }
        /// The two share some area; rectangles that only touch along an edge do not.
        public func intersects(_ other: Rect) -> Bool {
            x < other.maxX && other.x < maxX && y < other.maxY && other.y < maxY
        }
        /// Grown by `by` on every side.
        public func outset(by d: Double) -> Rect {
            Rect(x: x - d, y: y - d, width: width + 2 * d, height: height + 2 * d)
        }
    }

    /// `systemCorner`: the system's own corner; a touch that begins there does nothing, as in the gap.
    public enum Zone: Equatable, Sendable {
        case bottomSafeArea, bottomBand, gap, systemCorner, gear, topBand, controlSurface
    }

    /// How far every control keeps from the system's corner.
    public static let systemCornerMarginPt = 8.0

    /// The radius of the glass's corners on an iPhone Duo's inner screen, as the iOS 27.1 simulator's device file gives
    /// it; no public API reports it.
    public static let innerScreenCornerRadiusPt = 55.0
    /// A screen whose shorter side is longer than this is an iPhone Duo's inner screen, whichever way it is turned.
    /// Every other iPhone's shorter side is 466 pt or less.
    public static let innerScreenShortSidePt = 600.0

    /// Scheme B halves, seen from the holding hand.
    public enum Side: Equatable, Sendable { case near, far, centre }

    public let width: Double
    public let height: Double
    /// Top of the screen to `safeTop + topBandExtraPt`.
    public let topBand: Rect
    /// The gear area at the top band's left end, below the status bar; it never starts the reset countdown. Never
    /// smaller than `gearMinPt` on a side.
    public let gear: Rect
    /// Where a touch counts as the gear's: from the screen's left edge to the gear's right end, and at least
    /// `gearMinPt` past the strip the edge-grip filter drops (`isAtSideEdge`), so that much of it can be pressed on
    /// every phone. With the system's corner on the left it starts at the gear.
    public let gearTouch: Rect
    public let controlSurface: Rect
    /// Keeps a resting thumb off STOP; touches here do nothing.
    public let gap: Rect
    /// `bottomBandPt` high, full width, ending where the bottom safe area begins.
    public let bottomBand: Rect
    /// The bottom safe area under the band, where the home indicator is and the system's swipe home begins. A touch
    /// that begins here does nothing, so leaving the app never stops the robot. Zero high on a phone without one.
    public let bottomSafeArea: Rect
    /// The corner the system keeps for itself at the top of a side safe area (`SystemCorner`), or nil on a phone
    /// without one. Nothing is drawn to be pressed within `systemCornerMarginPt` of it.
    public let systemCorner: Rect?
    /// The top safe-area inset.
    public let safeTop: Double
    public let pointsPerMm: Double
    public let edgeExclusionPt: Double
    public let sideDeadPt: Double

    /// `pointsPerMm` defaults to the reference device's. Zone sizes scale with the screen height (§2.2).
    public init(
        width: Double, height: Double, safeTop: Double, safeBottom: Double, systemCorner: Rect? = nil,
        pointsPerMm: Double? = nil, constants: InputConstants
    ) {
        let scale = height / constants.referenceHeightPt
        self.width = width
        self.height = height
        self.pointsPerMm = pointsPerMm ?? constants.referencePointsPerMm
        edgeExclusionPt = constants.edgeExclusionPt
        sideDeadPt = constants.sideDeadPt
        // The gear scales too, but never below its minimum, and the band always has room for it.
        let gearSide = max(constants.gearPt * scale, constants.gearMinPt)
        let topHeight = safeTop + max(constants.topBandExtraPt * scale, gearSide)
        let bandHeight = constants.bottomBandPt * scale
        let gapHeight = constants.gapPt * scale
        self.systemCorner = systemCorner
        self.safeTop = safeTop
        topBand = Rect(x: 0, y: 0, width: width, height: topHeight)
        let gearY = safeTop + (topHeight - safeTop - gearSide) / 2
        // On an iPhone Duo the gear is drawn past the strip the edge-grip filter drops, and on its inner screen past
        // the glass's rounded corner too. On every other phone it is drawn from the edge.
        let gearX = max(
            systemCorner == nil ? 0 : constants.edgeExclusionPt,
            Self.innerCornerInset(atY: gearY, width: width, height: height))
        var gear = Rect(x: gearX, y: gearY, width: gearSide, height: gearSide)
        // A corner on the left: the gear moves out of its way, to the right.
        if let keepOut = systemCorner?.outset(by: Self.systemCornerMarginPt), keepOut.intersects(gear) {
            gear.x = keepOut.maxX
        }
        self.gear = gear
        let cornerOnTheLeft = systemCorner.map { $0.x + $0.width / 2 < width / 2 } ?? false
        let touchX = cornerOnTheLeft ? gear.x : 0
        gearTouch = Rect(
            x: touchX, y: gear.y,
            width: max(gear.maxX, constants.edgeExclusionPt + constants.gearMinPt) - touchX, height: gear.height)
        bottomSafeArea = Rect(x: 0, y: height - safeBottom, width: width, height: safeBottom)
        bottomBand = Rect(x: 0, y: bottomSafeArea.y - bandHeight, width: width, height: bandHeight)
        gap = Rect(x: 0, y: bottomBand.y - gapHeight, width: width, height: gapHeight)
        controlSurface = Rect(x: 0, y: topHeight, width: width, height: max(0, gap.y - topHeight))
    }

    /// §2.2's judging order, with the bottom safe area first: bottom band, gap, the system's corner, top band (the
    /// gear area first), control surface.
    public func zone(x: Double, y: Double) -> Zone {
        if bottomSafeArea.height > 0, y >= bottomSafeArea.y { return .bottomSafeArea }
        if y >= bottomBand.y { return .bottomBand }
        if y >= gap.y { return .gap }
        if let systemCorner, systemCorner.contains(x: x, y: y) { return .systemCorner }
        if y < topBand.maxY { return gearTouch.contains(x: x, y: y) ? .gear : .topBand }
        return .controlSurface
    }

    /// How far the rounded corner of an iPhone Duo's inner screen reaches in from the left edge at `y`; 0 below the
    /// corner and on every other phone.
    static func innerCornerInset(atY y: Double, width: Double, height: Double) -> Double {
        let radius = innerScreenCornerRadiusPt
        guard min(width, height) > innerScreenShortSidePt, y < radius else { return 0 }
        let rise = radius - max(0, y)
        return radius - (radius * radius - rise * rise).squareRoot()
    }

    /// The edge-grip filter: a touch that begins this close to the left or right edge is ignored.
    public func isAtSideEdge(x: Double) -> Bool { x <= edgeExclusionPt || x >= width - edgeExclusionPt }

    /// Scheme B: which half a touch-down is in for the holding hand. The band of ± `sideDeadPt` around the centre is
    /// neither.
    public func side(x: Double, hand: Hand) -> Side {
        let fromCentre = x - width / 2
        if abs(fromCentre) <= sideDeadPt { return .centre }
        return (fromCentre > 0) == (hand == .right) ? .near : .far
    }

    /// A distance on the glass in millimetres.
    public func millimetres(_ points: Double) -> Double { points / pointsPerMm }

    // MARK: Keeping clear of the system's corner

    /// The system's corner grown by `systemCornerMarginPt`: no control may reach into it.
    public var cornerKeepOut: Rect? { systemCorner?.outset(by: Self.systemCornerMarginPt) }

    /// How far a row from `top` to `bottom` keeps from each side of `area` (the whole width by default): `inset`, or
    /// where the row is level with the corner and the corner reaches into `area`, the corner's width and its margin,
    /// on both sides alike so what is centred stays centred.
    public func sideInset(in area: Rect? = nil, from top: Double, to bottom: Double, atLeast inset: Double) -> Double {
        let left = area?.x ?? 0, right = area?.maxX ?? width
        guard let corner = systemCorner, let keepOut = cornerKeepOut, top < keepOut.maxY, bottom > keepOut.y,
            left < keepOut.maxX, right > keepOut.x
        else { return inset }
        let fromEdge = corner.x + corner.width / 2 > width / 2 ? right - keepOut.x : keepOut.maxX - left
        return max(inset, fromEdge)
    }

    /// A row across `area` (the whole width by default) from `y`, `height` high, kept `inset` from each side and clear
    /// of the corner.
    public func row(in area: Rect? = nil, y: Double, height: Double, inset: Double) -> Rect {
        let side = sideInset(in: area, from: y, to: y + height, atLeast: inset)
        return Rect(x: (area?.x ?? 0) + side, y: y, width: max(0, (area?.width ?? width) - 2 * side), height: height)
    }

    /// The top band's row right of the gear, below the status bar: the REC line, the reset hint, the link dot and the
    /// mode chip. It ends 12 pt from the right edge, or short of a corner on the right.
    public var topRow: Rect {
        let x = gear.maxX + 4
        let y = max(0, safeTop)
        let height = topBand.maxY - y
        var rowWidth = width - gear.maxX - 16
        if let keepOut = cornerKeepOut, keepOut.x > gear.maxX, keepOut.y < y + height, keepOut.maxY > y {
            rowWidth = min(rowWidth, keepOut.x - x)
        }
        return Rect(x: x, y: y, width: max(0, rowWidth), height: height)
    }

    /// How far the reset hint is drawn in from the top row's left end, so its words never stand where a touch is the
    /// gear's. 0 where the gear's touch area ends before the row.
    public var resetHintInset: Double {
        gearTouch.maxX > topRow.x ? gearTouch.maxX + 4 - topRow.x : 0
    }
}

/// Settings → Hand: which hand holds the phone. Scheme B closes the jaws on the half under its thumb.
public enum Hand: Equatable, Sendable { case right, left }
