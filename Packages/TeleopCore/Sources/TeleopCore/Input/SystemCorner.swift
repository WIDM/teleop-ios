/// The corner of the screen the system keeps for itself on a phone with a side safe area (iPhone Duo: the pill with
/// the camera, the time and Wi-Fi). The system leaves that side's safe area free for a vertical bar and puts its pill
/// at the top of it; the bar region it offers starts under the pill. So the corner is that side's safe-area strip,
/// from the top of the screen to where the bar region starts.
public enum SystemCorner {
    /// - Parameters:
    ///   - safeLeft, safeRight: the side safe-area insets. A side with none has no corner.
    ///   - barTop: where the system's bar region on that side starts (`true`: the right side), or nil when the system
    ///     offers none (an older iOS, or no bar on that side).
    /// - Returns: the corner, or nil when there is none. Only one side has a pill; should both report one, the right
    ///   side's is taken.
    public static func rect(
        width: Double, safeLeft: Double, safeRight: Double, barTop: (_ onRight: Bool) -> Double?
    ) -> SurfaceLayout.Rect? {
        if safeRight > 0, let top = barTop(true), top > 0 {
            return SurfaceLayout.Rect(x: width - safeRight, y: 0, width: safeRight, height: top)
        }
        if safeLeft > 0, let top = barTop(false), top > 0 {
            return SurfaceLayout.Rect(x: 0, y: 0, width: safeLeft, height: top)
        }
        return nil
    }
}
