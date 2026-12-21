//
//  SettingsAwareDevView.swift
//  HopChat-1
//
//  Created by Rodrigo Loução on 17/12/2026.
//

#if DEBUG

import SwiftUI
import WiFiAware
import DeviceDiscoveryUI

@available(iOS 26, *)
struct SettingsAwareDevView: View {
  
    @State private var pairedDevices: [WAPairedDevice] = []
    
    var body: some View {
        Form {
            Section {
                DevicePairingView(.wifiAware(.connecting(to: .pocService, from: .selected([])))){
                    Label("Be found", systemImage: "antenna.radiowaves.left.and.right")
                }fallback: {
                    Text("Wi-Fi Aware (NAN) isn't supported on this iPhone")
                }
                
                
                DevicePicker(.wifiAware(.connecting(to: .selected([]), from: .pocService)))
                { endpoint in
                    print("Paired with \(endpoint)")   // runs after you pick a phone
                }
                label: {
                    Label("Find a phone", systemImage:"magnifyingglass")
                }
                fallback: {
                    Text("Wi-Fi Aware isn't support on this iPhone")
                }
            } header: {
                Text("Pair")
            } footer: {
                Text("On one phone tap be found and, on the other, tap Find a phone.")
            }
            
            Section("Paired iPhones"){
                if pairedDevices.isEmpty {
                    Text("None yet").foregroundStyle(.secondary)
                }
                ForEach(pairedDevices) {
                    device in Text(device.pairingInfo?.pairingName ?? device.name ?? "Unknown")
                }
            }

            AwareTestSection()
        }
        .navigationTitle("Wi-Fi Aware (dev)")
        .task {
            do {
                for try await devices in WAPairedDevice.allDevices{
                    pairedDevices = Array(devices.values)
                }
            }catch{
                print("Couldn't list paired devices: \(error)")
            }
        }
    }
}


@available(iOS 26, *)
struct AwareTestSection: View {
    @State private var link = AwareLink()
    @State private var draft = ""

    var body: some View {
        Section {
            switch link.status {
            case .idle:
                Toggle(isOn: $link.realtime) {
                    Text("Realtime")
                    Text("Faster replies, more battery")
                }
                Button("Listen (phone A)") { link.listen() }
                Button("Connect (phone B)") { link.connect() }
            case .waiting, .reconnecting:
                HStack {
                    ProgressView()
                    Text(link.status == .waiting ? "Waiting…" : "Reconnecting…")
                }
                Button("Stop", role: .cancel) { link.stop() }
            case .connected(let name):
                Label("Connected to \(name)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                HStack {
                    TextField("Message", text: $draft)
                        .onSubmit { link.send(draft); draft = "" }
                    Button("Send") { link.send(draft); draft = "" }
                        .disabled(draft.isEmpty)
                }
                HStack {
                    Text("Speed test")
                    Spacer()
                    Button("1 MB") { link.sendBlob(megabytes: 1) }
                    Button("5 MB") { link.sendBlob(megabytes: 5) }
                }
                .buttonStyle(.borderless)
                Button("Disconnect", role: .destructive) { link.stop() }
            case .failed(let reason):
                Label(reason, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                Button("Reset") { link.stop() }
            }
            ForEach(Array(link.log.enumerated().reversed()), id: \.offset) { _, line in
                Text(line).font(.footnote.monospaced())
            }
        } header: {
            Text("Test link")
        } footer: {
            Text("Only Wi-Fi Aware: nothing here goes through the server, Wi-Fi or Bluetooth. Newest log line first.")
        }
    }
}

#endif

