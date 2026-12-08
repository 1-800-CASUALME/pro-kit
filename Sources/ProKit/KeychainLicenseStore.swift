import Foundation
import Security

/// Keeps the licence (key, activation id, last good validation) and the install id as two
/// generic-password items in the Keychain.
///
/// It prefers the data protection Keychain, which never prompts. That needs a build signed with
/// a team and a Keychain entitlement. Other builds (ad-hoc, self-signed, unsigned, which is how
/// people build from source) fall back to the file-based login Keychain, which works for any
/// signature but may ask once for access after an update changes an ad-hoc signature.
/// Items move from the login Keychain to the data protection one when a build first can use it.
public struct KeychainLicenseStore: LicenseStore {
    public let service: String
    /// Whether this build uses the data protection Keychain.
    public let usesDataProtectionKeychain: Bool

    static let licenseAccount = "license"
    static let installAccount = "install-id"
    private static let probeAccount = "probe"

    public init(service: String, preferDataProtection: Bool = true) {
        self.service = service
        self.usesDataProtectionKeychain = preferDataProtection && Self.canUseDataProtection(service: service)
    }

    public func load() throws -> StoredLicense? {
        guard let data = try readMigrating(Self.licenseAccount) else { return nil }
        // A damaged item reads as "no licence" rather than crashing or locking the UI.
        return try? JSONDecoder().decode(StoredLicense.self, from: data)
    }

    public func save(_ license: StoredLicense) throws {
        try write(try JSONEncoder().encode(license), account: Self.licenseAccount)
    }

    /// Deletes the licence from both Keychains, so a stale copy can't migrate back.
    public func clear() throws {
        if usesDataProtectionKeychain { try delete(Self.licenseAccount, dataProtection: true) }
        try delete(Self.licenseAccount, dataProtection: false)
    }

    public func installID() throws -> String {
        if let data = try readMigrating(Self.installAccount), let id = String(data: data, encoding: .utf8), !id.isEmpty {
            return id
        }
        let id = UUID().uuidString
        try write(Data(id.utf8), account: Self.installAccount)
        return id
    }

    /// Removes both items from both Keychains. For tests and a full reset.
    public func removeAll() throws {
        for account in [Self.licenseAccount, Self.installAccount] {
            try delete(account, dataProtection: false)
            if usesDataProtectionKeychain { try delete(account, dataProtection: true) }
        }
    }

    // MARK: - Keychain calls

    private static func query(service: String, account: String, dataProtection: Bool) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        if dataProtection { query[kSecUseDataProtectionKeychain] = true }
        return query
    }

    /// Reads from the Keychain in use, moving an item over from the login Keychain if needed.
    private func readMigrating(_ account: String) throws -> Data? {
        if let data = try read(account, dataProtection: usesDataProtectionKeychain) { return data }
        guard usesDataProtectionKeychain, let old = try? read(account, dataProtection: false) else { return nil }
        try write(old, account: account)
        try? delete(account, dataProtection: false)
        return old
    }

    private func read(_ account: String, dataProtection: Bool) throws -> Data? {
        var query = Self.query(service: service, account: account, dataProtection: dataProtection)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return result as? Data
    }

    private func write(_ data: Data, account: String) throws {
        let query = Self.query(service: service, account: account, dataProtection: usesDataProtectionKeychain)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData] = data
            item[kSecAttrLabel] = service
            item[kSecAttrDescription] = "Pro licence"
            if usesDataProtectionKeychain { item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private func delete(_ account: String, dataProtection: Bool) throws {
        let query = Self.query(service: service, account: account, dataProtection: dataProtection)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }

    /// True when this build may use the data protection Keychain. An existing item answers it;
    /// otherwise a tiny probe item is written and removed.
    private static func canUseDataProtection(service: String) -> Bool {
        var existing = query(service: service, account: licenseAccount, dataProtection: true)
        existing[kSecMatchLimit] = kSecMatchLimitOne
        switch SecItemCopyMatching(existing as CFDictionary, nil) {
        case errSecSuccess: return true
        case errSecMissingEntitlement: return false
        default: break
        }
        var probe = query(service: service, account: probeAccount, dataProtection: true)
        let base = probe
        probe[kSecValueData] = Data([1])
        let status = SecItemAdd(probe as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { return false }
        SecItemDelete(base as CFDictionary)
        return true
    }
}

public struct KeychainError: Error, Sendable, Equatable, CustomStringConvertible {
    public let status: OSStatus

    public var description: String {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
        return "Keychain error \(status): \(message)"
    }
}
