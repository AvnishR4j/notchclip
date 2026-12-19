import AppKit
import NotchClipCore
import SwiftUI

// Views here hold `State(initialValue:)` directly instead of using the `@State` attribute:
// in this SDK `@State` is a macro whose plugin ships with Xcode, not the Command Line Tools.

/// The open panel: content first, controls only on demand. Three icons sit in the black
/// "ears" beside the notch; search, filters and item details appear when asked for.
struct PanelView: View {
    @Bindable var model: NotchModel
    let store: HistoryStore
    let actions: PanelActions
    /// The preview renderer can't draw AppKit-backed scroll views, so it lays rows out flat.
    var staticLayout = false

    static var cardSize: CGSize { NotchModel.cardSize }

    var body: some View {
        let visible = model.visibleItems
        let pinned = visible.filter(\.pinned)
        let recent = visible.filter { !$0.pinned }

        VStack(spacing: 0) {
            EarControls(model: model, canClear: store.items.contains { !$0.pinned }, clear: actions.clearAll)
                .frame(height: model.geometry.notchHeight)

            VStack(alignment: .leading, spacing: NotchModel.rowSpacing) {
                if model.searchActive {
                    SearchLine(query: model.query)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if model.filterRowOpen {
                    FilterRow(model: model)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if !pinned.isEmpty {
                    row(height: NotchModel.pinnedRowHeight, ids: pinned.map(\.id)) {
                        HStack(spacing: 6) {
                            ForEach(pinned) { item in
                                PinnedChip(item: item, actions: actions,
                                           copied: isCopied(item), selected: model.selectedID == item.id,
                                           picked: model.selection.contains(item.id))
                                    .id(item.id)
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }
                if recent.isEmpty {
                    EmptyGlyph(filtering: !model.query.isEmpty || model.filter != .all)
                } else {
                    row(height: Self.cardSize.height + 6, ids: recent.map(\.id)) {
                        LazyHStack(spacing: 10) {
                            ForEach(Array(recent.enumerated()), id: \.element.id) { index, item in
                                CardView(item: item, index: index, shown: model.cardsShown, actions: actions,
                                         copied: isCopied(item), selected: model.selectedID == item.id,
                                         picked: model.selection.contains(item.id), picking: !model.selection.isEmpty)
                                    .id(item.id)
                            }
                        }
                        .padding(.horizontal, 3)
                    }
                    .padding(.vertical, -3) // room for the hover zoom without changing the layout
                }
            }
            .padding(.horizontal, NotchModel.sidePadding)
            .padding(.top, NotchModel.topPadding)
            .padding(.bottom, NotchModel.bottomPadding)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottomTrailing) {
            if let count = model.pendingUndoCount {
                UndoPill(count: count, undo: actions.undoClear)
                    .padding(10)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(NotchRootView<EmptyView>.spring, value: model.searchActive)
        .animation(NotchRootView<EmptyView>.spring, value: model.filterRowOpen)
        .animation(NotchRootView<EmptyView>.spring, value: model.pendingUndoCount)
        .animation(.easeOut(duration: 0.2), value: store.items)
        .animation(.easeOut(duration: 0.15), value: model.filter)
        .environment(\.flatRendering, staticLayout)
    }

    private func isCopied(_ item: ClipItem) -> Bool {
        model.copiedID == item.id || (model.copiedSelection && model.selection.contains(item.id))
    }

    @ViewBuilder
    private func row<Content: View>(height: CGFloat, ids: [UUID], @ViewBuilder content: () -> Content) -> some View {
        rowBody(height: height, ids: ids, content: content)
            .mask {
                // Items running past the edge fade out instead of being cut off.
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 28)
                }
                .padding(.vertical, -20)
            }
    }

    @ViewBuilder
    private func rowBody<Content: View>(height: CGFloat, ids: [UUID], @ViewBuilder content: () -> Content) -> some View {
        if staticLayout {
            content()
                .fixedSize()
                .frame(width: model.openWidth - NotchModel.sidePadding * 2, height: height, alignment: .leading)
                .clipped()
        } else {
            let built = content()
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    built
                }
                .frame(height: height)
                .onChange(of: model.selectedID) { _, id in
                    guard let id, ids.contains(id) else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }
}

// MARK: Ear controls

/// Icons in the black strip either side of the notch: search on the left, filter and clear on the right.
private struct EarControls: View {
    @Bindable var model: NotchModel
    let canClear: Bool
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            EarButton(symbol: "magnifyingglass", active: model.searchActive, help: "Search") {
                model.searchActive.toggle()
                if !model.searchActive { model.query = "" }
            }
            Spacer(minLength: model.geometry.notchWidth + 16)
            EarButton(symbol: "line.3.horizontal.decrease",
                      active: model.filterRowOpen, help: "Filter") {
                model.filterRowOpen.toggle()
            }
            EarButton(symbol: "xmark", active: false, enabled: canClear, help: "Clear unpinned items", action: clear)
        }
        .padding(.horizontal, 10)
    }
}

struct EarButton: View {
    let symbol: String
    var active = false
    var enabled = true
    let help: String
    let action: () -> Void
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(!enabled ? 0.18 : (hovering || active ? 0.8 : 0.45)))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hoverState.wrappedValue = $0 }
        .help(help)
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

// MARK: Search and filters

/// A slim borderless line showing what you've typed, with a blinking caret.
struct SearchLine: View {
    let query: String
    /// Only set when rendering the demo video, which times the caret itself.
    var caret: Double?
    private let caretState = State(initialValue: true)

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 1) {
                Text(query)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                RoundedRectangle(cornerRadius: 0.5)
                    .fill(Color.white.opacity(0.8))
                    .frame(width: 1.5, height: 14)
                    .opacity(caret ?? (caretState.wrappedValue ? 1 : 0))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .frame(height: NotchModel.searchLineHeight)
        .onAppear {
            guard caret == nil else { return }
            withAnimation(.easeInOut(duration: 0.55).repeatForever()) { caretState.wrappedValue = false }
        }
    }
}

/// Icon-only filters; the chosen one sits on a soft capsule.
private struct FilterRow: View {
    @Bindable var model: NotchModel

    var body: some View {
        HStack(spacing: 4) {
            ForEach(ClipFilter.allCases) { filter in
                FilterIcon(filter: filter, selected: model.filter == filter) {
                    // The row stays open so you can switch filters again; the filter icon hides it.
                    model.filter = model.filter.tapping(filter)
                    model.selectedID = nil
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: NotchModel.filterRowHeight)
    }
}

struct FilterIcon: View {
    let filter: ClipFilter
    let selected: Bool
    let action: () -> Void
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }

    var body: some View {
        Button(action: action) {
            Image(systemName: filter.symbolName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(selected || hovering ? 0.9 : 0.45))
                .frame(width: 34, height: NotchModel.filterRowHeight)
                .background(Color.white.opacity(selected ? 0.12 : (hovering ? 0.06 : 0)), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hoverState.wrappedValue = $0 }
        .help(filter.title)
        .animation(.easeOut(duration: 0.12), value: selected)
    }
}

extension ClipFilter {
    var symbolName: String {
        switch self {
        case .all: "square.grid.2x2"
        case .text: "text.alignleft"
        case .links: "link"
        case .images: "photo"
        case .screenshots: "camera.viewfinder"
        case .files: "doc"
        }
    }
}

// MARK: Cards

struct CardView: View {
    let item: ClipItem
    let index: Int
    /// The panel is open: cards rise in one after another.
    let shown: Bool
    let actions: PanelActions
    let copied: Bool
    /// Reached with the arrow keys.
    let selected: Bool
    /// Picked to drag or copy together with others.
    var picked = false
    /// Some card is picked: the hover buttons step back.
    var picking = false
    @Environment(\.flatRendering) private var flatRendering
    private let hoverState = State(initialValue: false)
    /// Only set when rendering the launch video, to show a card as hovered.
    @Environment(\.forcedHoverID) private var forcedHoverID
    private var hovering: Bool { hoverState.wrappedValue || forcedHoverID == item.id }

    private var isPicture: Bool { item.kind == .image || item.kind == .screenshot }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    var body: some View {
        ZStack {
            CardBody(item: item, revealed: hovering)
            if hovering && !copied {
                CardMeta(item: item, onPicture: isPicture)
                    .transition(.opacity)
            }
            if !flatRendering { CardPointer(item: item, actions: actions) }
            if hovering && !copied && !picking {
                CardActions(item: item, actions: actions)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(6)
                    .transition(.opacity)
            }
            if picked && !copied {
                PickedDot()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(7)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            if copied {
                ZStack {
                    Color.black.opacity(0.55)
                    Image(systemName: "checkmark")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .transition(.opacity)
            }
        }
        .frame(width: NotchModel.cardSize.width, height: NotchModel.cardSize.height)
        .background(shape.fill(Color.white.opacity(0.06)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(hovering ? 0.18 : 0.08), lineWidth: 0.5))
        .overlay(shape.inset(by: -2).strokeBorder(Color.white.opacity(selected && !picked ? 0.55 : 0), lineWidth: 1.5))
        .overlay(shape.inset(by: -2).strokeBorder(Color(nsColor: .systemBlue).opacity(picked ? 1 : 0), lineWidth: 2))
        .contentShape(shape)
        .scaleEffect(hovering ? 1.03 : 1)
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 6)
        .animation(shown ? NotchRootView<EmptyView>.spring.delay(Double(min(index, 10)) * 0.02) : nil, value: shown)
        .onHover { hoverState.wrappedValue = $0 }
        .accessibilityAction { actions.copy(item) }
        .contextMenu { ItemMenu(item: item, actions: actions) }
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: hovering)
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: picked)
        .animation(.easeOut(duration: 0.18), value: copied)
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}

/// The small check on a picked card.
private struct PickedDot: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 17, height: 17)
            .background(Color(nsColor: .systemBlue), in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1))
    }
}

