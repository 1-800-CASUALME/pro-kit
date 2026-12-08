import Foundation

/// Where Pro stands on this Mac, in the terms the activation screen speaks.
public enum ProStatus: Sendable, Equatable {
    /// No key on this Mac.
    case free
    /// The key is good. Check `Entitlement.isOffline` for a subscription running on grace.
    case active
    /// A subscription that hasn't been checked for longer than the grace period. Pro comes
    /// back by itself at the next successful check. The user's data is never touched.
    case paused(lastCheck: Date)
    /// A cancelled subscription whose end date passed while the Mac was offline.
    case ended(Date)
    /// Polar said this key, or this Mac's activation, is no longer valid.
    case revoked
}

/// The offline rules, as a pure function of what is stored and the time.
///
/// - One-time: after the first good activation it never locks out offline. Only an answer
///   from Polar (refund, revoke, disable) turns it off.
/// - Subscription: works for `ProConfig.subscriptionGrace` (14 days) after the last good
///   check. If Polar already told us the subscription ends on a date, Pro ends on that date
///   even when offline, rather than running on grace past it.
public struct Entitlement: Sendable, Equatable {
    public var status: ProStatus
    public var plan: ProPlan?
    public var benefitID: String?
    /// What this key unlocks, from `ProBenefit.unlocks`.
    public var benefits: Set<String>
    /// When Pro ends, if known: a one-time key with an expiry, or a cancelled subscription.
    public var expiresAt: Date?
    /// When a running subscription renews, if Polar said.
    public var renewsAt: Date?
    /// Subscription only: Pro pauses at this moment unless a check succeeds first.
    public var graceEndsAt: Date?
    /// The last attempt to reach Polar failed.
    public var isOffline: Bool
    /// When Polar last said the key is good.
    public var lastCheckedAt: Date?
    /// Polar's masked key, safe to show.
    public var displayKey: String?
    /// Macs per key, as Polar reported it.
    public var activationLimit: Int?

    public var isActive: Bool { status == .active }

    public static let free = Entitlement(
        status: .free, plan: nil, benefitID: nil, benefits: [], expiresAt: nil, renewsAt: nil,
        graceEndsAt: nil, isOffline: false, lastCheckedAt: nil, displayKey: nil, activationLimit: nil
    )

    public static func evaluate(_ stored: StoredLicense?, config: ProConfig, now: Date) -> Entitlement {
        guard let stored else { return .free }
        var result = Entitlement.free
        result.isOffline = stored.lastAttemptFailed
        result.displayKey = stored.lastGood?.displayKey ?? mask(stored.key)
        result.lastCheckedAt = stored.lastGoodAt

        guard !stored.revoked,
              stored.activationID != nil,
              let good = stored.lastGood,
              let checkedAt = stored.lastGoodAt,
              let benefit = config.benefit(id: good.benefitID)
        else {
            result.status = .revoked
            return result
        }

        let plan = good.plan ?? benefit.plan
        result.plan = plan
        result.benefitID = benefit.id
        result.benefits = benefit.unlocks
        result.activationLimit = good.limitActivations ?? config.activationLimit

        switch plan {
        case .oneTime:
            result.expiresAt = good.expiresAt
            result.status = .active
        case .subscription:
            let knownEnd = good.subscriptionEndsAt ?? good.expiresAt
            let graceEnd = checkedAt.addingTimeInterval(config.subscriptionGrace)
            result.expiresAt = knownEnd
            result.renewsAt = good.renewsAt
            result.graceEndsAt = graceEnd
            if let end = knownEnd, checkedAt < end, now >= end {
                result.status = .ended(end)
            } else if now >= graceEnd {
                result.status = .paused(lastCheck: checkedAt)
            } else {
                result.status = .active
            }
        }
        return result
    }

    /// Whether it is time to ask Polar again: once per `checkInterval` after a good check, and
    /// no sooner than `retryInterval` after a failed one. A clock that moved backwards counts
    /// as due.
    public static func isCheckDue(_ stored: StoredLicense?, config: ProConfig, now: Date) -> Bool {
        guard let stored, !stored.revoked, stored.activationID != nil else { return false }
        guard let checkedAt = stored.lastGoodAt else { return true }
        let sinceGood = now.timeIntervalSince(checkedAt)
        if sinceGood >= 0, sinceGood < config.checkInterval { return false }
        if stored.lastAttemptFailed, let attempt = stored.lastAttemptAt {
            let sinceAttempt = now.timeIntervalSince(attempt)
            if sinceAttempt >= 0, sinceAttempt < config.retryInterval { return false }
        }
        return true
    }

    /// `ABCD…E304DA`, for showing a key Polar hasn't masked for us.
    static func mask(_ key: String) -> String {
        guard key.count > 12 else { return key }
        return "\(key.prefix(4))…\(key.suffix(6))"
    }
}
