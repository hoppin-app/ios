//
//  SettingsPrivacyView.swift
//  HopChat-1
//
//  Read receipts, typing indicators, app lock, blocked contacts, and an
//  honest description of what the relay server can see (contract §0, §5).
//

import SwiftUI
import os

struct SettingsPrivacyView: View {

    @StateObject private var lock = AppLock.shared
    @StateObject private var store = ConversationStore.shared
    @StateObject private var kad = KademliaService.shared

    @AppStorage(AppConfig.Keys.directInternet)     private var directInternet = true
    @AppStorage(AppConfig.Keys.sendReadReceipts)     private var readReceipts = true
    @AppStorage(AppConfig.Keys.sendTypingIndicators) private var typingIndicators = true

    @State private var appLockOn = false
    @State private var lockError: String?

    private let timeoutOptions: [(seconds: Int, label: String)] = [
        (0, String(localized: "Immediately")),
        (60, String(localized: "After 1 minute")),
        (300, String(localized: "After 5 minutes")),
        (900, String(localized: "After 15 minutes")),
    ]

    var body: some View {
        CardPage(String(localized: "Privacy & Security")) { revealed in
            if kad.localNetworkDenied {
                localNetworkSection.rise(1, revealed)
            }
            relaySection.rise(1, revealed)
            messagingSection.rise(2, revealed)
            appLockSection.rise(3, revealed)
            blockedSection.rise(4, revealed)
        }
        .onAppear { appLockOn = lock.isEnabled }
        .onChange(of: appLockOn) { _, wanted in
            guard wanted != lock.isEnabled else { return }
            Task { await applyAppLock(wanted) }
        }
    }

    // MARK: - Local network

    private var localNetworkSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            GlassCard(wash: Palette.warnSoft) {
                VStack(alignment: .leading, spacing: 4) {
                    CardRowLabel("Local Network",
                                 subtitle: Text("Nearby delivery is off. hoppin can't reach people on the same Wi-Fi until you allow Local Network access."),
                                 symbol: "wifi.exclamationmark",
                                 symbolTint: Palette.warn)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(CardChipButtonStyle())
                    .padding(.leading, 46)
                }
                .cardRow()
            }
            CardFootnote(Text("Settings ▸ hoppin ▸ Local Network. Messages still arrive through the relay meanwhile."))
        }
    }

    // MARK: - What the server sees

    private var relaySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardFacts {
                CardFact(symbol: "lock.fill", title: "The relay can't see",
                         value: String(localized: "What you say"), tint: Palette.accent)
                CardFact(symbol: "eye.fill", title: "The relay can see",
                         value: String(localized: "Who and when"), tint: Palette.warn)
            }
            VStack(alignment: .leading, spacing: 6) {
                GlassCard {
                    NavigationLink {
                        SettingsServerDataView()
                    } label: {
                        HStack(spacing: 8) {
                            CardRowLabel("Your data on the relay", symbol: "server.rack")
                            Spacer(minLength: 8)
                            CardChevron()
                        }
                        .cardRow()
                    }
                    .buttonStyle(CardRowButtonStyle())
                }
                CardFootnote(Text("hoppin uses one relay server so messages reach you when your phone is offline."))
            }
        }
    }

    // MARK: - Messaging

    /// Direct delivery across the internet trades a little privacy for a lot
    /// of independence from the relay, so the trade is spelled out rather than
    /// buried.
    private var messagingSection: some View {
        CardSection(title: "Messaging",
                    footnote: Text("Direct delivery skips the relay, but the people you message learn your phone's network address, roughly your city and internet provider. With it off, everything goes through the relay, which sees the address instead.")) {
            Toggle(isOn: $readReceipts) {
                CardRowLabel("Send read receipts", symbol: "checkmark.message")
            }
            .cardRow()
            .accessibilityHint(Text("Lets people see when you have read their message. You will not see theirs if this is off."))
            CardDivider()
            Toggle(isOn: $typingIndicators) {
                CardRowLabel("Send typing indicators", symbol: "ellipsis.bubble")
            }
            .cardRow()
            .accessibilityHint(Text("Shows people when you are typing. Only sent over your local network, never through the relay."))
            CardDivider()
            Toggle(isOn: Binding(get: { directInternet },
                                 set: { kad.setDirectInternetEnabled($0) })) {
                CardRowLabel("Deliver directly when possible", symbol: "arrow.left.arrow.right")
            }
            .cardRow()
            .accessibilityHint(Text("Sends messages straight to the other phone when it can be reached, instead of through the relay."))
        }
    }

    // MARK: - App lock

    private var appLockSection: some View {
        CardSection(title: "App lock",
                    footnote: Text("App lock covers the screen when hoppin is not in front. It does not add extra encryption to your messages. They are already encrypted on disk by iOS.")) {
            Toggle(isOn: $appLockOn) {
                CardRowLabel("Require \(lock.authenticationName)", symbol: "lock")
            }
            .cardRow()
            .disabled(lock.isAuthenticating)
            .accessibilityHint(Text("Locks hoppin when you leave the app"))

            if lock.isEnabled {
                CardDivider()
                HStack(spacing: 8) {
                    CardRowLabel("Lock", symbol: "timer")
                    Spacer(minLength: 8)
                    Picker(selection: timeoutBinding) {
                        ForEach(timeoutOptions, id: \.seconds) { option in
                            Text(option.label).tag(option.seconds)
                        }
                    } label: {
                        Text("Lock")
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .tint(Palette.muted)
                    .accessibilityHint(Text("How long hoppin can stay in the background before it locks"))
                }
                .cardRow()
            }

            if let message = lockError ?? lock.lastFailureMessage, !lock.isEnabled {
                CardDivider(inset: 16)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
            }
        }
        .animation(.snappy, value: lock.isEnabled)
    }

    private var timeoutBinding: Binding<Int> {
        Binding(get: { lock.timeout }, set: { lock.timeout = $0 })
    }

    private func applyAppLock(_ wanted: Bool) async {
        lockError = nil
        if wanted {
            let ok = await lock.setEnabled(true)
            if !ok {
                appLockOn = false
                lockError = lock.lastFailureMessage ?? String(localized: "Could not turn on app lock.")
            }
        } else {
            lock.isEnabled = false
        }
        appLockOn = lock.isEnabled
    }

    // MARK: - Blocked

    private var blockedSection: some View {
        GlassCard {
            NavigationLink {
                SettingsBlockedContactsView()
            } label: {
                HStack(spacing: 8) {
                    CardRowLabel("Blocked contacts", symbol: "hand.raised")
                    Spacer(minLength: 8)
                    Text(verbatim: "\(blockedCount)")
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                    CardChevron()
                }
                .cardRow()
            }
            .buttonStyle(CardRowButtonStyle())
            .accessibilityLabel(Text("Blocked contacts, \(blockedCount)"))
        }
        .padding(.top, 6)
    }

    private var blockedCount: Int {
        store.contacts.filter(\.isBlocked).count
    }
}

