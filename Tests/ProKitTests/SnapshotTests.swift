import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ProKit

/// Renders the activation screen to PNGs for a look by eye:
/// `PROKIT_SNAPSHOTS=/some/folder swift test --filter Snapshot`
@MainActor
@Suite("Snapshots", .enabled(if: ProcessInfo.processInfo.environment["PROKIT_SNAPSHOTS"] != nil))
struct SnapshotTests {
    let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PROKIT_SNAPSHOTS"] ?? "/dev/null")

    func activeStore(benefit: String = Fixture.tiesBenefit, failed: Bool = false) -> MemoryLicenseStore {
        MemoryLicenseStore(license: StoredLicense(
            key: Fixture.key,
            activationID: Fixture.activationID,
            lastGood: LicenseKeyInfo(id: Fixture.keyID, benefitID: benefit, displayKey: "TIES-****-E304DA", limitActivations: 3),
            lastGoodAt: Date(),
            lastAttemptAt: Date(),
            lastAttemptFailed: failed
        ))
    }

    func states() async -> [(String, Pro)] {
        let free = Pro(config: Fixture.config(), store: MemoryLicenseStore(), transport: MockTransport.offline, sourceBuild: false)
        let active = Pro(config: Fixture.config(), store: activeStore(), transport: MockTransport.offline, sourceBuild: false)
        let grace = Pro(config: Fixture.config(), store: activeStore(benefit: Fixture.cueCloudBenefit, failed: true),
                        transport: MockTransport.offline, sourceBuild: false)
        let refused = Pro(config: Fixture.config(), store: MemoryLicenseStore(),
                          transport: MockTransport { _, _ in (403, Fixture.error("NotPermitted", "limit")) }, sourceBuild: false)
        _ = await refused.activate(key: Fixture.key)
        let source = Pro(config: Fixture.config(), store: MemoryLicenseStore(), transport: MockTransport.offline, sourceBuild: true)
        return [("free", free), ("active", active), ("grace", grace), ("refused", refused), ("source", source)]
    }

    @Test("render every state in English and Arabic, light and dark")
    func render() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        for (name, pro) in await states() {
            for (language, direction) in [("en", LayoutDirection.leftToRight), ("ar", .rightToLeft)] {
                for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    let view = ProActivationView(pro: pro)
                        .environment(\.locale, Locale(identifier: language))
                        .environment(\.layoutDirection, direction)
                        .frame(width: 420)
                    let png = try render(view, appearance: appearance)
                    try png.write(to: folder.appending(path: "\(name)-\(language)-\(look).png"))
                }
            }
        }
    }

    /// An offscreen bitmap: good for layout, text and direction. It doesn't draw the glass
    /// or button chrome, which the window server composites; check those in a running app.
    func render(_ view: some View, appearance: NSAppearance.Name) throws -> Data {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        window.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        host.display()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}
