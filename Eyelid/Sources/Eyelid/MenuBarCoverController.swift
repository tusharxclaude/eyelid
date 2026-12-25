import AppKit

/// Black, click-through panels over the menu bar strip of the given screens,
/// lifted while the pointer is in the strip.
///
/// Approach informed by TuckBar (MIT, Leland Dutcher): `visibleFrame` alone
/// cannot tell that the bar is hidden in full screen on a notched display, and
/// in a running app it can go stale and leave out a bar that is showing, so the
/// Window Server's own menu bar window decides when there is one.
final class MenuBarCoverController {
    /// The Window Server's bar window for one display.
    struct BarWindow: Equatable {
        /// Global Core Graphics coordinates, top-left origin.
        var bounds: CGRect
        /// Zero when off screen.
        var alpha: Double
    }

    private final class Cover {
        let panel: MenuBarCoverPanel
        var strip: NSRect
        var opacity: CGFloat
        var isLifted: Bool
        var restoreTimer: Timer?

        init(panel: MenuBarCoverPanel, strip: NSRect, opacity: CGFloat, isLifted: Bool) {
            self.panel = panel
            self.strip = strip
            self.opacity = opacity
            self.isLifted = isLifted
        }

        func remove() {
            restoreTimer?.invalidate()
            restoreTimer = nil
            panel.orderOut(nil)
        }
    }

    private static let fadeDuration: TimeInterval = 0.12
    private static let restoreDelay: TimeInterval = 0.6

    private let strips: ([NSScreen]) -> [CGDirectDisplayID: NSRect]
    private let pointer: () -> NSPoint
    private var covers: [CGDirectDisplayID: Cover] = [:]
    private var monitors: [Any] = []
    private var spaceObserver: NSObjectProtocol?
    private var lastStyle = MenuBarCover.off
    private var lastScreens: [NSScreen] = []

    var windowCount: Int { covers.count }
    var windowFrames: [NSRect] { covers.values.map { $0.panel.frame } }
    var isWatchingPointer: Bool { !monitors.isEmpty }

    init(
        strips: @escaping ([NSScreen]) -> [CGDirectDisplayID: NSRect] = MenuBarCoverController.currentStrips,
        pointer: @escaping () -> NSPoint = { NSEvent.mouseLocation }
    ) {
        self.strips = strips
        self.pointer = pointer
    }

