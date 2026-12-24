import Foundation
import Security

/// Generic-password Keychain storage for secrets (spec §3: never logged, never in URLs).
nonisolated enum Keychain {
    enum Account: String {
        case subWaveAdmin = "subwave-admin"
        case bridgeToken = "ops-bridge-token"
        /// SUB/WAVE operator token (`swt_…`) from device pairing.
        case subWaveToken = "subwave-operator-token"
    }

    struct Failure: Error {
        let status: OSStatus
    }

    private static let service = "app.equinoxradio.EquinoxControl"

    static func read(_ account: Account) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    /// Stores `data`, or deletes the item when `data` is nil.
    static func write(_ data: Data?, for account: Account) throws {
        let match: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue,
        ]
        let deleted = SecItemDelete(match as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else { throw Failure(status: deleted) }
        guard let data else { return }

        var add = match
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func readCodable<T: Decodable>(_ type: T.Type, _ account: Account) -> T? {
        read(account).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    static func writeCodable<T: Encodable>(_ value: T?, for account: Account) throws {
        try write(value.map { try JSONEncoder().encode($0) }, for: account)
    }
}
