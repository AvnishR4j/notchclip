import AppKit
import QuartzCore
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
    /// Steps that wait until the island is out of sight behind the notch.
    private var settleWork: [DispatchWorkItem] = []
    private var restWork: DispatchWorkItem?
    private var tracker: PanelTracker?
    /// The last pointer sample, for telling a deliberate move to the notch from a quick pass along the menu bar.
    private var lastSample: (point: CGPoint, time: TimeInterval)?
    private var lastSpeed: CGFloat = 0
    /// Opened from the menu: stays open until the pointer has visited and left, or a click outside.
    private var sticky = false
    private var pointerVisited = false

    /// A pointer that arrives at the notch slower than this opens it at once.
    static let deliberateSpeed: CGFloat = 1400 // points per second
    /// A faster pointer must stay on the notch this long, so passing by doesn't open it.
    static let passByDwell: TimeInterval = 0.07
    static let closeGrace: TimeInterval = 0.18
    /// How long the closing island takes to slip behind the notch.
    static let tuckedAfter: TimeInterval = 0.27

    var onClose: (() -> Void)?
    /// For the benchmark: a pointer position to use instead of the real one, and a hook when the panel opens.
    var pointerOverride: CGPoint?
    var onOpen: (() -> Void)?
    var hostView: NSView? { panel?.contentView }
    var window: NSPanel? { panel }
    private var mouse: CGPoint { pointerOverride ?? NSEvent.mouseLocation }
    /// For the benchmark: the pointer has moved to `pointerOverride`.
    func simulatePointerMove() { pointerMoved() }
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
            // Enter/exit events for the panel area replace polling while it's open.
            let tracker = PanelTracker { [weak self] in self?.pointerMoved() }
            host.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                                owner: tracker, userInfo: nil))
            self.tracker = tracker
        }
        panel?.setFrame(frame, display: true)
        panel?.orderFrontRegardless()
    }

    // MARK: Hot zones (global coordinates)

    private var closedZone: CGRect {
        let g = model.geometry
        // A little larger than the notch (wider, and a bit below it) so it's easy to hit.
        let width = model.closedWidth + 40
        let height = max(model.closedHeight, 8) + 8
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
        let point = mouse
        defer { lastSample = (point, CACurrentMediaTime()) }
        if model.isOpen {
            if openZone.contains(point) {
                pointerVisited = true
                cancelClose()
            } else if !sticky || pointerVisited {
                scheduleClose()
            }
        } else if closedZone.contains(point) {
            lastSpeed = pointerSpeed(at: point)
            if lastSpeed < Self.deliberateSpeed {
                open()
            } else {
                scheduleOpen()
            }
        } else {
            openWork?.cancel()
            openWork = nil
        }
    }

    /// Speed of the pointer since the previous sample, in points per second.
    private func pointerSpeed(at point: CGPoint) -> CGFloat {
        guard let last = lastSample else { return 0 }
        let dt = CACurrentMediaTime() - last.time
        // An old sample says the pointer was resting; very close samples are too noisy to judge.
        guard dt < 0.1 else { return 0 }
        guard dt > 0.001 else { return .greatestFiniteMagnitude }
        return hypot(point.x - last.point.x, point.y - last.point.y) / dt
    }

    private func clickedOutside() {
        guard model.isOpen, !openZone.contains(mouse) else { return }
        close()
    }

    private func scheduleOpen() {
        guard openWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.openWork = nil
                guard self.closedZone.contains(self.mouse) else { return }
                // Still sweeping past at speed: not meant for the notch. Check again shortly.
                let resting = CACurrentMediaTime() - (self.lastSample?.time ?? 0) > 0.03
                if resting || self.lastSpeed < Self.deliberateSpeed {
                    self.open()
                } else {
                    self.scheduleOpen()
                }
            }
        }
        openWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.passByDwell, execute: work)
    }

    private func scheduleClose() {
        guard closeWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.closeWork = nil
                if self.openZone.contains(self.mouse) { return }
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
        cancelSettle()
        model.resting = false
        model.pulse = false
        model.isOpen = true
        model.cardsShown = true
        panel?.ignoresMouseEvents = false
        panel?.orderFrontRegardless()
        // Take keyboard focus (without activating the app) so arrows, Return and typing work.
        panel?.makeKey()
        onOpen?()
    }

    func toggle() {
        model.isOpen ? close() : open(sticky: true)
    }

    func close() {
        cancelClose()
        guard model.isOpen else { return }
        model.isOpen = false
        sticky = false
        panel?.ignoresMouseEvents = true
        settle(after: Self.tuckedAfter) { controller in
            guard let panel = controller.panel, panel.isKeyWindow else { return }
            // Hand keyboard focus back to whatever app was in use. The window leaves the screen
            // for an instant, so this waits until there is nothing left to see.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        settle(after: 0.4) { controller in
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { controller.model.cardsShown = false }
        }
        if !model.pulse { rest(after: 0.4) }
        onClose?()
    }

    /// Runs a step once the panel has been closed for a while, unless it opens again first.
    private func settle(after delay: TimeInterval, _ step: @escaping @MainActor (NotchController) -> Void) {
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.model.isOpen else { return }
                step(self)
            }
        }
        settleWork.append(work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelSettle() {
        settleWork.forEach { $0.cancel() }
        settleWork = []
        restWork?.cancel()
    }

    /// Stops drawing the closed island once it has settled behind the notch. Only the latest call counts.
    private func rest(after delay: TimeInterval) {
        restWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.model.isOpen, !self.model.pulse else { return }
                self.model.resting = true
            }
        }
        restWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// A brief nudge of the closed island when something new arrives.
    func pulse() {
        guard !model.isOpen, !model.hiddenForFullscreen else { return }
        restWork?.cancel()
        model.resting = false
        model.pulse = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.pulse = false
                if !self.model.isOpen { self.rest(after: 0.8) }
            }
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

/// Receives enter and exit events for the panel's area.
private final class PanelTracker: NSResponder {
    private let changed: @MainActor () -> Void

    init(changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseEntered(with event: NSEvent) { MainActor.assumeIsolated { changed() } }
    override func mouseExited(with event: NSEvent) { MainActor.assumeIsolated { changed() } }
}