    deinit {
        removeAll()
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
        }
    }

    /// Idempotent; cheap enough to call every second.
    func update(style: MenuBarCover, screens: [NSScreen]) {
        lastStyle = style
        lastScreens = screens
        observeSpaceChanges()

        let opacity: CGFloat
        switch style {
        case .off:
            removeAll()
            return
        case .dimmed: opacity = 0.6
        case .black: opacity = 1
        }

        let wanted = strips(screens)
        for (id, cover) in covers where wanted[id] == nil {
            cover.remove()
            covers[id] = nil
        }

        let location = pointer()
        for (id, strip) in wanted {
            if let cover = covers[id] {
                if cover.strip != strip {
                    cover.strip = strip
                    cover.panel.setFrame(strip, display: true)
                }
                if cover.opacity != opacity {
                    cover.opacity = opacity
                    if !cover.isLifted { cover.panel.alphaValue = opacity }
                }
                cover.panel.orderFrontRegardless()
            } else {
                let lifted = Self.isPointer(location, in: strip)
                let panel = Self.makePanel(frame: strip)
                panel.alphaValue = lifted ? 0 : opacity
                panel.orderFrontRegardless()
                covers[id] = Cover(panel: panel, strip: strip, opacity: opacity, isLifted: lifted)
            }
        }

        if covers.isEmpty {
            removeMonitors()
        } else {
            installMonitors()
            trackPointer()
        }
    }

    // MARK: - Pointer

    private func trackPointer() {
        let location = pointer()
        for cover in covers.values {
            if Self.isPointer(location, in: cover.strip) {
                cover.restoreTimer?.invalidate()
                cover.restoreTimer = nil
                if !cover.isLifted {
                    cover.isLifted = true
                    fade(cover.panel, to: 0)
                }
            } else if cover.isLifted, cover.restoreTimer == nil {
                // A timer because a pointer at rest sends no further events.
                let timer = Timer(timeInterval: Self.restoreDelay, repeats: false) { [weak self, weak cover] _ in
                    guard let self, let cover else { return }
                    cover.restoreTimer = nil
                    cover.isLifted = false
                    self.fade(cover.panel, to: cover.opacity)
                }
                RunLoop.main.add(timer, forMode: .common)
                cover.restoreTimer = timer
            }
        }
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.alphaValue = alpha
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeDuration
            panel.animator().alphaValue = alpha
        }
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        // The global monitor sees other apps' events only, the local one ours.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.trackPointer()
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.trackPointer()
            return event
        }) {
            monitors.append(local)
        }
    }

    private func removeMonitors() {
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        monitors.removeAll()
    }

    private func removeAll() {
        for cover in covers.values {
            cover.remove()
        }
        covers.removeAll()
        removeMonitors()
    }

    /// Entering or leaving full screen should not wait for the next poll.
    private func observeSpaceChanges() {
        guard spaceObserver == nil else { return }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let connected = Set(NSScreen.screens.compactMap(\.displayID))
            let screens = self.lastScreens.filter { screen in
                screen.displayID.map { connected.contains($0) } ?? false
            }
            self.update(style: self.lastStyle, screens: screens)
        }
    }

    private static func makePanel(frame: NSRect) -> MenuBarCoverPanel {
        let panel = MenuBarCoverPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .black
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        // No .fullScreenAuxiliary: full-screen spaces have no bar to cover.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.setFrame(frame, display: false)
        return panel
    }

    // MARK: - Geometry and presence

    /// The menu bar strip in AppKit coordinates, or nil when the screen
    /// reserves no room for one (auto-hidden, or a display without a bar).
    static func strip(frame: NSRect, visibleFrame: NSRect) -> NSRect? {
        let height = frame.maxY - visibleFrame.maxY
        guard height > 1 else { return nil }
        return NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }

    /// Includes the top edge: the pointer pushed against it reports `maxY`.
    static func isPointer(_ point: NSPoint, in strip: NSRect) -> Bool {
        point.x >= strip.minX && point.x < strip.maxX && point.y >= strip.minY && point.y <= strip.maxY
    }

    /// The strip to cover, or nil when no bar is showing. `visibleFrame`
    /// counts only when the display has no bar window at all.
    static func strip(
        frame: NSRect, visibleFrame: NSRect, display: CGRect, barWindows: [BarWindow]
    ) -> NSRect? {
        let reserved = strip(frame: frame, visibleFrame: visibleFrame)
        guard let height = showingBarHeight(on: display, barWindows: barWindows) else { return reserved }
        guard height > 0 else { return nil }
        return reserved ?? NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }

    /// Zero when the display's bar is hidden, nil when it has no bar window at
    /// all. A hidden bar is either moved off the top edge or left there
    /// transparent, depending on the macOS version.
    static func showingBarHeight(on display: CGRect, barWindows: [BarWindow]) -> CGFloat? {
        let mine = barWindows.filter { window in
            window.bounds.width > 0
                && window.bounds.midX >= display.minX && window.bounds.midX < display.maxX
                // Keeps out the bar of a display stacked above or below.
                && window.bounds.maxY >= display.minY - window.bounds.height
                && window.bounds.minY <= display.minY + window.bounds.height
                && window.bounds.height < display.height / 4
        }
        guard !mine.isEmpty else { return nil }
        return mine.first { window in
            window.alpha > 0.05 && abs(window.bounds.minY - display.minY) <= 1
        }?.bounds.height ?? 0
    }

    static func currentStrips(for screens: [NSScreen]) -> [CGDirectDisplayID: NSRect] {
        let bars = currentBarWindows()
        var result: [CGDirectDisplayID: NSRect] = [:]
        for screen in screens {
            guard let id = screen.displayID,
                  let strip = Self.strip(
                      frame: screen.frame, visibleFrame: screen.visibleFrame,
                      display: CGDisplayBounds(id), barWindows: bars
                  ) else { continue }
            result[id] = strip
        }
        return result
    }

    /// Owner, layer and bounds are readable without Screen Recording.
    private static func currentBarWindows() -> [BarWindow] {
        let level = Int(CGWindowLevelForKey(.mainMenuWindow))
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard (info[kCGWindowOwnerName as String] as? String) == "Window Server",
                  (info[kCGWindowLayer as String] as? Int) == level,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary)
            else { return nil }
            let onScreen = (info[kCGWindowIsOnscreen as String] as? Bool) ?? false
            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1
            return BarWindow(bounds: bounds, alpha: onScreen ? alpha : 0)
        }
    }
}

private final class MenuBarCoverPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// AppKit would otherwise be free to push the panel below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
