//
//  SettingsMeshView.swift
//  HopChat-1
//


import SwiftUI
import CoreBluetooth

struct SettingsMeshView: View {

    @StateObject private var mesh = MeshNode.shared
    @StateObject private var kad = KademliaService.shared
    @AppStorage(AppConfig.Keys.meshEnabled) private var meshEnabled = true

    var body: some View {
        CardPage(String(localized: "Bluetooth mesh")) { revealed in
            CardSection(footnote: Text("""
                                       With no Wi-Fi and no mobile data, hoppin can pass a \
                                       message to nearby phones over Bluetooth until it \
                                       reaches the person you sent it to. It is switched on \
                                       only while you are offline.
                                       """)) {
                Toggle(isOn: Binding(get: { meshEnabled },
                                     set: { kad.setMeshEnabled($0) })) {
                    CardRowLabel("Send over Bluetooth", symbol: RouteSymbol.mesh)
                }
                .cardRow()
            }
            .rise(1, revealed)

            if meshEnabled {
                if needsBluetooth { bluetoothNotice.rise(2, revealed) }
                facts.rise(2, revealed)
                journey.rise(3, revealed)
                expectations.rise(4, revealed)
            }
        }
        .animation(.snappy, value: meshEnabled)
    }

    // MARK: - Right now

    private var needsBluetooth: Bool {
        mesh.bluetoothState == .unauthorized || mesh.bluetoothState == .poweredOff
    }

    private var bluetoothNotice: some View {
        GlassCard(wash: Palette.warnSoft) {
            HStack(spacing: 8) {
                CardRowLabel(Text(statusText), symbol: "exclamationmark.triangle.fill",
                             symbolTint: Palette.warn)
                Spacer(minLength: 8)
                Button("Open Settings") { openSystemSettings() }
                    .buttonStyle(CardChipButtonStyle())
            }
            .cardRow()
        }
    }

    private var facts: some View {
        CardFacts {
            CardFact(symbol: "dot.radiowaves.left.and.right", title: "Right now", value: statusText)
            CardFact(symbol: "iphone", title: "Phones nearby",
                     value: mesh.isRunning ? "\(mesh.linkCount)" : "–")
        }
    }

    // MARK: - How it works

    /// You, two phones that only see a sealed message, and the other person.
    private var journey: some View {
        CardSection(title: "How a message travels") {
            VStack(spacing: 12) {
                HStack(spacing: 6) {
                    stop("person.fill", filled: true)
                    hop
                    stop("lock.fill", filled: false)
                    hop
                    stop("lock.fill", filled: false)
                    hop
                    stop("person.fill", filled: true)
                }
                .accessibilityHidden(true)
                Text("Messages stay sealed the whole way. A phone that carries one cannot read it, or tell who sent it or who it is for.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
    }

    private func stop(_ symbol: String, filled: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(filled ? Color.white : Palette.ink)
            .frame(width: 40, height: 40)
            .background(filled ? Palette.violet : Palette.ink.opacity(0.07), in: Circle())
    }

    private var hop: some View {
        DashedLine()
            .stroke(Palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 6]))
            .frame(height: 2)
    }

    private var expectations: some View {
        CardSection(title: "What to expect") {
            CardInfoRow(CardRowLabel("Photos wait for internet",
                                     subtitle: Text("They are too large to hop."),
                                     symbol: "photo"))
            CardDivider()
            CardInfoRow(CardRowLabel("It can take a while",
                                     subtitle: Text("And may not arrive at all if nobody comes close enough."),
                                     symbol: "clock"))
            CardDivider()
            CardInfoRow(CardRowLabel("Back online",
                                     subtitle: Text("Anything unconfirmed is sent the normal way."),
                                     symbol: "wifi"))
        }
    }

    private var statusText: String {
        guard meshEnabled else { return String(localized: "Off") }
        switch mesh.bluetoothState {
        case .poweredOff:   return String(localized: "Bluetooth is off")
        case .unauthorized: return String(localized: "Bluetooth not allowed")
        case .unsupported:  return String(localized: "Not supported on this device")
        default: break
        }
        if mesh.isRunning {
            return mesh.linkCount > 0
                ? String(localized: "Connected")
                : String(localized: "Looking for phones nearby")
        }
        return String(localized: "Idle while you have internet")
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

/// A straight line across, for a dashed stroke.
struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

#Preview {
    NavigationStack { SettingsMeshView() }
}
