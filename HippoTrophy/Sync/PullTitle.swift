import SwiftUI
import UIKit

/// The words under the wheel of a list that is pulled down. SwiftUI draws the
/// wheel of `refreshable` and has no way to say anything beside it; the
/// `UIRefreshControl` behind it has, and makes the room for it. Where there
/// is none to be found, the wheel turns without words.
struct PullTitle: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> Finder { Finder() }
    func updateUIView(_ finder: Finder, context: Context) { finder.text = text }

    /// Lies behind the list and looks for its control from there.
    final class Finder: UIView {
        var text = "" {
            didSet { if text != oldValue { show() } }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Not made from a storyboard") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // The list beside it gets its control in the same pass.
            if window != nil { DispatchQueue.main.async { [weak self] in self?.show() } }
        }

        private func show() {
            guard let control = nearestControl else { return }
            // New words on a list that is held down come out faded, wheel and
            // all, as if it had only been pulled halfway.
            let shown = control.isRefreshing ? Self.views(in: control).map { ($0, $0.alpha) } : []
            defer {
                if !shown.isEmpty { control.layoutIfNeeded() }
                for (view, alpha) in shown { view.alpha = alpha }
            }
            control.attributedTitle = NSAttributedString(string: text, attributes: [
                .font: UIFont.preferredFont(forTextStyle: .footnote),
                .foregroundColor: UIColor.secondaryLabel,
            ])
        }

        /// The closest around it: the lists of the other tabs are further off.
        private var nearestControl: UIRefreshControl? {
            var place = superview
            while let here = place {
                if let control = Self.control(in: here) { return control }
                place = here.superview
            }
            return nil
        }

        private static func views(in view: UIView) -> [UIView] {
            view.subviews.flatMap { [$0] + views(in: $0) }
        }

        private static func control(in view: UIView) -> UIRefreshControl? {
            if let control = (view as? UIScrollView)?.refreshControl { return control }
            for child in view.subviews {
                if let control = control(in: child) { return control }
            }
            return nil
        }
    }
}
