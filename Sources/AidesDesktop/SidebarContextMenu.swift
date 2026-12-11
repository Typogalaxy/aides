import AppKit
import SwiftUI

struct SidebarContextMenu: NSViewRepresentable {
    struct Item {
        let title: String
        let symbol: String
        let action: (() -> Void)?
    }

    let items: [Item]

    func makeNSView(context: Context) -> MenuTarget {
        MenuTarget()
    }

    func updateNSView(_ view: MenuTarget, context: Context) {
        view.items = items
    }

    final class MenuTarget: NSView {
        var items: [Item] = []

        override var mouseDownCanMoveWindow: Bool { false }

        override func rightMouseDown(with event: NSEvent) {
            // Begin menu tracking on release so the first right click leaves it open.
        }

        override func rightMouseUp(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point) else { return }

            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.minimumWidth = 200
            for (index, entry) in items.enumerated() {
                let item = NSMenuItem(title: entry.title, action: #selector(activate(_:)), keyEquivalent: "")
                item.image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil)
                item.target = self
                item.tag = index
                item.isEnabled = entry.action != nil
                menu.addItem(item)
            }
            // AppKit constrains the menu to the screen containing the click.
            menu.popUp(positioning: nil, at: NSPoint(x: point.x + 4, y: point.y), in: self)
        }

        @objc private func activate(_ item: NSMenuItem) {
            guard items.indices.contains(item.tag) else { return }
            items[item.tag].action?()
        }
    }
}
