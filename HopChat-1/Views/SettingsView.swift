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
                CardChevron()
            }
            .padding(.leading, 12)
            .padding(.trailing, 18)
            .frame(minHeight: 72)
            .cardSurface(cornerRadius: 28, interactive: true)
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
            CardLabel("Privacy")
            GlassCard {
                link(.privacy, "Privacy & Security", symbol: "lock.shield")
                CardDivider()
                link(.notifications, "Notifications", symbol: "bell.badge")
                CardDivider()
                link(.mesh, "Bluetooth mesh", symbol: RouteSymbol.mesh)
            }
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        Group {
            CardLabel("Look")
            GlassCard {
                link(.background, "Background", symbol: "paintpalette", value: theme.title)
                CardDivider()
                link(.bubbleColor, "Bubble colour", symbol: "bubble.right", value: bubbleName,
                     accessory: AnyView(bubbleDots))
                CardDivider()
                link(.language, "Language", symbol: "character.bubble",
                     value: (AppLanguage(rawValue: languageRaw) ?? .system).title)
                if hasMovingBackground {
                    CardDivider()
                    Toggle(isOn: $animatedBackground) {
                        CardRowLabel("Animated background", symbol: "wind")
                    }
                    .cardRow()
                }
            }
            CardFootnote(Text("Auto-translate is set per chat: tap \(Image(systemName: "translate")) at the top of a chat. It runs on this phone."))
            if hasMovingBackground {
                CardFootnote(Text("The background also stays still with Reduce Motion or Low Power Mode on."))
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
            CardLabel("Account")
            GlassCard {
                ShareLink(item: AppConfig.inviteURL,
                          subject: Text("Join me on hoppin"),
                          message: Text("Let's chat on hoppin. Messages are end-to-end encrypted.")) {
                    pillRow("Invite a friend", symbol: "square.and.arrow.up")
                }
                .buttonStyle(CardRowButtonStyle())
                .accessibilityHint(Text("Opens the share sheet with a link to hoppin"))
                CardDivider()
                link(.changeNumber, "Change phone number", symbol: "phone.arrow.up.right")
                CardDivider()
                NavigationLink(value: SettingsPage.deleteAccount) {
                    pillRow("Delete account", symbol: "trash", tint: .red, showsChevron: false)
                }
                .buttonStyle(CardRowButtonStyle())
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

    private func pillRow(_ title: LocalizedStringKey, symbol: String,
                         value: String? = nil, tint: Color = Palette.ink,
                         showsChevron: Bool = true, accessory: AnyView? = nil) -> some View {
        HStack(spacing: 8) {
            CardRowLabel(title, symbol: symbol, tint: tint)
            Spacer(minLength: 8)
            accessory
            if let value {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            if showsChevron { CardChevron() }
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
        .buttonStyle(CardRowButtonStyle())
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
        CardLabel("Developer")
        GlassCard {
            link(.developer, "Developer", symbol: "hammer")
        }
        CardFootnote(Text("Debug builds only. Not present in the App Store build."))
        #endif
    }
}

#Preview {
    SettingsView()
}
