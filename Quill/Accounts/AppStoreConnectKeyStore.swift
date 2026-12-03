import Foundation
import Observation
import Security

protocol SecretStore: Sendable {
    func secret(for account: String) throws -> String?
    func setSecret(_ value: String, for account: String) throws
    func removeSecret(for account: String) throws
}

struct KeychainError: Error, LocalizedError {
    let status: OSStatus

    var errorDescription: String? {
        switch status {
        case errSecUserCanceled:
            "The Keychain request was cancelled."
        case errSecAuthFailed:
            "The Keychain refused access."
        default:
            "The Keychain returned error \(status)."
        }
    }
}

struct KeychainSecretStore: SecretStore {
    static let service = "app.quill.appstoreconnect"

    func secret(for account: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func setSecret(_ value: String, for account: String) throws {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw KeychainError(status: updateStatus) }
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(insert as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
    }

    func removeSecret(for account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}

final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    func secret(for account: String) throws -> String? {
        lock.withLock { values[account] }
    }

    func setSecret(_ value: String, for account: String) throws {
        lock.withLock { values[account] = value }
    }

    func removeSecret(for account: String) throws {
        _ = lock.withLock { values.removeValue(forKey: account) }
    }
}

@MainActor
@Observable
final class AppStoreConnectKeyStore {
    private(set) var keys: [AppStoreConnectKey] = []
    var defaultKeyID: UUID? {
        didSet { persist() }
    }

    static let shared = AppStoreConnectKeyStore()

    private(set) var errorMessage: String?

    private static let keysKey = "Quill.appStoreConnectKeys"
    private static let defaultKeyKey = "Quill.appStoreConnectDefaultKey"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let secrets: SecretStore

    init(defaults: UserDefaults = .standard, secrets: SecretStore = KeychainSecretStore()) {
        self.defaults = defaults
        self.secrets = secrets
        keys = Self.decode(defaults.data(forKey: Self.keysKey))
        defaultKeyID = defaults.string(forKey: Self.defaultKeyKey).flatMap(UUID.init(uuidString:))
    }

    var defaultKey: AppStoreConnectKey? {
        guard let defaultKeyID else { return nil }
        return keys.first { $0.id == defaultKeyID }
    }

    func canReadSecret(for key: AppStoreConnectKey) -> Bool {
        (try? secrets.secret(for: key.id.uuidString)) != nil
    }

    func add(name: String, issuerID: String, keyID: String, pem: String) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = AppStoreConnectKey(
            id: UUID(),
            name: trimmedName.isEmpty ? keyID : trimmedName,
            issuerID: issuerID.trimmingCharacters(in: .whitespacesAndNewlines),
            keyID: keyID.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: Date()
        )
        try secrets.setSecret(pem, for: key.id.uuidString)
        keys.append(key)
        if defaultKeyID == nil { defaultKeyID = key.id }
        persist()
    }

    func update(_ key: AppStoreConnectKey, pem: String?) throws {
        guard let index = keys.firstIndex(where: { $0.id == key.id }) else { return }
        keys[index] = key
        if let pem { try secrets.setSecret(pem, for: key.id.uuidString) }
        persist()
    }

    func remove(_ key: AppStoreConnectKey) {
        try? secrets.removeSecret(for: key.id.uuidString)
        keys.removeAll { $0.id == key.id }
        if defaultKeyID == key.id { defaultKeyID = keys.first?.id }
        persist()
    }

    func secret(for key: AppStoreConnectKey) -> String? {
        do {
            return try secrets.secret(for: key.id.uuidString)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    static func decode(_ data: Data?) -> [AppStoreConnectKey] {
        guard let data else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([AppStoreConnectKey].self, from: data)) ?? []
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(keys) {
            defaults.set(data, forKey: Self.keysKey)
        }
        defaults.set(defaultKeyID?.uuidString, forKey: Self.defaultKeyKey)
    }
}
