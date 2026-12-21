import AppKit
import NotchClipCore
import SwiftUI

/// Sets up the menu bar item and the notch island.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var loginItem: LoginItem?
    private var loginMenuItem: NSMenuItem?
    private var notch: NotchController?
    private let settings = AppSettings.shared
    private lazy var store = HistoryStore(settings: settings)
    private var clipboard: ClipboardWatcher?
    private var screenshots: ScreenshotWatcher?
    private var ocr: OCRWorker?
    private var settingsWindow: SettingsWindowController?
    private var maintenanceTimer: Timer?
    private let pasteAccess = PasteAccessWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        store.load()
        store.applyAutoClear()
        ClipExport.cleanUp(olderThan: 24 * 3600)

        let clipboard = ClipboardWatcher(store: store)
        self.clipboard = clipboard
        let store = self.store
        let actions = makeActions()
        let notch = NotchController(store: store) { model in
            AnyView(PanelView(model: model, store: store, actions: actions))
        }
        notch.onClose = { [weak self] in self?.panelDidClose() }
        notch.keyHandler = { [weak self] code, characters, flags in
            self?.handleKey(code: code, characters: characters, flags: flags) ?? false
        }
        self.notch = notch
        let ocr = OCRWorker(store: store)
        self.ocr = ocr
        store.onItemAdded = { [weak self] item, isNew in
            if isNew { self?.ocr?.enqueue(item) }
            // Prepare the card picture now, so opening the panel never waits for it.
            if let path = item.filePath, item.kind == .image || item.kind == .screenshot {
                ThumbnailCache.shared.prewarm([path])
            }
        }
        clipboard.start()
        let screenshots = ScreenshotWatcher(store: store, settings: settings)
        self.screenshots = screenshots
        screenshots.start()
        ocr.enqueuePending()
        ThumbnailCache.shared.prewarm(store.items.filter { $0.kind == .image || $0.kind == .screenshot }.compactMap(\.filePath))
        loginItem = LoginItem(settings: settings)
        settingsWindow = SettingsWindowController(settings: settings, store: store, screenshots: screenshots, loginItem: loginItem!,
                                                  pasteAccess: { [weak clipboard] in clipboard?.accessBehavior ?? .default })
        installMainMenu()
        installStatusItem()

        // Auto-clear runs at launch (above) and then hourly.
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.store.applyAutoClear()
                ClipExport.cleanUp(olderThan: 24 * 3600)
            }
        }
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
        maintenanceTimer = timer

        let arguments = ProcessInfo.processInfo.arguments
        if !arguments.contains("--no-first-run") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                MainActor.assumeIsolated { self?.runFirstLaunchSteps() }
            }
        }
        // Diagnostics: open the panel without hovering, e.g. to measure it.
        if arguments.contains("--debug-open-panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                MainActor.assumeIsolated { self?.notch?.open(sticky: true) }
            }
        }
    }

    // MARK: Panel actions

    private var pendingClear: [ClipItem] = []
    private var clearWork: DispatchWorkItem?
    private var closeAfterCopy: DispatchWorkItem?

    private func makeActions() -> PanelActions {
        PanelActions(
            copy: { [weak self] item in self?.copy(item) },
            togglePin: { [weak self] item in self?.store.togglePin(item.id) },
            delete: { [weak self] item in
                if let model = self?.notch?.model, model.selection.contains(item.id) { model.selection.toggle(item.id) }
                self?.store.remove(item.id)
            },
            reveal: { item in
                guard let path = item.filePath else { return }
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            },
            clearAll: { [weak self] in self?.clearUnpinned() },
            undoClear: { [weak self] in self?.undoClear() },
            click: { [weak self] item, flags in self?.click(item, flags) },
            dragged: { [weak self] item in
                guard let model = self?.notch?.model else { return [item] }
                return model.selection.dragged(with: item, from: model.visibleItems)
            },
            dragBegan: { [weak self] in self?.notch?.model.dragging = true },
            dragEnded: { [weak self] taken in
                guard let model = self?.notch?.model else { return }
                model.dragging = false
                if taken { model.selection.clear() }
            }
        )
    }

    /// Shift-click picks a range, Command-click a single card; a plain click copies, as always.
    private func click(_ item: ClipItem, _ flags: NSEvent.ModifierFlags) {
        guard let model = notch?.model else { return }
        if flags.contains(.shift) {
            model.selection.extend(to: item.id, from: model.selectedID, in: model.visibleItems.map(\.id))
            model.selectedID = nil
        } else if flags.contains(.command) {
            model.selection.toggle(item.id)
            model.selectedID = nil
        } else {
            model.selection.clear()
            copy(item)
        }
    }

    /// Copies every picked card. Returns false when none is picked.
    private func copySelection() -> Bool {
        guard let notch else { return false }
        let items = notch.model.selection.picked(from: notch.model.visibleItems)
        guard !items.isEmpty else { return false }
        guard clipboard?.copyToPasteboard(items) == true else {
            NSSound.beep()
            return true
        }
        notch.model.copiedSelection = true
        closeSoon()
        return true
    }

    private func copy(_ item: ClipItem) {
        guard let notch, clipboard?.copyToPasteboard(item) == true else {
            NSSound.beep()
            return
        }
        notch.model.copiedID = item.id
        closeSoon()
    }

    private func closeSoon() {
        closeAfterCopy?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.notch?.close() }
        }
        closeAfterCopy = work
        // Long enough to see the checkmark, short enough to feel instant.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    /// Clears unpinned items now, keeping their files for 5 seconds in case of Undo.
    private func clearUnpinned() {
        finishPendingClear()
        let removed = store.clearUnpinned()
        guard !removed.isEmpty else { return }
        pendingClear = removed
        notch?.model.pendingUndoCount = removed.count
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.finishPendingClear() }
        }
        clearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func undoClear() {
        clearWork?.cancel()
        clearWork = nil
        store.restore(pendingClear)
        pendingClear = []
        notch?.model.pendingUndoCount = nil
    }

    private func finishPendingClear() {
        clearWork?.cancel()
        clearWork = nil
        if !pendingClear.isEmpty {
            store.purgeFiles(of: pendingClear)
            pendingClear = []
            ClipExport.cleanUp(olderThan: 0)
        }
        notch?.model.pendingUndoCount = nil
    }

    // MARK: Keyboard

    /// Arrows move the selection, Return copies, ⌘⌫ deletes, typing searches, Esc backs out.
    private func handleKey(code: UInt16, characters: String, flags: NSEvent.ModifierFlags) -> Bool {
        guard let model = notch?.model, model.isOpen else { return false }
        let command = flags.contains(.command)
        switch code {
        case 53: // Escape: drop the picked cards, then the search; returning false lets the panel close.
            if !model.selection.isEmpty {
                model.selection.clear()
                return true
            }
            if model.searchActive {
                model.query = ""
                model.searchActive = false
                return true
            }
            return false
        case 123, 126: // left, up
            moveSelection(by: -1, extending: flags.contains(.shift))
            return true
        case 124, 125: // right, down
            moveSelection(by: 1, extending: flags.contains(.shift))
            return true
        case 36, 76: // Return, Enter
            if !copySelection(), let item = selectedOrFirst() { copy(item) }
            return true
        case 51, 117: // Delete, Forward Delete
            if command {
                if let id = model.selectedID, let item = store.item(id) {
                    moveSelection(by: 1)
                    if model.selectedID == id { model.selectedID = nil }
                    if model.selection.contains(id) { model.selection.toggle(id) }
                    store.remove(item.id)
                }
                return true
            }
            if model.searchActive {
                if !model.query.isEmpty { model.query.removeLast() }
                model.selectedID = nil
                return true
            }
            return false
        default:
            break
        }
        if command {
            switch characters.lowercased() {
            case "a":
                model.selection.selectAll(model.visibleItems.map(\.id))
                return true
            case "c":
                if !copySelection(), let id = model.selectedID, let item = store.item(id) { copy(item) }
                return true
            case "f":
                model.searchActive = true
                return true
            case "v":
                // Paste into the search line.
                if let text = NSPasteboard.general.string(forType: .string) {
                    model.searchActive = true
                    model.query += text.replacingOccurrences(of: "\n", with: " ")
                    model.selectedID = nil
                }
                return true
            default:
                return false
            }
        }
        guard !flags.contains(.control) else { return false }
        let typed = characters.filter { ch in
            ch.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }
        }
        guard !typed.isEmpty else { return false }
        if model.query.isEmpty && typed.allSatisfy(\.isWhitespace) { return true }
        model.searchActive = true
        model.query += typed
        model.selectedID = nil
        return true
    }

    private func moveSelection(by step: Int, extending: Bool = false) {
        guard let model = notch?.model else { return }
        let items = model.visibleItems
        guard !items.isEmpty else { return }
        let current = model.selectedID.flatMap { id in items.firstIndex { $0.id == id } }
        let next = current.map { min(max($0 + step, 0), items.count - 1) } ?? (step > 0 ? 0 : items.count - 1)
        let previous = model.selectedID
        model.selectedID = items[next].id
        if extending { model.selection.extend(to: items[next].id, from: previous, in: items.map(\.id)) }
    }

    private func selectedOrFirst() -> ClipItem? {
        guard let model = notch?.model else { return nil }
        if let id = model.selectedID, let item = store.item(id) { return item }
        return model.visibleItems.first
    }

    private func panelDidClose() {
        closeAfterCopy?.cancel()
        notch?.model.resetTransientState()
        // Let the closing animation finish before dropping thumbnails.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated {
                if self?.notch?.model.isOpen == false { ThumbnailCache.shared.panelClosed() }
            }
        }
    }

    /// First launch: ask for the screenshots folder, then explain clipboard access if needed.
    private func runFirstLaunchSteps() {
        loginItem?.apply()
        if !settings.screenshotsPromptShown, settings.screenshotsFolderPath == nil {
            screenshots?.askWhereScreenshotsGo()
            settings.screenshotsPromptShown = true
        }
        if !settings.pasteInfoShown, let behavior = clipboard?.accessBehavior,
           PasteAccessWindowController.shouldShow(for: behavior) {
            settings.pasteInfoShown = true
            pasteAccess.show(behavior: behavior)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        finishPendingClear()
        store.saveNow()
    }

    /// The "Bite" mark as a template image, so macOS tints it for light and dark menu bars.
    private static func menuBarIcon() -> NSImage? {
        if let url = Bundle.main.url(forResource: "MenuBarIconTemplate", withExtension: "pdf"),
           let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            image.accessibilityDescription = "NotchClip"
            return image
        }
        return NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "NotchClip")
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = Self.menuBarIcon()
        }
        let menu = NSMenu()
        let show = NSMenuItem(title: "Show History", action: #selector(showHistory), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleOpenAtLogin), keyEquivalent: "")
        login.target = self
        menu.addItem(login)
        loginMenuItem = login
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        let about = NSMenuItem(title: "About NotchClip", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        let updates = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updates.target = self
        menu.addItem(updates)
        menu.addItem(NSMenuItem(title: "Quit NotchClip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    @objc private func showAbout() {
        let credits = NSAttributedString(
            string: "Made by Avnish Raj\nFree and open source (MIT). Private: no internet access, everything stays on your Mac.",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
                         .paragraphStyle: { let p = NSMutableParagraphStyle(); p.alignment = .center; return p }()])
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    /// Opens the download page in the browser. NotchClip itself never goes online.
    @objc private func checkForUpdates() {
        NSWorkspace.shared.open(URL(string: "https://github.com/AvnishR4j/notchclip/releases/latest")!)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        loginItem?.refresh()
        loginMenuItem?.state = loginItem?.enabled == true ? .on : .off
    }

    @objc private func toggleOpenAtLogin() {
        guard let loginItem else { return }
        loginItem.set(!loginItem.enabled)
    }

    @objc private func showSettings() {
        settingsWindow?.show()
    }

    /// Hidden for an accessory app, but it gives text fields the usual Edit shortcuts.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit NotchClip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func showHistory() {
        notch?.open(sticky: true)
    }
}
