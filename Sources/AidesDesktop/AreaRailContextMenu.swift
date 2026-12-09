import AppKit
import SwiftUI

struct AreaRailContextMenu: NSViewRepresentable {
    let canCreateArea: Bool
    let createArea: () -> Void

    func makeNSView(context: Context) -> MenuTarget {
        MenuTarget()
    }

    func updateNSView(_ view: MenuTarget, context: Context) {
        view.canCreateArea = canCreateArea
        view.createArea = createArea
    }

    final class MenuTarget: NSView {
        var canCreateArea = false
        var createArea: (() -> Void)?

        override var mouseDownCanMoveWindow: Bool { false }

        override func rightMouseDown(with event: NSEvent) {
            // Begin menu tracking on release so the first right click leaves it open.
        }

        override func rightMouseUp(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point) else { return }

            let menu = NSMenu()
            menu.autoenablesItems = false
            let item = NSMenuItem(
                title: L10n.text("Create New Area"),
                action: #selector(openCreationForm),
                keyEquivalent: ""
            )
            item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
            item.target = self
            item.isEnabled = canCreateArea
            menu.addItem(item)
            // AppKit constrains the menu to the screen containing the click.
            menu.popUp(positioning: nil, at: NSPoint(x: point.x + 4, y: point.y), in: self)
        }

        @objc private func openCreationForm() {
            createArea?()
        }
    }
}
