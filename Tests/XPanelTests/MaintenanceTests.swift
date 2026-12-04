import Foundation

@testable import XPanelCore

@MainActor
private func session(v3: Bool) async -> (PanelSession, FakePanel) {
    let fake = FakePanel(v3: v3); fake.install(basePath: "/secret/")
    var s = Server(); s.host = "xpanel-test.invalid"; s.localPort = 28100; s.panelPath = "/secret/"; s.panelUser = "admin"
    Secrets.set("secret", account: s.panelPasswordAccount)
    let ses = PanelSession(
        server: s, host: ResolvedHost(hostname: "203.0.113.5", port: 22, knownHostsFiles: []),
        api: PanelAPI(base: s.panelURL, configuration: MockURL.config()))
    await ses.signIn()
    ses.stopPolling()
    return (ses, fake)
}

@MainActor
func maintenanceTests() async {
    suite("Управление 3x-ui")
    PanelSession.serviceWaitInterval = .milliseconds(2)
    PanelSession.serviceWaitAttempts = 10
    PanelSession.updateWaitAttempts = 10

    await test("журнал подключений пуст, потому что выключен access-лог Xray — так и говорим") {
        let (ses, fake) = await session(v3: true)
        defer { ses.shutdown() }
        let on = await ses.xrayAccessLogEnabled()
        checkEqual(on, true)
        fake.accessLog = "none"
        let entries = try await ses.xrayLogs()
        check(entries.isEmpty)
        let off = await ses.xrayAccessLogEnabled()
        checkEqual(off, false, "выключен — объясняем, а не пишем «записей нет»")
    }
    await test("время записи журнала — в местном времени, без ISO-хвоста") {
        let e = XrayLogEntry(id: 0, time: "2025-01-01T12:00:00Z", email: "", from: "", to: "", inbound: "", outbound: "", blocked: false)
        check(!e.displayTime.contains("T") && !e.displayTime.contains("Z"), e.displayTime)
        check(e.displayTime.contains("2025") || e.displayTime.contains("01.01") || e.displayTime.contains("янв"), e.displayTime)
    }
    await test("шкала графика: круглый верх на три шага, пустой график не делит на ноль") {
        checkEqual(LineChart.niceTop(0), 3)
        checkEqual(LineChart.niceTop(5.7), 6)
        checkEqual(LineChart.niceTop(130), 150)
        check(LineChart.niceTop(4_300_000) >= 4_300_000)
    }
    await test("новый клиент наследует flow у клиентов инбаунда, а не получает xtls-rprx-vision всегда") {
        let (ses, _) = await session(v3: true)
        defer { ses.shutdown() }
        checkEqual(ClientEditorModel(nil, defaultInbound: 1, session: ses).d.flow, "xtls-rprx-vision", "у Reality клиенты с flow")
        checkEqual(ClientEditorModel(nil, defaultInbound: 3, session: ses).d.flow, "", "у Hysteria2 flow нет")
    }
    await test("flow нового клиента пересчитывается при смене инбаундов, у существующего — нет") {
        let (ses, _) = await session(v3: true)
        defer { ses.shutdown() }
        let m = ClientEditorModel(nil, defaultInbound: 3, session: ses)
        m.d.inboundIds = [1]
        m.inboundsChanged(ses)
        checkEqual(m.d.flow, "xtls-rprx-vision")
        m.d.inboundIds = [3]
        m.inboundsChanged(ses)
        checkEqual(m.d.flow, "")
        guard var c = ses.clients.first else { return check(false, "нет клиентов") }
        c.flow = ""
        let e = ClientEditorModel(c, defaultInbound: nil, session: ses)
        e.d.inboundIds = [1]
        e.inboundsChanged(ses)
        checkEqual(e.d.flow, "", "у существующего клиента flow меняет только пользователь")
    }
    await test("удаление инбаунда: в 2.x предупреждаем, что удалятся и клиенты") {
        let (v3, _) = await session(v3: true)
        checkEqual(v3.inboundDeleteWarning, "Инбаунд и статистика его клиентов удалятся с сервера. Отменить это нельзя.")
        v3.shutdown()
        let (v2, _) = await session(v3: false)
        checkEqual(v2.inboundDeleteWarning, "Инбаунд и все его клиенты удалятся с сервера. Отменить это нельзя.")
        v2.shutdown()
    }
    await test("версии Xray: список с сервера и установка выбранной") {
        let (ses, fake) = await session(v3: true)
        defer { ses.shutdown() }
        let versions = try await ses.xrayVersions()
        checkEqual(versions, ["v26.3.27", "v25.10.31"])
        await ses.installXray("v25.10.31")
        checkEqual(fake.installedXray, "v25.10.31")
        check(!ses.isBusy("xray"))
        await ses.installXray("v1; rm -rf /")
        checkEqual(fake.installedXray, "v25.10.31", "версия с посторонними символами не уходит в запрос")
    }
    await test("в 2.x версии Xray — через server/ методом POST") {
        let (ses, fake) = await session(v3: false)
        defer { ses.shutdown() }
        let versions = try await ses.xrayVersions()
        checkEqual(versions, ["v26.3.27", "v25.10.31"])
        await ses.installXray("v26.3.27")
        checkEqual(fake.installedXray, "v26.3.27")
        let info = await ses.panelUpdateInfo()
        check(info == nil, "проверки обновлений в 2.x нет")
    }
    await test("обновление панели: ждём итог по runId, затем снова опрашиваем") {
        let (ses, _) = await session(v3: true)
        defer { ses.shutdown() }
        let info = await ses.panelUpdateInfo()
        checkEqual(info, PanelUpdateInfo(current: "3.4.1", latest: "3.11.0", available: true))
        await ses.updatePanel()
        checkEqual(ses.service, .running)
        checkEqual(ses.toast?.text, "3x-ui обновлена")
        check(MockURL.requests("panel/api/server/getUpdateStatus").count >= 2, "статус обновления перечитан, пока шло")
        check(!ses.isBusy("panel"))
    }
    await test("обновление не удалось — понятная ошибка") {
        let (ses, fake) = await session(v3: true)
        defer { ses.shutdown() }
        fake.updateResult = "failed"
        await ses.updatePanel()
        checkEqual(ses.toast?.isError, true)
        check(ses.toast?.text.contains("не обновилась") == true, ses.toast?.text ?? "")
    }
    await test("перезапуск панели: ждём, пока снова ответит") {
        let (ses, _) = await session(v3: true)
        defer { ses.shutdown() }
        await ses.restartPanel()
        checkEqual(ses.service, .running)
        checkEqual(ses.toast?.text, "Панель перезапущена")
        checkEqual(MockURL.requests("panel/api/setting/restartPanel").count, 1)
    }
    await test("остановка и запуск службы — фиксированными командами по SSH") {
        let (ses, _) = await session(v3: true)
        defer { ses.shutdown() }
        var sent: [String] = []
        ses.remote = { c in
            sent.append(c.line); return ProcResult(code: 0, out: "")
        }
        await ses.stopService()
        checkEqual(ses.service, .stopped)
        checkEqual(ses.status?.xrayRunning, false, "Xray остановлен вместе с панелью")
        await ses.startService()
        checkEqual(ses.service, .running)
        checkEqual(sent, ["x-ui stop", "x-ui start"])
        ses.remote = { _ in ProcResult(code: 1, out: "Fatal error: Please run this script with root privilege!") }
        await ses.stopService()
        checkEqual(ses.service, .running, "не остановилась — состояние прежнее")
        check(ses.toast?.text.contains("root") == true, ses.toast?.text ?? "")
    }
    await test("файл подписки качает сервер по SSH: http-адрес не упирается в ATS и закрытый порт") {
        let (ses, _) = await session(v3: true)
        defer { ses.shutdown() }
        var sent: [String] = []
        ses.remote = { c in
            sent.append(c.line); return ProcResult(code: 0, out: "{\"outbounds\":[]}")
        }
        let data = try await ses.downloadConfig(URL(string: "http://vpn.example.com:2096/json/abc123")!)
        checkEqual(String(decoding: data, as: UTF8.self), "{\"outbounds\":[]}")
        checkEqual(sent.count, 1)
        check(sent.first?.hasPrefix("curl ") == true, sent.first ?? "")
        check(sent.first?.hasSuffix("-- 'http://vpn.example.com:2096/json/abc123'") == true, sent.first ?? "")

        ses.remote = { _ in ProcResult(code: 22, out: "", err: "curl: (22) The requested URL returned error: 404") }
        await checkThrows({ _ = try await ses.downloadConfig(URL(string: "http://vpn.example.com/json/x")!) }) {
            ($0 as? PanelSession.DownloadError) == .refused
        }
        ses.remote = { _ in ProcResult(code: 7, out: "") }
        await checkThrows({ _ = try await ses.downloadConfig(URL(string: "http://vpn.example.com/json/x")!) }) {
            ($0 as? PanelSession.DownloadError) == .unreachable
        }
    }
}
