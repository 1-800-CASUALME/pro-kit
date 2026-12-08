import Foundation
import Testing
@testable import ProKit

@Suite("Offline grace and expiry rules")
struct EntitlementTests {
    let config = Fixture.config()
    let checkedAt = Fixture.start

    func stored(
        benefit: String = Fixture.tiesBenefit,
        plan: ProPlan? = nil,
        expiresAt: Date? = nil,
        endsAt: Date? = nil,
        renewsAt: Date? = nil,
        failed: Bool = true
    ) -> StoredLicense {
        StoredLicense(
            key: Fixture.key,
            activationID: Fixture.activationID,
            lastGood: LicenseKeyInfo(
                id: Fixture.keyID,
                benefitID: benefit,
                displayKey: "****-E304DA",
                limitActivations: 3,
                expiresAt: expiresAt,
                plan: plan,
                subscriptionEndsAt: endsAt,
                renewsAt: renewsAt,
                activationID: Fixture.activationID
            ),
            lastGoodAt: checkedAt,
            lastAttemptAt: checkedAt,
            lastAttemptFailed: failed
        )
    }

    func days(_ count: Double) -> Date { checkedAt.addingTimeInterval(count * 86_400) }

    @Test("no key means free")
    func free() {
        let result = Entitlement.evaluate(nil, config: config, now: checkedAt)
        #expect(result.status == .free)
        #expect(!result.isActive)
        #expect(result.benefits.isEmpty)
    }

    @Test("one-time stays active offline forever", arguments: [0.0, 13, 14, 15, 365, 3_650])
    func oneTimeNeverLocksOut(daysOffline: Double) {
        let result = Entitlement.evaluate(stored(), config: config, now: days(daysOffline))
        #expect(result.status == .active)
        #expect(result.plan == .oneTime)
        #expect(result.benefits == ["drafts", "smart-lists"])
        #expect(result.graceEndsAt == nil)
    }

    @Test("one-time with a Polar expiry still never locks out offline; Polar decides online")
    func oneTimeExpiryOffline() {
        let result = Entitlement.evaluate(stored(expiresAt: days(30)), config: config, now: days(400))
        #expect(result.status == .active)
        #expect(result.expiresAt == days(30))
    }

    @Test("subscription works for 14 days without a check, then pauses", arguments: [
        (0.0, true), (1, true), (13, true), (13.99, true), (14, false), (14.01, false), (60, false),
    ])
    func subscriptionGrace(daysOffline: Double, active: Bool) {
        let license = stored(benefit: Fixture.cueCloudBenefit)
        let result = Entitlement.evaluate(license, config: config, now: days(daysOffline))
        #expect(result.plan == .subscription)
        #expect(result.graceEndsAt == days(14))
        if active {
            #expect(result.status == .active)
            #expect(result.benefits == ["cloud"])
        } else {
            #expect(result.status == .paused(lastCheck: checkedAt))
            #expect(!result.isActive)
        }
    }

    @Test("the plan Polar reports wins over the configured plan")
    func reportedPlanWins() {
        // Configured one-time, but Polar (API 2027-01) says a subscription granted it.
        let result = Entitlement.evaluate(stored(plan: .subscription), config: config, now: days(20))
        #expect(result.plan == .subscription)
        #expect(result.status == .paused(lastCheck: checkedAt))
    }

    @Test("a cancelled subscription ends on its date even inside the grace period")
    func knownEndDate() {
        let license = stored(benefit: Fixture.cueCloudBenefit, endsAt: days(5))
        #expect(Entitlement.evaluate(license, config: config, now: days(4.9)).status == .active)
        let after = Entitlement.evaluate(license, config: config, now: days(5))
        #expect(after.status == .ended(days(5)))
        #expect(after.expiresAt == days(5))
        #expect(!after.isActive)
    }

    @Test("an end date that had already passed at the last good check is ignored")
    func staleEndDate() {
        // Polar said "valid" after the old end date, so the subscription was renewed.
        let license = stored(benefit: Fixture.cueCloudBenefit, endsAt: days(-3))
        #expect(Entitlement.evaluate(license, config: config, now: days(2)).status == .active)
    }

    @Test("a renewing subscription reports its renewal date")
    func renewal() {
        let result = Entitlement.evaluate(stored(benefit: Fixture.cueCloudBenefit, renewsAt: days(30)), config: config, now: days(1))
        #expect(result.renewsAt == days(30))
        #expect(result.expiresAt == nil)
    }

    @Test("revoked, deactivated elsewhere, or a benefit this app doesn't sell: not active")
    func revoked() {
        var license = stored()
        license.revoked = true
        #expect(Entitlement.evaluate(license, config: config, now: checkedAt).status == .revoked)

        license = stored()
        license.activationID = nil
        #expect(Entitlement.evaluate(license, config: config, now: checkedAt).status == .revoked)

        license = stored(benefit: Fixture.otherAppBenefit)
        #expect(Entitlement.evaluate(license, config: config, now: checkedAt).status == .revoked)
    }

    @Test("checks happen once a day, and an hour after a failed one")
    func checkTiming() {
        var license = stored(failed: false)
        #expect(!Entitlement.isCheckDue(license, config: config, now: days(0.5)))
        #expect(Entitlement.isCheckDue(license, config: config, now: days(1)))

        license.lastAttemptAt = days(2)
        license.lastAttemptFailed = true
        #expect(!Entitlement.isCheckDue(license, config: config, now: days(2).addingTimeInterval(1_800)))
        #expect(Entitlement.isCheckDue(license, config: config, now: days(2).addingTimeInterval(3_600)))
    }

    @Test("a clock moved backwards makes a check due")
    func clockBackwards() {
        #expect(Entitlement.isCheckDue(stored(failed: false), config: config, now: days(-2)))
    }

    @Test("a stored licence from another ProKit version still reads")
    func tolerantStorage() throws {
        let json = """
        {"key":"TIES-1","activationID":"a1","futureField":42,
         "lastGood":{"id":"k1","benefitID":"\(Fixture.tiesBenefit)","plan":"lifetime","seats":5},
         "lastGoodAt":0}
        """
        let license = try JSONDecoder().decode(StoredLicense.self, from: Data(json.utf8))
        #expect(license.key == "TIES-1")
        #expect(license.activationID == "a1")
        #expect(license.lastGood?.benefitID == Fixture.tiesBenefit)
        #expect(license.lastGood?.plan == nil, "an unknown plan reads as nil, not as a broken item")
        #expect(license.lastAttemptFailed == false)
        #expect(license.revoked == false)

        let roundTrip = try JSONDecoder().decode(StoredLicense.self, from: JSONEncoder().encode(stored()))
        #expect(roundTrip == stored())
    }

    @Test("nothing to check without an activation")
    func nothingToCheck() {
        var license = stored()
        license.revoked = true
        #expect(!Entitlement.isCheckDue(license, config: config, now: days(5)))
        #expect(!Entitlement.isCheckDue(nil, config: config, now: days(5)))
    }
}
