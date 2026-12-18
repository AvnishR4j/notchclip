import AppKit
import SwiftUI

/// Shows and hides the panel around the notch: places it, watches the pointer,
/// and hides the closed island over full-screen apps.
@MainActor
final class NotchController {
    let model = NotchModel()
    private var panel: NotchPanel?
    private var makeContent: (NotchModel) -> AnyView
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var trackTimer: Timer?
    /// Opened from the menu: stays open until the pointer has visited and left, or a click outside.
    private var sticky = false
    private var pointerVisited = false

    static let openDelay: TimeInterval = 0.15
    static let closeGrace: TimeInterval = 0.3

    var onClose: (() -> Void)?
    /// Keys pressed while the panel is open: (key code, characters, modifiers). Return true if handled.
    var keyHandler: ((UInt16, String, NSEvent.ModifierFlags) -> Bool)?

    init(content: @escaping (NotchModel) -> AnyView) {
        self.makeContent = content
        layout()
        installMonitors()
        observeSystem()
        updateFullscreen()
    }

    // MARK: Layout

    func layout() {
        guard let geometry = NotchGeometry.current() else { return }
        model.geometry = geometry
        let width = model.openWidth + 28 + NotchModel.margin * 2
        let height = model.maxOpenHeight + NotchModel.margin
        let frame = NSRect(x: geometry.centerX - width / 2, y: geometry.topY - height, width: width, height: height)

        if panel == nil {
            let panel = NotchPanel(contentRect: frame)
            let model = self.model
            let root = NotchRootView(model: model) { [makeContent] in makeContent(model) }
            let host = NSHostingView(rootView: root)
            host.sizingOptions = []
            host.frame = NSRect(origin: .zero, size: frame.size)
            host.autoresizingMask = [.width, .height]
            panel.contentView = host
            self.panel = panel
        }
        panel?.setFrame(frame, display: true)
        panel?.orderFrontRegardless()
    }

    // MARK: Hot zones (global coordinates)

    private var closedZone: CGRect {
        let g = model.geometry
        let width = model.closedWidth + 24
        let height = max(model.closedHeight, 8) + 2
        return CGRect(x: g.centerX - width / 2, y: g.topY - height, width: width, height: height + 2)
    }

    private var openZone: CGRect {
        let g = model.geometry
        let width = model.openWidth + 24
        return CGRect(x: g.centerX - width / 2, y: g.topY - model.openHeight, width: width, height: model.openHeight + 2)
            .insetBy(dx: -6, dy: -6)
    }

    // MARK: Pointer

    private func installMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) { monitors.append(global) }

        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        }) { monitors.append(clicks) }

        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .keyDown], handler: { [weak self] event in
            let isKey = event.type == .keyDown
            // keyCode and characters exist only on key events; reading them from a mouse event throws.
            let keyCode: UInt16 = isKey ? event.keyCode : 0
            let characters = isKey ? (event.characters ?? "") : ""
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let inPanel = event.window is NotchPanel
            let swallow: Bool = MainActor.assumeIsolated {
                guard let self else { return false }
                if isKey {
                    guard inPanel, self.model.isOpen else { return false }
                    if self.keyHandler?(keyCode, characters, flags) == true { return true }
                    if keyCode == 53 { // Escape
                        self.close()
                        return true
                    }
                    return false
                }
                self.pointerMoved()
                return false
            }
            return swallow ? nil : event
        }) { monitors.append(local) }
    }

    private func pointerMoved() {
        let point = NSEvent.mouseLocation
        if model.isOpen {
            if openZone.contains(point) {
                pointerVisited = true
                cancelClose()
            } else if !sticky || pointerVisited {
                scheduleClose()
            }
        } else if closedZone.contains(point) {
            scheduleOpen()
        } else {
            openWork?.cancel()
            openWork = nil
        }
    }

    private func clickedOutside() {
        guard model.isOpen, !openZone.contains(NSEvent.mouseLocation) else { return }
        close()
    }

    private func scheduleOpen() {
        guard openWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.openWork = nil
                if self.closedZone.contains(NSEvent.mouseLocation) { self.open() }
            }
        }
        openWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.openDelay, execute: work)
    }

    private func scheduleClose() {
        guard closeWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.closeWork = nil
                if self.openZone.contains(NSEvent.mouseLocation) { return }
                if NSEvent.pressedMouseButtons != 0 {
                    // Probably dragging a card out; wait until the button is released.
                    self.scheduleClose()
                    return
                }
                self.close()
            }
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeGrace, execute: work)
    }

    private func cancelClose() {
        closeWork?.cancel()
        closeWork = nil
    }

    // MARK: Open / close

    func open(sticky: Bool = false) {
        openWork?.cancel()
        openWork = nil
        cancelClose()
        self.sticky = sticky
        pointerVisited = !sticky
        guard !model.isOpen else { return }
        model.pulse = false
        model.isOpen = true
        panel?.ignoresMouseEvents = false
        panel?.orderFrontRegardless()
        // Take keyboard focus (without activating the app) so arrows, Return and typing work.
        panel?.makeKey()
        // While open, check the pointer a few times a second in case events are missed.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        trackTimer = timer
    }

    func toggle() {
        model.isOpen ? close() : open(sticky: true)
    }

    func close() {
        cancelClose()
        trackTimer?.invalidate()
        trackTimer = nil
        guard model.isOpen else { return }
        model.isOpen = false
        sticky = false
        if let panel {
            panel.ignoresMouseEvents = true
            if panel.isKeyWindow {
                // Hand keyboard focus back to whatever app was in use.
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
        }
        onClose?()
    }

    /// A brief nudge of the closed island when something new arrives.
    func pulse() {
        guard !model.isOpen, !model.hiddenForFullscreen else { return }
        model.pulse = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            MainActor.assumeIsolated { self?.model.pulse = false }
        }
    }

    // MARK: System changes

    private func observeSystem() {
        let center = NotificationCenter.default
        let screens = center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.layout()
                self?.updateFullscreen()
            }
        }
        observers.append((center, screens))

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateFullscreen()
                    // Space switches animate; check again once they settle.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        MainActor.assumeIsolated { self?.updateFullscreen() }
                    }
                }
            }
            observers.append((workspace, token))
        }
    }

    /// Hides the closed island when another app's window covers the whole notch screen.
    func updateFullscreen() {
        let frame = model.geometry.screenFrame
        let primaryHeight = NSScreen.screens.first?.frame.height ?? frame.height
        // Window bounds use a top-left origin.
        let target = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let fullscreen = list.contains { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? Int32) != ownPID,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { return false }
            return abs(bounds.minX - target.minX) < 1 && abs(bounds.minY - target.minY) < 1
                && abs(bounds.width - target.width) < 1 && abs(bounds.height - target.height) < 1
        }
        if model.hiddenForFullscreen != fullscreen {
            model.hiddenForFullscreen = fullscreen
        }
    }
}
