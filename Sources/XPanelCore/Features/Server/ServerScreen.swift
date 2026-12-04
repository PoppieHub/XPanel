import Foundation
import SwiftUI

/// Экран сервера по состоянию туннеля: не подключён, ключ, подключение, ошибка или `PanelRoot`
struct ServerScreen: View {
    @Environment(ThemeStore.self) var theme
    let server: Server
    let tunnel: Tunnel
    var onEdit: () -> Void

    var body: some View {
        Group {
            switch tunnel.state {
            case .reconnecting,
                .verifying where tunnel.retryAttempt > 0, .connecting where tunnel.retryAttempt > 0:
                ConnectingView(title: L("connect.reconnecting"), detail: L("connect.reconnecting.detail"))
            case .idle:
                IdleView(server: server, onConnect: { tunnel.start() }, onEdit: onEdit)
            case .verifying:
                ConnectingView(title: L("connect.verifying"), detail: server.host)
            case .connecting:
                ConnectingView(
                    title: L("connect.opening"), detail: L("connect.opening.detail \(server.sshTarget) \(String(server.panelPort))"))
            case .needsTrust(let rh, let fps, _):
                TrustView(host: rh, fingerprints: fps, onTrust: { tunnel.trustAndConnect() }, onCancel: { tunnel.stop() })
            case .failed(let msg):
                FailureView(message: msg, onRetry: { tunnel.reconnect() }, onEdit: onEdit)
            case .connected:
                if let p = tunnel.panel {
                    PanelRoot(server: server, session: p, tunnel: tunnel, onEdit: onEdit)
                }
            }
        }
        .onAppear {
            if tunnel.state == .idle && (SelfShot.dir == nil || ProcessInfo.processInfo.environment["XPANEL_SELFSHOT_LIVE"] != nil) {
                tunnel.start()
            }
        }
    }
}
