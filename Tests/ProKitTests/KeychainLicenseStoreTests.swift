import Foundation
import Testing
@testable import ProKit

/// Touches the real login Keychain, so it only runs when asked:
/// `PROKIT_KEYCHAIN_TESTS=1 swift test --filter Keychain`
@Suite("Keychain store", .enabled(if: ProcessInfo.processInfo.environment["PROKIT_KEYCHAIN_TESTS"] != nil))
struct KeychainLicenseStoreTests {
    @Test("round-trips the licence and keeps the install id through clear", arguments: [false, true])
    func roundTrip(preferDataProtection: Bool) throws {
        let store = KeychainLicenseStore(service: "pro-kit.tests.\(UUID().uuidString)", preferDataProtection: preferDataProtection)
        defer { try? store.removeAll() }

        #expect(try store.load() == nil)
        let id = try store.installID()
        #expect(try store.installID() == id)

        let license = StoredLicense(
            key: Fixture.key,
            activationID: Fixture.activationID,
            lastGood: LicenseKeyInfo(id: Fixture.keyID, benefitID: Fixture.tiesBenefit, expiresAt: Fixture.start),
            lastGoodAt: Fixture.start,
            lastAttemptAt: Fixture.start
        )
        try store.save(license)
        #expect(try store.load() == license)

        var updated = license
        updated.lastAttemptFailed = true
        try store.save(updated)
        #expect(try store.load() == updated)

        try store.clear()
        #expect(try store.load() == nil)
        #expect(try store.installID() == id)
    }
}
