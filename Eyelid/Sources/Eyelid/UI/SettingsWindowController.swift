import AppKit
import SwiftUI

/// Owns the one settings window. It exists only while open: kept around, its
/// views would hold their memory and redraw the countdown every second.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let router = SettingsRouter()
    private var window: NSWindow?
    /// Reopens where it was closed.
    private var lastFrame: NSRect?

    init(model: AppModel) {
        self.model = model
    }

    func windowWillClose(_ notification: Notification) {
        guard let window else { return }
        lastFrame = window.frame
        self.window = nil
        // Not while AppKit is still closing it.
        DispatchQueue.main.async {
            window.contentView = nil
        }
    }

    func show(_ page: SettingsPage) {
        router.page = page
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let size = NSSize(width: 960, height: 660)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Eyelid"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: SettingsRootView(model: model, router: router))
        // The window decides its size, not the scrolling content.
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(size)
        window.contentMinSize = NSSize(width: 820, height: 560)
        if let lastFrame, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(lastFrame) }) {
            window.setFrame(lastFrame, display: false)
        } else {
            window.center()
        }
        window.delegate = self
        return window
    }
}
