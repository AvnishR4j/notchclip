import AppKit
import SwiftUI

/// A small first-run window explaining how to let NotchClip read the clipboard without asking each time.
@MainActor
final class PasteAccessWindowController {
    private var window: NSWindow?

    /// Only worth showing when macOS asks each time or has blocked access.
    static func shouldShow(for behavior: NSPasteboard.AccessBehavior) -> Bool {
        behavior == .ask || behavior == .alwaysDeny
    }

    func show(behavior: NSPasteboard.AccessBehavior) {
        window?.close()
        window = nil
        let view = PasteAccessView(
            denied: behavior == .alwaysDeny,
            openSettings: { Self.openPrivacySettings() },
            close: { [weak self] in self?.window?.close() }
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "NotchClip"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    static func openPrivacySettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
        ]
        for string in candidates {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }
}

private struct PasteAccessView: View {
    let denied: Bool
    let openSettings: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 26))
                    .foregroundStyle(.tint)
                Text(denied ? "Clipboard access is off" : "Allow NotchClip to read the clipboard")
                    .font(.title3.weight(.semibold))
            }
            if denied {
                Text("macOS is blocking NotchClip from reading what you copy, so your history can't fill up. Turn it back on for NotchClip under Privacy & Security, where macOS lists apps that asked to paste.")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("NotchClip keeps your clipboard history on this Mac only. If macOS shows a paste prompt for NotchClip, choose **Allow Paste**.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("NotchClip ignores items that password managers mark as private, and never uses the network.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                if denied {
                    Button("Later", action: close)
                    Button("Open Privacy & Security") {
                        openSettings()
                        close()
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("OK", action: close)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 440)
    }
}
