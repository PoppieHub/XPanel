import Foundation
import Observation

/// Агент сканеров на одном сервере: состояние, визиты, переключатели. Команды идут по SSH (`PanelSession.remote`),
/// визиты копятся в `ScanStore` и опрашиваются раз в минуту на открытом разделе, иначе раз в 5 минут
@MainActor
@Observable
final class ScannerMonitor {
    enum Phase: Equatable { case unknown, notInstalled, ready, failed(String) }
    enum Job: Hashable { case check, install, update, uninstall, mode, ntfy, setting(ScannerSwitch), watch(ScanSource), rule(String) }

    private(set) var phase: Phase = .unknown
    private(set) var status = ScannerStatus()
    private(set) var visits: [ScanVisit] = []
    private(set) var jobs: Set<Job> = []
    private(set) var lastSync: Date?
    private(set) var seen = Date.distantPast
    private(set) var notify = true
    /// С какого момента копится история на этом Mac
    private(set) var firstHit: Date?

    @ObservationIgnored weak var session: PanelSession?
    @ObservationIgnored var store = ScanStore()
    @ObservationIgnored private var snapshot = ScanStore.Snapshot()
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored var preview = false
    /// Агент на сервере старее, чем в приложении, — обновляем сами один раз за сессию: заходить и жать кнопку не всегда есть возможность
    @ObservationIgnored private var autoUpdated = false
    /// Новый визит РКН: уведомление macOS ставит приложение (слой App)
    @ObservationIgnored static var onRKNVisit: (@MainActor (String, ScanVisit) -> Void)?
    /// Серверы XPanel: их адреса агент держит в исключениях. Задаёт приложение — слой App знает хранилище серверов
    @ObservationIgnored static var servers: (@MainActor () -> [Server])?
    /// Первый запрос — после загрузки панели, не одновременно с ней; тесты отключают фоновый опрос
    nonisolated(unsafe) static var firstDelay: Duration = .seconds(1)

    /// Раздел открыт: опрос чаще, и визиты считаются просмотренными
    var isOpen = false {
        didSet {
            guard isOpen != oldValue else { return }
            if isOpen { markSeen() }
            if watchTask != nil { start() }
        }
    }

    var serverName: String? { session?.server.displayName }
    /// Все записи за 31 день — для выгрузки
    var hits: [ScanHit] { snapshot.hits }
    var unseenRKN: Int { visits.lazy.filter { $0.source == .rkn && $0.end > self.seen }.count }
    var lastRKN: ScanVisit? { visits.first { $0.source == .rkn } }
    func busy(_ j: Job) -> Bool { jobs.contains(j) }
    var outdated: Bool { status.installed && status.version < ScanAgent.version }

    private var serverID: UUID? { session?.server.id }

    private func loadSnapshot() {
        guard !loaded, let id = serverID else { return }
        loaded = true
        snapshot = store.load(id)
        seen = snapshot.seen
        notify = snapshot.notify
        if phase == .unknown, let raw = snapshot.status, let j = JSON.parse(Data(raw.utf8)), !j["installed"].isNull {
            status = ScannerStatus(j)
            phase = status.installed ? .ready : .notInstalled
        }
        rebuild()
    }

    private func save() {
        guard let id = serverID, !preview else { return }
        store.save(id, snapshot)
    }

    private func rebuild() {
        visits = ScanVisit.group(snapshot.hits)
        firstHit = snapshot.hits.first?.time
    }

    func start() {
        watchTask?.cancel()
        loadSnapshot()
        guard !preview else { return }
        watchTask = Task { [weak self] in
            try? await Task.sleep(for: Self.firstDelay)
            var first = true
            while !Task.isCancelled {
                guard let pause = await self?.tick(first: first) else { return }
                first = false
                try? await Task.sleep(for: pause)
            }
        }
    }

    func stop() {
        watchTask?.cancel()
        watchTask = nil
    }

    /// Не установлен — на сервер не ходим, пока раздел не откроют
    private func tick(first: Bool) async -> Duration {
        let open = isOpen && PanelSession.windowVisible
        if first || phase == .unknown || (open && phase != .ready) {
            await refresh()
        } else if phase == .ready, status.enabled {
            await sync()
        }
        return .seconds(open ? 60 : 300)
    }

    /// Для команд извне: дождаться первой проверки агента, если она идёт прямо сейчас
    func settle() async {
        if phase == .unknown, !jobs.contains(.check) { await refresh() }
        var waited = 0
        while jobs.contains(.check) || jobs.contains(.install), waited < 600 {
            try? await Task.sleep(for: .milliseconds(200))
            waited += 1
        }
    }

    func refresh() async {
        guard !preview, let remote = session?.remote, !jobs.contains(.check) else { return }
        jobs.insert(.check)
        defer { jobs.remove(.check) }
        let r = await remote(.scanner(.status))
        guard apply(r) else { return }
        if outdated, !autoUpdated {
            autoUpdated = true
            session?.log(.info, L("service.scanners.autoUpdate \(status.version) \(ScanAgent.version)"))
            jobs.remove(.check)
            await install()
            return
        }
        if status.installed {
            await syncPeers()
            await sync()
        }
    }

