import Foundation
import os
import Testing
@testable import ProKit

@MainActor
@Suite("Pro object")
struct ProTests {
    let clock = TestClock()
    let store = MemoryLicenseStore(installID: "A1B2C3D4-0000-4000-8000-000000000000")

    func makePro(_ transport: MockTransport, store: (any LicenseStore)? = nil, sourceBuild: Bool = false) -> Pro {
        let clock = clock
        let pro = Pro(config: Fixture.config(), store: store ?? self.store, transport: transport, sourceBuild: sourceBuild, now: { clock.now })
        pro.deviceName = { "Asim's MacBook Pro" }
        return pro
    }

    /// Polar answering every call well for a key of `benefit`.
    static func polar(benefit: String = Fixture.tiesBenefit, extra: [String: Any] = [:]) -> MockTransport.Handler {
        let validated = Fixture.validated(Fixture.licenseKey(benefit: benefit, extra: extra))
        let created = Fixture.activationCreated(benefit: benefit, extra: extra)
        return { action, _ in
            switch action {
            case "validate": (200, validated)
            case "activate": (200, created)
            default: (204, Data())
            }
        }
    }

    /// Activates a key whose benefit is `benefit`.
    func activated(benefit: String = Fixture.tiesBenefit, extra: [String: Any] = [:]) async -> (Pro, MockTransport) {
        let transport = MockTransport(Self.polar(benefit: benefit, extra: extra))
        let pro = makePro(transport)
        let ok = await pro.activate(key: "  \(Fixture.key)\n")
        #expect(ok)
        #expect(transport.actions == ["validate", "activate"])
        return (pro, transport)
    }

    @Test("starts free with nothing stored")
    func startsFree() {
        let pro = makePro(.offline)
        #expect(pro.status == .free)
        #expect(!pro.isActive)
        #expect(!pro.hasKey)
        #expect(pro.plan == nil)
        #expect(!pro.has("drafts"))
        #expect(pro.activationLimit == 3)
    }

    @Test("activating stores the key and activation, labels the Mac, and turns Pro on")
    func activate() async throws {
        let (pro, transport) = await activated()

        #expect(pro.isActive)
        #expect(pro.plan == .oneTime)
        #expect(pro.benefits == ["drafts", "smart-lists"])
        #expect(pro.has("drafts"))
        #expect(!pro.has("cloud"))
        #expect(pro.expiresAt == nil)
        #expect(pro.licenseKey == Fixture.key, "the pasted key is trimmed")
        #expect(pro.activationID == Fixture.activationID)
        #expect(pro.entitlement.displayKey == "****-E304DA")

        let saved = try #require(try store.load())
        #expect(saved.key == Fixture.key)
        #expect(saved.activationID == Fixture.activationID)
        #expect(saved.lastGoodAt == clock.now)

        let preview = MockTransport.flatBody(transport.requests[0])
        #expect(preview["activation_id"] == nil, "the look before activating uses no slot")
        let body = MockTransport.flatBody(transport.requests[1])
        #expect(body["label"] == "Asim's MacBook Pro (A1B2C3)")
        #expect(body["meta.install_id"] == "A1B2C3D4-0000-4000-8000-000000000000")
        #expect(body["meta.app"] == "Ties")
    }

    @Test("pasting the key already on this Mac checks it instead of taking a second slot")
    func sameKeyTwice() async {
        let (pro, transport) = await activated()
        #expect(await pro.activate(key: Fixture.key))
        #expect(transport.actions == ["validate", "activate", "validate"])
        let check = MockTransport.flatBody(transport.requests[2])
        #expect(check["activation_id"] == Fixture.activationID)
    }

    @Test("the install id stays the same across launches and deactivation")
    func stableInstallID() async throws {
        let (pro, transport) = await activated()
        #expect(await pro.deactivate())

        let again = makePro(transport)
        #expect(await again.activate(key: Fixture.key))
        let labels = transport.requests.filter { $0.url?.lastPathComponent == "activate" }.map { MockTransport.flatBody($0)["label"] }
        #expect(labels.count == 2)
        #expect(labels[0] == labels[1])
    }

