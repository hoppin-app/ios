//
//  SettingsNotificationsView.swift
//  HopChat-1
//
//  Notification preferences (contract §6) plus the system permission state,
//  which the in-app switches cannot override.
//

import SwiftUI
import UserNotifications
import UIKit
import os

struct SettingsNotificationsView: View {

    @AppStorage(AppConfig.Keys.notificationsEnabled) private var notificationsEnabled = true
    @AppStorage(AppConfig.Keys.notificationsPreview) private var showPreview = true
    @AppStorage(AppConfig.Keys.notificationsSound)   private var playSound = true

    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var pushRegistration = PushRegistration.shared
    @State private var systemStatus: UNAuthorizationStatus = .notDetermined
    @State private var isRequesting = false

    var body: some View {
        CardPage(String(localized: "Notifications")) { revealed in
            permissionSection.rise(1, revealed)
            preview.rise(1, revealed)
            switches.rise(2, revealed)
        }
        .animation(.snappy, value: systemStatus)
        .task { await refreshStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshStatus() } }
        }
    }

    // MARK: - Preview

    /// A notification as it will arrive, following the switches below.
    private var preview: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                // The app's icon, light or dark like the one iOS puts there.
                Image("HopNotificationIcon")
                    .resizable()
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: showPreview ? "Alex" : "hoppin")
                        .font(.subheadline.weight(.semibold))
                    Text(showPreview ? "Incredible how no one can read this message but us" : "New message")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Palette.ink)
                .contentTransition(.opacity)
                Spacer(minLength: 0)
                Image(systemName: playSound ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(12)
            .cardSurface(cornerRadius: 20)
            .opacity(isArriving ? 1 : 0.35)

            Text(isArriving ? "How it will look" : "Nothing will show")
                .font(.caption)
                .foregroundStyle(Palette.muted)
        }
        .padding(.vertical, 14)
        .animation(.snappy, value: showPreview)
        .animation(.snappy, value: playSound)
        .animation(.snappy, value: isArriving)
        .accessibilityHidden(true)
    }

    private var isArriving: Bool { notificationsEnabled && systemStatus != .denied }

    // MARK: - Switches

    private var switches: some View {
        CardSection(footnote: Text("With previews off, notifications say only that a new message arrived.")) {
            Toggle(isOn: $notificationsEnabled) {
                CardRowLabel("Message notifications", symbol: "bell")
            }
            .cardRow()
            .accessibilityHint(Text("Shows a notification when a message arrives while hoppin is closed"))
            .onChange(of: notificationsEnabled) { _, _ in
                // Turning this off must also stop the relay waking the
                // phone, not just suppress the banner once it is here.
                Task { await PushRegistration.shared.refresh() }
            }
            CardDivider()
            Toggle(isOn: $showPreview) {
                CardRowLabel("Show preview", symbol: "text.bubble")
            }
            .cardRow()
            .disabled(!notificationsEnabled)
            .accessibilityHint(Text("Includes the sender's name and message text in the notification"))
            CardDivider()
            Toggle(isOn: $playSound) {
                CardRowLabel("Play sound", symbol: "speaker.wave.2")
            }
            .cardRow()
            .disabled(!notificationsEnabled)
        }
    }

    // MARK: - System permission

    /// Only there when it has something to say: with notifications allowed,
    /// the switches tell the whole story.
    @ViewBuilder
    private var permissionSection: some View {
        switch systemStatus {
        case .authorized:
            if notificationsEnabled && pushRegistration.registrationFailed {
                notice(Text("Push registration failed. Check your connection and app signing, then try again."))
            }
        case .denied:
            notice(Text(statusText), detail: Text("iOS is blocking hoppin notifications, so the switches below have no effect until you allow them in Settings.")) {
                Button("Open iOS Settings") { openSystemSettings() }
                    .accessibilityHint(Text("Opens the Settings app where you can turn hoppin notifications back on"))
            }
        case .notDetermined:
            GlassCard {
                HStack(spacing: 8) {
                    CardRowLabel("System permission", subtitle: Text(statusText), symbol: "bell.badge")
                    Spacer(minLength: 8)
                    Button("Allow notifications") { Task { await request() } }
                        .buttonStyle(CardChipButtonStyle())
                        .disabled(isRequesting)
                }
                .cardRow()
            }
        default:
            GlassCard {
                CardInfoRow(CardRowLabel("System permission", symbol: "bell.badge"), value: statusText)
            }
        }
    }

    private func notice<Action: View>(_ title: Text, detail: Text? = nil,
                                      @ViewBuilder action: () -> Action = { EmptyView() }) -> some View {
        GlassCard(wash: Palette.warnSoft) {
            VStack(alignment: .leading, spacing: 4) {
                CardRowLabel(title, subtitle: detail,
                             symbol: "bell.slash.fill", symbolTint: Palette.warn)
                action()
                    .buttonStyle(CardChipButtonStyle())
                    .padding(.leading, 46)
            }
            .cardRow()
        }
    }

    private var statusText: String {
        switch systemStatus {
        case .authorized:    return String(localized: "Allowed")
        case .provisional:   return String(localized: "Quiet delivery")
        case .ephemeral:     return String(localized: "Temporary")
        case .denied:        return String(localized: "Blocked in iOS Settings")
        case .notDetermined: return String(localized: "Not asked yet")
        @unknown default:    return String(localized: "Unknown")
        }
    }

    private func refreshStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        systemStatus = settings.authorizationStatus
    }

    private func request() async {
        isRequesting = true
        _ = await NotificationService.shared.requestPermission()
        isRequesting = false
        await refreshStatus()
        await PushRegistration.shared.refresh()
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url) { opened in
            if !opened { Log.ui.error("Could not open iOS Settings") }
        }
    }
}

#Preview {
    NavigationStack { SettingsNotificationsView() }
}
