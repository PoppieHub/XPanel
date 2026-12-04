import Foundation
import SwiftUI

@Observable
@MainActor
final class LoginModel {
    var user = ""
    var password = ""
    var code = ""
    var remember = true
}

struct LoginView: View {
    @EnvironmentObject var theme: ThemeStore
    let server: Server
    let error: String?
    let otp: Bool
    var submit: (String, String, String) -> Void
    @State private var m = LoginModel()

    var body: some View {
        StateScreen(
            title: otp ? L("panel.login.otpTitle") : L("panel.login.title"),
            message: otp ? L("panel.login.otpMessage") : L("panel.login.message"), width: 380
        ) {
            ServerBadge(server: server, size: 56)
        } detail: {
            VStack(alignment: .leading, spacing: 14) {
                if otp {
                    TextField("", text: $m.code, prompt: Text(verbatim: "123456"))
                        .inputChrome(theme.current)
                        .font(.system(size: 22, weight: .medium, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .onSubmit(go)
                } else {
                    Field(L("panel.login.user")) {
                        TextField("", text: $m.user, prompt: Text(verbatim: "admin")).inputChrome(theme.current)
                    }
                    Field(L("panel.login.password")) { SecureField("", text: $m.password).inputChrome(theme.current).onSubmit(go) }
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: $m.remember) {
                            Text("panel.login.remember").font(Typo.label).foregroundStyle(theme.current.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if m.remember {
                            Text("panel.login.remember.hint").font(Typo.caption).foregroundStyle(theme.current.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let error { Notice(kind: .danger, title: error, fill: true) }
            }
        } actions: {
            Button(otp ? L("panel.login.confirm") : L("panel.login.signIn"), action: go)
                .buttonStyle(.ds(.primary, .large))
                .keyboardShortcut(.defaultAction)
                .disabled(otp ? m.code.count < 6 : (m.user.isEmpty || m.password.isEmpty))
        }
        .onAppear { if m.user.isEmpty { m.user = server.panelUser } }
    }

    private func go() {
        if !otp, !m.remember { Secrets.delete(account: server.panelPasswordAccount) }
        submit(m.user.trimmingCharacters(in: .whitespaces), m.password, m.code.trimmingCharacters(in: .whitespaces))
    }
}
