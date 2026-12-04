import CryptoKit
import Foundation

@testable import XPanelCore

@MainActor
func securityTests() async {
    suite("Аргументы ssh")
    func server(_ auth: Server.AuthMethod = .key) -> Server {
        var s = Server(); s.host = "demo-node"; s.user = "root"; s.localPort = 28100; s.panelPort = 45432; s.authMethod = auth; return s
    }
    await test("туннель только на 127.0.0.1, строгая проверка ключа, без проброса агента") {
        let a = Tunnel.sshArguments(for: server())
        let pairs = Set(zip(a, a.dropFirst()).map { "\($0) \($1)" })
        check(pairs.contains("-L 127.0.0.1:28100:127.0.0.1:45432"), "\(a)")
        for o in [
            "StrictHostKeyChecking=yes", "ControlMaster=no", "ControlPath=none", "ForwardAgent=no",
            "ForwardX11=no", "PermitLocalCommand=no", "GatewayPorts=no", "ExitOnForwardFailure=yes", "BatchMode=yes",
        ] {
            check(pairs.contains("-o \(o)"), "нет -o \(o)")
        }
        checkEqual(Array(a.suffix(2)), ["--", "root@demo-node"], "цель после «--»")
        check(!a.contains("-A") && !a.contains("-X"))
    }
    await test("команда на сервере: без проброса, строгая проверка ключа, фиксированная строка после цели") {
        for bad in ["http://h/x'; rm -rf ~; '", "http://h/x$(id)", "file:///etc/passwd", "ftp://h/x"] {
            check(URL(string: bad).flatMap(RemoteURL.init) == nil, "адрес не попадает в удалённый шелл: \(bad)")
        }
        checkEqual(URL(string: "http://h/x`id` b").flatMap(RemoteURL.init)?.value, "http://h/x%60id%60%20b", "кодируется до шелла")
        check(RemoteURL(URL(string: "https://[2001:db8::1]:2096/clash/Ab-9_x?x=1")!) != nil)
        let a = Tunnel.execArguments(for: server(), command: .stopPanel)
        let pairs = Set(zip(a, a.dropFirst()).map { "\($0) \($1)" })
        check(!a.contains("-L") && !a.contains("-N"), "\(a)")
        for o in ["StrictHostKeyChecking=yes", "ForwardAgent=no", "PermitLocalCommand=no", "BatchMode=yes"] {
            check(pairs.contains("-o \(o)"), "нет -o \(o)")
        }
        checkEqual(Array(a.suffix(3)), ["--", "root@demo-node", "x-ui stop"])
    }
    await test("цель всегда после «--», даже если хост похож на опцию") {
        var s = server(); s.host = "-oProxyCommand=x"
        let a = Tunnel.sshArguments(for: s)
        checkEqual(a.firstIndex(of: "--").map { $0 + 1 }, a.firstIndex(of: "root@-oProxyCommand=x"))
        check(s.validationError != nil, "и такой хост вообще не пройдёт проверку")
    }
    await test("порт и пользователь из ssh config, ключ из настроек") {
        var s = server(); s.sshPort = 0; s.user = ""; s.keyPath = "~/.ssh/id_test"
        let a = Tunnel.sshArguments(for: s)
        check(!a.contains("-p"), "порт 0 → не передаём -p")
        check(!a.contains("-l"))
        checkEqual(a.last, "demo-node")
        check(a.contains((("~/.ssh/id_test") as NSString).expandingTildeInPath), "тильда раскрыта")
        check(a.contains("IdentitiesOnly=yes"))
        s.sshPort = 2222
        let b = Tunnel.sshArguments(for: s)
        checkEqual(b.firstIndex(of: "-p").map { b[$0 + 1] }, "2222")
    }
    await test("вход по паролю: без BatchMode, только пароль") {
        let a = Tunnel.sshArguments(for: server(.password))
        check(!a.contains("BatchMode=yes"))
        check(a.contains("PubkeyAuthentication=no"))
        check(a.contains("NumberOfPasswordPrompts=1"))
    }

    suite("ssh config, known_hosts, путь панели")
    await test("разбор ssh -G") {
        let rh = HostKeys.parseSSHConfig(
            "user root\nhostname 198.51.100.42\nport 2222\nuserknownhostsfile ~/.ssh/known_hosts ~/.ssh/kh2\n", host: "demo-node")
        checkEqual(rh.hostname, "198.51.100.42"); checkEqual(rh.port, 2222)
        checkEqual(rh.knownHostsFiles.first, ("~/.ssh/known_hosts" as NSString).expandingTildeInPath)
        checkEqual(rh.knownHostsFiles.count, 2)
        checkEqual(rh.knownHostsName, "[198.51.100.42]:2222")
        checkEqual(HostKeys.parseSSHConfig("", host: "x").knownHostsName, "x")
    }
    await test("настоящий ssh -G для алиаса без сети") {
        var s = Server(); s.host = "xpanel-test.invalid"; s.sshPort = 2200; s.user = "u"
        let rh = await HostKeys.resolve(s)
        checkEqual(rh?.hostname, "xpanel-test.invalid"); checkEqual(rh?.port, 2200)
    }
    await test("подтверждённый ключ записывается в known_hosts и находится ssh-keygen") {
        let d = tempDir("kh")
        defer { try? FileManager.default.removeItem(at: d) }
        let keyPath = d.appendingPathComponent("k").path
        _ = await runTool("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", keyPath])
        let pub = try String(contentsOfFile: keyPath + ".pub", encoding: .utf8).split(separator: " ").prefix(2).joined(separator: " ")
        let kh = d.appendingPathComponent("sub/known_hosts").path
        let rh = ResolvedHost(hostname: "203.0.113.9", port: 2222, knownHostsFiles: [kh])
        try HostKeys.trust(rh, lines: "[203.0.113.9]:2222 \(pub)")
        let found = await runTool("/usr/bin/ssh-keygen", ["-F", rh.knownHostsName, "-f", kh])
        checkEqual(found.code, 0, "ssh-keygen -F нашёл ключ")
        let perms = try FileManager.default.attributesOfItem(atPath: kh)[.posixPermissions] as? Int
        checkEqual(perms, 0o600, "known_hosts только для владельца")
        let other = await runTool("/usr/bin/ssh-keygen", ["-F", "203.0.113.9", "-f", kh])
        check(other.out.isEmpty, "на порту 22 этот ключ не считается известным")
    }
    await test("путь панели из x-ui setting -show") {
        checkEqual(PanelProbe.parseBasePath("username: a\npassword: b\nport: 2053\nwebBasePath: /demo_panel/\n"), "/demo_panel/")
        checkEqual(PanelProbe.parseBasePath("  webBasePath:   /x/  "), "/x/")
        check(PanelProbe.parseBasePath("webBasePath: ") == nil)
        check(PanelProbe.parseBasePath("webBasePath: /a;rm -rf/") == nil, "отказ на подозрительных символах")
        check(PanelProbe.parseBasePath("notwebBasePath: /x/") == nil)
        check(PanelProbe.parseBasePath("") == nil)
    }

    suite("Пароль SSH через askpass")
    await test("askpass отвечает только на запрос пароля") {
        check(Askpass.shouldAnswer("root@192.0.2.14's password: "))
        check(Askpass.shouldAnswer("Пароль:"))
        check(!Askpass.shouldAnswer("Are you sure you want to continue connecting (yes/no/[fingerprint])?"))
        check(!Askpass.shouldAnswer("Enter passphrase for key '/x': "))
        check(!Askpass.shouldAnswer("Allow use of key? "))
    }
    await test("одноразовый канал: отдаёт пароль один раз и исчезает") {
        guard let path = AskpassChannel.make(secret: "s3cret") else { check(false, "канал не создан"); return }
        var st = stat()
        checkEqual(lstat(path, &st), 0)
        check((st.st_mode & S_IFMT) == S_IFIFO, "это FIFO")
        checkEqual(Int(st.st_mode & 0o777), 0o600, "права только владельца")
        let data = await Task.detached { FileHandle(forReadingAtPath: path)?.readDataToEndOfFile() }.value
        checkEqual(data.flatMap { String(data: $0, encoding: .utf8) }, "s3cret\n")
        try? await Task.sleep(nanoseconds: 200_000_000)
        check(!FileManager.default.fileExists(atPath: path), "канал удалён после чтения")
    }
    await test("режим askpass бинарника не отвечает на вопрос о ключе хоста") {
        let exe = ProcessInfo.processInfo.environment["XPANEL_APP_BINARY"]
        guard let exe, FileManager.default.isExecutableFile(atPath: exe) else {
            check(true); return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["Are you sure you want to continue connecting (yes/no)?"]
        p.environment = ["XPANEL_ASKPASS_FIFO": "/nonexistent"]
        try p.run(); p.waitUntilExit()
        checkEqual(p.terminationStatus, 1)
    }

    suite("Висящие туннели")
    await test("реестр: учёт pid и очистка не трогает чужие процессы") {
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate() }
        TunnelRegistry.add(pid: sleeper.processIdentifier, port: 28999)
        checkEqual(TunnelRegistry.load()[String(sleeper.processIdentifier)], 28999)
        TunnelRegistry.cleanupStaleSync()
        check(sleeper.isRunning, "процесс без ssh и нашего -L не убит")
        check(TunnelRegistry.load().isEmpty, "реестр очищен")
        TunnelRegistry.add(pid: 1, port: 1); TunnelRegistry.remove(pid: 1)
        check(TunnelRegistry.load().isEmpty)
    }

    suite("Хранилище секретов")
    await test("шифрование записи: расшифровывается только своим ключом") {
        let k = P256.KeyAgreement.PrivateKey()
        let e = Secrets.seal("пароль 🔑", to: k.publicKey)!
        checkEqual(Secrets.open(e, agree: { try k.sharedSecretFromKeyAgreement(with: $0) }), "пароль 🔑")
        let other = P256.KeyAgreement.PrivateKey()
        check(Secrets.open(e, agree: { try other.sharedSecretFromKeyAgreement(with: $0) }) == nil, "чужой ключ")
        var box = e.box; box[box.count - 1] ^= 1
        check(
            Secrets.open(Secrets.Entry(eph: e.eph, box: box), agree: { try k.sharedSecretFromKeyAgreement(with: $0) }) == nil,
            "подделка обнаружена")
        let e2 = Secrets.seal("пароль 🔑", to: k.publicKey)!
        check(e.box != e2.box && e.eph != e2.eph, "одинаковые пароли шифруются по-разному")
        check(!(String(data: e.box, encoding: .utf8) ?? "").contains("пароль"), "в открытом виде не хранится")
    }
    await test("API хранилища в памяти") {
        Secrets.set("a", account: "t1")
        checkEqual(Secrets.get(account: "t1"), "a")
        check(Secrets.has(account: "t1"))
        Secrets.set("", account: "t1")
        check(Secrets.get(account: "t1") == nil, "пустое значение удаляет")
        Secrets.set("b", account: "t2"); Secrets.delete(account: "t2")
        check(!Secrets.has(account: "t2"))
        check(
            !FileManager.default.fileExists(atPath: AppPaths.dir().appendingPathComponent("vault.json").path),
            "в тестах на диск ничего не пишется")
    }

    await test("встроенная веб-панель: WebKit видит все методы делегата (необязательные методы с неверной сигнатурой молча пропускаются)") {
        let d = WebDelegate(port: 28100)
        for sel in [
            "webView:decidePolicyForNavigationAction:decisionHandler:", "webView:decidePolicyForNavigationResponse:decisionHandler:",
            "webView:didReceiveAuthenticationChallenge:completionHandler:", "webView:navigationAction:didBecomeDownload:",
            "webView:navigationResponse:didBecomeDownload:", "download:decideDestinationUsingResponse:suggestedFilename:completionHandler:",
            "downloadDidFinish:", "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:",
            "webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:",
            "webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:",
            "webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler:", "webView:didFinishNavigation:",
        ] {
            check(d.responds(to: NSSelectorFromString(sel)), sel)
        }
    }

    suite("Журнал событий")
    await test("пишет, читает после перезапуска, обрезает и экспортирует") {
        let d = tempDir("events")
        defer { try? FileManager.default.removeItem(at: d) }
        let id = UUID()
        let log = EventLog(directory: d)
        log.add(id, .success, "Туннель открыт")
        log.add(id, .error, "Сервер не принял вход")
        log.add(id, .info, "Туннель закрыт")
        checkEqual(log.entries(id).map(\.text), ["Туннель открыт", "Сервер не принял вход", "Туннель закрыт"])
        let lines = try String(contentsOf: d.appendingPathComponent(id.uuidString + ".jsonl"), encoding: .utf8)
            .split(separator: "\n")
        checkEqual(lines.count, 3)
        let again = EventLog(directory: d)
        checkEqual(again.entries(id).map(\.level), [.success, .error, .info])
        let text = again.exportText(id, title: "Финляндия")
        check(text.contains("«Финляндия»")); check(text.contains("[ошибка]  Сервер не принял вход"))
        again.limit = 2
        again.add(id, .info, "четвёртое")
        checkEqual(again.entries(id).map(\.text), ["Туннель закрыт", "четвёртое"], "остаются последние")
        checkEqual(EventLog(directory: d).entries(id).count, 2, "обрезка сохранена на диск")
        let perms = try FileManager.default.attributesOfItem(atPath: d.appendingPathComponent(id.uuidString + ".jsonl").path)[
            .posixPermissions]
        checkEqual((perms as? NSNumber)?.intValue, 0o600, "после обрезки файл по-прежнему только для владельца")
        again.clear(id)
        check(EventLog(directory: d).entries(id).isEmpty)
    }
}