/// The card's content, nothing else.
struct CardBody: View {
    let item: ClipItem
    let revealed: Bool

    var body: some View {
        switch item.kind {
        case .image, .screenshot:
            ThumbnailView(path: item.filePath)
        case .text:
            Group {
                if item.isSensitive && !revealed {
                    // Masked until hover: dots, never the real text.
                    Text(String(repeating: "•", count: 8))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white.opacity(0.5))
                } else {
                    Text(item.text ?? "")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .link:
            VStack(alignment: .leading, spacing: 3) {
                Text(item.linkHost ?? "Link")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Text(Self.shortURL(item.text ?? ""))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(2)
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .file:
            VStack(spacing: 6) {
                if let path = item.filePath {
                    Image(nsImage: IconCache.file(path))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 38, height: 38)
                }
                Text(item.fileName ?? "")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The address without its scheme, since the host is already shown above it.
    static func shortURL(_ url: String) -> String {
        var s = url
        for prefix in ["https://", "http://", "www."] where s.lowercased().hasPrefix(prefix) {
            s.removeFirst(prefix.count)
        }
        return s
    }
}

/// Source app and time, shown only on hover.
private struct CardMeta: View {
    let item: ClipItem
    let onPicture: Bool

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if let icon = IconCache.app(item.sourceBundleID) {
                    Image(nsImage: icon).resizable().frame(width: 11, height: 11)
                }
                Text(RelativeTime.string(for: item.date))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            .padding(.top, 14)
            .background(
                LinearGradient(colors: [.black.opacity(0), .black.opacity(onPicture ? 0.75 : 0.6)], startPoint: .top, endPoint: .bottom)
            )
        }
    }
}

/// Tiny round glass buttons, icons only.
private struct CardActions: View {
    let item: ClipItem
    let actions: PanelActions

    var body: some View {
        HStack(spacing: 4) {
            GlassButton(symbol: "doc.on.doc", help: "Copy") { actions.copy(item) }
            GlassButton(symbol: item.pinned ? "pin.slash" : "pin", help: item.pinned ? "Unpin" : "Pin") { actions.togglePin(item) }
            GlassButton(symbol: "trash", help: "Delete") { actions.delete(item) }
        }
    }
}

private struct GlassButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.white.opacity(hovering ? 1 : 0.85))
                .frame(width: 20, height: 20)
                .background(.ultraThinMaterial, in: Circle())
                .background(Color.black.opacity(hovering ? 0.25 : 0.45), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hoverState.wrappedValue = $0 }
        .help(help)
    }
}

