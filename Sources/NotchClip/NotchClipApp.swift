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
