import SwiftUI

/// The island that grows out of the notch. Closed it is plain black; open it holds the panel.
struct NotchRootView<Content: View>: View {
    let model: NotchModel
    @ViewBuilder var content: () -> Content

    /// Snappy to open, a little quicker to close.
    static var spring: Animation { .spring(response: 0.28, dampingFraction: 0.86) }
    /// Closing never overshoots.
    static var closeSpring: Animation { .spring(response: 0.2, dampingFraction: 1) }
    static var nudgeSpring: Animation { .spring(response: 0.28, dampingFraction: 0.55) }

    var body: some View {
        let open = model.isOpen

        // The panel's content stays built at its full size; opening just reveals it through
        // the growing island, so nothing has to be created or laid out at the moment of opening.
        content()
            .padding(.horizontal, 12)
            .frame(width: model.openWidth + 24, height: model.openHeight, alignment: .top)
            // Gone before the island reaches the notch.
            .animation(open ? Self.spring : .easeOut(duration: 0.1)) { $0.opacity(open ? 1 : 0) }
            .scaleEffect(open ? 1 : 0.96, anchor: .top)
            .allowsHitTesting(open)
            .modifier(IslandOutline(
                openness: open ? 1 : 0, nudge: model.pulse && !open ? 1 : 0, openHeight: model.openHeight,
                openWidth: model.openWidth, closed: model.closedIsland, nudged: model.nudgedIsland, shadowShown: open))
            .animation(nil) { $0.opacity(model.resting && model.geometry.hasNotch ? 0 : 1) }
            .opacity(model.hiddenForFullscreen && !open ? 0 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(open ? Self.spring : Self.closeSpring, value: open)
            .animation(open ? Self.spring : Self.closeSpring, value: model.openHeight)
            .animation(Self.nudgeSpring, value: model.pulse)
            .animation(.easeInOut(duration: 0.2), value: model.hiddenForFullscreen)
            .preferredColorScheme(.dark)
    }
}

/// The island's outline at every moment of an animation. Width, height, shoulders and corners all
/// come from one value, so they cannot drift apart from frame to frame.
struct IslandOutline: ViewModifier, Animatable {
    var openness: CGFloat
    var nudge: CGFloat
    var openHeight: CGFloat
    let openWidth: CGFloat
    let closed: IslandSize
    let nudged: IslandSize
    let shadowShown: Bool

    nonisolated var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(openness, AnimatablePair(nudge, openHeight)) }
        set { openness = newValue.first; nudge = newValue.second.first; openHeight = newValue.second.second }
    }

    /// The height runs a little ahead of the width near the closed end. So when the panel closes, its
    /// sides slip behind the notch first and the last thing seen is it pulling straight up. Were both
    /// to arrive together, the end would be two black slivers in the menu bar beside the notch.
    static func height(at openness: CGFloat) -> CGFloat {
        let rest = 1 - openness
        return openness + 3 * openness * rest * rest * rest
    }

    var size: IslandSize {
        func mix(_ shut: CGFloat, _ open: CGFloat, _ amount: CGFloat, _ nudged: CGFloat) -> CGFloat {
            shut + (open - shut) * amount + (nudged - shut) * nudge
        }
        return IslandSize(width: max(0, mix(closed.width, openWidth, openness, nudged.width)),
                          height: max(0, mix(closed.height, openHeight, Self.height(at: openness), nudged.height)),
                          ear: mix(closed.ear, 12, openness, nudged.ear),
                          bottom: mix(closed.bottom, 22, openness, nudged.bottom))
    }

    func body(content: Content) -> some View {
        let size = self.size
        let shape = IslandShape(ear: size.ear, bottomRadius: size.bottom)
        ZStack(alignment: .top) {
            shape.fill(Color.black)
            content
        }
        .frame(width: max(0, size.width + size.ear * 2), height: size.height, alignment: .top)
        .clipShape(shape)
        .background(
            shape.fill(Color.black)
                .shadow(color: .black.opacity(0.45), radius: 20, y: 8)
                .animation(shadowShown ? NotchRootView<EmptyView>.spring : .easeOut(duration: 0.07)) { $0.opacity(shadowShown ? 1 : 0) }
        )
    }
}

struct IslandSize {
    var width: CGFloat, height: CGFloat, ear: CGFloat, bottom: CGFloat
}
