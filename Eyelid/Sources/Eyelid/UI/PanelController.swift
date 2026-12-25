import AppKit
import SwiftUI

/// Shows `PanelView` in a popover under the menu bar icon.
final class PanelController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private let popover = NSPopover()

    init(model: AppModel) {
        self.model = model
        super.init()
        popover.delegate = self
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        if #available(macOS 26, *) {
            // Lets the panel's dimming reach into the arrow.
            popover.hasFullSizeContent = true
        }
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            close()
            return
        }
        if popover.contentViewController == nil {
            let hosting = NSHostingController(rootView: PanelView(model: model) { [weak self] in self?.close() })
            // Lets the popover follow the panel's height as displays change.
            hosting.sizingOptions = .preferredContentSize
            popover.contentViewController = hosting
        }
        // Without activating, clicks in other apps would not dismiss it.
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// A hidden panel would redraw the countdown every second.
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }

    func close() {
        popover.performClose(nil)
    }
}
