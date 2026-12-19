import SwiftUI

/// The island that grows out of the notch. Closed it is plain black; open it holds the panel.
struct NotchRootView<Content: View>: View {
    let model: NotchModel
    @ViewBuilder var content: () -> Content

    /// Snappy to open, a little quicker to close.
    static var spring: Animation { .spring(response: 0.28, dampingFraction: 0.86) }
    /// Closing never overshoots.
    static var closeSpring: Animation { .spring(response: 0.22, dampingFraction: 1) }

    var body: some View {
        let open = model.isOpen
        let nudged = model.pulse && !open
        let closed = model.closedIsland
        let ear: CGFloat = open ? 12 : (nudged ? 6 : closed.ear)
        let bottom: CGFloat = open ? 22 : (nudged && model.geometry.hasNotch ? 10 : closed.bottom)
        let width = (open ? model.openWidth : (nudged ? model.closedWidth + 26 : closed.width)) + ear * 2
        let height = open ? model.openHeight : (nudged ? model.closedHeight + 3 : closed.height)
        let shape = IslandShape(ear: ear, bottomRadius: bottom)

        ZStack(alignment: .top) {
            shape.fill(Color.black)
            // The panel's content stays built at its full size; opening just reveals it through
            // the growing island, so nothing has to be created or laid out at the moment of opening.
            content()
                .padding(.horizontal, 12)
                .frame(width: model.openWidth + 24, height: model.openHeight, alignment: .top)
                // Gone before the island reaches the notch.
                .animation(open ? Self.spring : .easeOut(duration: 0.1)) { $0.opacity(open ? 1 : 0) }
                .scaleEffect(open ? 1 : 0.96, anchor: .top)
                .allowsHitTesting(open)
        }
        .frame(width: width, height: height, alignment: .top)
        .clipShape(shape)
        .background(
            shape.fill(Color.black)
                .shadow(color: .black.opacity(0.45), radius: 20, y: 8)
                .animation(open ? Self.spring : .easeOut(duration: 0.07)) { $0.opacity(open ? 1 : 0) }
        )
        .animation(nil) { $0.opacity(model.resting && model.geometry.hasNotch ? 0 : 1) }
        .opacity(model.hiddenForFullscreen && !open ? 0 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(open ? Self.spring : Self.closeSpring, value: open)
        .animation(open ? Self.spring : Self.closeSpring, value: height)
        .animation(.spring(response: 0.28, dampingFraction: 0.55), value: model.pulse)
        .animation(.easeInOut(duration: 0.2), value: model.hiddenForFullscreen)
        .preferredColorScheme(.dark)
    }
}
