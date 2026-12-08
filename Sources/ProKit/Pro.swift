import Combine
import Foundation

/// What went wrong with something the user asked for, in terms the screen can say.
public enum ProError: Error, Sendable, Equatable {
    /// Polar doesn't accept this key: unknown, revoked, disabled or expired.
    case unknownKey
    /// Polar won't activate it here: the Macs are used up, or the key was turned off.
    case notPermitted
    /// The key is for another app.
    case wrongApp
    /// Polar couldn't be reached.
    case offline
    /// Polar refused the request.
    case rejected
    /// The Keychain wouldn't read or save.
    case storage
}

/// The one object an app holds: is Pro on, which plan, what it unlocks, and until when.
///
/// ```swift
/// @StateObject private var pro = Pro(config: .ties)
/// ...
/// .task { pro.startChecking() }
/// if pro.has("export") { ExportButton() }
/// ```
@MainActor
public final class Pro: ObservableObject {
    public let config: ProConfig
    /// This build wasn't signed by `config.officialTeamID`, so local Pro features are on.
    public let isSourceBuild: Bool

    @Published public private(set) var entitlement: Entitlement
    /// Something the user asked for is in flight. Background checks don't set it.
    @Published public private(set) var isWorking = false
    /// The last thing the user asked for that didn't work. Cleared by the next attempt.
    @Published public private(set) var lastError: ProError?

    /// A valid key is active on this Mac (including a subscription running on offline grace).
    public var isActive: Bool { entitlement.isActive }
    public var status: ProStatus { entitlement.status }
    /// One-time or subscription, once a key is on this Mac.
    public var plan: ProPlan? { entitlement.plan }
    /// What the active key unlocks, from `ProBenefit.unlocks`. Empty when not active.
    public var benefits: Set<String> { isActive ? entitlement.benefits : [] }
    /// When Pro ends, if known. `nil` for a one-time licence, which doesn't end.
    public var expiresAt: Date? { entitlement.expiresAt }
    /// When a subscription renews, if Polar said.
    public var renewsAt: Date? { entitlement.renewsAt }
    /// Macs per key.
    public var activationLimit: Int { entitlement.activationLimit ?? config.activationLimit }
    /// A key is stored on this Mac, whatever its state.
    public var hasKey: Bool { stored != nil }
    /// The key, to send to your own server for hosted features. The server decides.
    public var licenseKey: String? { stored?.key }
    /// This Mac's activation id, to send along with the key.
    public var activationID: String? { stored?.activationID }

    /// Local Pro features: on with an active key, or in a source build (honour system).
    public var unlocksLocalFeatures: Bool { isActive || isSourceBuild }

    /// Whether a local feature named in `ProBenefit.unlocks` is on. Source builds get every
    /// local feature. Hosted features must be checked by your server instead.
    public func has(_ benefit: String) -> Bool {
        isSourceBuild || benefits.contains(benefit)
    }

    private let store: any LicenseStore
    private let client: PolarLicenseClient
    private let now: @Sendable () -> Date
    private var stored: StoredLicense?
    /// The Keychain couldn't be read. Nothing is written until a read succeeds, so a locked
    /// or refused Keychain can't cost the user their stored key.
    private var loadFailed = false
    /// One operation at a time, user-initiated or background.
    private var isBusy = false
    private var backgroundCheck: Task<Bool, Never>?
    private var checker: Task<Void, Never>?
    var deviceName: () -> String = { Device.computerName }

    /// - Parameters:
    ///   - store: defaults to the Keychain under `config.keychainService`.
    ///   - transport: defaults to `URLSession`. Tests pass a mock.
    ///   - sourceBuild: overrides the signing-team check, for example `false` to test the
    ///     locked state in your own builds.
    ///   - now: the clock.
    public init(
        config: ProConfig,
        store: (any LicenseStore)? = nil,
        transport: any HTTPTransport = URLSessionTransport(),
        sourceBuild: Bool? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let store = store ?? KeychainLicenseStore(service: config.keychainService)
        var loaded: StoredLicense?
        var failed = false
        do {
            loaded = try store.load()
        } catch {
            failed = true
        }
        self.config = config
        self.store = store
        self.client = PolarLicenseClient(config: config, transport: transport)
        self.now = now
        self.isSourceBuild = sourceBuild ?? Device.isSourceBuild(officialTeamID: config.officialTeamID)
        self.stored = loaded
        self.loadFailed = failed
        self.entitlement = Entitlement.evaluate(loaded, config: config, now: now())
    }

