import Foundation

/// Вход в панель: путь панели (по SSH, если «/» не отвечает), авторизация паролем с 2FA или токеном, проверка версии
extension PanelSession {
    func signIn(user: String? = nil, password: String? = nil, otp: String? = nil, remember: Bool = true) async {
        phase = .signingIn
        if !triedDetect, server.normalizedPath == "/", !(await panelAnswersAtRoot()) { return }
        if Secrets.needsUnlock { await Secrets.unlock() }
        do {
            guard try await authenticate(user: user, password: password, otp: otp, remember: remember) else { return }
            guard try await isPanelV3() else {
                log(.error, L("errors.panelTooOld"))
                phase = .outdated
                return
            }
            log(.success, L("service.signIn.done"))
            phase = .ready
            for a in attachments.values { await a.sessionDidSignIn(self) }
            await refreshAll()
            startPolling()
            scanners.start()
        } catch let e as PanelAPI.Failure where e == .notFound || (e == .unauthorized && server.panelAuth == .password) {
            if await pathDetectedOverSSH() { return }
            phase = .failed(L("errors.panelNotFound \(server.panelURL.absoluteString)"))
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Панель не отвечает по «/» — ищем её путь по SSH. false — входить дальше не нужно:
    /// путь найден (туннель переподключится с ним) или ошибка уже показана.
    private func panelAnswersAtRoot() async -> Bool {
        switch await api.statusCode("") {
        case 404:
            triedDetect = true
            if let p = await PanelProbe.detectBasePath(server), p != "/" {
                log(.info, L("service.panel.pathDetected"))
                onPathDetected?(p)
                return false
            }
            log(.error, L("service.panel.pathNotDetected"))
            phase = .failed(L("errors.panelNotFoundNoPath \(server.panelURL.absoluteString)"))
            return false
        case 0:
            phase = .failed(PanelAPI.Failure.unreachable.localizedDescription)
            return false
        default:
            return true
        }
    }

    /// Панель ответила «нет такого» уже при входе: последняя попытка найти путь по SSH
    private func pathDetectedOverSSH() async -> Bool {
        guard !triedDetect, server.normalizedPath == "/" else { return false }
        triedDetect = true
        guard let p = await PanelProbe.detectBasePath(server), p != "/" else { return false }
        onPathDetected?(p)
        return true
    }

    /// true — вошли. false — нужен человек (логин и пароль, код 2FA) или нет токена: фаза уже выставлена.
    private func authenticate(user: String?, password: String?, otp: String?, remember: Bool) async throws -> Bool {
        switch server.panelAuth {
        case .token:
            guard let t = Secrets.get(account: server.panelTokenAccount), !t.isEmpty else {
                phase = .failed(L("errors.noToken"))
                return false
            }
            api.bearer = t
            return true
        case .password:
            let u = user ?? server.panelUser
            guard let p = password ?? Secrets.get(account: server.panelPasswordAccount), !u.isEmpty, !p.isEmpty else {
                phase = .needsCredentials(nil)
                return false
            }
            if otp == nil, await api.twoFactorEnabled() {
                otpRequired = true
                pendingUser = u; pendingPassword = p; pendingRemember = remember
                phase = .needsOTP(nil)
                return false
            }
            do {
                try await api.login(user: u, password: p, otp: otp)
            } catch PanelAPI.Failure.panel(let msg) {
                let reason = msg.isEmpty ? L("service.signIn.badCredentials") : msg
                log(.error, L("service.signIn.failed \(reason)"))
                if otpRequired {
                    phase = .needsOTP(msg.isEmpty ? L("errors.badOTP") : msg)
                } else {
                    phase = .needsCredentials(msg.isEmpty ? L("errors.badCredentials") : msg)
                }
                return false
            }
            if remember, password != nil {
                Secrets.set(p, account: server.panelPasswordAccount)
            }
            if user != nil { onCredentialsSaved?(u) }
            return true
        }
    }

    func submitOTP(_ code: String) async {
        await signIn(user: pendingUser, password: pendingPassword, otp: code, remember: pendingRemember)
    }

    /// 2.x отвечает на пути 3.x «нет такого»: такую панель не поддерживаем
    private func isPanelV3() async throws -> Bool {
        do {
            _ = try await api.call(.get, "panel/api/clients/list")
            return true
        } catch PanelAPI.Failure.notFound {
            return false
        }
    }
}