private struct ItemMenu: View {
    let item: ClipItem
    let actions: PanelActions

    var body: some View {
        Button("Copy") { actions.copy(item) }
        Button(item.pinned ? "Unpin" : "Pin") { actions.togglePin(item) }
        if item.kind == .image || item.kind == .screenshot || item.kind == .file {
            Button("Show in Finder") { actions.reveal(item) }
        }
        Divider()
        Button("Delete", role: .destructive) { actions.delete(item) }
    }
}

struct ThumbnailView: View {
    let path: String?
    private let imageState = State<NSImage?>(initialValue: nil)
    private var image: NSImage? { imageState.wrappedValue }

    var body: some View {
        Color.white.opacity(0.04)
            .overlay {
                if let image = image ?? path.flatMap({ ThumbnailCache.shared.cached($0) }) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(.white.opacity(0.2))
                }
            }
            .clipped()
            .task(id: path) {
                guard let path else { return }
                imageState.wrappedValue = await ThumbnailCache.shared.thumbnail(for: path)
            }
    }
}

// MARK: Pinned

struct PinnedChip: View {
    let item: ClipItem
    let actions: PanelActions
    let copied: Bool
    /// Reached with the arrow keys.
    let selected: Bool
    /// Picked to drag or copy together with others.
    var picked = false
    @Environment(\.flatRendering) private var flatRendering
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }

    var body: some View {
        HStack(spacing: 6) {
            leading
                .frame(width: 14, height: 14)
                .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
            Text(item.isSensitive && !hovering ? String(repeating: "•", count: 8) : title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
            if copied {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 11)
        .frame(maxWidth: 160, minHeight: NotchModel.pinnedRowHeight, maxHeight: NotchModel.pinnedRowHeight)
        .background(Color.white.opacity(hovering ? 0.11 : 0.06), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0.55 : (hovering ? 0.18 : 0.08)), lineWidth: selected ? 1.5 : 0.5))
        .overlay(Capsule().strokeBorder(Color(nsColor: .systemBlue).opacity(picked ? 1 : 0), lineWidth: 1.5))
        .overlay { if !flatRendering { CardPointer(item: item, actions: actions) } }
        .contentShape(Capsule())
        .onHover { hoverState.wrappedValue = $0 }
        .accessibilityAction { actions.copy(item) }
        .contextMenu { ItemMenu(item: item, actions: actions) }
        .help("Pinned")
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.15), value: picked)
    }

    @ViewBuilder private var leading: some View {
        switch item.kind {
        case .image, .screenshot:
            ThumbnailView(path: item.filePath)
        case .file:
            if let path = item.filePath {
                Image(nsImage: IconCache.file(path)).resizable()
            }
        default:
            Image(systemName: "pin.fill")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
                .rotationEffect(.degrees(40))
        }
    }

    private var title: String {
        switch item.kind {
        case .text: (item.text ?? "").replacingOccurrences(of: "\n", with: " ")
        case .link: item.linkHost ?? item.text ?? ""
        case .image, .screenshot: item.fileName ?? (item.ocrText?.components(separatedBy: .newlines).first ?? "")
        case .file: item.fileName ?? ""
        }
    }
}

