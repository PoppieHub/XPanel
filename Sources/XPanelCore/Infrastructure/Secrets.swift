import CryptoKit
import Foundation
import LocalAuthentication
import Security
import Synchronization

/// Секреты (пароли SSH и панели, токены): AES-GCM, ключ в Secure Enclave с доступом по Touch ID / паролю Mac.
/// Запись — без отпечатка (нужен только открытый ключ), чтение — одно подтверждение за запуск.
/// Системная связка ключей не подходит: без Team ID macOS спрашивает пароль после каждой сборки.
enum Secrets {
    private struct State {
        var cache: [String: String] = [:]
        var unlocked = false
        var inFlight: Task<Bool, Never>?
        var memoryOnly = false
    }
    private static let state = Mutex(State())

    /// Только память (для тестов): ничего не пишется на диск и в Secure Enclave
    static var memoryOnly: Bool {
        get { state.withLock { $0.memoryOnly } }
        set { state.withLock { $0.memoryOnly = newValue } }
    }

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
        state.withLock { !$0.memoryOnly && !$0.unlocked && !loadVault().isEmpty }
    }

    /// Расшифровать все записи; параллельные вызовы ждут один общий запрос Touch ID
    @discardableResult
    static func unlock(reason: String = L("service.unlock.reason")) async -> Bool {
        let (task, owner): (Task<Bool, Never>?, Bool) = state.withLock {
            if $0.unlocked { return (nil, false) }
            if let t = $0.inFlight { return (t, false) }
            let t = Task { await performUnlock(reason: reason) }
            $0.inFlight = t
            return (t, true)
        }
        guard let task else { return true }
        let ok = await task.value
        if owner { state.withLock { $0.inFlight = nil } }
        return ok
    }

    private static func performUnlock(reason: String) async -> Bool {
        let vault = loadVault()
        if vault.isEmpty {
            state.withLock { $0.unlocked = true }
            return true
        }
        guard let blob = try? Data(contentsOf: keyURL) else { return false }
        let ctx = LAContext()
        ctx.localizedFallbackTitle = L("service.unlock.usePassword")
        do {
            guard try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { return false }
        } catch {
            return false
        }
        guard let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob, authenticationContext: ctx)
        else { return false }
        var out: [String: String] = [:]
        for (account, e) in vault {
            if let s = open(e, agree: { try key.sharedSecretFromKeyAgreement(with: $0) }) { out[account] = s }
        }
        state.withLock {
            for (k, v) in out where $0.cache[k] == nil { $0.cache[k] = v }
            $0.unlocked = true
        }
        return true
    }

    static func set(_ value: String, account: String) {
        if value.isEmpty { return delete(account: account) }
        let skip = state.withLock {
            if $0.cache[account] == value { return true }
            $0.cache[account] = value
            return $0.memoryOnly
        }
        if skip { return }
        guard let pub = try? publicKey(), let entry = seal(value, to: pub) else { return }
        state.withLock { _ in
            var v = loadVault()
            v[account] = entry
            saveVault(v)
        }
    }

    /// Только из памяти: до unlock() вернёт nil для зашифрованных записей
    static func get(account: String) -> String? {
        state.withLock { $0.cache[account] }
    }

    static func has(account: String) -> Bool {
        state.withLock { $0.cache[account] != nil || (!$0.memoryOnly && loadVault()[account] != nil) }
    }

    static func delete(account: String) {
        let memoryOnly = state.withLock {
            $0.cache[account] = nil
            guard !$0.memoryOnly else { return true }
            var v = loadVault()
            if v.removeValue(forKey: account) != nil { saveVault(v) }
            return false
        }
        if !memoryOnly { LegacyKeychain.delete(account: account) }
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
