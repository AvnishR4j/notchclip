import AppKit
import NotchClipCore
import SwiftUI

// Views here hold `State(initialValue:)` directly instead of using the `@State` attribute:
// in this SDK `@State` is a macro whose plugin ships with Xcode, not the Command Line Tools.

/// The content shown in the notch panel: search, filters, pinned items and the history cards.
struct PanelView: View {
    @Bindable var model: NotchModel
    let store: HistoryStore
    let actions: PanelActions
    /// The preview renderer can't draw AppKit-backed scroll views, so it lays rows out flat.
    var staticLayout = false

    static var cardSize: CGSize { NotchModel.cardSize }

    var body: some View {
        let visible = store.items.filter { HistoryLogic.matches($0, query: model.query, filter: model.filter) }
        let pinned = visible.filter(\.pinned)
        let recent = visible.filter { !$0.pinned }
        let filtering = !model.query.isEmpty || model.filter != .all

        VStack(alignment: .leading, spacing: NotchModel.rowSpacing) {
            TopBar(model: model, canClear: store.items.contains { !$0.pinned }, clear: actions.clearAll)

            if !pinned.isEmpty {
                horizontalRow(height: NotchModel.pinnedRowHeight) {
                    HStack(spacing: 6) {
                        ForEach(pinned) { item in
                            PinnedChip(item: item, actions: actions, copied: model.copiedID == item.id)
                        }
                    }
                    .padding(.horizontal, 1)
                }
            }

            if recent.isEmpty {
                EmptyState(filtering: filtering, hasPinned: !pinned.isEmpty)
            } else {
                horizontalRow(height: Self.cardSize.height) {
                    LazyHStack(spacing: 8) {
                        ForEach(recent) { item in
                            CardView(item: item, actions: actions, copied: model.copiedID == item.id)
                        }
                    }
                    .padding(.horizontal, 1)
                }
            }
        }
        .padding(.horizontal, NotchModel.sidePadding)
        .padding(.top, NotchModel.topPadding)
        .padding(.bottom, NotchModel.bottomPadding)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(toast: toast, undo: actions.undoClear)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: model.toast)
        .animation(.easeOut(duration: 0.18), value: store.items)
    }
}

extension PanelView {
    @ViewBuilder
    func horizontalRow<Content: View>(height: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        if staticLayout {
            content()
                .fixedSize()
                .frame(width: model.openWidth - NotchModel.sidePadding * 2, height: height, alignment: .leading)
                .clipped()
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                content()
            }
            .frame(height: height)
        }
    }
}

// MARK: Top bar

private struct TopBar: View {
    @Bindable var model: NotchModel
    let canClear: Bool
    let clear: () -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                TextField("Search", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .focused($searchFocused)
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .frame(width: 150, height: NotchModel.topBarHeight)
            .background(Color.white.opacity(searchFocused ? 0.13 : 0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(searchFocused ? 0.18 : 0), lineWidth: 1))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(ClipFilter.allCases) { filter in
                        FilterChip(title: filter.title, selected: model.filter == filter) {
                            model.filter = filter
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)

            Button(action: clear) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(canClear ? 0.8 : 0.3))
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canClear)
            .help("Clear unpinned items")
        }
        .frame(height: NotchModel.topBarHeight)
    }
}

private struct FilterChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .foregroundStyle(selected ? Color.black : Color.white.opacity(hovering ? 0.95 : 0.7))
                .background(selected ? Color.white.opacity(0.92) : Color.white.opacity(hovering ? 0.12 : 0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hoverState.wrappedValue = $0 }
        .animation(.easeOut(duration: 0.12), value: selected)
    }
}

// MARK: Cards

struct CardView: View {
    let item: ClipItem
    let actions: PanelActions
    let copied: Bool
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Group {
                if item.isSensitive && !hovering {
                    // Hidden until hover: show dots, not the real text, so nothing leaks.
                    Text(String(repeating: "•", count: 8))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white.opacity(0.7))
                        .blur(radius: 2)
                        .padding(.top, 16)
                } else {
                    CardContent(item: item)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            CardFooter(item: item)
        }
        .padding(item.kind == .image || item.kind == .screenshot ? 5 : 8)
        .frame(width: PanelView.cardSize.width, height: PanelView.cardSize.height)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(hovering ? 0.12 : 0.065))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(hovering ? 0.16 : 0.07), lineWidth: 1)
        )
        .overlay(alignment: .topLeading) {
            if item.isSensitive && !hovering {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(5)
                    .background(Color.black.opacity(0.55), in: Circle())
                    .padding(7)
            }
        }
        .overlay(alignment: .topTrailing) {
            if hovering && !copied {
                CardActions(item: item, actions: actions)
                    .padding(6)
                    .transition(.opacity)
            }
        }
        .overlay {
            if copied { CopiedBadge() }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .scaleEffect(hovering ? 1.03 : 1)
        .onHover { hoverState.wrappedValue = $0 }
        .onTapGesture { actions.copy(item) }
        .onDrag { actions.dragProvider(item) }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .help(item.kind == .file ? (item.filePath ?? "") : "Click to copy, drag to drop")
    }
}

private struct CardContent: View {
    let item: ClipItem