    @Test("a key for another app is refused before it takes a slot")
    func wrongApp() async throws {
        let transport = MockTransport(Self.polar(benefit: Fixture.otherAppBenefit))
        let pro = makePro(transport)
        #expect(!(await pro.activate(key: Fixture.key)))
        #expect(pro.lastError == .wrongApp)
        #expect(!pro.hasKey)
        #expect(transport.actions == ["validate"])
        #expect(try store.load() == nil)
    }

    @Test("an unknown or revoked key is refused before it takes a slot")
    func unknownKey() async throws {
        let transport = MockTransport { _, _ in (404, Fixture.error("ResourceNotFound", "License key is no longer active.")) }
        let pro = makePro(transport)
        #expect(!(await pro.activate(key: Fixture.key)))
        #expect(pro.lastError == .unknownKey)
        #expect(transport.actions == ["validate"])
    }

    @Test("activation errors read as plain reasons", arguments: [
        (403, Fixture.error("NotPermitted", "License key activation limit already reached"), ProError.notPermitted),
        (404, Fixture.error("ResourceNotFound", "License key not found"), .unknownKey),
        (422, Fixture.json(["detail": [["msg": "bad"]]]), .rejected),
        (503, Data(), .offline),
    ] as [(Int, Data, ProError)])
    func activationErrors(status: Int, body: Data, expected: ProError) async throws {
        let validated = Fixture.validated(Fixture.licenseKey(activation: nil))
        let pro = makePro(MockTransport { action, _ in action == "validate" ? (200, validated) : (status, body) })
        #expect(!(await pro.activate(key: Fixture.key)))
        #expect(pro.lastError == expected)
        #expect(!pro.isActive)
        #expect(try store.load() == nil)
    }

    @Test("an empty key does nothing")
    func emptyKey() async {
        let transport = MockTransport.offline
        let pro = makePro(transport)
        #expect(!(await pro.activate(key: "  \n")))
        #expect(transport.requests.isEmpty)
    }

    @Test("one-time: offline for a year still active, and checks back off")
    func oneTimeOffline() async throws {
        let (pro, transport) = await activated()
        transport.answer { _, _ in throw URLError(.notConnectedToInternet) }

        for _ in 0..<12 {
            clock.advance(days: 31)
            await pro.refresh()
            #expect(pro.isActive)
            #expect(pro.entitlement.isOffline)
        }
        #expect(transport.actions.filter { $0 == "validate" }.count == 13)
        #expect(pro.lastError == nil, "background checks stay quiet")
        #expect(!pro.isWorking, "background checks don't lock the screen")
    }

    @Test("subscription: 14 days offline, paused after, back when online")
    func subscriptionGrace() async throws {
        let (pro, transport) = await activated(benefit: Fixture.cueCloudBenefit)
        #expect(pro.plan == .subscription)
        transport.answer { _, _ in throw URLError(.timedOut) }

        clock.advance(days: 13)
        await pro.refresh()
        #expect(pro.isActive)
        #expect(pro.entitlement.graceEndsAt == Fixture.start.addingTimeInterval(14 * 86_400))

        clock.advance(days: 1)
        await pro.refresh()
        #expect(pro.status == .paused(lastCheck: Fixture.start))
        #expect(!pro.isActive)
        #expect(!pro.has("cloud"))
        #expect(pro.hasKey, "the key is kept")

        transport.answer(Self.polar(benefit: Fixture.cueCloudBenefit))
        clock.advance(hours: 2)
        await pro.refresh()
        #expect(pro.isActive)
        #expect(!pro.entitlement.isOffline)
        #expect(pro.entitlement.lastCheckedAt == clock.now)
    }

