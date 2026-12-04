import Foundation

@testable import XPanelCore

@MainActor
func stateSyncTests() async {
    suite("Состояние после действий")
    PanelSession.xrayConfirmInterval = .milliseconds(5)

    await test("Xray остановлен: кнопка и статус меняются сразу, старый кэш панели их не откатывает") {
        let (ses, fake, s) = await readySession()
        defer { ses.shutdown() }
        fake.staleStatusReads = 0
        check(ses.status?.xrayRunning == true)
        await ses.stopXray()
        checkEqual(ses.status?.xrayRunning, false, "после подтверждения — остановлен")
        check(!ses.isBusy("xray"))
        checkEqual(MockURL.requests("panel/api/server/stopXrayService").count, 1)
        check(MockURL.requests("panel/api/server/status").count >= 3, "статус перечитан, пока сервер не подтвердил")
        let log = EventLog.shared.entries(s.id)
        check(log.contains { $0.text == "Xray остановлен" && $0.level == .success })
        check(!log.contains { $0.text.hasPrefix("Xray остановился") }, "своё действие не пишется как авария")
        await ses.startXray()
        checkEqual(ses.status?.xrayRunning, true)
        checkEqual(MockURL.requests("panel/api/server/restartXrayService").count, 1, "запуск — через restart")
    }
    await test("пока ждём подтверждения, действие занято и повтор не уходит") {
        let (ses, _, _) = await readySession()
        defer { ses.shutdown() }
        PanelSession.xrayConfirmInterval = .milliseconds(30)
        defer { PanelSession.xrayConfirmInterval = .milliseconds(5) }
        let t = Task { await ses.stopXray() }
        try await Task.sleep(nanoseconds: 15_000_000)
        check(ses.isBusy("xray"), "занято во время подтверждения")
        checkEqual(ses.status?.xrayRunning, false, "интерфейс уже показывает «остановлен»")
        await ses.stopXray()
        await t.value
        checkEqual(MockURL.requests("panel/api/server/stopXrayService").count, 1, "второй клик проигнорирован")
    }
    await test("перезапуск Xray: статус «перезапускается», а не «запускается»") {
        let (ses, _, _) = await readySession()
        defer { ses.shutdown() }
        PanelSession.xrayConfirmInterval = .milliseconds(30)
        defer { PanelSession.xrayConfirmInterval = .milliseconds(5) }
        checkEqual(ses.xrayStateText, "работает")
        let t = Task { await ses.restartXray() }
        try await Task.sleep(nanoseconds: 15_000_000)
        checkEqual(ses.xrayStateText, "перезапускается…")
        await t.value
        checkEqual(ses.xrayStateText, "работает")
        let s = Task { await ses.stopXray() }
        try await Task.sleep(nanoseconds: 15_000_000)
        checkEqual(ses.xrayStateText, "останавливается…")
        await s.value
        checkEqual(ses.xrayStateText, "остановлен")
        let r = Task { await ses.restartXray() }
        try await Task.sleep(nanoseconds: 15_000_000)
        checkEqual(ses.xrayStateText, "запускается…", "перезапуск остановленного — это запуск")
        await r.value
    }
    await test("сервер не подтвердил — откат и понятная ошибка") {
        let (ses, fake, _) = await readySession()
        defer { ses.shutdown() }
        fake.xrayIgnoresCommands = true
        await ses.stopXray()
        checkEqual(ses.status?.xrayRunning, true, "состояние вернулось к настоящему")
        checkEqual(ses.toast?.isError, true)
        check(ses.toast?.text.contains("не остановился") == true, ses.toast?.text ?? "")
    }
    await test("переключатель инбаунда: сразу в новом положении, при ошибке — обратно") {
        let (ses, fake, _) = await readySession()
        defer { ses.shutdown() }
        await ses.setInbound(ses.inbounds[0], enabled: false)
        checkEqual(ses.inbounds[0].enable, false)
        fake.failSetEnable = true
        await ses.setInbound(ses.inbounds[0], enabled: true)
        checkEqual(ses.inbounds[0].enable, false, "ошибка — откат")
        checkEqual(ses.toast?.text, "Порт занят")
        check(!ses.isBusy("inbound:1"))
    }
    await test("переключатель клиента: откат при ошибке") {
        let (ses, _, _) = await readySession()
        defer { ses.shutdown() }
        let inner = MockURL.handler
        MockURL.handler = { r in r.path.hasPrefix("panel/api/clients/update/") ? MockURL.fail("Нет доступа") : inner(r) }
        await ses.setClient(ses.clients[0], enabled: false)
        checkEqual(ses.clients[0].enable, true)
        check(!ses.isBusy("client:anna"))
    }
}