// MARK: - Blocked contacts

/// Opened from People and from Privacy & Security.
struct SettingsBlockedContactsView: View {

    @StateObject private var kad = KademliaService.shared
    @StateObject private var store = ConversationStore.shared
    @State private var selectedContact: Contact?

    private var blocked: [Contact] {
        store.contacts.filter(\.isBlocked).sorted { $0.displayName < $1.displayName }
    }

    var body: some View {
        let blocked = blocked
        CardPage(String(localized: "Blocked contacts")) { revealed in
            if blocked.isEmpty {
                emptyState.rise(1, revealed)
            } else {
                CardSection(footnote: Text("Blocked people cannot send you messages, and are not told that they are blocked.")) {
                    ForEach(Array(blocked.enumerated()), id: \.element.id) { index, contact in
                        if index > 0 { CardDivider(inset: 70) }
                        row(contact)
                    }
                }
                .rise(1, revealed)
            }
        }
        .animation(.snappy, value: blocked.map(\.id))
        .sheet(item: $selectedContact) { ContactDetailSheet(contact: $0) }
    }

    private func row(_ contact: Contact) -> some View {
        HStack(spacing: 8) {
            Button { selectedContact = contact } label: {
                HStack(spacing: 12) {
                    AvatarView(name: contact.displayName,
                               imageURL: contact.avatarFilename.map { store.avatarURL($0) },
                               size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(contact.displayName)
                            .font(.body)
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        if contact.displayName != contact.phone {
                            Text(contact.phone)
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Opens contact details"))

            Button("Unblock") {
                kad.unblock(phone: contact.phone)
                Log.ui.info("Unblocked a contact")
            }
            .buttonStyle(CardChipButtonStyle())
            .accessibilityLabel(Text("Unblock \(contact.displayName)"))
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 62)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "hand.raised.slash")
                .font(.system(size: 28))
                .foregroundStyle(Palette.muted)
                .frame(width: 84, height: 84)
                .glassCircle(interactive: false)
                .accessibilityHidden(true)
            Text("You haven't blocked anyone.")
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

#Preview {
    NavigationStack { SettingsPrivacyView() }
}
