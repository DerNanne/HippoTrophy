import SwiftUI

/// Pages side by side, each as wide as the row and touching the next, with `position` the page in
/// view and `dragged` how far the finger has moved the row off it. It takes
/// its width from what it is offered rather than from the pages, which are
/// many times wider together than the row.
struct PageRow: Layout {
    var position: CGFloat
    var dragged: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(position, dragged) }
        set { (position, dragged) = (newValue.first, newValue.second) }
    }

    private func pageWidth(_ proposal: ProposedViewSize, _ subviews: Subviews) -> CGFloat {
        if let width = proposal.width, width.isFinite { return width }
        return subviews.first?.sizeThatFits(.unspecified).width ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = pageWidth(proposal, subviews)
        let page = ProposedViewSize(width: width, height: proposal.height)
        let height = subviews.map { $0.sizeThatFits(page).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let page = ProposedViewSize(width: bounds.width, height: bounds.height)
        for (index, subview) in subviews.enumerated() {
            let x = bounds.minX + (CGFloat(index) - position) * bounds.width + dragged
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: page)
        }
    }
}

/// The drag that turns a `PageRow` while it lasts. Which way it went once it
/// got going is kept: only a sideways one moves the row, so a drag that
/// started as scrolling the list never pulls it along.
struct PageDrag {
    private var isSideways: Bool
    private var translation: CGFloat = 0

    /// How far the row is off its page for `drag`.
    static func offset(of drag: PageDrag?, in swipe: PageSwipe) -> CGFloat {
        guard let drag, drag.isSideways else { return 0 }
        return swipe.offset(for: drag.translation)
    }

    static func gesture(_ state: GestureState<PageDrag?>, in swipe: PageSwipe, onTurn: @escaping (Int) -> Void) -> some Gesture {
        // Measured on the screen: what is dragged moves along with the row, so
        // in its own space the finger would seem to cover half the way.
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating(state) { value, drag, _ in
                let moved = value.translation
                if drag == nil {
                    drag = PageDrag(isSideways: abs(moved.width) > abs(moved.height))
                }
                drag?.translation = moved.width
            }
            .onEnded { value in
                let moved = value.translation
                guard abs(moved.width) > abs(moved.height) else { return }
                onTurn(swipe.target(translation: moved.width, velocity: value.velocity.width))
            }
    }
}

/// Where in the row the shown page is. Each dot takes a tap on more than
/// itself, so a finger finds it. Hidden from VoiceOver, which turns the pages
/// with the header's adjustable action.
struct PageDots: View {
    let count: Int
    let shown: Int
    let onTurn: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { page in
                Circle()
                    .fill(page == shown ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                    .frame(width: 7, height: 7)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                    .onTapGesture { onTurn(page) }
            }
        }
        .accessibilityHidden(true)
    }
}
