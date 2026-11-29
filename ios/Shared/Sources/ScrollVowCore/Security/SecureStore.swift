import Foundation
#if canImport(Security)
import Security
#endif

enum SecureStoreError: Error, Equatable {
    case keychain(status: Int32)
}

/// Storage for security-sensitive values. The app uses the iOS Keychain; tests
/// use the in-memory implementation.
protocol SecureStore: AnyObject {
    func read(_ key: String) throws -> Data?
    func write(_ data: Data, for key: String) throws
    func delete(_ key: String) throws
}

final class InMemorySecureStore: SecureStore {
    private var values: [String: Data] = [:]

    init() {}

    func read(_ key: String) throws -> Data? { values[key] }
    func write(_ data: Data, for key: String) throws { values[key] = data }
    func delete(_ key: String) throws { values[key] = nil }
}

#if canImport(Security)
/// Generic-password Keychain items that never leave this device: they are not
/// synchronised through iCloud Keychain and are not included in backups that
/// are restored to a different device.
final class KeychainStore: SecureStore {
    private let service: String

    init(service: String) {
        self.service = service
    }

    func read(_ key: String) throws -> Data? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw SecureStoreError.keychain(status: status)
        }
        return item as? Data
    }

    func write(_ data: Data, for key: String) throws {
        let query = baseQuery(for: key)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            for (attribute, value) in attributes {
                item[attribute] = value
            }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw SecureStoreError.keychain(status: status)
        }
    }

    func delete(_ key: String) throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecureStoreError.keychain(status: status)
        }
    }

    private func baseQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: false,
        ]
    }
}
#endif
