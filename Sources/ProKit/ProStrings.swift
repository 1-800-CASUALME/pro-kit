import Foundation

/// The activation screen's words in English and Arabic.
///
/// Kept in Swift rather than `.strings` files so the kit has no resource bundle and builds the
/// same with SwiftPM, Xcode or a bare `swiftc`. The language follows the SwiftUI environment's
/// locale, not the device's, so an app with its own language setting stays consistent.
public struct ProStrings: Sendable {
    public let locale: Locale

    public init(locale: Locale) {
        self.locale = locale
    }

    public var isArabic: Bool { locale.language.languageCode?.identifier == "ar" }

    // MARK: - Status, one plain sentence

    public func status(_ entitlement: Entitlement, config: ProConfig, sourceBuild: Bool) -> String {
        let name = config.productName
        switch entitlement.status {
        case .free:
            return sourceBuild ? text(.sourceBuild) : text(.free, name)
        case .active:
            if entitlement.plan == .subscription, entitlement.isOffline, let grace = entitlement.graceEndsAt {
                return text(.activeOffline, name, date(grace))
            }
            // A one-time key's expiry can pass while offline; Pro stays on, so don't show it.
            if let end = entitlement.expiresAt, end > Date() { return text(.activeUntil, name, date(end)) }
            if let renews = entitlement.renewsAt { return text(.activeRenews, name, date(renews)) }
            if entitlement.benefits.isEmpty { return text(.supporter, config.appName) }
            return entitlement.plan == .oneTime ? text(.activeKeep, name) : text(.active, name)
        case .paused:
            return text(.paused, name)
        case .ended(let end):
            return text(.ended, name, date(end))
        case .revoked:
            return text(.revoked)
        }
    }

    public func error(_ error: ProError, activationLimit: Int) -> String {
        switch error {
        case .unknownKey: text(.unknownKey)
        case .notPermitted: text(.notPermitted, "\(activationLimit)")
        case .wrongApp: text(.wrongApp)
        case .offline: text(.offline)
        case .rejected: text(.rejected)
        case .storage: text(.storage)
        }
    }

    // MARK: - Controls

    public var activate: String { text(.activate) }
    public var buy: String { text(.buy) }
    public var restore: String { text(.restore) }
    public var deactivate: String { text(.deactivate) }
    public var placeholder: String { text(.placeholder) }
    public var keyLabel: String { text(.keyLabel) }
    public func confirmDeactivate(_ productName: String) -> String { text(.confirmDeactivate, productName) }
    public var confirmDeactivateAction: String { text(.confirmDeactivateAction) }
    public var cancel: String { text(.cancel) }

    // MARK: - Formatting

