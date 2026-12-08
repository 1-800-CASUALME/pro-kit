import Foundation

/// How a licence was sold.
public enum ProPlan: String, Codable, Sendable, Hashable {
    /// Bought once. Never locks the user out when offline.
    case oneTime = "one_time"
    /// Renews. Keeps working for `ProConfig.subscriptionGrace` without a successful check.
    case subscription
}

/// A Polar "License Keys" benefit that this app accepts.
///
/// One benefit per app is the usual setup. Attach it to the app's product and to any bundle
/// that includes the app, so one key works whichever way it was bought.
public struct ProBenefit: Sendable, Hashable, Codable {
    /// The Polar benefit id (a UUID from Catalog, Benefits).
    public var id: String
    /// What the products carrying this benefit sell. Used when Polar's response doesn't say.
    public var plan: ProPlan
    /// Your own names for what this benefit unlocks, for example `["export", "history"]`.
    /// Leave it empty for a supporter licence that unlocks nothing.
    public var unlocks: Set<String>
    /// The Polar products that carry this benefit (the app's product, a bundle).
    public var productIDs: [String]

    public init(id: String, plan: ProPlan, unlocks: Set<String> = [], productIDs: [String] = []) {
        self.id = id
        self.plan = plan
        self.unlocks = unlocks
        self.productIDs = productIDs
    }
}

/// Everything one app needs to talk to Polar. Nothing in here is secret.
public struct ProConfig: Sendable {
    /// Shown in the activation screen, for example "Ties".
    public var appName: String
    /// What the paid tier is called. Defaults to "<appName> Pro".
    public var productName: String
    /// The Polar organization id (Settings, Identifiers). Sent with every request.
    public var organizationID: String
    /// The organization's slug, used for the customer portal link where buyers find their key.
    public var organizationSlug: String?
    /// The licence-key benefits this app accepts.
    public var benefits: [ProBenefit]
    /// A Polar Checkout Link for the app's product. The Buy button opens it.
    public var checkoutURL: URL
    /// `true` talks to `sandbox-api.polar.sh`. Sandbox ids differ from production ids.
    public var sandbox: Bool
    /// Macs per key. Polar enforces the real limit; this only fills in copy before the first check.
    public var activationLimit: Int
    /// How long a subscription keeps working without a successful check. 14 days.
    public var subscriptionGrace: TimeInterval
    /// How often to check the key with Polar when online. Once a day.
    public var checkInterval: TimeInterval
    /// How soon to try again after a check failed because Polar was out of reach. One hour.
    public var retryInterval: TimeInterval
    /// The Apple team id that signs official builds. Any other build is a source build and
    /// gets local Pro features on the honour system. `nil` turns that off.
    public var officialTeamID: String?
    /// Pins the `Polar-Version` header. `nil` (the default) uses Polar's Current version, so a
    /// shipped app keeps working after a pinned version is retired. See the README.
    public var apiVersion: String?
    /// The Keychain service name for this app's items.
    public var keychainService: String

    public init(
        appName: String,
        productName: String? = nil,
        organizationID: String,
        organizationSlug: String? = nil,
        benefits: [ProBenefit],
        checkoutURL: URL,
        sandbox: Bool,
        activationLimit: Int = 3,
        subscriptionGrace: TimeInterval = 14 * 86_400,
        checkInterval: TimeInterval = 86_400,
        retryInterval: TimeInterval = 3_600,
        officialTeamID: String? = nil,
        apiVersion: String? = nil,
        keychainService: String? = nil
    ) {
        self.appName = appName
        self.productName = productName ?? "\(appName) Pro"
        self.organizationID = organizationID
        self.organizationSlug = organizationSlug
        self.benefits = benefits
        self.checkoutURL = checkoutURL
        self.sandbox = sandbox
        self.activationLimit = activationLimit
        self.subscriptionGrace = subscriptionGrace
        self.checkInterval = checkInterval
        self.retryInterval = retryInterval
        self.officialTeamID = officialTeamID
        self.apiVersion = apiVersion
        assert(UUID(uuidString: organizationID) != nil, "organizationID is the UUID from Polar's Settings, Identifiers, not the slug")
        assert(benefits.allSatisfy { UUID(uuidString: $0.id) != nil }, "benefit ids are UUIDs from Catalog, Benefits")
        let bundle = Bundle.main.bundleIdentifier ?? appName.lowercased()
        self.keychainService = keychainService ?? "\(bundle).pro-kit\(sandbox ? ".sandbox" : "")"
    }

    /// `https://sandbox-api.polar.sh` or `https://api.polar.sh`.
    public var apiBaseURL: URL {
        URL(string: sandbox ? "https://sandbox-api.polar.sh" : "https://api.polar.sh")!
    }

    /// The customer portal, where a buyer signs in with their email and copies their key.
    public var customerPortalURL: URL? {
        guard let slug = organizationSlug, !slug.isEmpty else { return nil }
        let host = sandbox ? "https://sandbox.polar.sh" : "https://polar.sh"
        return URL(string: "\(host)/\(slug)/portal")
    }

    /// Every product id across the benefits.
    public var productIDs: [String] { benefits.flatMap(\.productIDs) }

    /// The configured benefit with this id, compared case-insensitively.
    public func benefit(id: String) -> ProBenefit? {
        benefits.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }
    }
}
