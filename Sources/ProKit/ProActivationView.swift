import SwiftUI

/// The one activation screen: paste a key, buy, restore, or free this Mac.
///
/// It reads its language from `\.locale` and its direction from `\.layoutDirection`, so set
/// both at the root for Arabic. Glass on the controls from macOS 26, plain bordered controls
/// before. The content is one sentence of status and, when active, the masked key.
public struct ProActivationView: View {
    @ObservedObject private var pro: Pro
    @State private var key = ""
    @State private var confirmingDeactivate = false
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(pro: Pro) {
        self.pro = pro
    }

    private var strings: ProStrings { ProStrings(locale: locale) }
    private var typedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            statusLine
            if pro.isActive {
                activeRow
            } else {
                keyRow
                actionRow
            }
            if let error = pro.lastError {
                Text(strings.error(error, activationLimit: pro.activationLimit))
                    .font(captionFont)
                    .foregroundStyle(ProTheme.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .padding(24)
        .frame(minWidth: 340, idealWidth: 420, maxWidth: 520, alignment: .leading)
        .background(ProTheme.ground)
        .disabled(pro.isWorking)
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: pro.entitlement)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: pro.lastError)
        .confirmationDialog(
            strings.confirmDeactivate(pro.config.productName),
            isPresented: $confirmingDeactivate,
            titleVisibility: .visible
        ) {
            Button(strings.confirmDeactivateAction, role: .destructive) {
                Task { await pro.deactivate() }
            }
            Button(strings.cancel, role: .cancel) {}
        }
        .task { await pro.refresh() }
    }

    // MARK: - Parts

    private var statusLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: statusSymbol)
                .font(titleFont)
                .foregroundStyle(statusColor)
                .modifier(WorkingPulse(active: pro.isWorking && !reduceMotion))
                .accessibilityHidden(true)
            Text(strings.status(pro.entitlement, config: pro.config, sourceBuild: pro.isSourceBuild))
                .font(titleFont)
                .foregroundStyle(ProTheme.ink)
                .lineSpacing(strings.isArabic ? 4 : 1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var keyRow: some View {
        ProGlassGroup {
            HStack(spacing: 8) {
                TextField(strings.placeholder, text: $key)
                    .textFieldStyle(.plain)
                    .font(key.isEmpty ? bodyFont : .system(.body, design: .monospaced))
                    .autocorrectionDisabled()
                    .onSubmit(activate)
                    .accessibilityLabel(strings.keyLabel)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .proGlassCapsule()
                button(strings.activate, prominent: !typedKey.isEmpty, action: activate)
                    .disabled(typedKey.isEmpty)
            }
        }
    }

    private var actionRow: some View {
        ProGlassGroup {
            HStack(spacing: 8) {
                button(strings.buy, prominent: primary == .buy) {
                    openURL(pro.config.checkoutURL)
                }
                if pro.hasKey || pro.config.customerPortalURL != nil {
                    button(strings.restore, prominent: primary == .restore, action: restore)
                }
            }
        }
    }

    private var activeRow: some View {
        HStack(spacing: 12) {
            if let display = pro.entitlement.displayKey {
                Text(display)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(ProTheme.muted)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel(strings.keyLabel)
                    .accessibilityValue(display)
            }
            Spacer(minLength: 8)
            button(strings.deactivate, prominent: false) {
                confirmingDeactivate = true
            }
        }
    }

    @ViewBuilder
    private func button(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        if prominent {
            Button(action: action) {
                Text(title).font(bodyFont).foregroundStyle(ProTheme.onInk).padding(.horizontal, 6)
            }
            .controlSize(.large)
            .proPrimaryButton()
        } else {
            Button(action: action) {
                Text(title).font(bodyFont).foregroundStyle(ProTheme.ink).padding(.horizontal, 6)
            }
            .controlSize(.large)
            .proSecondaryButton()
        }
    }

    // MARK: - Behaviour

    private enum Primary { case activate, buy, restore }

    /// One prominent action at a time: Activate once a key is typed, Restore when a stored key
    /// needs bringing back, otherwise Buy.
    private var primary: Primary {
        if !typedKey.isEmpty { return .activate }
        switch pro.status {
        case .paused, .revoked: return pro.hasKey ? .restore : .buy
        default: return .buy
        }
    }

    private func activate() {
        let value = typedKey
        guard !value.isEmpty else { return }
        Task {
            if await pro.activate(key: value) { key = "" }
        }
    }

    private func restore() {
        if pro.hasKey {
            Task { await pro.restore() }
        } else if let portal = pro.config.customerPortalURL {
            openURL(portal)
        }
    }

    // MARK: - Look

    private var statusSymbol: String {
        switch pro.status {
        case .active: pro.entitlement.benefits.isEmpty ? "heart.fill" : "checkmark.seal.fill"
        case .free: pro.isSourceBuild ? "hammer.fill" : "seal"
        case .paused: "wifi.slash"
        case .ended: "seal"
        case .revoked: "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        switch pro.status {
        case .active: ProTheme.live
        case .free: pro.isSourceBuild ? ProTheme.ink : ProTheme.muted
        case .paused, .revoked: ProTheme.amber
        case .ended: ProTheme.muted
        }
    }

    /// Arabic runs about 10% larger, with more line spacing.
    private var titleFont: Font { .system(size: strings.isArabic ? 16.5 : 15, weight: .semibold) }
    private var bodyFont: Font { .system(size: strings.isArabic ? 14.5 : 13) }
    private var captionFont: Font { .system(size: strings.isArabic ? 13 : 12) }
}

/// A soft pulse on the status symbol while Polar is being asked. No spinner.
private struct WorkingPulse: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.symbolEffect(.pulse, isActive: active)
        } else {
            content.opacity(active ? 0.5 : 1)
        }
    }
}
