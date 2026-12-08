import AppKit
import SwiftUI

/// The house tokens: warm paper and ink, one green for "on", amber for a recoverable problem.
/// Each colour has light, dark and increased-contrast values.
enum ProTheme {
    static let ground = dynamic(light: 0xF6F5F2, dark: 0x141311)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x211D1A)
    static let ink = dynamic(light: 0x17181C, dark: 0xF3F1EC)
    static let muted = dynamic(light: 0x6B6B6B, dark: 0xA7A49C, contrastLight: 0x3A3A36, contrastDark: 0xD5D2CA)
    static let live = dynamic(light: 0x1A8F50, dark: 0x2FAE67)
    /// Darker than the house amber in light mode so text clears 4.5:1 on the paper ground.
    static let amber = dynamic(light: 0x8A5D0C, dark: 0xD9A13C)
    static let onInk = dynamic(light: 0xF6F5F2, dark: 0x17181C)
    static let hairline = Color(nsColor: NSColor(name: nil) { appearance in
        switch appearance.bestMatch(from: appearances) {
        case .darkAqua?: NSColor(white: 1, alpha: 0.08)
        case .accessibilityHighContrastAqua?: NSColor(white: 0, alpha: 0.35)
        case .accessibilityHighContrastDarkAqua?: NSColor(white: 1, alpha: 0.4)
        default: NSColor(white: 0, alpha: 0.07)
        }
    })

    private static let appearances: [NSAppearance.Name] = [
        .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
    ]

    private static func dynamic(light: UInt32, dark: UInt32, contrastLight: UInt32? = nil, contrastDark: UInt32? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: appearances) {
            case .darkAqua?: rgb(dark)
            case .accessibilityHighContrastAqua?: rgb(contrastLight ?? light)
            case .accessibilityHighContrastDarkAqua?: rgb(contrastDark ?? dark)
            default: rgb(light)
            }
        })
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

// MARK: - Liquid Glass on the controls, with a fallback before macOS 26

extension View {
    /// The one prominent button: ink glass on macOS 26, an ink bordered button before.
    @ViewBuilder
    func proPrimaryButton() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glassProminent).tint(ProTheme.ink)
        } else {
            self.buttonStyle(.borderedProminent).tint(ProTheme.ink)
        }
        #else
        self.buttonStyle(.borderedProminent).tint(ProTheme.ink)
        #endif
    }

    /// Every other button: clear glass on macOS 26, bordered before.
    @ViewBuilder
    func proSecondaryButton() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
        #else
        self.buttonStyle(.bordered)
        #endif
    }

    /// The key field sits in a glass capsule on macOS 26, a hairline capsule before.
    @ViewBuilder
    func proGlassCapsule() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.proSolidCapsule()
        }
        #else
        self.proSolidCapsule()
        #endif
    }

    func proSolidCapsule() -> some View {
        self
            .background(ProTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(ProTheme.hairline, lineWidth: 1))
    }
}

/// Groups glass shapes so they blend as one piece on macOS 26.
struct ProGlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}