    /// Адреса всех серверов XPanel — в исключения агента; отправляем, только когда список поменялся
    private func syncPeers() async {
        guard let servers = Self.servers?(), let remote = session?.remote else { return }
        var addresses: [String] = []
        for s in servers {
            let host = await HostKeys.resolve(s)?.hostname ?? s.host
            for a in await HostAddresses.resolve(host) where !addresses.contains(a) { addresses.append(a) }
        }
        addresses.sort()
        guard !addresses.isEmpty, addresses != status.peers.sorted(), let data = try? JSONSerialization.data(withJSONObject: addresses)
        else { return }
        let r = await remote(.scanner(.peers(data)))
        if r.code == 0 { apply(r) } else { session?.log(.warning, Self.error(r)) }
    }

    /// Ответ агента со статусом; false — ошибка уже показана в состоянии раздела
    @discardableResult private func apply(_ r: ProcResult) -> Bool {
        guard r.code == 0, let j = JSON.parse(Data(r.out.utf8)), !j["installed"].isNull else {
            if phase != .ready { phase = .failed(Self.error(r)) }
            return false
        }
        status = ScannerStatus(j)
        phase = status.installed ? .ready : .notInstalled
        /// Счётчики в ответе меняются каждый раз: сохраняем, только когда поменялось то, что видно сразу при входе
        let key = Self.stableStatus(j)
        if snapshot.status.flatMap({ JSON.parse(Data($0.utf8)) }).map(Self.stableStatus) != key {
            snapshot.status = r.out
            save()
        }
        return true
    }

    func sync() async {
        guard !preview, let remote = session?.remote else { return }
        loadSnapshot()
        let since = snapshot.since
        let r = await remote(.scanner(.events(since: since)))
        guard r.code == 0, let j = JSON.parse(Data(r.out.utf8)) else { return }
        let new = j["events"].array.compactMap(ScanHit.init)
        let before = Set(visits.filter { $0.source == .rkn }.map(\.id))
        snapshot.hits = ScanStore.merge(snapshot.hits, new, now: Date())
        /// Следующий запрос — с последней записи (её повтор отсекает merge), но не дальше минуты назад
        snapshot.since = max(since, Int(new.last?.time.timeIntervalSince1970 ?? 0), j["now"].int - 60)
        lastSync = Date()
        /// История — мегабайты: на диск только когда пришло новое
        if !new.isEmpty {
            rebuild()
            save()
        }
        if since > 0, notify, let server = session?.server.displayName {
            let fresh = visits.filter { $0.source == .rkn && !before.contains($0.id) && $0.end > Date().addingTimeInterval(-3600) }
            for v in fresh.prefix(3) { Self.onRKNVisit?(server, v) }
        }
        if isOpen { markSeen() }
    }

    func markSeen() {
        guard let last = visits.first?.end, last > seen else { return }
        seen = last
        snapshot.seen = last
        save()
    }

    func setNotify(_ on: Bool) {
        notify = on
        snapshot.notify = on
        save()
    }

    func install() async {
        guard let remote = session?.remote, begin(.install) else { return }
        defer { jobs.remove(.install) }
        let arch = await remote(.scanner(.arch))
        guard arch.code == 0, let a = ScanArch(uname: arch.out) else {
            return fail(
                arch.code == 0 ? L("errors.scanners.arch \(arch.out.trimmingCharacters(in: .whitespacesAndNewlines))") : Self.error(arch))
        }
        guard ScanAgent.binary(a) != nil else { return fail(L("errors.scanners.noAgent")) }
        let wasInstalled = status.installed
        let r = await remote(.scanner(.install(a)))
        guard apply(r), status.installed else { return fail(Self.error(r)) }
        done(wasInstalled ? L("service.scanners.updatedAgent") : L("service.scanners.installed"))
        await syncPeers()
        await sync()
    }

    func uninstall() async {
        await run(.uninstall, .uninstall, L("service.scanners.removed"))
        if !status.installed {
            snapshot = ScanStore.Snapshot()
            if let id = serverID { store.remove(id) }
            rebuild()
        }
    }

    func updateLists() async { await run(.update, .update, L("service.scanners.listsUpdated")) }

    func set(_ s: ScannerSwitch, _ on: Bool) async {
        let old = status
        status.set(s, on)
        await run(.setting(s), .set(s, on), Self.switchText(s, on), rollback: old)
    }

    /// Источник: блокировать по режиму или только записывать визиты
    func setWatch(_ s: ScanSource, _ on: Bool) async {
        let old = status
        status.sources[s]?.watch = on
        await run(
            .watch(s), .watch(s, on),
            on ? L("service.scanners.watchOn") : L("service.scanners.watchOff"), rollback: old)
    }

