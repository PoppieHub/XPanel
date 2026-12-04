import Foundation
import Synchronization

/// Общее значение, которое меняют редко (настройка, подмена в тестах и демо), а читают из любого потока
final class Locked<Value: Sendable>: Sendable {
    private let state: Mutex<Value>

    init(_ value: Value) { state = Mutex(value) }

    var value: Value {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }
}
