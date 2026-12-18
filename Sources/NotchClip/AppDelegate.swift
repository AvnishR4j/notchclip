import AppKit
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
    private let pasteAccess = PasteAccessWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        store.load()
        store.applyAutoClear()

        let clipboard = ClipboardWatcher(store: store)
        self.clipboard = clipboard
        notch = NotchController { AnyView(PanelView()) }
        store.onItemAdded = { [weak self] _, _ in self?.notch?.pulse() }
        clipboard.start()
        let screenshots = ScreenshotWatcher(store: store, settings: settings)
        self.screenshots = screenshots
        screenshots.start()
        installStatusItem()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated { self?.runFirstLaunchSteps() }
        }
    }

    /// First launch: ask for the screenshots folder, then explain clipboard access if needed.
    private func runFirstLaunchSteps() {
        if !settings.screenshotsPromptShown, settings.screenshotsFolderPath == nil {
            screenshots?.chooseFolder()
            settings.screenshotsPromptShown = true
        }
        if !settings.pasteInfoShown, clipboard?.accessBehavior != .alwaysAllow {
            settings.pasteInfoShown = true
            pasteAccess.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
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
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit NotchClip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func showHistory() {
        notch?.open(sticky: true)
    }
}