    // MARK: - Actions

    /// Activates this Mac with a pasted key. Returns whether Pro is now active.
    ///
    /// The same key that is already on this Mac is checked rather than activated again, so
    /// pasting it twice never takes a second slot. A new key is validated first, so an unknown
    /// key or another app's key is refused before it uses a slot.
    @discardableResult
    public func activate(key raw: String) async -> Bool {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, await beginUserAction() else { return false }
        defer { endUserAction() }
        guard reloadIfNeeded() else {
            lastError = .storage
            return false
        }
        return await performActivate(key: key)
    }

    /// Checks the key with Polar if a check is due (once a day), or now with `force`.
    /// Always re-applies the offline rules, so a lapsed grace period shows up. If the caller
    /// is cancelled, the check still finishes and is recorded.
    public func refresh(force: Bool = false) async {
        _ = reloadIfNeeded()
        reevaluate()
        if let running = backgroundCheck {
            _ = await running.value
            return
        }
        guard !isBusy, let license = stored, license.activationID != nil, !license.revoked else { return }
        guard force || Entitlement.isCheckDue(license, config: config, now: now()) else { return }
        let task = Task { await self.backgroundCheckBody() }
        backgroundCheck = task
        _ = await task.value
        backgroundCheck = nil
    }

    /// Restore: brings Pro back on this Mac with the stored key, by activating again if
    /// Polar dropped this Mac, or by checking now. Returns `false` with no stored key; the
    /// activation screen then opens the customer portal so the buyer can copy their key.
    @discardableResult
    public func restore() async -> Bool {
        guard await beginUserAction() else { return false }
        defer { endUserAction() }
        guard reloadIfNeeded() else {
            lastError = .storage
            return false
        }
        guard let license = stored else { return false }
        lastError = nil
        if license.revoked || license.activationID == nil {
            return await performActivate(key: license.key)
        }
        return await performCheck(userAsked: true)
    }

    /// Frees this Mac's slot with Polar and forgets the key here.
    @discardableResult
    public func deactivate() async -> Bool {
        guard await beginUserAction() else { return false }
        defer { endUserAction() }
        guard reloadIfNeeded() else {
            lastError = .storage
            return false
        }
        guard let license = stored else { return false }
        lastError = nil

        if let activation = license.activationID {
            do {
                try await client.deactivate(key: license.key, activationID: activation)
            } catch .notFound {
                // Already gone on Polar's side. Forget it here too.
            } catch {
                lastError = Self.userError(error)
                return false
            }
        }
        do {
            try store.clear()
        } catch {
            lastError = .storage
            return false
        }
        stored = nil
        reevaluate()
        return true
    }