// MARK: Empty and undo

private struct EmptyGlyph: View {
    let filtering: Bool

    var body: some View {
        Image(systemName: filtering ? "magnifyingglass" : "doc.on.clipboard")
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(.white.opacity(0.2))
            .frame(maxWidth: .infinity)
            .frame(height: NotchModel.emptyHeight)
    }
}

/// Undo for a clear: an icon with a ring that runs down over the 5 seconds.
private struct UndoPill: View {
    let count: Int
    let undo: () -> Void
    private let progressState = State(initialValue: 1.0)

    var body: some View {
        Button(action: undo) {
            HStack(spacing: 7) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.15), lineWidth: 1.5)
                    Circle()
                        .trim(from: 0, to: progressState.wrappedValue)
                        .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 13, height: 13)
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Color(white: 0.13), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .help("Undo clear (\(count))")
        .onAppear {
            withAnimation(.linear(duration: 5)) { progressState.wrappedValue = 0 }
        }
    }
}

/// Lets the media renderer show a card in its hovered state.
private struct ForcedHoverKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

/// Set where views are drawn to a picture without a window, which AppKit-backed views can't be.
private struct FlatRenderingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var flatRendering: Bool {
        get { self[FlatRenderingKey.self] }
        set { self[FlatRenderingKey.self] = newValue }
    }

    var forcedHoverID: UUID? {
        get { self[ForcedHoverKey.self] }
        set { self[ForcedHoverKey.self] = newValue }
    }
}
