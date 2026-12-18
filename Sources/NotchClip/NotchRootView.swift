import SwiftUI

/// The island that grows out of the notch. Closed it is plain black; open it holds the panel.
struct NotchRootView<Content: View>: View {
    let model: NotchModel
    @ViewBuilder var content: () -> Content

    var body: some View {
        let open = model.isOpen
        let ear: CGFloat = open ? 12 : 6
        let bottom: CGFloat = open ? 20 : (model.geometry.hasNotch ? 10 : 13)
        let pulseExtra: CGFloat = (model.pulse && !open) ? 26 : 0
        let width = (open ? model.openWidth : model.closedWidth + pulseExtra) + ear * 2
        let height = open ? model.openHeight : model.closedHeight + (pulseExtra > 0 ? 3 : 0)
        let shape = IslandShape(ear: ear, bottomRadius: bottom)

        ZStack(alignment: .top) {
            shape.fill(Color.black)
            if open {
                content()
                    .padding(.top, model.geometry.notchHeight)
                    .padding(.horizontal, ear)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .frame(width: width, height: height, alignment: .top)
        .clipShape(shape)
        .background(
            shape.fill(Color.black)
                .shadow(color: .black.opacity(open ? 0.5 : 0), radius: 16, y: 6)
        )
        .opacity(model.hiddenForFullscreen && !open ? 0 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: open)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: height)
        .animation(.spring(response: 0.28, dampingFraction: 0.55), value: model.pulse)
        .animation(.easeInOut(duration: 0.2), value: model.hiddenForFullscreen)
        .preferredColorScheme(.dark)
    }
}
