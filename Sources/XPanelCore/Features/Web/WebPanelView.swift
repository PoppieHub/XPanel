import AppKit
import Foundation
import SwiftUI

struct WebViewHost: NSViewRepresentable {
    let webView: NSView
    func makeNSView(context: Context) -> NSView { webView }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct WebPanelView: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    private var web: WebPanelController { WebPanelController.of(session) }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L("web.title"), subtitle: L("web.subtitle")) {
                HStack(spacing: 14) {
                    Button {
                        web.webView.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .help("web.back")
                    Button {
                        web.goHome()
                    } label: {
                        Image(systemName: "house")
                    }
                    .help("web.home")
                    Button {
                        web.webView.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("web.reload")
                }
                .buttonStyle(.borderless)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.current.muted)
            }
            Rectangle().fill(theme.current.line).frame(height: 1)
            WebViewHost(webView: web.webView)
        }
        .onAppear { web.openIfNeeded() }
    }
}
