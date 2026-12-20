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
            Form {
                Section {
                    DevicePairingView(.wifiAware(.connecting(to: .pocService, from: .selected([])))) {
                        Label("Let them find me", systemImage: "antenna.radiowaves.left.and.right")
                    } fallback: {
                        Text("This iPhone can't use Wi-Fi Aware.")
                    }

                    DevicePicker(.wifiAware(.connecting(to: .selected([]), from: .pocService))) { endpoint in
                        kad.nearbyPaired(device: endpoint.device.id, phone: contact.phone)
                    } label: {
                        Label("Find their iPhone", systemImage: "magnifyingglass")
                    } fallback: {
                        Text("This iPhone can't use Wi-Fi Aware.")
                    }
                } header: {
                    Text("Pair with \(contact.displayName)")
                } footer: {
                    Text("Do this together, phones side by side: one of you taps “Let them find me”, the other “Find their iPhone”.")
                }

                if isPaired {
                    Section {
                        Label("Paired", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } footer: {
                        Text("When you're close, messages go straight between your iPhones, even with no internet.")
                    }
                }
            }
            .navigationTitle("Nearby sending")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