    func setMode(_ m: ScanMode) async {
        guard m != status.mode, begin(.mode) else { return }
        defer { jobs.remove(.mode) }
        let old = status
        status.block = m.block
        status.web = m.web
        for (sw, on) in [(ScannerSwitch.web, m.web), (.block, m.block)] where old.isOn(sw) != on {
            guard await call(.set(sw, on), rollback: old) else { return }
        }
        done(L("service.scanners.mode \(Self.modeTitle(m))"))
    }

    func allow(_ a: ScanAddress) async { await run(.rule(a.value), .allow(a), L("service.scanners.allowed \(a.value)")) }
    func deny(_ a: ScanAddress) async { await run(.rule(a.value), .deny(a), L("service.scanners.denied \(a.value)")) }
    func forget(_ a: ScanAddress) async { await run(.rule(a.value), .forget(a), L("service.scanners.forgotten \(a.value)")) }

    func addList(_ u: RemoteURL) async { await run(.rule(u.value), .listAdd(u), L("service.scanners.listAdded")) }
    func removeList(_ u: RemoteURL) async { await run(.rule(u.value), .listRemove(u), L("service.scanners.listRemoved")) }

    /// Пустой топик выключает ntfy. Имя сервера — в заголовок уведомления, язык — для текста
    func configureNtfy(url: String, topic: String, level: NtfyLevel) async {
        let body: [String: String] = [
            "url": url, "topic": topic, "level": level.rawValue, "lang": L10n.language, "name": session?.server.displayName ?? "",
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        await run(.ntfy, .ntfy(data), topic.isEmpty ? L("service.scanners.ntfyOff") : L("service.scanners.ntfySaved"))
    }

    func testNtfy() async {
        guard let remote = session?.remote, begin(.ntfy) else { return }
        defer { jobs.remove(.ntfy) }
        let r = await remote(.scanner(.ntfyTest))
        if r.code == 0 { done(L("service.scanners.ntfySent")) } else { fail(Self.error(r)) }
    }

    private func run(_ job: Job, _ cmd: ScannerCommand, _ text: String, rollback: ScannerStatus? = nil) async {
        guard begin(job) else { return }
        defer { jobs.remove(job) }
        if await call(cmd, rollback: rollback) { done(text) }
    }

    private func call(_ cmd: ScannerCommand, rollback: ScannerStatus?) async -> Bool {
        guard let remote = session?.remote else { return false }
        let r = await remote(.scanner(cmd))
        if r.code == 0, apply(r) { return true }
        if let rollback { status = rollback }
        fail(Self.error(r))
        return false
    }

    private func begin(_ j: Job) -> Bool { jobs.insert(j).inserted }

    private func done(_ text: String) {
        session?.show(text)
        session?.log(.success, text)
    }

    private func fail(_ text: String) {
        session?.show(text, error: true)
        session?.log(.error, text)
    }

    /// Ответ агента «XPS_ERROR …», sudo без прав, нет nft — понятными словами
    static func error(_ r: ProcResult) -> String {
        let text = r.out + "\n" + r.err
        if text.contains("XPS_NO_NFT") { return L("errors.scanners.noNft") }
        if text.contains("XPS_NO_SYSTEMD") { return L("errors.scanners.noSystemd") }
        if text.contains("root required") || text.contains("sudo:") && text.contains("password") { return L("errors.remote.needsRoot") }
        if text.contains("could not download") { return L("errors.scanners.download") }
        if text.contains("XPS_ERROR list") || text.contains("bad list URL") { return L("errors.scanners.list") }
        if text.contains("ntfy") && text.contains("HTTP") { return L("errors.scanners.ntfy") }
        if let line = text.split(separator: "\n").first(where: { $0.hasPrefix("XPS_ERROR ") }) {
            return L("errors.remote.failed \(String(line.dropFirst(10)))")
        }
        return PanelSession.remoteError(ProcResult(code: r.code, out: r.out.isEmpty ? r.err : r.out))
    }

    /// Что видно при входе до первого запроса: установлен ли, режим, источники, правила — без счётчиков и времени
    private static func stableStatus(_ j: JSON) -> String {
        let keys = ["installed", "version", "enabled", "block", "web", "allow", "deny", "lists", "ntfy", "auto"]
        return keys.map { "\($0)=\(j[$0])" }.joined(separator: ";")
    }

    static func modeTitle(_ m: ScanMode) -> String {
        switch m {
        case .record: L("scanners.mode.record")
        case .protect: L("scanners.mode.protect")
        case .strict: L("scanners.mode.strict")
        }
    }

    private static func switchText(_ s: ScannerSwitch, _ on: Bool) -> String {
        switch s {
        case .enabled: on ? L("service.scanners.enabled") : L("service.scanners.disabled")
        default: on ? L("service.scanners.sourceOn") : L("service.scanners.sourceOff")
        }
    }

    /// Демо и снимки: агент «установлен», визиты за месяц без обращения к серверу
    func loadPreview(status: ScannerStatus, hits: [ScanHit]) {
        preview = true
        loaded = true
        self.status = status
        snapshot.hits = hits
        rebuild()
        phase = status.installed ? .ready : .notInstalled
        lastSync = Date()
        if isOpen { markSeen() }
    }
}
