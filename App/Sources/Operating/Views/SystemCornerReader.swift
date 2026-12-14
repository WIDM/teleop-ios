import SwiftUI
import TeleopCore
import UIKit

/// Reads the corner the system keeps for itself at the top of a side safe area (iPhone Duo: the pill with the camera,
/// the time and Wi-Fi) and reports it in this view's coordinates, nil where there is none. Put it behind a view that
/// covers the whole screen, so its coordinates are the screen's.
struct SystemCornerReader: UIViewRepresentable {
    let onChange: (SurfaceLayout.Rect?) -> Void

    func makeUIView(context: Context) -> CornerView {
        let view = CornerView()
        view.isUserInteractionEnabled = false
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: CornerView, context: Context) {
        view.onChange = onChange
        view.report()
    }

    final class CornerView: UIView {
        var onChange: ((SurfaceLayout.Rect?) -> Void)?
        private var last: SurfaceLayout.Rect??

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        func report() {
            let corner = read()
            guard last != .some(corner) else { return }
            last = .some(corner)
            // Never inside a SwiftUI update: the model it reaches redraws the screen.
            DispatchQueue.main.async { [weak self] in self?.onChange?(corner) }
        }

        private func read() -> SurfaceLayout.Rect? {
            guard window != nil, bounds.width > 0 else { return nil }
            let insets = safeAreaInsets
            return SystemCorner.rect(
                width: Double(bounds.width), safeLeft: Double(insets.left), safeRight: Double(insets.right),
                barTop: { barTop(onRight: $0) })
        }

        /// Where the system's vertical bar region on that side starts; the pill takes the side strip above it.
        private func barTop(onRight: Bool) -> Double? {
            #if compiler(>=6.4)
            if #available(iOS 27.1, *) {
                let guide = layoutGuide(for: .bar(onEdge: onRight ? .right : .left, extent: Self.barExtent))
                let frame = guide.layoutFrame
                return frame.isEmpty ? nil : Double(frame.minY)
            }
            #endif
            return nil
        }

        /// Any width inside the side safe area gives the same top; 60 is what the measurements used.
        private static let barExtent: CGFloat = 60
    }
}
