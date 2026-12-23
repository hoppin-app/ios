//
//  SettingsServerDataView.swift
//  HopChat-1
//
//  Everything the relay holds about this account, named plainly, next to the
//  things it deliberately does not hold (contract §0, §5). Every value here is
//  read from the device — the screen describes the record, it does not ask the
//  server to describe itself, because a server's own account of what it stores
//  is worth nothing.
//

import SwiftUI

struct SettingsServerDataView: View {

    @StateObject private var kad = KademliaService.shared

    /// The keys and dates, folded away: few people need them.
    @State private var showsCertificate = false

    private var certificate: IdentityCertificate? { CryptoManager.shared.certificate }

    var body: some View {
        CardPage(String(localized: "Your Data")) { revealed in
            notHeldSection.rise(1, revealed)
            workedOutSection.rise(2, revealed)
            heldSection.rise(3, revealed)
            removalSection.rise(4, revealed)
        }
    }

    // MARK: - Not held

    private var notHeldSection: some View {
        CardSection(title: "What it never sees") {
            CardInfoRow(CardRowLabel("Messages and photos",
                                     subtitle: Text("Sealed with keys the relay does not have."),
                                     symbol: "lock.fill", symbolTint: Palette.accent))
            CardDivider()
            CardInfoRow(CardRowLabel("Your contact list",
                                     subtitle: Text("Never uploaded, so it cannot tell who you know."),
                                     symbol: "person.2.slash.fill", symbolTint: Palette.accent))
            CardDivider()
            CardInfoRow(CardRowLabel("Your private keys",
                                     subtitle: Text("Made on this device. They never leave the Keychain."),
                                     symbol: "key.slash.fill", symbolTint: Palette.accent))
            CardDivider()
            CardInfoRow(CardRowLabel("Your chat history",
                                     subtitle: Text("Conversations live on this device only."),
                                     symbol: "externaldrive.badge.xmark", symbolTint: Palette.accent))
        }
    }

    // MARK: - Unavoidable

    private var workedOutSection: some View {
        CardSection(title: "What it can work out",
                    footnote: Text("Messages sent on the same Wi-Fi, over Bluetooth, or directly across the internet never reach the relay, so none of this is recorded for them.")) {
            CardInfoRow(CardRowLabel("Your IP address",
                                     subtitle: Text("And the time each message passes through."),
                                     symbol: "eye.fill", symbolTint: Palette.warn))
            CardDivider()
            CardInfoRow(CardRowLabel("Who you are writing to",
                                     subtitle: Text("When a message goes through the relay rather than straight to the other phone."),
                                     symbol: "arrow.left.arrow.right", symbolTint: Palette.warn))
            CardDivider()
            CardInfoRow(CardRowLabel("Message, or receipt",
                                     subtitle: Text("Which of the two you send, since only messages show a notification."),
                                     symbol: "bell.fill", symbolTint: Palette.warn))
        }
    }

    // MARK: - Held

    private var heldSection: some View {
        CardSection(title: "What the relay holds",
                    footnote: Text("Both keys are public halves. They are how other people encrypt to you, and they reveal nothing about your messages. Undelivered messages sit on the relay as sealed envelopes and are erased the moment your phone collects them. The notification token lets the relay ask Apple to wake your phone; turning off message notifications removes it.")) {
            row("Phone number", kad.myPhone.isEmpty ? String(localized: "Not verified") : kad.myPhone)
            CardDivider(inset: 16)
            row("Relay", AppConfig.serverHost)
            CardDivider(inset: 16)
            row("Notification token",
                PushRegistration.shared.isRegisteredWithRelay
                    ? String(localized: "Registered")
                    : String(localized: "Not registered"))

            if let certificate {
                CardDivider(inset: 16)
                Button {
                    withAnimation(.snappy) { showsCertificate.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        CardRowLabel("Keys and certificate")
                        Spacer(minLength: 8)
                        CardChevron()
                            .rotationEffect(.degrees(showsCertificate ? 90 : 0))
                    }
                    .cardRow()
                }
                .buttonStyle(CardRowButtonStyle())
                .accessibilityValue(Text(showsCertificate ? "Expanded" : "Collapsed"))

                if showsCertificate {
                    Group {
                        CardDivider(inset: 16)
                        row("Certificate issued", stamp(certificate.issuedAt))
                        CardDivider(inset: 16)
                        row("Certificate expires", stamp(certificate.expiresAt))
                        CardDivider(inset: 16)
                        row("Serial", certificate.serial)
                        CardDivider(inset: 16)
                        row("Signing key", short(certificate.signingKey))
                        CardDivider(inset: 16)
                        row("Agreement key", short(certificate.agreementKey))
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    // MARK: - Removal

    private var removalSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            NavigationLink {
                DeleteAccountView()
            } label: {
                Label("Delete account", systemImage: "trash")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .glassCapsule()
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            CardFootnote(Text("Deleting removes your certificate and any undelivered envelopes from the relay. Messages already delivered to other people stay on their phones."))
        }
        .padding(.top, 6)
    }

    // MARK: - Pieces

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        CardInfoRow(CardRowLabel(title), value: value)
    }

    /// Keys are long and nobody reads them in full; the ends are enough to
    /// compare against another device.
    private func short(_ key: String) -> String {
        key.count > 16 ? "\(key.prefix(8))…\(key.suffix(6))" : key
    }

    private func stamp(_ epochSeconds: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(epochSeconds))
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

#Preview {
    NavigationStack { SettingsServerDataView() }
}