    /// Refreshes now and then every `interval` while the app runs, so a subscription's grace
    /// period ending, or a daily check, happens without a relaunch. Safe to call twice. Ends
    /// by itself when the `Pro` object goes away.
    public func startChecking(every interval: Duration = .seconds(3_600)) {
        guard checker == nil else { return }
        checker = Task { [weak self] in
            while !Task.isCancelled {
                if let pro = self {
                    await pro.refresh()
                } else {
                    return
                }
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stopChecking() {
        checker?.cancel()
        checker = nil
    }

    // MARK: - Exclusion

    /// Waits out a background check, then takes the lock. `false` if another user action holds it.
    private func beginUserAction() async -> Bool {
        if let running = backgroundCheck { _ = await running.value }
        guard !isBusy else { return false }
        isBusy = true
        isWorking = true
        return true
    }

    private func endUserAction() {
        isBusy = false
        isWorking = false
    }

    private func backgroundCheckBody() async -> Bool {
        guard !isBusy else { return isActive }
        isBusy = true
        defer { isBusy = false }
        return await performCheck(userAsked: false)
    }

    // MARK: - Work (the caller holds the lock)

    private func performActivate(key: String) async -> Bool {
        lastError = nil

        // The key already on this Mac: check it instead of taking a second slot.
        if let current = stored, current.key == key, current.activationID != nil, !current.revoked {
            let active = await performCheck(userAsked: true)
            if stored?.activationID != nil { return active }
            lastError = nil // Polar dropped this Mac. Activate it again below.
        }

        // Look before taking a slot. Validating without an activation id uses none.
        let preview: LicenseKeyInfo
        do {
            preview = try await client.validate(key: key, activationID: nil, benefitID: nil)
        } catch {
            lastError = Self.userError(error)
            return false
        }
        guard config.benefit(id: preview.benefitID) != nil else {
            lastError = .wrongApp
            return false
        }

        let installID = (try? store.installID()) ?? UUID().uuidString
        var meta = [
            "install_id": installID,
            "app": config.appName,
            "os": "macOS \(Device.osVersion)",
        ]
        meta["app_version"] = Device.appVersion
        let label = Device.label(computerName: deviceName(), installID: installID)

        let info: LicenseKeyInfo
        do {
            info = try await client.activate(key: key, label: label, meta: meta)
        } catch {
            lastError = Self.userError(error)
            return false
        }

        guard config.benefit(id: info.benefitID) != nil else {
            if let activation = info.activationID {
                try? await client.deactivate(key: key, activationID: activation)
            }
            lastError = .wrongApp
            return false
        }

        let at = now()
        let license = StoredLicense(
            key: key,
            activationID: info.activationID,
            lastGood: info,
            lastGoodAt: at,
            lastAttemptAt: at
        )
        do {
            try store.save(license)
        } catch {
            if let activation = info.activationID {
                try? await client.deactivate(key: key, activationID: activation)
            }
            lastError = .storage
            return false
        }
        // A new key replacing an old one frees the old key's slot, once the new one works.
        if let old = stored, old.key != key, let oldActivation = old.activationID {
            try? await client.deactivate(key: old.key, activationID: oldActivation)
        }
        stored = license
        reevaluate()
        return isActive
    }

    private func performCheck(userAsked: Bool) async -> Bool {
        guard var license = stored, let activation = license.activationID, !license.revoked else {
            reevaluate()
            return isActive
        }

        do {
            let info = try await client.validate(
                key: license.key,
                activationID: activation,
                benefitID: license.lastGood?.benefitID
            )
            let at = now()
            license.lastAttemptAt = at
            license.lastAttemptFailed = false
            if config.benefit(id: info.benefitID) != nil {
                var good = info
                good.activationID = good.activationID ?? activation
                license.lastGood = good
                license.lastGoodAt = at
            } else {
                license.revoked = true
                license.activationID = nil
            }
        } catch .notFound {
            // Polar's answer is final: revoked, refunded, disabled, or this Mac was removed.
            license.lastAttemptAt = now()
            license.lastAttemptFailed = false
            license.revoked = true
            license.activationID = nil
        } catch {
            // A cancelled request says nothing about the network. Record nothing.
            if Task.isCancelled {
                reevaluate()
                return isActive
            }
            // Offline, Polar down, or an answer we can't read: never a lockout.
            license.lastAttemptAt = now()
            license.lastAttemptFailed = true
            if userAsked { lastError = Self.userError(error) }
        }

        do {
            try store.save(license)
        } catch {
            if userAsked { lastError = .storage }
        }
        stored = license
        reevaluate()
        return isActive
    }

    /// Retries a Keychain read that failed earlier. `false` while it still fails.
    private func reloadIfNeeded() -> Bool {
        guard loadFailed else { return true }
        do {
            stored = try store.load()
            loadFailed = false
            reevaluate()
            return true
        } catch {
            return false
        }
    }

    private func reevaluate() {
        let next = Entitlement.evaluate(stored, config: config, now: now())
        if next != entitlement { entitlement = next }
    }

    static func userError(_ error: PolarError) -> ProError {
        switch error {
        case .notFound: .unknownKey
        case .notPermitted: .notPermitted
        case .rejected: .rejected
        case .unreachable: .offline
        }
    }
}
