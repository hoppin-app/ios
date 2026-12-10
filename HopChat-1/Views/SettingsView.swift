//
//  SettingsView.swift
//  HopChat-1
//
//  Root of the settings tab (contract §6, §7). Every persisted value here is
//  a non-sensitive `hoppin.*` UserDefaults key from §6 — no phone numbers,
//  no secrets. The v1 bootstrap-IP editor is gone: developer overrides live
//  behind `#if DEBUG` in SettingsDeveloperView.
//

import SwiftUI

/// Languages offered for auto-translation. Shared by the settings screens.
nonisolated enum TranslateLanguage {

    struct Option: Identifiable, Hashable {
        let code: String
        let name: String
        let flag: String
        var id: String { code }
    }

    static let all: [Option] = [
        Option(code: "en", name: String(localized: "English"),    flag: "🇬🇧"),
        Option(code: "pt", name: String(localized: "Portuguese"), flag: "🇵🇹"),
        Option(code: "es", name: String(localized: "Spanish"),    flag: "🇪🇸"),
        Option(code: "fr", name: String(localized: "French"),     flag: "🇫🇷"),
        Option(code: "de", name: String(localized: "German"),     flag: "🇩🇪"),
        Option(code: "it", name: String(localized: "Italian"),    flag: "🇮🇹"),
        Option(code: "zh", name: String(localized: "Chinese"),    flag: "🇨🇳"),
        Option(code: "ja", name: String(localized: "Japanese"),   flag: "🇯🇵"),
        Option(code: "ar", name: String(localized: "Arabic"),     flag: "🇸🇦"),
        Option(code: "hi", name: String(localized: "Hindi"),      flag: "🇮🇳"),
    ]

    static func name(for code: String) -> String {
        all.first { $0.code == code }?.name ?? String(localized: "English")
    }
}

/// The pages Settings pushes. Value links put them on the path, so the
/// root knows when it's covered and can hide the tab bar.
enum SettingsPage: Hashable {
    case profile, privacy, notifications, mesh
    case background, bubbleColor, language
    case changeNumber, deleteAccount, developer
}

struct SettingsView: View {

    @StateObject private var kad = KademliaService.shared
    @StateObject private var store = ConversationStore.shared

    @AppStorage(AppConfig.Keys.displayName)   private var displayName   = ""
    @AppStorage(AppConfig.Keys.animatedBackground) private var animatedBackground = true
    @AppStorage(AppConfig.Keys.backgroundTheme) private var backgroundTheme = BackgroundTheme.plain.rawValue
    @AppStorage(AppConfig.Keys.bubbleColor) private var bubbleHex = ""
    @AppStorage(AppConfig.Keys.theirBubbleColorEnabled) private var colorsTheirs = false
    @AppStorage(AppConfig.Keys.theirBubbleColor) private var theirBubbleStored = ""
    @AppStorage(AppConfig.Keys.appLanguage) private var languageRaw = AppLanguage.system.rawValue
    @StateObject private var drawings = BackgroundDrawings.shared
    @State private var path: [SettingsPage] = []

    private var theme: BackgroundTheme { .current(from: backgroundTheme) }

