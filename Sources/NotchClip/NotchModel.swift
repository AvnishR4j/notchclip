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
    /// Closed and settled behind the notch: nothing is drawn at all until the next opening or nudge.
    var resting = true
    /// Cards rise in when the panel opens; they're reset quietly after it has closed,
    /// so closing animates only the island.
    var cardsShown = false

    /// Search appears only on demand: typing, or the magnifier in the left ear.
    var searchActive = false
    var query = ""
    /// The icon filter row, shown from the right ear.
    var filterRowOpen = false
    var filter: ClipFilter = .all
    /// Keyboard selection (arrow keys).
    var selectedID: UUID?
    var copiedID: UUID?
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

    /// The notch and a few points beside it: the area that opens the panel, and the size a nudge grows from.
    var closedWidth: CGFloat { geometry.hasNotch ? geometry.notchWidth + 8 : geometry.notchWidth }
    var closedHeight: CGFloat { geometry.hasNotch ? geometry.notchHeight : 26 }

    /// The share of the closing animation that happens behind the notch. The island aims a little
    /// smaller than the notch, so its edges slip behind all sides of it together and at speed,
    /// instead of creeping the last few points in view.
    private static let tuck: CGFloat = 0.04

    private func tucked(_ notch: CGFloat, from open: CGFloat) -> CGFloat {
        notch - (open - notch) * Self.tuck / (1 - Self.tuck)
    }

    /// The closed island: hidden behind the notch, or a small pill where there is no notch.
    var closedIsland: (width: CGFloat, height: CGFloat, ear: CGFloat, bottom: CGFloat) {
        guard geometry.hasNotch else { return (closedWidth, closedHeight, 6, 13) }
        // Corners rounder than the notch's own, so they can't show beside them.
        return (tucked(geometry.notchWidth, from: openWidth), tucked(geometry.notchHeight, from: openHeight), tucked(0, from: 12), 13)
    }

    /// Clears the transient state when the panel closes.
    func resetTransientState() {
        searchActive = false
        query = ""
        // The filter row and chosen filter are kept, so the panel reopens as you left it.
        selectedID = nil
        copiedID = nil
    }
}
