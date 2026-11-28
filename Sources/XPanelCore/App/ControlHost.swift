import AppKit
import Foundation
import SwiftUI

struct ControlSwitch: View {
    @EnvironmentObject var store: ServerStore
    @EnvironmentObject var tunnels: TunnelManager
    @AppStorage(ControlSocket.enabledKey) private var enabled = false

    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onAppear(perform: update)
            .onChange(of: enabled, update)
    }

    /// Демо открывает сокет только по явному XPANEL_CONTROL_SOCKET — для разработки моста на демо-данных
    private func update() {
        if DemoServers.enabled, ControlSocket.overridePath != nil, tunnels.tunnel(for: store.servers[0]).panel == nil {
            DemoServers.attachPreview(store: store, tunnels: tunnels)
        }
        let on = DemoServers.enabled ? ControlSocket.overridePath != nil : enabled
        ControlHost.shared.update(enabled: on, store: store, tunnels: tunnels)
    }
}

@MainActor
final class ControlHost {
    static let shared = ControlHost()
    private var socket: ControlSocket?

    func update(enabled: Bool, store: ServerStore, tunnels: TunnelManager) {
        if enabled, socket == nil {
            let api = ControlAPI(store: store, tunnels: tunnels) { title, message, action in
                NSApp.activate(ignoringOtherApps: true)
                return await Dialog.ask(title, message, action: action)
            }
            let s = ControlSocket(path: ControlSocket.defaultPath) { data in await api.respond(data) }
            do {
                try s.start()
                socket = s
            } catch {
                NSLog("XPanel control socket: %@", error.localizedDescription)
            }
        } else if !enabled {
            stop()
        }
    }

    func stop() {
        socket?.stop()
        socket = nil
    }
}
