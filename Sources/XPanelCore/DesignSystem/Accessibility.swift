import Foundation
import SwiftUI

/// Голый onTapGesture невидим для VoiceOver и автоматизации (агенты, System Events, тесты UI):
/// нажимаемое делаем только через эти модификаторы. Проверяет тест «нажимаемые области видны автоматизации».
extension View {
    /// Нажимаемая область: для дерева доступности — кнопка с подписью, состоянием «выбрано» и действием.
    /// id — стабильный, не зависящий от языка идентификатор для скриптов («tab:clients», «server:Амстердам»).
    /// open — второе действие (двойной щелчок; в доступности — именованное действие).
    func pressable(
        _ label: String, id: String? = nil, selected: Bool = false, open: (name: String, action: () -> Void)? = nil,
        action: @escaping () -> Void
    ) -> some View {
        modifier(Pressable(label: label, id: id, selected: selected, open: open, action: action))
    }

    /// Затемнение под оверлеем: закрывает по нажатию, в дереве доступности не участвует
    func backdropDismiss(_ action: @escaping () -> Void) -> some View {
        contentShape(Rectangle()).onTapGesture(perform: action).accessibilityHidden(true)
    }

    /// Часть контрола, доступность которого описана иначе (accessibilityRepresentation, само поле ввода)
    func decorativeTap(_ action: @escaping () -> Void) -> some View {
        contentShape(Rectangle()).onTapGesture(perform: action).accessibilityHidden(true)
    }
}

private struct Pressable: ViewModifier {
    let label: String
    let id: String?
    let selected: Bool
    let open: (name: String, action: () -> Void)?
    let action: () -> Void

    func body(content: Content) -> some View {
        taps(content.contentShape(Rectangle()))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
            .accessibilityAction(named: Text(verbatim: open?.name ?? label)) { (open?.action ?? action)() }
            .accessibilityIdentifier(id ?? label)
    }

    /// Двойной щелчок заставляет SwiftUI ждать второго нажатия — вешаем его, только если есть второе действие
    @ViewBuilder private func taps<V: View>(_ v: V) -> some View {
        if let open {
            v.onTapGesture(count: 2, perform: open.action).onTapGesture(perform: action)
        } else {
            v.onTapGesture(perform: action)
        }
    }
}
