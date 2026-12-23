import SwiftUI
import UIKit

/// Reports the fold's state for the phone's record, from iOS 27.1 on. It draws nothing and takes no touch.
/// An iPhone that does not fold may report a closed hinge at 0 degrees, so the report must never decide anything.
struct HingeReader: UIViewRepresentable {
    let onChange: (HingeReading) -> Void

    final class Coordinator {
        var onChange: (HingeReading) -> Void = { _ in }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        context.coordinator.onChange = onChange
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            let coordinator = context.coordinator
            view.addInteraction(
                UIHingeInteraction { _, update in coordinator.onChange(Self.reading(update.hinge)) })
        }
        #endif
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.onChange = onChange }

    #if compiler(>=6.4)
    @available(iOS 27.1, *)
    @MainActor private static func reading(_ hinge: UIHinge?) -> HingeReading {
        guard let hinge else { return .absent }
        return .state(name(hinge.status), degrees: Double(hinge.angle) * 180 / .pi)
    }

    @available(iOS 27.1, *)
    nonisolated static func name(_ status: UIHinge.Status) -> String {
        switch status {
        case .closed: return "closed"
        case .partiallyOpen: return "partially_open"
        case .fullyOpen: return "fully_open"
        case .unknown: return "unknown"
        @unknown default: return "other"
        }
    }
    #endif
}
