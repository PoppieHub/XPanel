import AppKit
import SwiftUI

/// Перетаскивание окна за фон силами оконного сервера (`performDrag`), как за заголовок.
/// `windowBackgroundDragBehavior` двигает окно жестом SwiftUI сам и при переходе на экран
/// с другим масштабом (Retina 2× и обычный монитор 1×) отстаёт от курсора.
/// Кладётся поверх заливки фона: всё, что выше по слоям (кнопки, поля), получает нажатия как обычно.
/// В полосе скрытого заголовка окно уже тащит сам оконный сервер — второе перетаскивание поверх него
/// удваивает смещение, и окно уходит от курсора.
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
