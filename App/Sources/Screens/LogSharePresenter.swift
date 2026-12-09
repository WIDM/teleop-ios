import SwiftUI
import UIKit

/// Shows the system share sheet for the copy of the record that `AppModel` wants on screen, and closes it when the model
/// no longer does (the arm can move again, or Settings was left). It sits in the background of `RootView`, outside the
/// screens the language change rebuilds, takes no room and receives no touch. `RootView` reads `model.logShareShown`
/// in its own body and passes it in, so a change of it reaches `updateUIViewController`.
struct LogSharePresenter: UIViewControllerRepresentable {
    /// The copy the model wants on screen now, if any.
    let shown: URL?
    /// The sheet for this copy went, or never came.
    let ended: (URL) -> Void

    enum Step: Equatable { case present(URL), dismiss, nothing }

    /// `shown`: the copy the model wants on screen. `open`: the copy of the sheet this presenter has open, if any.
    static func step(shown: URL?, open: URL?) -> Step {
        if let shown, open == nil { return .present(shown) }
        if let open, shown != open { return .dismiss }
        return .nothing
    }

    final class Coordinator {
        var open: URL?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        let ended = ended
        let step = Self.step(shown: shown, open: coordinator.open)
        // Not in the view update itself: presenting there, or telling the model, is not allowed.
        DispatchQueue.main.async { [weak controller] in
            guard let controller else { return }
            switch step {
            case .present(let url):
                let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                sheet.completionWithItemsHandler = { [weak coordinator] _, _, _, _ in
                    if coordinator?.open == url { coordinator?.open = nil }
                    ended(url)
                }
                coordinator.open = url
                controller.present(sheet, animated: true)
                // UIKit only warns and never calls the handler when it cannot present (no window, or another
                // presentation still moving).
                if controller.presentedViewController !== sheet {
                    coordinator.open = nil
                    ended(url)
                }
            case .dismiss:
                controller.presentedViewController?.dismiss(animated: true)
            case .nothing:
                break
            }
        }
    }
}
