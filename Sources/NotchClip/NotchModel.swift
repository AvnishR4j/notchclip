import AppKit
import NotchClipCore
import Observation

/// Shared state for the notch island and its panel.
@MainActor
@Observable
final class NotchModel {
    var geometry = NotchGeometry.placeholder
    var isOpen = false
    var pulse = false
    var hiddenForFullscreen = false
    var query = ""
    var filter: ClipFilter = .all
    var toast: Toast?
    var copiedID: UUID?

    enum Toast: Equatable {
        case copied
        case cleared(count: Int)
    }

    static let openWidth: CGFloat = 720
    static let contentHeight: CGFloat = 268
    /// Room around the island inside the panel for its shadow.
    static let margin: CGFloat = 24

    var openHeight: CGFloat { geometry.notchHeight + Self.contentHeight }

    /// The closed island is a few points wider than the notch so its edges are hidden.
    var closedWidth: CGFloat { geometry.hasNotch ? geometry.notchWidth + 8 : geometry.notchWidth }
    var closedHeight: CGFloat { geometry.hasNotch ? geometry.notchHeight : 26 }
}
