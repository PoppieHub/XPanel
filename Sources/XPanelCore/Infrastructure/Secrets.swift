import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Секреты (пароли SSH и панели, токены): AES-GCM, ключ в Secure Enclave с доступом по Touch ID / паролю Mac.
/// Запись — без отпечатка (нужен только открытый ключ), чтение — одно подтверждение за запуск.
/// Системная связка ключей не подходит: без Team ID macOS спрашивает пароль после каждой сборки.
enum Secrets {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: String] = [:]
    nonisolated(unsafe) private static var unlocked = false
    nonisolated(unsafe) private static var inFlight: Task<Bool, Never>?
    /// Только память (для тестов): ничего не пишется на диск и в Secure Enclave
    nonisolated(unsafe) static var memoryOnly = false

    struct Entry: Codable, Equatable { let eph: Data; let box: Data }

    private static var dir: URL { AppPaths.dir() }

    static func seal(_ value: String, to pub: P256.KeyAgreement.PublicKey) -> Entry? {
        let eph = P256.KeyAgreement.PrivateKey()
        guard let shared = try? eph.sharedSecretFromKeyAgreement(with: pub),
            let box = try? AES.GCM.seal(Data(value.utf8), using: derive(shared)),
            let combined = box.combined
        else { return nil }
        return Entry(eph: eph.publicKey.rawRepresentation, box: combined)
    }

    /// agree — согласование ключа: Secure Enclave в приложении, программный ключ в тестах
    static func open(_ e: Entry, agree: (P256.KeyAgreement.PublicKey) throws -> SharedSecret) -> String? {
        guard let eph = try? P256.KeyAgreement.PublicKey(rawRepresentation: e.eph),
            let shared = try? agree(eph),
            let box = try? AES.GCM.SealedBox(combined: e.box),
            let plain = try? AES.GCM.open(box, using: derive(shared))
        else { return nil }
        return String(data: plain, encoding: .utf8)
    }
    private static var keyURL: URL { dir.appendingPathComponent("vault.key") }
    private static var vaultURL: URL { dir.appendingPathComponent("vault.json") }

    private static func loadVault() -> [String: Entry] {
        guard let d = try? Data(contentsOf: vaultURL) else { return [:] }
        return (try? JSONDecoder().decode([String: Entry].self, from: d)) ?? [:]
    }

    private static func saveVault(_ v: [String: Entry]) {
        guard let d = try? JSONEncoder().encode(v) else { return }
        try? d.write(to: vaultURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultURL.path)
    }

    private static func publicKey() throws -> P256.KeyAgreement.PublicKey {
        if let blob = try? Data(contentsOf: keyURL) {
            // Открытая часть доступна без аутентификации
            let k = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob)
            return k.publicKey
        }
        var err: Unmanaged<CFError>?
        guard
            let acl = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                [.privateKeyUsage, .userPresence], &err)
        else {
            throw err!.takeRetainedValue() as Error
        }
        let k = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: acl)
        try k.dataRepresentation.write(to: keyURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        return k.publicKey
    }

    private static func derive(_ shared: SharedSecret) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data("XPanel.vault".utf8),
            sharedInfo: Data(), outputByteCount: 32)
    }

    static var needsUnlock: Bool {
        if memoryOnly { return false }
        lock.lock(); defer { lock.unlock() }
        return !unlocked && !loadVault().isEmpty
    }

    /// Расшифровать все записи. context — уже подтверждённый LAContext (тогда второго запроса не будет).
    @discardableResult
    static func unlock(context: LAContext? = nil, reason: String = L("service.unlock.reason")) async -> Bool {
        // NSLock.lock() в async-функциях запрещён в Swift 6 — только withLock без await внутри
        let (task, owner): (Task<Bool, Never>?, Bool) = lock.withLock {
            if unlocked { return (nil, false) }
            if let t = inFlight { return (t, false) }  // один запрос Touch ID на всех
            let t = Task { await performUnlock(context: context, reason: reason) }
            inFlight = t
            return (t, true)
        }
        guard let task else { return true }
        let ok = await task.value
        if owner { lock.withLock { inFlight = nil } }
        return ok
    }

    private static func performUnlock(context: LAContext?, reason: String) async -> Bool {
        let vault = loadVault()
        if vault.isEmpty {
            lock.withLock { unlocked = true }
            return true
        }
        guard let blob = try? Data(contentsOf: keyURL) else { return false }
        let ctx = context ?? LAContext()
        if context == nil {
            ctx.localizedFallbackTitle = L("service.unlock.usePassword")
            let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in c.resume(returning: ok) }
            }
            guard ok else { return false }
        }
        return await Task.detached { () -> Bool in
            guard let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob, authenticationContext: ctx)
            else { return false }
            var out: [String: String] = [:]
            for (account, e) in vault {
                if let s = open(e, agree: { try key.sharedSecretFromKeyAgreement(with: $0) }) { out[account] = s }
            }
            lock.withLock {
                for (k, v) in out where cache[k] == nil { cache[k] = v }
                unlocked = true
            }
            return true
        }.value
    }

    static func set(_ value: String, account: String) {
        if value.isEmpty { delete(account: account); return }
        lock.lock()
        if cache[account] == value { lock.unlock(); return }
        cache[account] = value
        lock.unlock()
        if memoryOnly { return }
        guard let pub = try? publicKey(), let entry = seal(value, to: pub) else { return }
        lock.lock()
        var v = loadVault()
        v[account] = entry
        saveVault(v)
        lock.unlock()
    }

    /// Только из памяти: до unlock() вернёт nil для зашифрованных записей
    static func get(account: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return cache[account]
    }

    static func has(account: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cache[account] != nil || (!memoryOnly && loadVault()[account] != nil)
    }

    static func delete(account: String) {
        lock.lock()
        cache[account] = nil
        if memoryOnly { lock.unlock(); return }
        var v = loadVault()
        if v.removeValue(forKey: account) != nil { saveVault(v) }
        lock.unlock()
        LegacyKeychain.delete(account: account)
    }

    static func migrateLegacy(accounts: [String]) {
        if memoryOnly { return }
        let flag = dir.appendingPathComponent("vault.migrated")
        guard !FileManager.default.fileExists(atPath: flag.path) else { return }
        for a in accounts {
            if let v = LegacyKeychain.get(account: a), !v.isEmpty {
                set(v, account: a)
                LegacyKeychain.delete(account: a)
            }
        }
        FileManager.default.createFile(atPath: flag.path, contents: Data())
    }
}

/// Старая связка ключей — только для переноса и удаления
enum LegacyKeychain {
    private static let service = "XPanel.ssh-password"

    static func get(account: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(account: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(q as CFDictionary)
    }
}
