import Foundation
import Security
import SystemConfiguration

/// Facts about this Mac and this build.
public enum Device {
    /// The Mac's name from System Settings, General, About, for example "Asim's MacBook Pro".
    public static var computerName: String {
        if let name = SCDynamicStoreCopyComputerName(nil, nil) as String?,
           !name.trimmingCharacters(in: .whitespaces).isEmpty {
            return name
        }
        return "Mac"
    }

    /// The activation label Polar shows the customer: the Mac's name plus the first six
    /// characters of the install id, so two Macs with the same name stay apart.
    public static func label(computerName: String, installID: String) -> String {
        let short = installID.replacingOccurrences(of: "-", with: "").prefix(6).uppercased()
        return "\(computerName) (\(short))"
    }

    /// `26.3.2`
    public static var osVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// The host app's marketing version, if it has one.
    public static var appVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// The Apple team id that signed the running app, or `nil` for ad-hoc, self-signed and
    /// unsigned builds.
    public static func signingTeamID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess,
              let dictionary = info as? [String: Any]
        else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// A source build is any build not signed by `officialTeamID`. With no team id configured,
    /// nothing counts as a source build.
    public static func isSourceBuild(officialTeamID: String?) -> Bool {
        guard let official = officialTeamID, !official.isEmpty else { return false }
        return signingTeamID() != official
    }
}
