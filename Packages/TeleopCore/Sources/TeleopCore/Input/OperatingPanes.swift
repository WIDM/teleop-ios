/// The operating screen in two halves, on a screen too wide for it to be one column: an iPhone Duo's inner screen. One
/// half holds what a finger presses, on the holding hand's side; the other is for looking. The fold runs down the
/// middle, and neither half comes within `foldMarginPt` of it, so nothing to be pressed lies on it. The bands and STOP
/// are no part of this: they run across the whole screen, as everywhere.
public struct OperatingPanes: Equatable, Sendable {
    public typealias Rect = SurfaceLayout.Rect

    /// A screen wider than this is laid out in halves. Every phone held upright is far under it, and half of it is
    /// still as wide as a small phone.
    public static let minimumScreenWidthPt = 700.0
    /// How far each half keeps from the fold.
    public static let foldMarginPt = 8.0

    /// The control surface's halves, in the operating screen's coordinates.
    public let left: Rect
    public let right: Rect
    public let controlsOnRight: Bool

    /// Nil on a screen that is one column.
    public init?(layout: SurfaceLayout, nearSideIsRight: Bool) {
        guard layout.width > Self.minimumScreenWidthPt else { return nil }
        let cs = layout.controlSurface
        let width = cs.width / 2 - Self.foldMarginPt
        left = Rect(x: cs.x, y: cs.y, width: width, height: cs.height)
        right = Rect(x: cs.maxX - width, y: cs.y, width: width, height: cs.height)
        controlsOnRight = nearSideIsRight
    }

    /// The half with everything a finger presses.
    public var controls: Rect { controlsOnRight ? right : left }
    /// The half for looking. A hand that holds the phone there may rest its thumb on it.
    public var looking: Rect { controlsOnRight ? left : right }
}
