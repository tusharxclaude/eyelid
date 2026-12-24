import AppKit
import SwiftUI

/// Owns the one settings window, made on first use.
final class SettingsWindowController {
    private let model: AppModel
    private let router = SettingsRouter()
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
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
        window.title = "OLED Guard"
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
        window.center()
        return window
    }
}
