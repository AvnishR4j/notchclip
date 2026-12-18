import AppKit

/// Where the notch is on the built-in screen, read from the system rather than hard-coded.
struct NotchGeometry: Equatable {
    /// The screen's frame in global coordinates (origin bottom-left).
    var screenFrame: CGRect
    /// Horizontal centre of the notch in global coordinates.
    var centerX: CGFloat
    var notchWidth: CGFloat
    var notchHeight: CGFloat
    var hasNotch: Bool

    var topY: CGFloat { screenFrame.maxY }

    static let placeholder = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        centerX: 756, notchWidth: 185, notchHeight: 32, hasNotch: true
    )

    /// Picks the screen with a notch (the built-in display), else the built-in or main screen.
    @MainActor
    static func current() -> NotchGeometry? {
        let screens = NSScreen.screens
        let notched = screens.first { $0.safeAreaInsets.top > 0 }
        let builtIn = screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) != 0
        }
        guard let screen = notched ?? builtIn ?? NSScreen.main ?? screens.first else { return nil }
        let frame = screen.frame
        let top = screen.safeAreaInsets.top

        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            // The notch is the gap between the two usable areas beside it.
            let width = frame.width - left.width - right.width
            if width > 0 {
                return NotchGeometry(
                    screenFrame: frame,
                    centerX: frame.minX + left.width + width / 2,
                    notchWidth: width,
                    notchHeight: top,
                    hasNotch: true
                )
            }
        }

        // No notch: a small pill hanging from the top centre of the screen.
        let menuBar = max(frame.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness, 24)
        return NotchGeometry(
            screenFrame: frame,
            centerX: frame.midX,
            notchWidth: 180,
            notchHeight: menuBar,
            hasNotch: false
        )
    }
}
