import Foundation
import SwiftUI

/// Раздел сервера после подключения: вход в панель, ошибки, служба остановлена или вкладки
struct PanelRoot: View {
    @Environment(ThemeStore.self) var theme
    let server: Server
    let session: PanelSession
    let tunnel: Tunnel
    var onEdit: () -> Void

    var body: some View {
        Group {
            switch session.phase {
            case .signingIn:
                ConnectingView(title: L("panel.signingIn"), detail: server.panelURL.absoluteString)
            case .needsCredentials(let err):
                LoginView(server: server, error: err, otp: false) { u, p, _ in
                    Task { await session.signIn(user: u, password: p) }
                }
            case .needsOTP(let err):
                LoginView(server: server, error: err, otp: true) { _, _, code in
                    Task { await session.submitOTP(code) }
                }
            case .failed(let msg):
                PanelFailure(message: msg, onRetry: { Task { await session.signIn() } }, onEdit: onEdit)
            case .outdated:
                PanelFailure(
                    title: L("panel.outdated.title"), message: L("errors.panelTooOld"), icon: "arrow.up.circle.fill",
                    onRetry: { Task { await session.signIn() } }, onEdit: onEdit)
            case .ready:
                switch session.service {
                case .running:
                    content
                case .restarting:
                    ConnectingView(title: L("panel.restarting.title"), detail: L("panel.restarting.detail"))
                case .updating:
                    ConnectingView(title: L("panel.updating.title"), detail: L("panel.updating.detail"))
                case .stopped:
                    ServiceStoppedView(busy: session.isBusy(.panel)) { Task { await session.startService() } }
                }
            }
        }
        .onAppear { session.isForeground = true }
        .onDisappear { session.isForeground = false }
        .overlay(alignment: .bottom) {
            if let t = session.toast { ToastView(text: t.text, isError: t.isError).id(t.id) }
        }
        .animation(.spring(duration: 0.3), value: session.toast)
    }

    @ViewBuilder private var content: some View {
        let notice = tunnel.panelExposed ? ExposedNotice(port: server.panelPort, dismiss: { tunnel.panelExposed = false }) : nil
        switch session.tab {
        case .inbounds: InboundsView(session: session, notice: notice)
        case .clients: ClientsView(session: session, notice: notice)
        case .overview: withNotice(notice, OverviewView(session: session))
        case .scanners: ScannersView(session: session, monitor: session.scanners, notice: notice)
        case .logs: withNotice(notice, LogsView(session: session))
        case .web: withNotice(notice, WebPanelView(session: session))
        }
    }

    private func withNotice<Content: View>(_ notice: ExposedNotice?, _ content: Content) -> some View {
        VStack(spacing: 0) {
            notice
            content
        }
    }
}

struct ServiceStoppedView: View {
    let busy: Bool
    var onStart: () -> Void

    var body: some View {
        StateScreen(title: L("panel.stopped.title"), message: L("panel.stopped.message")) {
            StateIcon(systemName: "pause.fill")
        } actions: {
            Button("panel.stopped.start", action: onStart).buttonStyle(.ds(.primary, .large)).loading(busy)
        }
    }
}

/// Короткая плашка над разделом; как закрыть доступ — по кнопке, чтобы не занимать экран инструкцией
struct ExposedNotice: View {
    @Environment(ThemeStore.self) var theme
    let port: Int
    var dismiss: () -> Void
    @State private var help = false

    var body: some View {
        Notice(icon: "exclamationmark.shield.fill", title: L("panel.exposed.title \(String(port))"), onClose: dismiss) {
            Button("panel.exposed.howTo") { help = true }
                .buttonStyle(.ds(.ghost))
                .dsPopover(isPresented: $help) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("panel.exposed.message").font(Typo.body).foregroundStyle(theme.current.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        CopyField(text: "127.0.0.1").fixedSize()
                    }
                    .padding(16)
                    .frame(width: 320)
                }
        }
        .padding(.horizontal, Space.page).padding(.top, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
