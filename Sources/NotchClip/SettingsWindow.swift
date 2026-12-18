import AppKit
import NotchClipCore
import Observation
import ServiceManagement
import SwiftUI

/// Launch at login through SMAppService. With an ad-hoc signature macOS may refuse or
/// ask for approval in System Settings, so the result is shown rather than assumed.
@MainActor
@Observable
final class LoginItem {
    private(set) var enabled = false
    private(set) var message: String?

    init() { refresh() }

    func refresh() {
        switch SMAppService.mainApp.status {
        case .enabled:
            enabled = true
            message = nil
        case .requiresApproval:
            enabled = false
            message = "Waiting for approval in System Settings › General › Login Items."
        default:
            enabled = false
        }
    }

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            message = nil
        } catch {
            message = "macOS refused: \(error.localizedDescription)"
        }
        refresh()
    }
}

/// The Settings window, opened from the menu bar item.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let settings: AppSettings
    private let store: HistoryStore
    private let screenshots: ScreenshotWatcher
    private let pasteAccess: () -> NSPasteboard.AccessBehavior
    private let loginItem = LoginItem()

    init(settings: AppSettings, store: HistoryStore, screenshots: ScreenshotWatcher, pasteAccess: @escaping () -> NSPasteboard.AccessBehavior) {
        self.settings = settings
        self.store = store
        self.screenshots = screenshots
        self.pasteAccess = pasteAccess
    }

    func show() {
        loginItem.refresh()
        if window == nil {
            let view = SettingsView(settings: settings, store: store, loginItem: loginItem,
                                    pasteAccess: pasteAccess,
                                    chooseFolder: { [weak self] in self?.screenshots.chooseFolder() },
                                    setDestination: { [weak self] in self?.screenshots.setDestination($0) })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "NotchClip Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    let settings: AppSettings
    let store: HistoryStore
    let loginItem: LoginItem
    let pasteAccess: () -> NSPasteboard.AccessBehavior
    let chooseFolder: () -> Void
    let setDestination: (ScreenshotDestination) -> Void

    var body: some View {
        Form {
            Section("History") {
                Picker("Keep up to", selection: Binding(
                    get: { settings.historyLimit },
                    set: { settings.setHistoryLimit($0); store.applyLimit() }
                )) {
                    ForEach(AppSettings.historyLimitChoices, id: \.self) { Text("\($0) items").tag($0) }
                }
                Picker("Clear unpinned items", selection: Binding(
                    get: { settings.autoClear },
                    set: { settings.setAutoClear($0); store.applyAutoClear() }
                )) {
                    ForEach(AutoClearPolicy.allCases) { Text($0.title).tag($0) }
                }
                Text("Pinned items are always kept. \(store.items.count) items in history now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Screenshots") {
                Picker("Screenshots go to", selection: Binding(
                    get: { settings.screenshotDestination },
                    set: { setDestination($0) }
                )) {
                    ForEach(ScreenshotDestination.allCases) { Text($0.title).tag($0) }
                }
                if settings.screenshotDestination == .folder {
                    LabeledContent("Folder") {
                        HStack {
                            Text(settings.screenshotsFolderPath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Not chosen")
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button("Choose…", action: chooseFolder)
                        }
                    }
                } else {
                    Text("Screenshots copied to the clipboard are saved as Screenshots, and their text is searchable.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { loginItem.enabled }, set: { loginItem.set($0) }))
                if let message = loginItem.message {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("Clipboard access") {
                    HStack {
                        Text(accessText).foregroundStyle(.secondary)
                        if pasteAccess() == .alwaysDeny {
                            Button("Open Privacy & Security") { PasteAccessWindowController.openPrivacySettings() }
                        }
                    }
                }
                if pasteAccess() == .ask || pasteAccess() == .default {
                    Text("If macOS shows a paste prompt for NotchClip, choose Allow Paste.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Text("NotchClip keeps everything on this Mac. It has no network access.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 470)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var accessText: String {
        switch pasteAccess() {
        case .alwaysAllow: "Allowed"
        case .alwaysDeny: "Denied"
        case .ask: "macOS asks each time"
        default: "Not asked yet"
        }
    }
}