    /// The lava and the floating drawings move; a plain page on its own has
    /// nothing to animate.
    private var hasMovingBackground: Bool {
        theme != .plain || !drawings.items.isEmpty
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    profilePill
                    privacySection
                    appearanceSection
                    accountSection
                    developerSection
                    aboutFooter
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .appBackground()
            // The tab bar shows only here, not on the pages pushed on top.
            // Set from the path so it slides back as the pop starts.
            .toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)
            .navigationTitle(Text("Settings"))
            .navigationDestination(for: SettingsPage.self, destination: page)
        }
    }

    // MARK: - Profile

    private var profilePill: some View {
        NavigationLink(value: SettingsPage.profile) {
            HStack(spacing: 12) {
                AvatarView(name: displayNameOrFallback,
                           imageURL: SelfProfilePhoto.url,
                           size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayNameOrFallback)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                    Text(phoneLabel)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Palette.muted)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                chevron
            }
            .padding(.leading, 12)
            .padding(.trailing, 18)
            .frame(minHeight: 72)
            .settingsPill(plain: theme == .plain, cornerRadius: 28, interactive: true)
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Profile. \(displayNameOrFallback). \(phoneLabel)"))
        .accessibilityHint(Text("Edit your name and profile photo"))
    }

    private var displayNameOrFallback: String {
        displayName.isEmpty ? String(localized: "Add your name") : displayName
    }

    private var phoneLabel: String {
        kad.myPhone.isEmpty ? String(localized: "Number not verified yet") : kad.myPhone
    }

    // MARK: - Privacy & notifications

    private var privacySection: some View {
        Group {
            sectionLabel("Privacy")
            card {
                link(.privacy, "Privacy & Security", symbol: "lock.shield")
                rowDivider
                link(.notifications, "Notifications", symbol: "bell.badge")
                rowDivider
                link(.mesh, "Bluetooth mesh", symbol: "dot.radiowaves.left.and.right")
            }
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        Group {
            sectionLabel("Look")
            card {
                link(.background, "Background", symbol: "paintpalette", value: theme.title)
                rowDivider
                link(.bubbleColor, "Bubble colour", symbol: "bubble.right", value: bubbleName,
                     accessory: AnyView(bubbleDots))
                rowDivider
                link(.language, "Language", symbol: "character.bubble",
                     value: (AppLanguage(rawValue: languageRaw) ?? .system).title)
                if hasMovingBackground {
                    rowDivider
                    Toggle(isOn: $animatedBackground) {
                        rowLabel("Animated background", symbol: "wind")
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 16)
                    .frame(minHeight: 54)
                }
            }
            footnote(Text("Auto-translate is set per chat: tap \(Image(systemName: "translate")) at the top of a chat. It runs on this phone."))
            if hasMovingBackground {
                footnote(Text("The background also stays still with Reduce Motion or Low Power Mode on."))
            }
        }
    }

    /// Your bubble colour's dot, with theirs overlapping it when theirs are
    /// coloured too.
    private var bubbleDots: some View {
        HStack(spacing: -4) {
            if colorsTheirs {
                Circle()
                    .fill(BubbleColor.color(from: BubbleColor.theirHex(from: theirBubbleStored, mine: bubbleHex)))
                    .frame(width: 12, height: 12)
            }
            Circle()
                .fill(BubbleColor.color(from: bubbleHex))
                .frame(width: 12, height: 12)
        }
    }

    /// The preset's name, or "Custom" for a colour from the picker.
    private var bubbleName: String {
        let hex = BubbleColor.hex(from: bubbleHex)
        return BubbleColor.presets.first { $0.hex == hex }?.name ?? String(localized: "Custom")
    }

    // MARK: - Account

    private var accountSection: some View {
        Group {
            sectionLabel("Account")
            card {
                ShareLink(item: AppConfig.inviteURL,
                          subject: Text("Join me on hoppin"),
                          message: Text("Let's chat on hoppin. Messages are end-to-end encrypted.")) {
                    pillRow("Invite a friend", symbol: "square.and.arrow.up")
                }
                .buttonStyle(SettingsRowButtonStyle())
                .accessibilityHint(Text("Opens the share sheet with a link to hoppin"))
                rowDivider
                link(.changeNumber, "Change phone number", symbol: "phone.arrow.up.right")
                rowDivider
                NavigationLink(value: SettingsPage.deleteAccount) {
                    pillRow("Delete account", symbol: "trash", tint: .red, showsChevron: false)
                }
                .buttonStyle(SettingsRowButtonStyle())
                .accessibilityHint(Text("Permanently deletes your account, messages and keys"))
            }
        }
    }

    // MARK: - About

    private var aboutFooter: some View {
        VStack(spacing: 10) {
            HStack(spacing: 18) {
                Link("Privacy", destination: AppConfig.privacyURL)
                Link("Terms", destination: AppConfig.termsURL)
                Link("Support", destination: AppConfig.supportURL)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Palette.ink)
            Text("hoppin \(AppConfig.appVersion)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(Palette.muted)
                .accessibilityLabel(Text("Version \(AppConfig.appVersion)"))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
    }

    // MARK: - Rows

    /// One section's rows in a single glass card.
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .settingsPill(plain: theme == .plain, cornerRadius: 26)
    }

    /// A hairline between rows, starting under the title so the icons stand
    /// on their own.
    private var rowDivider: some View {
        Rectangle()
            .fill(Palette.hairline)
            .frame(height: 1)
            .padding(.leading, 56)
            .accessibilityHidden(true)
    }

    private func sectionLabel(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .textCase(.uppercase)
            .tracking(0.8)
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func footnote(_ text: Text) -> some View {
        text
            .font(.footnote)
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 4)
    }

    private var chevron: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Palette.muted)
            .accessibilityHidden(true)
    }

    /// The icon in its little circle, then the title.
    private func rowLabel(_ title: LocalizedStringKey, symbol: String,
                          tint: Color = Palette.ink) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(Palette.ink.opacity(0.07), in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(.body)
        }
        .foregroundStyle(tint)
    }

    private func pillRow(_ title: LocalizedStringKey, symbol: String,
                         value: String? = nil, tint: Color = Palette.ink,
                         showsChevron: Bool = true, accessory: AnyView? = nil) -> some View {
        HStack(spacing: 8) {
            rowLabel(title, symbol: symbol, tint: tint)
            Spacer(minLength: 8)
            accessory
            if let value {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            if showsChevron { chevron }
        }
        .padding(.leading, 10)
        .padding(.trailing, 18)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }

    private func link(_ page: SettingsPage, _ title: LocalizedStringKey,
                      symbol: String, value: String? = nil, accessory: AnyView? = nil) -> some View {
        NavigationLink(value: page) {
            pillRow(title, symbol: symbol, value: value, accessory: accessory)
        }
        .buttonStyle(SettingsRowButtonStyle())
    }

    // MARK: - Pages

    @ViewBuilder
    private func page(_ page: SettingsPage) -> some View {
        switch page {
        case .profile: SettingsProfileView()
        case .privacy: SettingsPrivacyView()
        case .notifications: SettingsNotificationsView()
        case .mesh: SettingsMeshView()
        case .background: BackgroundThemeView()
        case .bubbleColor: BubbleColorView()
        case .language: SettingsLanguageView()
        case .changeNumber: ChangeNumberView()
        case .deleteAccount: DeleteAccountView()
        case .developer:
            #if DEBUG
            SettingsDeveloperView()
            #else
            EmptyView()
            #endif
        }
    }

    // MARK: - Developer (DEBUG only)

    @ViewBuilder
    private var developerSection: some View {
        #if DEBUG
        sectionLabel("Developer")
        card {
            link(.developer, "Developer", symbol: "hammer")
        }
        footnote(Text("Debug builds only. Not present in the App Store build."))
        #endif
    }
}

extension View {
    /// A settings row's capsule: glass over the lava, and the website's
    /// surface card on the plain page, where glass would have nothing to
    /// show through it.
    @ViewBuilder func settingsPill(plain: Bool, cornerRadius: CGFloat = 27,
                                   interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if plain {
            background {
                shape.fill(Palette.surface)
                    .shadow(color: Palette.shadow.opacity(0.5), radius: 10, y: 4)
            }
            .overlay(shape.stroke(Palette.hairline, lineWidth: 1))
        } else {
            glassPill(cornerRadius: cornerRadius, interactive: interactive)
        }
    }
}

/// A row inside a settings card: a faint ink wash while it is pressed, as
/// the card itself doesn't move.
private struct SettingsRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Palette.ink.opacity(configuration.isPressed ? 0.06 : 0))
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

#Preview {
    SettingsView()
}
