import AppKit
import CryptoKit
import Foundation
import SwiftUI

/// XPANEL_SNAPSHOT=<папка>: сохранить экраны в PNG и выйти (для проверки дизайна)
enum Snapshot {
    static var dir: String? { ProcessInfo.processInfo.environment["XPANEL_SNAPSHOT"] }

    @MainActor
    static func run() {
        guard let dir else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        var windows: [(String, NSWindow)] = []
        var server = Server()
        server.name = "Амстердам"; server.host = "ams.example.net"; server.tint = 0; server.localPort = 28100
        let rh = ResolvedHost(hostname: "ams.example.net", port: 22, knownHostsFiles: [])
        let session = PanelSession(server: server, host: rh)
        session.loadPreview()

        for theme in [AppTheme.tunnel, .glacier, .aurora] {
            let ts = ThemeStore()
            ts.current = theme
            let ui = UIState()
            ui.route = .panel(server.id)
            let store = ServerStore.preview([server])
            let tm = TunnelManager()
            func add<V: View>(_ name: String, _ size: CGSize, _ v: V) {
                let root = ZStack {
                    theme.canvas; v
                }
                .environmentObject(ts)
                .environmentObject(ui)
                .environmentObject(store)
                .environmentObject(tm)
                .tint(theme.accent)
                .environment(\.colorScheme, theme.dark == false ? .light : .dark)
                let host = NSHostingView(rootView: root)
                host.frame = CGRect(origin: .zero, size: size)
                let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                w.appearance = NSAppearance(named: theme.dark == false ? .aqua : .darkAqua)
                w.contentView = host
                w.setFrameOrigin(NSPoint(x: -10000, y: -10000))
                w.orderFront(nil)
                windows.append(("\(theme.id)-\(name)", w))
            }
            add("overview", CGSize(width: 980, height: 760), OverviewView(session: session))
            add("inbounds", CGSize(width: 980, height: 420), InboundsView(session: session))
            add("clients", CGSize(width: 980, height: 400), ClientsView(session: session))
            add("welcome", CGSize(width: 900, height: 520), Welcome(onAdd: {}))
            add(
                "connecting", CGSize(width: 700, height: 480),
                ConnectingView(title: "Открываем туннель", detail: "root@ams.example.net, порт панели 2053"))
            add(
                "trust", CGSize(width: 800, height: 600),
                TrustView(
                    host: rh,
                    fingerprints: [
                        "ED25519  SHA256:Qm3lZ9yQf8vR1kJx0aT7uP2nWc4sE6hB5dG1oL8iYpA",
                        "ECDSA  SHA256:a8Kf2LmQ0rT9vX3cZ7nB1yU4wE6pH5sD2gJ0kO9iRqM",
                    ], onTrust: {}, onCancel: {}))
            add("settings", CGSize(width: 900, height: 620), AppSettingsPage())
            add(
                "server", CGSize(width: 900, height: 900),
                ServerSettingsPage(server: server, isNew: false, onSave: { _ in }, onCancel: {}, onDelete: {}))
            // Целиком по высоте: нижние карточки (удаление) в окне не видны
            for w in [700, 1000] {
                add(
                    "server-full-\(w)", CGSize(width: w, height: 1800),
                    ServerSettingsPage(server: server, isNew: false, onSave: { _ in }, onCancel: {}, onDelete: {}))
            }
            let t = tm.tunnel(for: server)
            add(
                "sidebar", CGSize(width: 250, height: 600),
                ServerGroup(server: server, tunnel: t).padding(10).frame(maxHeight: .infinity, alignment: .top).background(theme.sidebar))
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            for (name, w) in windows {
                guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
            }
            exit(0)
        }
        app.run()
    }
}
