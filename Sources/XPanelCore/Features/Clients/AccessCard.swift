import AppKit
import Foundation
import SwiftUI

@MainActor
final class AccessCardModel: ObservableObject {
    enum Tab: Hashable { case sub, links, file }
    @Published var tab: Tab = .sub
    @Published var link = 0
    @Published var copied: String?
    @Published var downloading = false
}

struct AccessCard: View {
    @EnvironmentObject var theme: ThemeStore
    let session: PanelSession
    let item: IssuedConnection
    let sub: SubscriptionSettings?
    /// В панели одного клиента имя уже в шапке; в выдаче пачкой карточки различаются по имени
    var showsName = true
    @StateObject private var m = AccessCardModel()

    private var subURL: String? { sub?.url(subId: item.subId, host: session.shareHost) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                if showsName {
                    Text(item.email).font(Typo.label).foregroundStyle(theme.current.ink)
                    Spacer()
                }
                if item.error == nil {
                    Segmented(
                        selection: $m.tab,
                        options: [(.sub, L("access.tab.subscription")), (.links, L("access.tab.links")), (.file, L("access.tab.file"))])
                }
            }
            if let e = item.error {
                Label(e, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Tone.danger)
            } else {
                switch m.tab {
                case .sub: subView
                case .links: linksView
                case .file: fileView
                }
            }
        }
        .padding(16)
        .background(theme.current.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.current.line))
        .onAppear { if subURL == nil && sub != nil { m.tab = .links } }
    }

    private func qrBlock(_ text: String, caption: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            if let img = QR.image(text) {
                Image(nsImage: img).interpolation(.none).resizable().frame(width: 120, height: 120)
                    .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 10))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(caption).font(Typo.caption).foregroundStyle(theme.current.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(text).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(theme.current.ink)
                    .lineLimit(4).truncationMode(.middle).textSelection(.enabled)
                copyButton(text)
            }
        }
    }

    private func copyButton(_ text: String) -> some View {
        Button {
            Dialog.copy(text); m.copied = text
        } label: {
            Label(m.copied == text ? "common.copied" : "common.copy", systemImage: m.copied == text ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.ds(.secondary))
    }

    @ViewBuilder private var subView: some View {
        if let url = subURL {
            qrBlock(url, caption: L("access.subscription.caption"))
        } else if sub == nil {
            ProgressView().controlSize(.small)
        } else {
            hint(L("access.subscription.off.title"), L("access.subscription.off.hint"))
        }
    }

    @ViewBuilder private var linksView: some View {
        if item.links.isEmpty {
            hint(L("access.links.empty.title"), L("access.links.empty.hint"))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if item.links.count > 1 {
                    MenuSelect(selection: $m.link, options: item.links.indices.map { ($0, Self.label(item.links[$0])) })
                }
                qrBlock(item.links[min(m.link, item.links.count - 1)], caption: L("access.links.caption"))
            }
        }
    }

    @ViewBuilder private var fileView: some View {
        let json = sub?.jsonURL(subId: item.subId, host: session.shareHost)
        let clash = sub?.clashURL(subId: item.subId, host: session.shareHost)
        if json == nil && clash == nil {
            hint(L("access.file.off.title"), L("access.file.off.hint"))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("access.file.caption")
                    .font(Typo.caption).foregroundStyle(theme.current.muted)
                if let json { fileRow("sing-box / Xray (JSON)", url: json, ext: "json") }
                if let clash { fileRow("Clash / Mihomo (YAML)", url: clash, ext: "yaml") }
            }
        }
    }

    private func fileRow(_ title: String, url: String, ext: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(Typo.label).foregroundStyle(theme.current.ink)
            Spacer()
            Button {
                Dialog.copy(url); m.copied = url
            } label: {
                Image(systemName: m.copied == url ? "checkmark" : "link")
            }.buttonStyle(.ds(.icon)).help("access.file.copyLink")
            Button {
                download(url, name: "\(item.email).\(ext)")
            } label: {
                Label("access.file.download", systemImage: "arrow.down.circle")
            }
            .disabled(m.downloading)
        }
    }

    private func download(_ url: String, name: String) {
        guard let u = URL(string: url) else { return }
        m.downloading = true
        Task {
            defer { m.downloading = false }
            do {
                let data = try await session.downloadConfig(u)
                let p = NSSavePanel()
                p.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "_")
                if p.runModal() == .OK, let dest = p.url { try data.write(to: dest) }
            } catch {
                session.show(L("access.file.downloadFailed \(error.localizedDescription)"), error: true)
            }
        }
    }

    private func hint(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Typo.label).foregroundStyle(theme.current.ink)
            Text(text).font(Typo.caption).foregroundStyle(theme.current.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    static func label(_ link: String) -> String {
        let scheme = link.components(separatedBy: "://").first?.uppercased() ?? ""
        let name = link.components(separatedBy: "#").last?.removingPercentEncoding ?? ""
        return name.isEmpty ? scheme : "\(scheme): \(name)"
    }
}