    var body: some View {
        switch item.kind {
        case .text:
            Text(item.text ?? "")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(4)
                .multilineTextAlignment(.leading)
        case .link:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "link")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color(nsColor: .systemBlue))
                    Text(item.linkHost ?? "Link")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                Text(item.text ?? "")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(3)
            }
        case .image, .screenshot:
            // A fixed 16:10 box, filled edge to edge.
            ThumbnailView(path: item.filePath, fill: true)
                .aspectRatio(16 / 10, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .file:
            VStack(alignment: .leading, spacing: 8) {
                if let path = item.filePath {
                    Image(nsImage: IconCache.file(path))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 34, height: 34)
                }
                Text(item.fileName ?? "File")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(2)
            }
        }
    }
}

private struct CardFooter: View {
    let item: ClipItem

    var body: some View {
        HStack(spacing: 5) {
            if let icon = IconCache.app(item.sourceBundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 12, height: 12)
            } else {
                Image(systemName: item.kind.symbolName)
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(width: 12, height: 12)
            }
            Text(RelativeTime.string(for: item.date))
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
            Spacer(minLength: 0)
            if item.kind == .screenshot {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(.horizontal, item.kind == .image || item.kind == .screenshot ? 4 : 0)
        .padding(.bottom, item.kind == .image || item.kind == .screenshot ? 2 : 0)
    }
}

private struct CardActions: View {
    let item: ClipItem
    let actions: PanelActions

    var body: some View {
        HStack(spacing: 2) {
            ActionButton(symbol: "doc.on.doc", help: "Copy") { actions.copy(item) }
            ActionButton(symbol: item.pinned ? "pin.slash" : "pin", help: item.pinned ? "Unpin" : "Pin") { actions.togglePin(item) }
            if item.kind == .image || item.kind == .screenshot || item.kind == .file {
                ActionButton(symbol: "folder", help: "Show in Finder") { actions.reveal(item) }
            }
            ActionButton(symbol: "trash", help: "Delete") { actions.delete(item) }
        }
        .padding(2)
        .background(.black.opacity(0.75), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
    }
}

private struct ActionButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.white.opacity(hovering ? 1 : 0.75))
                .frame(width: 17, height: 16)
                .background(Color.white.opacity(hovering ? 0.15 : 0), in: Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hoverState.wrappedValue = $0 }
        .help(help)
    }
}

private struct CopiedBadge: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.6))
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.green)
                Text("Copied")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }
}

struct ThumbnailView: View {
    let path: String?
    /// Photos fill the card; screenshots fit so nothing is cropped.
    var fill = true
    private let imageState = State<NSImage?>(initialValue: nil)
    private var image: NSImage? { imageState.wrappedValue }

    var body: some View {
        Color.white.opacity(0.04)
            .overlay {
                if let image = image ?? path.flatMap({ ThumbnailCache.shared.cached($0) }) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: fill ? .fill : .fit)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.25))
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

private struct PinnedChip: View {
    let item: ClipItem
    let actions: PanelActions
    let copied: Bool
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }

    var body: some View {
        HStack(spacing: 6) {
            leading
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            Text(item.isSensitive && !hovering ? String(repeating: "•", count: 8) : title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
            if hovering {
                Button {
                    actions.togglePin(item)
                } label: {
                    Image(systemName: "pin.slash")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Unpin")
            } else {
                Image(systemName: copied ? "checkmark" : "pin.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(copied ? .green : .orange.opacity(0.8))
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(maxWidth: 160, minHeight: NotchModel.pinnedRowHeight, maxHeight: NotchModel.pinnedRowHeight)
        .background(Color.white.opacity(hovering ? 0.13 : 0.075), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hoverState.wrappedValue = $0 }
        .onTapGesture { actions.copy(item) }
        .onDrag { actions.dragProvider(item) }
        .contextMenu {
            Button("Copy") { actions.copy(item) }
            Button("Unpin") { actions.togglePin(item) }
            Button("Delete", role: .destructive) { actions.delete(item) }
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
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
            ZStack {
                Color.white.opacity(0.08)
                Image(systemName: item.kind.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    private var title: String {
        switch item.kind {
        case .text: (item.text ?? "").replacingOccurrences(of: "\n", with: " ")
        case .link: item.linkHost ?? item.text ?? "Link"
        case .image: "Image"
        case .screenshot: item.fileName ?? "Screenshot"
        case .file: item.fileName ?? "File"
        }
    }
}

// MARK: Empty state and toast

private struct EmptyState: View {
    let filtering: Bool
    let hasPinned: Bool

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: filtering ? "magnifyingglass" : "doc.on.clipboard")
                .font(.system(size: 16, weight: .light))
                .foregroundStyle(.white.opacity(0.35))
            Text(filtering ? "No matches" : (hasPinned ? "Nothing new yet" : "Your clipboard history lives here"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
            Text(filtering ? "Try another word or filter." : "Copy text, links, images or files, or take a screenshot.")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity)
        .frame(height: NotchModel.emptyHeight)
    }
}

private struct ToastView: View {
    let toast: NotchModel.Toast
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            switch toast {
            case .copied:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Copied").foregroundStyle(.white)
            case .cleared(let count):
                Image(systemName: "trash").foregroundStyle(.white.opacity(0.7))
                Text("Cleared \(count) item\(count == 1 ? "" : "s")").foregroundStyle(.white)
                Button("Undo", action: undo)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color(nsColor: .systemBlue))
            }
        }
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(Color(white: 0.16), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
    }
}
