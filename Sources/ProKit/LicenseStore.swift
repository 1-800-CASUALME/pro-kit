import Foundation
import os

/// Everything ProKit remembers on this Mac. Lives in the Keychain as one item.
public struct StoredLicense: Codable, Sendable, Equatable {
    /// The licence key as the customer pasted it.
    public var key: String
    /// This Mac's activation id from Polar. `nil` until activated, or after Polar dropped it.
    public var activationID: String?
    /// The last response from Polar that said the key is good.
    public var lastGood: LicenseKeyInfo?
    /// When that response arrived.
    public var lastGoodAt: Date?
    /// When ProKit last tried to reach Polar, whatever happened.
    public var lastAttemptAt: Date?
    /// The last attempt couldn't reach Polar.
    public var lastAttemptFailed: Bool
    /// Polar answered that this key, or this Mac's activation, is no longer valid.
    public var revoked: Bool

    public init(
        key: String,
        activationID: String? = nil,
        lastGood: LicenseKeyInfo? = nil,
        lastGoodAt: Date? = nil,
        lastAttemptAt: Date? = nil,
        lastAttemptFailed: Bool = false,
        revoked: Bool = false
    ) {
        self.key = key
        self.activationID = activationID
        self.lastGood = lastGood
        self.lastGoodAt = lastGoodAt
        self.lastAttemptAt = lastAttemptAt
        self.lastAttemptFailed = lastAttemptFailed
        self.revoked = revoked
    }
}

/// Where the licence and the per-install id are kept.
public protocol LicenseStore: Sendable {
    func load() throws -> StoredLicense?
    func save(_ license: StoredLicense) throws
    /// Removes the licence. The install id stays.
    func clear() throws
    /// A random id made once per install and kept from then on.
    func installID() throws -> String
}

/// An in-memory store for tests and SwiftUI previews.
public final class MemoryLicenseStore: LicenseStore {
    private struct State: Sendable {
        var license: StoredLicense?
        var installID: String?
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(license: StoredLicense? = nil, installID: String? = nil) {
        state = OSAllocatedUnfairLock(initialState: State(license: license, installID: installID))
    }

    public func load() throws -> StoredLicense? { state.withLock { $0.license } }

    public func save(_ license: StoredLicense) throws { state.withLock { $0.license = license } }

    public func clear() throws { state.withLock { $0.license = nil } }

    public func installID() throws -> String {
        state.withLock { state in
            if let id = state.installID { return id }
            let id = UUID().uuidString
            state.installID = id
            return id
        }
    }
}
