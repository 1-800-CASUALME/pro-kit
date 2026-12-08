import Foundation
import Testing
@testable import ProKit

@Suite("Words on the activation screen")
struct ProStringsTests {
    let config = Fixture.config()
    let english = ProStrings(locale: Locale(identifier: "en_US"))
    let arabic = ProStrings(locale: Locale(identifier: "ar_SA"))

    func entitlement(_ status: ProStatus, plan: ProPlan? = .oneTime, benefits: Set<String> = ["drafts"]) -> Entitlement {
        var result = Entitlement.free
        result.status = status
        result.plan = plan
        result.benefits = benefits
        return result
    }

    @Test("every string exists in English and Arabic")
    func complete() {
        for key in ProStrings.Key.allCases {
            #expect(ProStrings.english[key]?.isEmpty == false, "missing English \(key)")
            #expect(ProStrings.arabic[key]?.isEmpty == false, "missing Arabic \(key)")
            let englishSlots = ProStrings.english[key]?.components(separatedBy: "%@").count
            let arabicSlots = ProStrings.arabic[key]?.components(separatedBy: "%@").count
            #expect(englishSlots == arabicSlots, "\(key) takes different arguments")
        }
    }

    @Test("house copy rules: no dashes, no exclamation marks")
    func copyRules() {
        for text in Array(ProStrings.english.values) + Array(ProStrings.arabic.values) {
            #expect(!text.contains("—") && !text.contains("–") && !text.contains("!"), "\(text)")
        }
    }

    @Test("status lines read as one plain sentence")
    func statusLines() {
        #expect(english.status(.free, config: config, sourceBuild: false) == "Ties Pro isn't active on this Mac.")
        #expect(english.status(.free, config: config, sourceBuild: true) == "Built from source, so everything is on.")
        #expect(english.status(entitlement(.active), config: config, sourceBuild: false) == "Ties Pro is active. It's yours to keep.")
        #expect(english.status(entitlement(.active, benefits: []), config: config, sourceBuild: false) == "Thanks for supporting Ties.")
        #expect(english.status(entitlement(.revoked), config: config, sourceBuild: false) == "This key no longer works on this Mac.")
        #expect(arabic.status(.free, config: config, sourceBuild: false) == "\u{200F}\u{2068}Ties Pro\u{2069} غير مفعّل على هذا الماك.")
    }

    @Test("dates use Latin digits in Arabic too")
    func latinDigits() {
        var offline = entitlement(.active, plan: .subscription)
        offline.isOffline = true
        offline.graceEndsAt = Date(timeIntervalSince1970: 1_798_761_600) // 1 Jan 2027
        let text = ProStrings(locale: Locale(identifier: "ar")).status(offline, config: config, sourceBuild: false)
        #expect(text.contains("2027"), "\(text)")
        // ar_SA keeps its own calendar (Hijri unless the user chose Gregorian), but in Latin digits.
        let saudi = arabic.status(offline, config: config, sourceBuild: false)
        let arabicIndic = CharacterSet(charactersIn: "٠١٢٣٤٥٦٧٨٩")
        #expect(saudi.unicodeScalars.allSatisfy { !arabicIndic.contains($0) }, "\(saudi)")
        #expect(saudi.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) && $0.isASCII }, "\(saudi)")
        #expect(english.status(offline, config: config, sourceBuild: false).hasPrefix("Ties Pro is active. Go online by"))
    }

    @Test("the activation limit appears in the refusal")
    func limit() {
        #expect(english.error(.notPermitted, activationLimit: 3) == "This key can't be added here. It may already be on 3 Macs; free one in your Polar account.")
        #expect(arabic.error(.notPermitted, activationLimit: 3).contains("3"))
    }
}
