import SwiftUI

/// The island that grows out of the notch. Closed, nothing is drawn; open, it holds the panel.
struct NotchRootView<Content: View>: View {
    let model: NotchModel
    @ViewBuilder var content: () -> Content

    static var spring: Animation { .spring(response: 0.28, dampingFraction: 0.86) }
    /// Closing glides in and never overshoots.
    static var closeSpring: Animation { .spring(response: 0.26, dampingFraction: 1) }

    var body: some View {
        let open = model.isOpen

        // The panel's content stays built at its full size; opening just reveals it through
        // the growing island, so nothing has to be created or laid out at the moment of opening.
        content()
            .padding(.horizontal, 12)
            .frame(width: model.openWidth + 24, height: model.openHeight, alignment: .top)
            .scaleEffect(open ? 1 : 0.96, anchor: .top)
            .allowsHitTesting(open)
            .modifier(IslandOutline(
                openness: open ? 1 : 0, openHeight: model.openHeight, openWidth: model.openWidth,
                closedWidth: model.closedWidth, closedHeight: model.closedHeight, behindNotch: model.geometry.hasNotch))
            .opacity(model.hiddenForFullscreen && !open ? 0 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(open ? Self.spring : Self.closeSpring, value: open)
            .animation(open ? Self.spring : Self.closeSpring, value: model.openHeight)
            .animation(.easeInOut(duration: 0.2), value: model.hiddenForFullscreen)
            .preferredColorScheme(.dark)
    }
}

/// The island's outline at every moment of an animation. Size, shoulders, corners and the fade of
/// the contents all come from one value, so they cannot drift apart from frame to frame.
///
/// There is no shadow: on a light window its grey rim would be the last thing left beside the notch.
struct IslandOutline: ViewModifier, Animatable {
    /// 0 is closed, 1 is open.
    var openness: CGFloat
    var openHeight: CGFloat
    let openWidth: CGFloat
    /// The notch, or the small pill shown where there is none.
    let closedWidth: CGFloat
    let closedHeight: CGFloat
    let behindNotch: Bool

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(openness, openHeight) }
        set { openness = newValue.first; openHeight = newValue.second }
    }

    /// The height runs a little ahead of the width near the closed end. So when the panel closes, its
    /// sides slip behind the notch first and the last thing seen is it pulling straight up. Were both
    /// to arrive together, the end would be two black slivers in the menu bar beside the notch.
    static func height(at openness: CGFloat) -> CGFloat {
        let rest = 1 - openness
        return openness + 3 * openness * rest * rest * rest
    }

    func body(content: Content) -> some View {
        // The closed end lies a little inside the notch, so the edges pass behind it still moving
        // instead of creeping the last few points in view.
        let shutWidth = behindNotch ? closedWidth - (openWidth - closedWidth) * 0.04 : closedWidth
        let shutHeight = behindNotch ? closedHeight - (openHeight - closedHeight) * 0.06 : closedHeight
        let width = max(0, shutWidth + (openWidth - shutWidth) * openness)
        let height = max(0, shutHeight + (openHeight - shutHeight) * Self.height(at: openness))
        let shutEar: CGFloat = behindNotch ? 0 : 6
        let ear = shutEar + (12 - shutEar) * openness
        let shape = IslandShape(ear: ear, bottomRadius: 13 + 9 * openness)
        // Safely behind the notch: draw nothing.
        let outOfSight = behindNotch && width < closedWidth - 4 && height < closedHeight - 2

        ZStack(alignment: .top) {
            shape.fill(Color.black)
            // Gone well before the island nears the notch.
            content.opacity(min(1, max(0, (openness - 0.45) / 0.4)))
        }
        .frame(width: max(0, width + ear * 2), height: height, alignment: .top)
        .clipShape(shape)
        .opacity(outOfSight ? 0 : 1)
    }
}
