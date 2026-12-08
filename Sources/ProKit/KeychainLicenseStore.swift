import Foundation
import Security

/// Keeps the licence (key, activation id, last good validation) and the install id as two
/// generic-password items in the login Keychain.
///
/// It uses the file-based login Keychain on purpose: it works for ad-hoc and self-signed
/// builds, which is how people build these apps from source.
public struct KeychainLicenseStore: LicenseStore {
    public let service: String

    private static let licenseAccount = "license"
    private static let installAccount = "install-id"

    public init(service: String) {
        self.service = service
    }

    public func load() throws -> StoredLicense? {
        guard let data = try read(Self.licenseAccount) else { return nil }
        // A damaged item reads as "no licence" rather than crashing or locking the UI.
        return try? JSONDecoder().decode(StoredLicense.self, from: data)
    }

    public func save(_ license: StoredLicense) throws {
        try write(try JSONEncoder().encode(license), account: Self.licenseAccount)
    }

    public func clear() throws {
        try delete(Self.licenseAccount)
    }

    public func installID() throws -> String {
        if let data = try read(Self.installAccount), let id = String(data: data, encoding: .utf8), !id.isEmpty {
            return id
        }
        let id = UUID().uuidString
        try write(Data(id.utf8), account: Self.installAccount)
        return id
    }

    /// Removes both items. For tests and for a full reset.
    public func removeAll() throws {
        try delete(Self.licenseAccount)
        try delete(Self.installAccount)
    }

    // MARK: - Keychain calls

    private func query(_ account: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }

    private func read(_ account: String) throws -> Data? {
        var query = query(account)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return result as? Data
    }

    private func write(_ data: Data, account: String) throws {
        let query = query(account)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData] = data
            item[kSecAttrLabel] = service
            item[kSecAttrDescription] = "Pro licence"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}

public struct KeychainError: Error, Sendable, Equatable, CustomStringConvertible {
    public let status: OSStatus

    public var description: String {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
        return "Keychain error \(status): \(message)"
    }
}
