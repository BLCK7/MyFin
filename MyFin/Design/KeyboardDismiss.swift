import SwiftUI
import UIKit

/// A tap anywhere outside a text field closes the keyboard (the number pad has no key for it) — on every
/// screen, sheet and alert of the window. The recognizer only watches: it never cancels, delays or blocks
/// touches, so the tapped button, row or picker still works in the same tap.
@MainActor
final class KeyboardDismissTap: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismissTap()
    static let name = "MyFinKeyboardDismiss"

    func install(on window: UIWindow) {
        guard !(window.gestureRecognizers ?? []).contains(where: { $0.name == Self.name }) else { return }
        let tap = UITapGestureRecognizer(target: self, action: #selector(handle(_:)))
        tap.name = Self.name
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
    }

    @objc private func handle(_ tap: UITapGestureRecognizer) {
        guard tap.state == .ended else { return }
        tap.view?.endEditing(true)
    }

    /// Taps on a text field or text view move the cursor / focus as usual.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var v = touch.view
        while let cur = v {
            if cur is UITextField || cur is UITextView || cur is UISearchBar { return false }
            v = cur.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// Put once at the root: attaches `KeyboardDismissTap` to the window the app lives in.
struct KeyboardDismissInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = WindowWatcher()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    final class WindowWatcher: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let w = window { KeyboardDismissTap.shared.install(on: w) }
        }
    }
}
