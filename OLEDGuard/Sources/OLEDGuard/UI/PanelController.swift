import AppKit
import SwiftUI

/// Shows `PanelView` in a popover under the menu bar icon.
final class PanelController {
    private let model: AppModel
    private let popover = NSPopover()

    init(model: AppModel) {
        self.model = model
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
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

    func close() {
        popover.performClose(nil)
    }
}
