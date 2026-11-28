import Foundation
import SwiftUI

struct StateIcon: View {
    @EnvironmentObject var theme: ThemeStore
    let systemName: String
    /// nil — приглушённый (нейтральное состояние)
    var tone: Color? = nil
    var body: some View {
        let c = tone ?? theme.current.muted
        ZStack {
            Circle().fill(c.opacity(0.14))
            Image(systemName: systemName).font(.system(size: 26, weight: .semibold)).foregroundStyle(c)
        }
        .frame(width: 64, height: 64)
    }
}

struct StateScreen<Visual: View, Detail: View, Actions: View>: View {
    @EnvironmentObject var theme: ThemeStore
    let title: String
    var message: String? = nil
    var width: CGFloat = 480
    @ViewBuilder var visual: Visual
    @ViewBuilder var detail: Detail
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 18) {
            visual
            VStack(spacing: 6) {
                Text(title).font(Typo.stateTitle).foregroundStyle(theme.current.ink)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if let message, !message.isEmpty {
                    Text(message).font(Typo.body).foregroundStyle(theme.current.muted)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
            }
            detail.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) { actions }.padding(.top, 4)
        }
        .frame(maxWidth: width)
        .padding(Space.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension StateScreen where Detail == EmptyView {
    init(
        title: String, message: String? = nil, width: CGFloat = 480, @ViewBuilder visual: () -> Visual,
        @ViewBuilder actions: () -> Actions
    ) {
        self.init(title: title, message: message, width: width, visual: visual, detail: { EmptyView() }, actions: actions)
    }
}

extension StateScreen where Detail == EmptyView, Actions == EmptyView {
    init(title: String, message: String? = nil, width: CGFloat = 480, @ViewBuilder visual: () -> Visual) {
        self.init(title: title, message: message, width: width, visual: visual, detail: { EmptyView() }, actions: { EmptyView() })
    }
}

struct EmptyState: View {
    @EnvironmentObject var theme: ThemeStore
    let icon: String
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(spacing: 12) {
            StateIcon(systemName: icon)
            VStack(spacing: 4) {
                Text(title).font(Typo.heading).foregroundStyle(theme.current.ink)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if let message {
                    Text(message).font(Typo.body).foregroundStyle(theme.current.muted)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: 400)
        .padding(.vertical, 48).padding(.horizontal, Space.card)
        .frame(maxWidth: .infinity)
    }
}

struct MonoBlock: View {
    @EnvironmentObject var theme: ThemeStore
    let text: String
    var maxHeight: CGFloat = 160
    var body: some View {
        DSScroll {
            Text(text).font(Typo.mono).textSelection(.enabled)
                .foregroundStyle(theme.current.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(theme.current.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).stroke(theme.current.line))
    }
}