    @Test("subscription: Polar's end date ends it offline (API 2027-01)")
    func subscriptionEndsOffline() async throws {
        let ends = "2026-12-05T08:00:00.000000Z"
        let fields = Fixture.subscriptionFields(periodEnd: ends, cancelling: true, endsAt: ends)
        let (pro, transport) = await activated(extra: fields)
        #expect(pro.plan == .subscription, "Polar's answer beats the configured one-time plan")
        #expect(pro.expiresAt == .iso(ends))

        transport.answer { _, _ in throw URLError(.notConnectedToInternet) }
        clock.advance(days: 4)
        await pro.refresh()
        #expect(pro.isActive)
        clock.advance(days: 3)
        await pro.refresh()
        #expect(pro.status == .ended(.iso(ends)))
    }

    @Test("checks at most once a day unless forced")
    func dailyCheck() async throws {
        let (pro, transport) = await activated()

        clock.advance(hours: 5)
        await pro.refresh()
        #expect(transport.actions.count == 2)

        await pro.refresh(force: true)
        #expect(transport.actions.count == 3)

        clock.advance(hours: 25)
        await pro.refresh()
        #expect(transport.actions == ["validate", "activate", "validate", "validate"])
        let body = MockTransport.flatBody(try #require(transport.requests.last))
        #expect(body["activation_id"] == Fixture.activationID)
        #expect(body["benefit_id"] == Fixture.tiesBenefit)
    }

    @Test("Polar saying no locks Pro, keeps the key, and Restore activates again")
    func revokedThenRestore() async throws {
        let (pro, transport) = await activated()
        transport.answer { _, _ in (404, Fixture.error("ResourceNotFound", "License key activation not found")) }
        clock.advance(days: 2)
        await pro.refresh()
        #expect(pro.status == .revoked)
        #expect(pro.hasKey)
        #expect(try store.load()?.activationID == nil)

        clock.advance(days: 2)
        await pro.refresh()
        #expect(transport.actions.count == 3, "a final answer isn't retried")

        transport.answer(Self.polar())
        #expect(await pro.restore())
        #expect(pro.isActive)
        #expect(transport.actions.suffix(2) == ["validate", "activate"])
    }

    @Test("Restore with a good activation checks now and reports offline")
    func restoreOffline() async {
        let (pro, transport) = await activated()
        transport.answer { _, _ in throw URLError(.notConnectedToInternet) }
        #expect(await pro.restore(), "one-time stays on")
        #expect(pro.lastError == .offline)
        #expect(transport.actions.last == "validate")
    }

    @Test("Restore without a key does nothing; the screen opens the portal")
    func restoreWithoutKey() async {
        let transport = MockTransport.offline
        let pro = makePro(transport)
        #expect(!(await pro.restore()))
        #expect(transport.requests.isEmpty)
        #expect(pro.config.customerPortalURL?.absoluteString == "https://sandbox.polar.sh/sanada-labs/portal")
    }

    @Test("deactivate frees the slot and forgets the key")
    func deactivate() async throws {
        let (pro, transport) = await activated()
        #expect(await pro.deactivate())
        #expect(transport.actions.last == "deactivate")
        #expect(MockTransport.flatBody(try #require(transport.requests.last))["activation_id"] == Fixture.activationID)
        #expect(pro.status == .free)
        #expect(!pro.hasKey)
        #expect(try store.load() == nil)
        #expect(try store.installID() == "A1B2C3D4-0000-4000-8000-000000000000")
    }

    @Test("deactivate offline keeps everything and says so")
    func deactivateOffline() async throws {
        let (pro, transport) = await activated()
        transport.answer { _, _ in throw URLError(.notConnectedToInternet) }
        #expect(!(await pro.deactivate()))
        #expect(pro.lastError == .offline)
        #expect(pro.isActive)
        #expect(try store.load() != nil)
    }

    @Test("deactivate when Polar already dropped this Mac still forgets the key")
    func deactivateAlreadyGone() async throws {
        let (pro, transport) = await activated()
        transport.answer { _, _ in (404, Fixture.error("ResourceNotFound", "Activation not found")) }
        #expect(await pro.deactivate())
        #expect(!pro.hasKey)
    }

    @Test("pasting a new key over an old one frees the old slot once the new one works")
    func replaceKey() async throws {
        let (pro, transport) = await activated(benefit: Fixture.cueCloudBenefit)
        transport.answer { _, _ in throw URLError(.notConnectedToInternet) }
        clock.advance(days: 20)
        await pro.refresh()
        #expect(!pro.isActive)

        transport.answer(Self.polar())
        #expect(await pro.activate(key: "TIES-NEW-KEY-0000-0000-000000000000"))
        #expect(transport.actions.suffix(3) == ["validate", "activate", "deactivate"])
        let freed = MockTransport.flatBody(try #require(transport.requests.last))
        #expect(freed["key"] == Fixture.key, "the old key's slot is freed")
        #expect(pro.licenseKey == "TIES-NEW-KEY-0000-0000-000000000000")
    }

    @Test("a new key that fails leaves the old one in place")
    func replaceKeyFails() async throws {
        let (pro, transport) = await activated()
        transport.answer { _, _ in (404, Fixture.error("ResourceNotFound", "License key not found")) }
        #expect(!(await pro.activate(key: "TIES-TYPO")))
        #expect(pro.lastError == .unknownKey)
        #expect(pro.isActive)
        #expect(pro.licenseKey == Fixture.key)
        #expect(!transport.actions.contains("deactivate"))
    }

    @Test("a Keychain that can't be read is never written over")
    func unreadableKeychain() async throws {
        let flaky = FlakyStore(inner: store)
        _ = await activated()
        flaky.failing = true
        let transport = MockTransport(Self.polar())
        let pro = makePro(transport, store: flaky)
        #expect(!pro.hasKey)

        #expect(!(await pro.activate(key: Fixture.key)))
        #expect(pro.lastError == .storage)
        #expect(transport.requests.isEmpty, "no slot is taken while the stored key can't be read")

        flaky.failing = false
        #expect(await pro.activate(key: Fixture.key))
        #expect(transport.actions == ["validate"], "the stored key was found and checked, not activated again")
    }

    @Test("a cancelled caller doesn't turn a check into an offline failure")
    func cancelledCaller() async throws {
        let (pro, transport) = await activated()
        clock.advance(days: 2)
        let task = Task { @MainActor in await pro.refresh() }
        task.cancel()
        await task.value
        #expect(transport.actions.last == "validate", "the check runs on its own task")
        #expect(!pro.entitlement.isOffline)
        #expect(pro.entitlement.lastCheckedAt == clock.now)
    }

    @Test("a source build gets local features without a key, but isn't active")
    func sourceBuild() {
        let pro = makePro(.offline, sourceBuild: true)
        #expect(pro.isSourceBuild)
        #expect(pro.unlocksLocalFeatures)
        #expect(pro.has("drafts"))
        #expect(!pro.isActive)
        #expect(pro.licenseKey == nil, "hosted features still need a real key")
    }

    @Test("a stored licence is picked up at launch without touching the network")
    func launchFromStore() async throws {
        _ = await activated()
        let transport = MockTransport.offline
        let relaunched = makePro(transport)
        #expect(relaunched.isActive)
        #expect(relaunched.plan == .oneTime)
        #expect(transport.requests.isEmpty)
    }
}

/// A store whose reads can be made to fail, like a locked Keychain or a refused prompt.
final class FlakyStore: LicenseStore {
    let inner: MemoryLicenseStore
    private let state = OSAllocatedUnfairLock(initialState: false)

    var failing: Bool {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    init(inner: MemoryLicenseStore) { self.inner = inner }

    func load() throws -> StoredLicense? {
        if failing { throw KeychainError(status: -25308) } // errSecInteractionNotAllowed
        return try inner.load()
    }

    func save(_ license: StoredLicense) throws { try inner.save(license) }
    func clear() throws { try inner.clear() }
    func installID() throws -> String { try inner.installID() }
}
