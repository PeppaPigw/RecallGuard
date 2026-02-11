import Foundation
import Security

public protocol APIKeyStoring: Sendable {
    func saveAPIKey(_ key: String, provider: String) throws
    func loadAPIKey(provider: String) throws -> String?
    func deleteAPIKey(provider: String) throws
}

public struct ExternalAPIKeyStore: APIKeyStoring {
    private let servicePrefix: String

    public init(servicePrefix: String = "com.recallguard.external") {
        self.servicePrefix = servicePrefix
    }

    public func saveAPIKey(_ key: String, provider: String) throws {
        try deleteAPIKey(provider: provider)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(provider: provider),
            kSecAttrAccount as String: "apikey",
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainStoreError.osStatus(status)
        }
    }

    public func loadAPIKey(provider: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(provider: provider),
            kSecAttrAccount as String: "apikey",
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
        ]

        var output: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &output)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainStoreError.osStatus(status)
        }

        guard let data = output as? Data else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    public func deleteAPIKey(provider: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(provider: provider),
            kSecAttrAccount as String: "apikey",
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.osStatus(status)
        }
    }

    private func service(provider: String) -> String {
        "\(servicePrefix).\(provider.lowercased())"
    }
}
