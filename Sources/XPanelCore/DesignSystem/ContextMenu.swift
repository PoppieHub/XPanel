import AppKit
import SwiftUI

enum MenuEntry {
    case action(String, checked: Bool = false, destructive: Bool = false, @MainActor () -> Void)
    case separator

    fileprivate static func makeMenu(_ entries: [Self]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries {
            switch entry {
            case .action(let title, let checked, let destructive, let action):
                let item = ActionItem(title: title, action: action)
                item.state = checked ? .on : .off
                if destructive {
                    item.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor(Tone.danger)])
                }
                menu.addItem(item)
            case .separator:
                menu.addItem(.separator())
            }
        }
        return menu
    }

    private final class ActionItem: NSMenuItem {
        let run: @MainActor () -> Void

        init(title: String, action: @escaping @MainActor () -> Void) {
            run = action
            super.init(title: title, action: #selector(performAction), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError("Menu items are created from actions") }

        @objc private func performAction() { DispatchQueue.main.async(execute: run) }
    }
}

extension View {
    func rowContextMenu(_ entries: @escaping () -> [MenuEntry]) -> some View {
        overlay {
            RowContextMenu(entries: entries).accessibilityHidden(true)
        }
    }
}

private struct RowContextMenu: NSViewRepresentable {
    let entries: () -> [MenuEntry]

    func makeNSView(context: Context) -> MenuView { MenuView() }

    func updateNSView(_ view: MenuView, context: Context) { view.entries = entries }

    final class MenuView: NSView {
        var entries: () -> [MenuEntry] = { [] }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            else { return nil }
            return super.hitTest(point)
        }

        override func menu(for event: NSEvent) -> NSMenu? { MenuEntry.makeMenu(entries()) }
    }
}

struct NativeMenuButton<Label: View>: View {
    let entries: () -> [MenuEntry]
    @ViewBuilder let label: () -> Label
    @State private var anchor = MenuAnchor()

    var body: some View {
        Button {
            guard let view = anchor.view, view.window != nil else { return }
            MenuEntry.makeMenu(entries()).popUp(positioning: nil, at: NSPoint(x: view.bounds.minX, y: view.bounds.minY), in: view)
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .background { AnchorView(anchor: anchor).allowsHitTesting(false).accessibilityHidden(true) }
    }

    private final class MenuAnchor { weak var view: NSView? }

    private struct AnchorView: NSViewRepresentable {
        let anchor: MenuAnchor

        func makeNSView(context: Context) -> NSView { NSView() }

        func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
    }
}
