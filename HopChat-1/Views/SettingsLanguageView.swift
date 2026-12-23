//
//  SettingsLanguageView.swift
//  HopChat-1
//
//  App language (contract §6, `hoppin.appLanguage`) plus the on-device
//  typing-suggestion switch (`hoppin.typingSuggestions`).
//
//  The choice is written through to the standard `AppleLanguages` default,
//  which is what picks the bundle's `.lproj` at launch. A running app keeps
//  the bundle it started with — SwiftUI cannot re-render its way into another
//  language — so the screen says plainly that it takes effect on restart, and
//  offers the iOS Settings page where the same choice lives per app.
//
//  Deliberately no `Bundle` swizzling and no forced exit.
//

import SwiftUI
import UIKit

// MARK: - Choice

nonisolated enum AppLanguage: String, CaseIterable, Identifiable {
    case system = ""
    case english = "en"
    case portuguese = "pt-PT"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system:     return String(localized: "System default")
        case .english:    return String(localized: "English")
        case .portuguese: return String(localized: "Português")
        }
    }

    /// Shown under the title: what the system would pick, or the native name.
    var subtitle: String? {
        switch self {
        case .system:
            let code = Locale.preferredLanguages.first ?? Locale.current.identifier
            let name = Locale.current.localizedString(forIdentifier: code) ?? code
            return name
        case .english, .portuguese:
            return nil
        }
    }

    /// The letters in the row's little circle.
    var badge: String {
        switch self {
        case .system:     return "Aa"
        case .english:    return "EN"
        case .portuguese: return "PT"
        }
    }

    /// What goes into `AppleLanguages`; `nil` removes the key.
    var appleLanguages: [String]? {
        switch self {
        case .system:     return nil
        case .english:    return ["en"]
        case .portuguese: return ["pt-PT"]
        }
    }

    static func current(from raw: String) -> AppLanguage {
        AppLanguage(rawValue: raw) ?? .system
    }

    /// Applies the choice to `AppleLanguages`. Takes effect at next launch.
    static func apply(_ language: AppLanguage, to defaults: UserDefaults = .standard) {
        if let codes = language.appleLanguages {
            defaults.set(codes, forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: "AppleLanguages")
        }
    }
}

// MARK: - Screen

struct SettingsLanguageView: View {

    @AppStorage(AppConfig.Keys.appLanguage) private var languageRaw = AppLanguage.system.rawValue
    @AppStorage(AppConfig.Keys.typingSuggestions) private var typingSuggestions = true

    /// Set once the user changes the language in this session.
    @State private var didChange = false

    private var selection: AppLanguage { .current(from: languageRaw) }

    var body: some View {
        CardPage(String(localized: "Language")) { revealed in
            VStack(alignment: .leading, spacing: 10) {
                ForEach(AppLanguage.allCases) { option in
                    choice(option)
                }
                CardFootnote(Text("The new language appears the next time you open hoppin. iOS keeps the language an app started with."))
            }
            .rise(1, revealed)

            if didChange {
                GlassCard {
                    CardInfoRow(CardRowLabel("Language saved. Close hoppin and open it again to see it.",
                                             symbol: "arrow.clockwise"))
                }
                .transition(.opacity)
            }

            VStack(alignment: .leading, spacing: 6) {
                Button { openAppSettings() } label: {
                    Label("Open hoppin in iOS Settings", systemImage: "gear")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .glassCapsule()
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens the iOS Settings page for hoppin"))
                CardFootnote(Text("iOS also has a Preferred Language for each app, on hoppin's own Settings page."))
            }
            .padding(.top, 6)
            .rise(2, revealed)
        }
    }

    /// One language in its own card, with a violet ring round the chosen one.
    private func choice(_ option: AppLanguage) -> some View {
        let isSelected = option == selection
        return Button { choose(option) } label: {
            HStack(spacing: 12) {
                Text(verbatim: option.badge)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 38, height: 38)
                    .background(Palette.ink.opacity(0.07), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.body)
                        .foregroundStyle(Palette.ink)
                    if let subtitle = option.subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                }
                Spacer(minLength: 12)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Palette.accent)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 66)
            .cardSurface(cornerRadius: 22, interactive: true)
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .opacity(isSelected ? 1 : 0)
            }
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: isSelected)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func choose(_ option: AppLanguage) {
        guard option != selection else { return }
        languageRaw = option.rawValue
        AppLanguage.apply(option)
        withAnimation(.snappy) { didChange = true }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

#Preview {
    NavigationStack { SettingsLanguageView() }
        .preferredColorScheme(.dark)
}
