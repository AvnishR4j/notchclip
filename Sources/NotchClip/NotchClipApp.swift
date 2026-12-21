import AppKit
import ServiceManagement

/// App entry point. Runs as a menu bar accessory with no Dock icon.
@main
@MainActor
enum NotchClipMain {
    static func main() {
        let app = NSApplication.shared
        if let index = CommandLine.arguments.firstIndex(of: "--render-preview"), index + 1 < CommandLine.arguments.count {
            exit(PreviewRenderer.run(outputFolder: CommandLine.arguments[index + 1]))
        }
        if CommandLine.arguments.contains("--diagnostics") {
            // Read-only: clipboard access state and how many items history holds (no contents).
            let behavior = NSPasteboard.general.accessBehavior
            let names: [NSPasteboard.AccessBehavior: String] = [.default: "default", .ask: "ask", .alwaysAllow: "alwaysAllow", .alwaysDeny: "alwaysDeny"]
            print("accessBehavior: \(names[behavior] ?? "unknown") (\(behavior.rawValue))")
            let store = HistoryStore(settings: AppSettings.shared)
            store.load()
            var counts: [String: Int] = [:]
            for item in store.items { counts[item.kind.rawValue, default: 0] += 1 }
            print("history items: \(store.items.count) \(counts.sorted { $0.key < $1.key })")
            if let newest = store.items.first { print("newest item: \(newest.kind.rawValue), \(Int(Date().timeIntervalSince(newest.date))) s ago") }
            print("screenshots go to: \(AppSettings.shared.screenshotDestination.rawValue)")
            exit(0)
        }
        if CommandLine.arguments.contains("--login-status") {
            // Diagnostics: whether this copy of the app opens at login. Changes nothing.
            let names = ["notRegistered", "enabled", "requiresApproval", "notFound"]
            let status = SMAppService.mainApp.status.rawValue
            print("open at login: \(status < names.count ? names[status] : "\(status)")")
            exit(0)
        }
        if CommandLine.arguments.contains("--test-login-item") {
            // Diagnostics: try to register as a login item, report, then undo it.
            let service = SMAppService.mainApp
            print("status before: \(service.status.rawValue)")
            do {
                try service.register()
                print("register: ok, status \(service.status.rawValue)")
                try service.unregister()
                print("unregister: ok, status \(service.status.rawValue)")
            } catch {
                print("failed: \(error.localizedDescription)")
            }
            exit(0)
        }
        if let index = CommandLine.arguments.firstIndex(of: "--render-media"), index + 1 < CommandLine.arguments.count {
            exit(MediaRenderer.run(outputFolder: CommandLine.arguments[index + 1]))
        }
        if let index = CommandLine.arguments.firstIndex(of: "--render-demo"), index + 1 < CommandLine.arguments.count {
            exit(DemoFilm.run(arguments: Array(CommandLine.arguments.dropFirst(index + 1))))
        }
        if CommandLine.arguments.contains("--bench") {
            exit(Bench.run())
        }
        if CommandLine.arguments.contains("--check-drag") { exit(DragCheck.run()) }
        if let index = CommandLine.arguments.firstIndex(of: "--check-close") {
            exit(CloseCheck.run(folder: CommandLine.arguments.dropFirst(index + 1).first))
        }
        if CommandLine.arguments.contains("--self-test") {
            exit(SelfTest.run())
        }
        if CommandLine.arguments.contains("--print-geometry") {
            // Diagnostic: show what the app reads about the notch, then quit.
            if let g = NotchGeometry.current() {
                print("screen=\(g.screenFrame) hasNotch=\(g.hasNotch) notchWidth=\(g.notchWidth) notchHeight=\(g.notchHeight) centerX=\(g.centerX)")
            } else {
                print("no screen")
            }
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
