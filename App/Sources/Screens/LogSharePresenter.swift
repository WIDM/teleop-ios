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
    /// `moving`: the sheet is being presented or dismissed right now. UIKit ignores a second request then, so nothing
    /// is done until the move ends; the presenter asks again at that point.
    static func step(shown: URL?, open: URL?, moving: Bool = false) -> Step {
        if moving { return .nothing }
        if let shown, open == nil { return .present(shown) }
        if let open, shown != open { return .dismiss }
        return .nothing
    }

    /// Keeps the picture and the model together. It never trusts a single callback: every time something may have
    /// changed (a new value from the model, the end of a move, the sheet going away) it compares the copy the model
    /// wants now with the sheet on screen and does what is still missing.
    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        var wanted: URL?
        var ended: (URL) -> Void = { _ in }
        weak var controller: UIViewController?
        private var open: URL?
        private var moving = false

        func reconcile() {
            guard let controller else { return }
            switch LogSharePresenter.step(shown: wanted, open: open, moving: moving) {
            case .present(let url):
                // UIKit only warns and does nothing when it cannot present: no window yet, or another presentation
                // still moving. Ask first, so a copy that cannot come is given up on at once. (Asking afterwards
                // does not work: a share sheet is presented a moment later, so `presentedViewController` is still
                // nil right after `present`.)
                guard controller.view.window != nil, controller.presentedViewController == nil,
                    controller.transitionCoordinator == nil
                else {
                    open = url
                    finish(url)
                    return
                }
                let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                sheet.completionWithItemsHandler = { [weak self, weak sheet] _, _, _, _ in
                    // The handler also runs when the person only cancelled inside one of the sheet's items and the
                    // sheet stays up, so the sheet itself is asked once the system has settled.
                    DispatchQueue.main.async {
                        if sheet?.presentingViewController == nil { self?.finish(url) }
                    }
                }
                open = url
                moving = true
                controller.present(sheet, animated: true) { [weak self, weak sheet] in
                    // The delegate hears a swipe that sends the sheet away.
                    sheet?.presentationController?.delegate = self
                    self?.moving = false
                    self?.reconcile()
                }
            case .dismiss:
                guard let url = open else { return }
                guard controller.presentedViewController != nil else {
                    finish(url)
                    return
                }
                // A sheet already moving (the person swiped it or tapped outside) is left to finish: UIKit ignores a
                // dismiss then and never calls its completion. Once the move ends, the picture is compared again.
                if let transition = controller.transitionCoordinator {
                    transition.animate(alongsideTransition: nil) { [weak self] _ in
                        DispatchQueue.main.async { self?.reconcile() }
                    }
                    return
                }
                moving = true
                // The presenter closes everything it presented, also a screen the sheet opened on top of itself.
                controller.dismiss(animated: true) { [weak self] in
                    self?.moving = false
                    self?.finish(url)
                }
            case .nothing:
                break
            }
        }

        /// The sheet for `url` is gone. Safe to call twice.
        private func finish(_ url: URL) {
            guard open == url else { return }
            open = nil
            // Not asked for again from this copy: the model's next value says what is wanted now.
            if wanted == url { wanted = nil }
            ended(url)
            reconcile()
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            if let url = open { finish(url) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        context.coordinator.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.wanted = shown
        coordinator.ended = ended
        // Not in the view update itself: presenting there, or telling the model, is not allowed.
        DispatchQueue.main.async { [weak coordinator] in coordinator?.reconcile() }
    }
}
