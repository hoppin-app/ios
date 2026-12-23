//
//  NearbyPairingSheet.swift
//  HopChat-1
//
//  Pairs this iPhone with a contact's over Wi-Fi Aware (iOS 26+). Both
//  people open it together: one lets the other find them, the other picks
//  their iPhone. After that, messages between them go straight phone to
//  phone whenever they're close, with or without internet.
//
//  Pairing only lets the two iPhones talk. Who is on the other end is still
//  proven by their signed hello, like everywhere else in hoppin.
//

import SwiftUI
import WiFiAware
import DeviceDiscoveryUI

@available(iOS 26, *)
struct NearbyPairingSheet: View {
    let contact: Contact

    @StateObject private var kad = KademliaService.shared
    @Environment(\.dismiss) private var dismiss

    private var isPaired: Bool { kad.nearbyPairedPhones.contains(contact.phone) }

    var body: some View {
        NavigationStack {
            CardPage(String(localized: "Pair with"), name: contact.displayName) { revealed in
                phones.rise(1, revealed)
                tiles.rise(2, revealed)
                CardFootnote(Text("Do this together, phones side by side: one of you taps “Let them find me”, the other “Find their iPhone”."))
                    .rise(3, revealed)
                if isPaired {
                    GlassCard {
                        CardInfoRow(CardRowLabel("Paired",
                                                 subtitle: Text("When you're close, messages go straight between your iPhones, even with no internet."),
                                                 symbol: "checkmark.circle.fill", symbolTint: .green))
                    }
                    .padding(.top, 6)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: isPaired)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// The two iPhones, with the line between them solid once they are paired.
    private var phones: some View {
        HStack(spacing: 14) {
            Image(systemName: "iphone")
            DashedLine()
                .stroke(isPaired ? Color.green : Palette.accent,
                        style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: isPaired ? [] : [2, 9]))
                .frame(width: 84, height: 3)
            Image(systemName: "iphone")
        }
        .font(.system(size: 52, weight: .light))
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .accessibilityHidden(true)
    }

    // MARK: Tiles

    private var tiles: some View {
        HStack(spacing: 12) {
            DevicePairingView(.wifiAware(.connecting(to: .pocService, from: .selected([])))) {
                tile("Let them find me", symbol: "antenna.radiowaves.left.and.right")
            } fallback: {
                unsupported
            }

            DevicePicker(.wifiAware(.connecting(to: .selected([]), from: .pocService))) { endpoint in
                kad.nearbyPaired(device: endpoint.device.id, phone: contact.phone)
            } label: {
                tile("Find their iPhone", symbol: "magnifyingglass")
            } fallback: {
                unsupported
            }
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
        .glassGroup(spacing: 4)
    }

    private func tile(_ title: LocalizedStringKey, symbol: String) -> some View {
        VStack(alignment: .leading) {
            Image(systemName: symbol).font(.title2)
            Spacer(minLength: 12)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Palette.ink)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity, alignment: .leading)
        .glassPill(cornerRadius: 24, interactive: true)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var unsupported: some View {
        Text("This iPhone can't use Wi-Fi Aware.")
            .font(.subheadline)
            .foregroundStyle(Palette.muted)
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity, alignment: .leading)
            .glassPill(cornerRadius: 24)
    }
}
