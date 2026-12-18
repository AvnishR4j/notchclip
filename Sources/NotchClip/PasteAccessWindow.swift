import AppKit
import SwiftUI

/// A small first-run window explaining how to let NotchClip read the clipboard without asking each time.
@MainActor
final class PasteAccessWindowController {
    private var window: NSWindow?

    func show() {
        if let window {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let view = PasteAccessView(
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
    let openSettings: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 26))
                    .foregroundStyle(.tint)
                Text("Let NotchClip see what you copy")
                    .font(.title3.weight(.semibold))
            }
            Text("NotchClip keeps your clipboard history on this Mac only. macOS asks for permission each time an app reads the clipboard, so allow it once:")
                .fixedSize(horizontal: false, vertical: true)
            Text("System Settings › Privacy & Security › Paste from Other Apps › NotchClip › **Allow**")
                .font(.callout)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Text("NotchClip ignores items that password managers mark as private, and never uses the network.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Later", action: close)
                Button("Open Privacy & Security") {
                    openSettings()
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 440)
    }
}
