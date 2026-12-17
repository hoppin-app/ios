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


#endif

