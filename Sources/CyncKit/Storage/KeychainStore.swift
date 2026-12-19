import Foundation
import Security

public struct KeychainStore: Sendable {
    public let service: String
    public let account: String

    public init(service: String = "com.cyncmenu.app", account: String = "cync_session") {
        self.service = service
        self.account = account
    }

    public func saveSession(_ session: CyncSession) throws {
        let data = try JSONEncoder().encode(session)
        try saveData(data)
    }

    public func loadSession() throws -> CyncSession? {
        guard let data = try loadData() else { return nil }
        return try JSONDecoder().decode(CyncSession.self, from: data)
    }

    public func deleteSession() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CyncError.keychainError(status)
        }
    }

    private func saveData(_ data: Data) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw CyncError.keychainError(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw CyncError.keychainError(updateStatus)
        }
    }

    private func loadData() throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw CyncError.keychainError(status)
        }
        return item as? Data
    }
}
