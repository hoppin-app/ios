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
    @StateObject private var drawings = BackgroundDrawings.shared
    @State private var path: [SettingsPage] = []

    /// The lava and the floating drawings move; a plain page on its own has
    /// nothing to animate.
    private var hasMovingBackground: Bool {
        BackgroundTheme.current(from: backgroundTheme) != .plain || !drawings.items.isEmpty
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Group {
                    profileSection
                    privacySection
                    translateSection
                    appearanceSection
                    accountSection
                    aboutSection
                    developerSection
                }
                .backdropListRows()
            }
            .listStyle(.insetGrouped)
            .appBackground()
            // The tab bar shows only here, not on the pages pushed on top.
            // Set from the path so it slides back as the pop starts.
            .toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)
            .navigationTitle(Text("Settings"))
            .navigationDestination(for: SettingsPage.self, destination: page)
        }
    }

    // MARK: - Profile

    private var profileSection: some View {
        Section {
            NavigationLink(value: SettingsPage.profile) {
                HStack(spacing: 14) {
                    AvatarView(name: displayNameOrFallback,
                               imageURL: SelfProfilePhoto.url,
                               size: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayNameOrFallback)
                            .font(.headline)
                        Text(phoneLabel)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("Profile. \(displayNameOrFallback). \(phoneLabel)"))
                .accessibilityHint(Text("Edit your name and profile photo"))
            }
        }
    }

    private var displayNameOrFallback: String {
        displayName.isEmpty ? String(localized: "Add your name") : displayName
    }

    private var phoneLabel: String {
        kad.myPhone.isEmpty ? String(localized: "Number not verified yet") : kad.myPhone
    }

    // MARK: - Privacy & notifications

    private var privacySection: some View {
        Section {
            NavigationLink(value: SettingsPage.privacy) {
                Label("Privacy & Security", systemImage: "lock.shield")
            }

            NavigationLink(value: SettingsPage.notifications) {
                Label("Notifications", systemImage: "bell.badge")
            }

            NavigationLink(value: SettingsPage.mesh) {
                Label("Bluetooth mesh", systemImage: "dot.radiowaves.left.and.right")
            }
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        Section {
            NavigationLink(value: SettingsPage.background) {
                Label("Background", systemImage: "paintpalette")
            }
            NavigationLink(value: SettingsPage.bubbleColor) {
                Label("Bubble colour", systemImage: "bubble.right")
            }
            NavigationLink(value: SettingsPage.language) {
                Label("Language", systemImage: "character.bubble")
            }
            if hasMovingBackground {
                Toggle(isOn: $animatedBackground) {
                    Text("Animated background")
                }
            }
        } header: {
            Text("Appearance")
        } footer: {
            if hasMovingBackground {
                Text("The background also stays still with Reduce Motion or Low Power Mode on.")
            }
        }
    }

    // MARK: - Translate

    private var translateSection: some View {
        Section {
            Label {
                Text("Auto-translate is set per chat: open a chat and tap \(Image(systemName: "translate")) at the top.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "translate")
            }
            .foregroundStyle(.secondary)
        } header: {
            Text("Translate")
        } footer: {
            Text("Translation happens on this device. Nothing is sent to a translation service.")
        }
    }

    // MARK: - Account

    private var accountSection: some View {
        Section {
            NavigationLink(value: SettingsPage.changeNumber) {
                Label("Change phone number", systemImage: "phone.arrow.up.right")
            }

            NavigationLink(value: SettingsPage.deleteAccount) {
                Label("Delete account", systemImage: "trash")
                    .foregroundStyle(.red)
            }
            .tint(.red)
            .accessibilityHint(Text("Permanently deletes your account, messages and keys"))
        } header: {
            Text("Account")
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        Section {
            LabeledContent {
                Text(AppConfig.appVersion)
            } label: {
                Text("Version")
            }
            .accessibilityElement(children: .combine)

            Link(destination: AppConfig.privacyURL) {
                Label("Privacy policy", systemImage: "hand.raised")
            }
            Link(destination: AppConfig.termsURL) {
                Label("Terms of service", systemImage: "doc.text")
            }
            Link(destination: AppConfig.supportURL) {
                Label("Support", systemImage: "questionmark.circle")
            }

            ShareLink(item: AppConfig.inviteURL,
                      subject: Text("Join me on hoppin"),
                      message: Text("Let's chat on hoppin. Messages are end-to-end encrypted.")) {
                Label("Invite a friend", systemImage: "square.and.arrow.up")
            }
            .accessibilityHint(Text("Opens the share sheet with a link to hoppin"))
        } header: {
            Text("About")
        }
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
        Section {
            NavigationLink(value: SettingsPage.developer) {
                Label("Developer", systemImage: "hammer")
            }
        } footer: {
            Text("Debug builds only. Not present in the App Store build.")
        }
        #endif
    }
}

#Preview {
    SettingsView()
}
