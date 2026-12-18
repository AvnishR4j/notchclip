import AppKit
import SwiftUI

/// App entry point. Runs as a menu bar accessory with no Dock icon.
@main
struct NotchClipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // No windows yet; the notch panel arrives in a later milestone.
        Settings {
            EmptyView()
        }
    }
}
