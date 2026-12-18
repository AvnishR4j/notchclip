import AppKit
import NotchClipCore
import SwiftUI

/// Sets up the menu bar item and the notch island.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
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

        let clipboard = ClipboardWatcher(store: store)
        self.clipboard = clipboard
        let store = self.store
        let actions = makeActions()
        let notch = NotchController { model in
            AnyView(PanelView(model: model, store: store, actions: actions))
        }
        notch.model.store = store
        notch.onClose = { [weak self] in self?.panelDidClose() }
        self.notch = notch
        let ocr = OCRWorker(store: store)
        self.ocr = ocr
        store.onItemAdded = { [weak self] item, isNew in
            self?.notch?.pulse()
            if isNew { self?.ocr?.enqueue(item) }
        }
        clipboard.start()
        let screenshots = ScreenshotWatcher(store: store, settings: settings)
        self.screenshots = screenshots
        screenshots.start()
        ocr.enqueuePending()
        settingsWindow = SettingsWindowController(settings: settings, store: store, screenshots: screenshots,
                                                  pasteAccess: { [weak clipboard] in clipboard?.accessBehavior ?? .default })
        installMainMenu()
        installStatusItem()

        // Auto-clear runs at launch (above) and then hourly.
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.applyAutoClear() }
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
            delete: { [weak self] item in self?.store.remove(item.id) },
            reveal: { item in
                guard let path = item.filePath else { return }
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            },
            clearAll: { [weak self] in self?.clearUnpinned() },
            undoClear: { [weak self] in self?.undoClear() },
            dragProvider: { item in PanelActions.itemProvider(for: item) }
        )
    }

    private func copy(_ item: ClipItem) {
        guard let notch, clipboard?.copyToPasteboard(item) == true else {
            NSSound.beep()
            return
        }
        notch.model.copiedID = item.id
        closeAfterCopy?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.notch?.close() }
        }
        closeAfterCopy = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Clears unpinned items now, keeping their files for 5 seconds in case of Undo.
    private func clearUnpinned() {
        finishPendingClear()
        let removed = store.clearUnpinned()
        guard !removed.isEmpty else { return }
        pendingClear = removed
        notch?.model.toast = .cleared(count: removed.count)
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
        notch?.model.toast = nil
    }

    private func finishPendingClear() {
        clearWork?.cancel()
        clearWork = nil
        if !pendingClear.isEmpty {
            store.purgeFiles(of: pendingClear)
            pendingClear = []
        }
        if case .cleared = notch?.model.toast { notch?.model.toast = nil }
    }

    private func panelDidClose() {
        closeAfterCopy?.cancel()
        notch?.model.query = ""
        // Let the closing animation finish before dropping thumbnails.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated {
                if self?.notch?.model.isOpen == false { ThumbnailCache.shared.removeAll() }
            }
        }
    }

    /// First launch: ask for the screenshots folder, then explain clipboard access if needed.
    private func runFirstLaunchSteps() {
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

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "NotchClip")
        }
        let menu = NSMenu()
        let show = NSMenuItem(title: "Show History", action: #selector(showHistory), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit NotchClip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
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
