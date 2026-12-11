import SwiftUI

struct DisableScrollBounce: UIViewRepresentable {
    func makeUIView(context: Context) -> ProbeView {
        ProbeView()
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.updateScrollView()
    }

    final class ProbeView: UIView {
        private weak var scrollView: UIScrollView?
        private var previousBounce = true

        override func didMoveToWindow() {
            super.didMoveToWindow()
            updateScrollView()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateScrollView()
        }

        func updateScrollView() {
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) {
                ancestor = view.superview
            }
            let current = ancestor as? UIScrollView
            guard current !== scrollView else { return }
            restore()
            guard let current else { return }
            previousBounce = current.bounces
            scrollView = current
            current.bounces = false
        }

        func restore() {
            scrollView?.bounces = previousBounce
            scrollView = nil
        }
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) {
        view.restore()
    }
}
