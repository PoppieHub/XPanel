import AppKit
import SwiftUI

/// Окно за фон тащит оконный сервер (`performDrag`): жест SwiftUI (`windowBackgroundDragBehavior`) отстаёт от курсора
/// на мониторе с другим масштабом. В полосе заголовка окно уже тащит система — второе перетаскивание удвоило бы смещение.
struct WindowDragArea: View {
    var body: some View { DragRepresentable().accessibilityHidden(true) }
}

private struct DragRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            guard let window, event.locationInWindow.y <= window.contentLayoutRect.maxY else { return }
            window.performDrag(with: event)
        }
    }
}
