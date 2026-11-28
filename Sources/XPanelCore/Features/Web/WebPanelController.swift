import Foundation
import WebKit

@MainActor
final class WebPanelController: SessionAttachment {
    let webView: WKWebView
    private let delegate: WebDelegate
    private weak var session: PanelSession?
    private var loaded = false

    static func of(_ session: PanelSession) -> WebPanelController {
        if let c = session.attachments["web"] as? WebPanelController { return c }
        let c = WebPanelController(session)
        session.attachments["web"] = c
        return c
    }

    private init(_ session: PanelSession) {
        self.session = session
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: config)
        delegate = WebDelegate(port: session.server.localPort)
        webView.navigationDelegate = delegate
        webView.uiDelegate = delegate
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.setValue(false, forKey: "drawsBackground")
    }

    private var home: URL? { session?.server.panelURL.appendingPathComponent("panel/") }

    func openIfNeeded() {
        guard !loaded, let session else { return }
        loaded = true
        Task {
            await syncCookies(from: session)
            if let home { webView.load(URLRequest(url: home)) }
        }
    }

    func goHome() { if let home { webView.load(URLRequest(url: home)) } }

    enum Page {
        case newInbound, xraySettings
        var path: String { self == .newInbound ? "panel/inbounds" : "panel/xray" }
    }

    /// Открыть раздел панели; для нового инбаунда — сразу с формой добавления
    func open(_ page: Page) {
        guard let session else { return }
        let url = session.server.panelURL.appendingPathComponent(page.path)
        delegate.afterLoad = page == .newInbound ? Self.openAddInboundJS : nil
        let first = !loaded
        loaded = true
        Task {
            if first { await syncCookies(from: session) }
            webView.load(URLRequest(url: url))
        }
    }

    /// 2.x (Vue): метод страницы openAddInbound; 3.x (React): основная кнопка с плюсом в шапке списка.
    /// Страница дорисовывается после загрузки, поэтому ждём кнопку до 15 с.
    static let openAddInboundJS = """
        (function () {
          var n = 0;
          var t = setInterval(function () {
            n++;
            try {
              if (typeof app !== 'undefined' && app && typeof app.openAddInbound === 'function') {
                app.openAddInbound(); clearInterval(t); return;
              }
            } catch (e) {}
            var b = Array.prototype.find.call(document.querySelectorAll('button.ant-btn-primary'),
              function (x) { return x.querySelector('.anticon-plus'); });
            if (b) { b.click(); clearInterval(t); } else if (n > 60) { clearInterval(t); }
          }, 250);
        })();
        """

    func sessionDidSignIn(_ session: PanelSession) async {
        if loaded { await syncCookies(from: session) }
    }

    private func syncCookies(from session: PanelSession) async {
        guard session.server.panelAuth == .password else { return }
        let store = webView.configuration.websiteDataStore.httpCookieStore
        for c in session.api.cookies { await store.setCookie(c) }
    }
}