    /// A date in the screen's language, with Latin digits in Arabic too.
    public func date(_ date: Date) -> String {
        var components = Locale.Components(locale: locale)
        components.numberingSystem = Locale.NumberingSystem("latn")
        let latin = Locale(components: components)
        // The locale's own calendar: Gregorian for "ar", the user's choice for Locale.current.
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: latin, calendar: locale.calendar))
    }

    func text(_ key: Key, _ arguments: String...) -> String {
        let table = isArabic ? Self.arabic : Self.english
        let format = table[key] ?? Self.english[key] ?? key.rawValue
        var result = format
        for argument in arguments {
            guard let range = result.range(of: "%@") else { break }
            // In Arabic, isolate inserted Latin names and dates so their direction can't
            // reorder the sentence around them.
            result.replaceSubrange(range, with: isArabic ? "\u{2068}\(argument)\u{2069}" : argument)
        }
        // A sentence that starts with a Latin product name would otherwise be laid out left
        // to right. The right-to-left mark makes the paragraph Arabic from its first character.
        return isArabic ? "\u{200F}" + result : result
    }

    enum Key: String, CaseIterable, Sendable {
        case free, active, activeKeep, activeUntil, activeRenews, activeOffline, supporter
        case paused, ended, revoked, sourceBuild
        case unknownKey, notPermitted, wrongApp, offline, rejected, storage
        case activate, buy, restore, deactivate, placeholder, keyLabel
        case confirmDeactivate, confirmDeactivateAction, cancel
    }

    static let english: [Key: String] = [
        .free: "%@ isn't active on this Mac.",
        .active: "%@ is active.",
        .activeKeep: "%@ is active. It's yours to keep.",
        .activeUntil: "%@ is active until %@.",
        .activeRenews: "%@ is active. Renews %@.",
        .activeOffline: "%@ is active. Go online by %@ to keep it on.",
        .supporter: "Thanks for supporting %@.",
        .paused: "%@ is paused until this Mac can check your key.",
        .ended: "%@ ended on %@.",
        .revoked: "This key no longer works on this Mac.",
        .sourceBuild: "Built from source, so everything is on.",
        .unknownKey: "That key isn't valid.",
        .notPermitted: "This key can't be added here. It may already be on %@ Macs; free one in your Polar account.",
        .wrongApp: "This key is for another app.",
        .offline: "Can't reach Polar. Try again when you're online.",
        .rejected: "Polar didn't accept that. Check the key.",
        .storage: "Couldn't save the key on this Mac.",
        .activate: "Activate",
        .buy: "Buy",
        .restore: "Restore",
        .deactivate: "Deactivate this Mac",
        .placeholder: "Paste your key",
        .keyLabel: "Licence key",
        .confirmDeactivate: "Deactivate %@ on this Mac?",
        .confirmDeactivateAction: "Deactivate",
        .cancel: "Cancel",
    ]

    static let arabic: [Key: String] = [
        .free: "%@ غير مفعّل على هذا الماك.",
        .active: "%@ مفعّل.",
        .activeKeep: "%@ مفعّل ويبقى لك دائمًا.",
        .activeUntil: "%@ مفعّل حتى %@.",
        .activeRenews: "%@ مفعّل ويتجدد في %@.",
        .activeOffline: "%@ مفعّل. اتصل بالإنترنت قبل %@ ليبقى مفعّلًا.",
        .supporter: "شكرًا لدعمك %@.",
        .paused: "%@ متوقف مؤقتًا حتى يتحقق هذا الماك من مفتاحك.",
        .ended: "انتهى %@ في %@.",
        .revoked: "هذا المفتاح لم يعد يعمل على هذا الماك.",
        .sourceBuild: "بنيته من المصدر، لذا كل شيء مفعّل.",
        .unknownKey: "هذا المفتاح غير صالح.",
        .notPermitted: "تعذّر تفعيل هذا المفتاح هنا. ربما هو مفعّل على %@ أجهزة ماك؛ ألغِ تفعيل أحدها من حسابك في Polar.",
        .wrongApp: "هذا المفتاح لتطبيق آخر.",
        .offline: "تعذّر الوصول إلى Polar. حاول مجددًا عند الاتصال بالإنترنت.",
        .rejected: "لم يقبل Polar الطلب. تحقق من المفتاح.",
        .storage: "تعذّر حفظ المفتاح على هذا الماك.",
        .activate: "تفعيل",
        .buy: "شراء",
        .restore: "استعادة",
        .deactivate: "إيقاف التفعيل على هذا الماك",
        .placeholder: "الصق مفتاحك",
        .keyLabel: "مفتاح الترخيص",
        .confirmDeactivate: "إيقاف تفعيل %@ على هذا الماك؟",
        .confirmDeactivateAction: "إيقاف التفعيل",
        .cancel: "إلغاء",
    ]
}

extension Pro {
    /// The status sentence the activation screen shows, for use elsewhere (a menu, a footer).
    public func statusText(locale: Locale = .current) -> String {
        ProStrings(locale: locale).status(entitlement, config: config, sourceBuild: isSourceBuild)
    }
}
