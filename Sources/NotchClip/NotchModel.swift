import AppKit
import NotchClipCore
import Observation

/// Shared state for the notch island and its panel.
@MainActor
@Observable
final class NotchModel {
    var geometry = NotchGeometry.placeholder
    var isOpen = false
    var hiddenForFullscreen = false
    /// Cards rise in when the panel opens; they're reset quietly after it has closed,
    /// so closing animates only the island.
    var cardsShown = false

    /// Search appears only on demand: typing, or the magnifier in the left ear.
    var searchActive = false
    var query = "" { didSet { if query != oldValue { selection.clear() } } }
    /// The icon filter row, shown from the right ear.
    var filterRowOpen = false
    var filter: ClipFilter = .all { didSet { if filter != oldValue { selection.clear() } } }
    /// Keyboard selection (arrow keys).
    var selectedID: UUID?
    var copiedID: UUID?
    /// Cards picked with Shift- or Command-click, to drag or copy together.
    /// Showing other cards drops the picks, so nothing hidden is ever taken along.
    var selection = ClipSelection()
    /// All picked cards were just copied.
    var copiedSelection = false
    /// A drag out of the panel is under way.
    var dragging = false
    /// Number of items in a clear that can still be undone.
    var pendingUndoCount: Int?

    /// The history the panel shows; its contents decide how tall the open panel is.
    @ObservationIgnored weak var store: HistoryStore?

    // Layout, in points.
    static let cardSize = CGSize(width: 112, height: 104)
    static let pinnedRowHeight: CGFloat = 26
    static let searchLineHeight: CGFloat = 20
    static let filterRowHeight: CGFloat = 24
    static let emptyHeight: CGFloat = 64
    static let rowSpacing: CGFloat = 10
    static let topPadding: CGFloat = 2
    static let bottomPadding: CGFloat = 12
    static let sidePadding: CGFloat = 12
    /// Room around the island inside the panel for its shadow.
    static let margin: CGFloat = 30

    /// About a third of the screen width, at most 520 pt.
    var openWidth: CGFloat { min(520, max(400, (geometry.screenFrame.width * 0.36).rounded())) }

    /// What the panel shows, pinned first, in display order.
    var visibleItems: [ClipItem] {
        let visible = (store?.items ?? []).filter { HistoryLogic.matches($0, query: query, filter: filter) }
        return visible.filter(\.pinned) + visible.filter { !$0.pinned }
    }

    /// Height of the content below the notch strip: it hugs what's actually shown.
    var contentHeight: CGFloat {
        let visible = visibleItems
        return Self.contentHeight(search: searchActive, filters: filterRowOpen,
                                  hasPinned: visible.contains(where: \.pinned), hasRecent: visible.contains { !$0.pinned })
    }

    static func contentHeight(search: Bool, filters: Bool, hasPinned: Bool, hasRecent: Bool) -> CGFloat {
        var rows: [CGFloat] = []
        if search { rows.append(searchLineHeight) }
        if filters { rows.append(filterRowHeight) }
        if hasPinned { rows.append(pinnedRowHeight) }
        rows.append(hasRecent ? cardSize.height : emptyHeight)
        return topPadding + rows.reduce(0, +) + CGFloat(rows.count - 1) * rowSpacing + bottomPadding
    }

    var openHeight: CGFloat { geometry.notchHeight + contentHeight }
    /// The tallest the panel can get, used to size its window.
    var maxOpenHeight: CGFloat {
        geometry.notchHeight + Self.contentHeight(search: true, filters: true, hasPinned: true, hasRecent: true)
    }

    /// The notch itself, or the size of the small pill shown where there is none.
    var closedWidth: CGFloat { geometry.notchWidth }
    var closedHeight: CGFloat { geometry.hasNotch ? geometry.notchHeight : 26 }

    /// Clears the transient state when the panel closes.
    func resetTransientState() {
        searchActive = false
        query = ""
        // The filter row and chosen filter are kept, so the panel reopens as you left it.
        selectedID = nil
        copiedID = nil
        selection.clear()
        copiedSelection = false
    }
}
