import SwiftUI

/// The content shown in the notch panel.
struct PanelView: View {
    var body: some View {
        Text("NotchClip")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white.opacity(0.7))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
