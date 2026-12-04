import Foundation

/// Тарифы хранятся по серверам: id инбаундов у каждой панели свои
enum TariffStore {
    /// Хранится имя набора, а не UserDefaults: он не Sendable. nil — стандартный набор.
    private static let storedSuite = Locked<String?>(nil)
    static var suiteName: String? {
        get { storedSuite.value }
        set { storedSuite.value = newValue }
    }
    static var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }
    private static func key(_ server: UUID) -> String { "tariffs.\(server.uuidString)" }

    static func load(_ server: UUID) -> [Tariff]? {
        guard let d = defaults.data(forKey: key(server)) else { return nil }
        return try? JSONDecoder().decode([Tariff].self, from: d)
    }

    static func remove(_ server: UUID) { defaults.removeObject(forKey: key(server)) }

    static func save(_ list: [Tariff], server: UUID) {
        if let d = try? JSONEncoder().encode(list) { defaults.set(d, forKey: key(server)) }
    }

    /// Тарифы сервера; при первом обращении — два стартовых на все включённые инбаунды
    static func tariffs(_ server: UUID, inbounds: [Inbound]) -> [Tariff] {
        let valid = Set(inbounds.map(\.id))
        if var list = load(server) {
            for i in list.indices { list[i].inboundIds = list[i].inboundIds.filter { valid.contains($0) } }
            return list
        }
        let all = inbounds.filter { $0.hasClients && $0.enable }.map(\.id)
        let starter = [
            Tariff(name: L("service.tariff.unlimited"), inboundIds: all, starter: .unlimited),
            Tariff(
                name: L("service.tariff.trial"), inboundIds: all, limitGB: 10, days: 7, startOnFirstUse: true, limitIp: 1,
                starter: .trial),
        ]
        save(starter, server: server)
        return starter
    }
}
