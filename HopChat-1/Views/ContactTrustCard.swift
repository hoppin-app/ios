//
//  ContactTrustCard.swift
//  HopChat-1
//
//  The contact card's safety number and everything you do with it, in one
//  card, the way the website's Keys card works. No second screen:
//
//   • The number: 60 digits in 12 groups, four columns. The first time it
//     loads the digits churn and lock in; after that a new value rolls up
//     over the old one, as on the website.
//   • My code: the grid turns into your QR code for them to scan.
//   • Scan: the grid turns into a small viewfinder with a sweeping line.
//   • Key changed: their half of the number is marked, sending is paused,
//     and the card offers Verify or Accept anyway.
//
//  Verifying a changed key by scan re-pins the new key and marks it
//  verified in one go, so the changed half rolls over to the new digits.
//

import SwiftUI
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import os

struct ContactTrustCard: View {

    let contact: Contact

    @StateObject private var kad   = KademliaService.shared
    @StateObject private var trust = TrustStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Mode: Equatable { case number, myCode, scanning }
    private enum Note: Equatable { case matched, mismatch, unreadable, accepted }

    @State private var mode: Mode = .number
    @State private var note: Note?
    /// The number with the key hoppin trusts.
    @State private var pinnedGroups: [String]?
    /// The number with the new key, while a key change waits.
    @State private var pendingGroups: [String]?
    @State private var myQR: CGImage?
    @State private var camera = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var confirmManual = false
    @State private var confirmAccept = false
    @State private var confirmClear = false

    private var phone: String { contact.phone }
    private var state: ContactTrustState { contactTrustState(for: phone, trust: trust) }
    private var pinnedKey: String? { trust.pinnedSigningKey(for: phone) }
    private var pendingKey: String? { trust.pendingCertificate(for: phone)?.signingKey }
    /// What a scan is checked against: the new key while a change waits.
    private var keyUnderReview: String? { state == .keyChanged ? (pendingKey ?? pinnedKey) : pinnedKey }
    private var shownGroups: [String]? { state == .keyChanged ? (pendingGroups ?? pinnedGroups) : pinnedGroups }
    private var firstName: String {
        String(contact.displayName.split(separator: " ").first ?? Substring(contact.displayName))
    }

    /// While a key change waits: the groups that differ from the trusted number.
    private var changedGroups: Set<Int> {
        guard state == .keyChanged, let pinnedGroups, let pendingGroups else { return [] }
        return Set(pendingGroups.indices.filter { i in
            !pinnedGroups.indices.contains(i) || pinnedGroups[i] != pendingGroups[i]
        })
    }

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.85)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            stage
            noteView
            actions
        }
        .padding(16)
        .glassPill(cornerRadius: 24)
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Palette.warn.opacity(state == .keyChanged ? 0.5 : 0), lineWidth: 1)
        }
        .animation(motion, value: state)
        .sensoryFeedback(trigger: note) { _, new in
            switch new {
            case .matched: .success
            case .mismatch: .error
            default: nil
            }
        }
        .task(id: pinnedKey) {
            if let groups = await groups(for: pinnedKey) { pinnedGroups = groups }
        }
        .task(id: pendingKey) { pendingGroups = await groups(for: pendingKey) }
        .confirmationDialog("Mark \(contact.displayName) as verified?",
                            isPresented: $confirmManual, titleVisibility: .visible) {
            Button("Mark as Verified") {
                withAnimation(motion) { trust.setVerified(phone, true) }
                Log.ui.notice("verified manually")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Do this only if you read all 60 digits aloud together and every one matched.")
        }
        .confirmationDialog("Accept the new key for \(contact.displayName)?",
                            isPresented: $confirmAccept, titleVisibility: .visible) {
            Button("Accept New Key") { Task { await accept() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll be able to send messages again. If you haven't checked with them another way, you can't be sure who is on the other end.")
        }
        .confirmationDialog("Clear verification for \(contact.displayName)?",
                            isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Verification", role: .destructive) {
                withAnimation(motion) {
                    trust.setVerified(phone, false)
                    note = nil
                }
                Log.ui.notice("verification cleared")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This doesn't delete any messages.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: state.symbol)
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            Text("Safety number").font(.headline)
            Spacer()
            pill
        }
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch state {
        case .verified:   Palette.accent
        case .unverified: Palette.muted
        case .keyChanged: Palette.warn
        }
    }

    private struct StatusLook {
        let text: String
        var symbol: String?
        let foreground: Color
        let background: Color
    }

    private var statusLook: StatusLook {
        if mode == .scanning {
            return StatusLook(text: String(localized: "Scanning…"), symbol: "qrcode.viewfinder",
                              foreground: Palette.muted, background: Palette.surfaceSunken)
        }
        switch state {
        case .verified:
            return StatusLook(text: String(localized: "Verified"), symbol: "checkmark.seal.fill",
                              foreground: Palette.accent, background: Palette.accentSoft)
        case .unverified:
            return StatusLook(text: String(localized: "Not verified"),
                              foreground: Palette.muted, background: Palette.surfaceSunken)
        case .keyChanged:
            return StatusLook(text: String(localized: "Security code changed"), symbol: "exclamationmark.triangle.fill",
                              foreground: Palette.warn, background: Palette.warnSoft)
        }
    }

    /// The website's status pill: says the state in words, and "Scanning…"
    /// while the camera is up.
    private var pill: some View {
        let look = statusLook
        return HStack(spacing: 5) {
            if let symbol = look.symbol {
                Image(systemName: symbol).font(.caption2.weight(.bold))
            }
            Text(look.text)
                .contentTransition(.interpolate)
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(look.foreground)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(look.background, in: Capsule())
        .animation(motion, value: mode)
    }

    // MARK: Stage: the number, my code, or the viewfinder

    private var stageTransition: AnyTransition {
        reduceMotion ? .opacity
                     : .opacity.combined(with: .scale(scale: 0.96)).combined(with: .offset(y: 6))
    }

    private var stage: some View {
        ZStack {
            switch mode {
            case .number:   numberStage.transition(stageTransition)
            case .myCode:   myCodeStage.transition(stageTransition)
            case .scanning: scannerStage.transition(stageTransition)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var numberStage: some View {
        if pinnedKey == nil {
            VStack(alignment: .leading, spacing: 8) {
                Text("Waiting for their key. There's a safety number once hoppin has it: send them a message, or check again.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Check Again") {
                    Task { await kad.refreshCertificate(for: phone) }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .frame(minHeight: 44)
            }
        } else {
            SafetyNumberGrid(groups: shownGroups, warn: changedGroups)
        }
    }

    private var myCodeStage: some View {
        VStack(spacing: 10) {
            Group {
                if let myQR {
                    Image(decorative: myQR, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(width: 196, height: 196)
            .padding(12)
            // Always light behind the code, so scanners cope in dark mode.
            .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel(Text("Your verification code. Ask \(firstName) to scan it in hoppin."))

            Text("Let \(firstName) scan this in hoppin")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity)
        .task {
            guard myQR == nil else { return }
            let myKey = CryptoManager.shared.signingPublicKeyBase64
            let myPhone = kad.myPhone
            guard !myPhone.isEmpty, !myKey.isEmpty else { return }
            let payload = TrustStore.qrString(phone: myPhone, signingKey: myKey)
            myQR = await Task.detached(priority: .userInitiated) { Self.makeQR(payload) }.value
        }
    }

    private var scannerStage: some View {
        VStack(spacing: 10) {
            ZStack {
                if !QRScannerView.cameraAvailable {
                    cameraMessage(String(localized: "There's no camera here. Read the digits aloud together instead."))
                } else {
                    switch camera {
                    case .authorized:
                        CameraScannerRepresentable { handleScan($0) }
                            .accessibilityLabel(Text("Camera viewfinder. Point it at \(firstName)'s code."))
                        if !reduceMotion { ScanLine() }
                    case .notDetermined:
                        Color.black
                        ProgressView().tint(.white)
                            .task {
                                let granted = await AVCaptureDevice.requestAccess(for: .video)
                                camera = granted ? .authorized : .denied
                            }
                    default:
                        cameraMessage(String(localized: "Camera access is off for hoppin."), settings: true)
                    }
                }
            }
            .frame(height: 260)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            Text("Point it at the code on \(firstName)'s phone")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
        }
    }

    private func cameraMessage(_ text: String, settings: Bool = false) -> some View {
        ZStack {
            Palette.surfaceSunken
            VStack(spacing: 10) {
                Image(systemName: "camera.slash")
                    .font(.title2)
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                if settings, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("Open Settings") { UIApplication.shared.open(url) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .frame(minHeight: 44)
                }
            }
            .padding(20)
        }
    }

    // MARK: Notes under the number

    @ViewBuilder private var noteView: some View {
        Group {
            if state == .keyChanged && mode == .number {
                noteBox(fill: Palette.warnSoft) {
                    Label("Sending paused until you look", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.warn)
                    Text("\(firstName)'s half of the number changed. Usually that means a new phone. Sometimes it means someone standing in for them.")
                        .font(.subheadline)
                        .foregroundStyle(Palette.ink.opacity(0.75))
                    HStack(spacing: 8) {
                        Button { startScan() } label: {
                            Text("Verify")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 18).frame(minHeight: 40)
                        }
                        .buttonStyle(.ink)
                        Button { confirmAccept = true } label: {
                            Text("Accept anyway")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).frame(minHeight: 40)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.ink)
                    }
                    .padding(.top, 2)
                }
            } else if let note, mode == .number {
                switch note {
                case .matched:
                    noteBox(fill: Palette.accentSoft) {
                        Label("The codes match", systemImage: "checkmark.seal.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                        Text("It really is \(firstName). Now let them scan your code, so they can verify you too.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.ink.opacity(0.75))
                        Button("Show My Code") { show(.myCode) }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                            .frame(minHeight: 36)
                    }
                case .mismatch:
                    noteBox(fill: Color.red.opacity(0.08)) {
                        Label("The codes don't match", systemImage: "xmark.octagon.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.red)
                        Text("Don't send anything sensitive. Make sure you're both on each other's card and scan again. If it still doesn't match, reach \(firstName) another way first.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.ink.opacity(0.75))
                    }
                case .unreadable:
                    noteBox(fill: Palette.surfaceSunken) {
                        Label("That isn't a hoppin code", systemImage: "questionmark.circle")
                            .font(.subheadline.weight(.semibold))
                        Text("Ask \(firstName) to open your contact in hoppin and tap My Code.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                    }
                case .accepted:
                    noteBox(fill: Palette.surfaceSunken) {
                        Text("Messages flow again, but \(firstName) is no longer marked verified.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .transition(reduceMotion ? .opacity
                                 : .asymmetric(insertion: .opacity.combined(with: .offset(y: 6)),
                                               removal: .opacity.combined(with: .offset(y: -6))))
    }

    private func noteBox<Content: View>(fill: Color, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityElement(children: .contain)
    }

    // MARK: Actions

    @ViewBuilder private var actions: some View {
        switch mode {
        case .myCode, .scanning:
            pillButton(mode == .scanning ? String(localized: "Cancel") : String(localized: "Back to Number"),
                       symbol: nil, prominent: false) { show(.number) }
        case .number:
            if pinnedKey != nil && state != .keyChanged {
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        if state == .verified {
                            pillButton(String(localized: "My Code"), symbol: "qrcode", prominent: false) { show(.myCode) }
                            pillButton(String(localized: "Scan Again"), symbol: "qrcode.viewfinder", prominent: false) { startScan() }
                        } else {
                            pillButton(String(localized: "Scan Their Code"), symbol: "qrcode.viewfinder", prominent: true) { startScan() }
                            pillButton(String(localized: "My Code"), symbol: "qrcode", prominent: false) { show(.myCode) }
                        }
                    }
                    Button {
                        if state == .verified { confirmClear = true } else { confirmManual = true }
                    } label: {
                        Text(state == .verified ? "Clear verification" : "Compared out loud? Mark as verified")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(state == .verified ? Color.red.opacity(0.8) : Palette.muted)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.plain)
                    .disabled(shownGroups == nil)
                }
            }
        }
    }

    private func pillButton(_ title: String, symbol: String?, prominent: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .modifier(PillLook(prominent: prominent))
        }
        .buttonStyle(.plain)
    }

    // MARK: Doing things

    private func show(_ newMode: Mode) {
        withAnimation(motion) {
            mode = newMode
            note = nil
        }
    }

    private func startScan() {
        camera = AVCaptureDevice.authorizationStatus(for: .video)
        show(.scanning)
    }

    private func finish(with outcome: Note) {
        withAnimation(motion) {
            mode = .number
            note = outcome
        }
    }

    private func handleScan(_ value: String) {
        // The camera reports the same code many times a second.
        guard mode == .scanning else { return }
        guard let parsed = TrustStore.parseQR(value), let expected = keyUnderReview else {
            finish(with: .unreadable)
            return
        }
        guard parsed.phone == phone, parsed.signingKey == expected else {
            Log.ui.error("safety number scan mismatch")
            finish(with: .mismatch)
            return
        }
        let wasChanged = state == .keyChanged
        withAnimation(motion) { mode = .number }
        Task {
            // Scanning the new key is the proof: re-pin it, then mark it.
            if wasChanged { await adoptPendingKey() }
            withAnimation(motion) {
                trust.setVerified(phone, true)
                note = .matched
            }
            Log.ui.notice("safety number verified by scan")
        }
    }

    private func accept() async {
        await adoptPendingKey()
        withAnimation(motion) { note = .accepted }
        Log.ui.notice("key change accepted from UI")
    }

    /// Re-pins the waiting key. The trusted number becomes the new one at
    /// once, so the grid doesn't flick back to the old digits while the
    /// number is worked out again.
    private func adoptPendingKey() async {
        if let pendingGroups { pinnedGroups = pendingGroups }
        await kad.acceptKeyChange(phone: phone)
    }

    private func groups(for key: String?) async -> [String]? {
        guard let key else { return nil }
        let myPhone = kad.myPhone
        let myKey = CryptoManager.shared.signingPublicKeyBase64
        guard !myPhone.isEmpty, !myKey.isEmpty else { return nil }
        let theirPhone = phone
        // ~10 400 SHA-512 rounds — never on the main thread.
        let digits = await Task.detached(priority: .userInitiated) {
            TrustStore.safetyNumber(myPhone: myPhone, myKey: myKey, theirPhone: theirPhone, theirKey: key)
        }.value
        return TrustStore.formattedSafetyNumber(digits).split(separator: " ").map(String.init)
    }

    /// High-correction QR, scaled up before rasterizing so it stays crisp.
    nonisolated static func makeQR(_ string: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "H"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        return CIContext().createCGImage(scaled, from: scaled.extent)
    }
}

// MARK: - Pieces

private struct PillLook: ViewModifier {
    let prominent: Bool
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Palette.ink)
            // Glass like the contact sheet's tiles; the prominent pill gets
            // the same grey wash as its Message tile.
            .glassCapsule(tint: prominent ? .glassProminent : nil)
            .contentShape(Capsule())
    }
}

/// The website's scanner: one violet line sweeping up and down the viewfinder.
private struct ScanLine: View {
    @State private var down = false
    var body: some View {
        GeometryReader { geo in
            Rectangle()
                .fill(Palette.accent)
                .frame(height: 2)
                .shadow(color: Palette.accent, radius: 8)
                .offset(y: down ? geo.size.height - 2 : 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { down = true }
        }
    }
}

/// The safety number as the website lays it out: 12 groups of five in four
/// columns. `warn` marks groups that changed with their new key.
private struct SafetyNumberGrid: View {
    let groups: [String]?
    var warn: Set<Int> = []

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                  alignment: .leading, spacing: 8) {
            ForEach(0..<12, id: \.self) { i in
                DigitGroup(target: groups.flatMap { $0.indices.contains(i) ? $0[i] : nil },
                           index: i, warn: warn.contains(i))
            }
        }
        .padding(.horizontal, -6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(groups == nil ? Text("Working out the safety number") : Text("Safety number"))
        .accessibilityValue(Text(groups.map { $0.map(spacedDigits).joined(separator: ", ") } ?? ""))
    }
}

/// One group of five. The first time, the digits wait for the card to settle,
/// churn like a departures board until the number arrives, then lock left to
/// right. After that, a new value rolls up over the old one, as on the website.
private struct DigitGroup: View {
    let target: String?
    let index: Int
    let warn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = "00000"
    @State private var locked = false
    /// Bumped for each later change, so the new value enters as a new view.
    @State private var roll = 0
    /// The churn has begun, so the number arriving mid-churn doesn't wait again.
    @State private var churning = false

    /// How long the digits hold still first. Twelve groups changing every
    /// 60 ms were over half the app's work while the card was opening.
    private static let settle: Duration = .milliseconds(450)

    var body: some View {
        ZStack(alignment: .leading) {
            Text(reduceMotion && !locked ? "·····" : shown)
                .contentTransition(.numericText())
                .id(roll)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                        removal: .move(edge: .top).combined(with: .opacity)))
        }
        .font(.system(size: 17, weight: .medium, design: .monospaced))
        .fixedSize()
        .foregroundStyle(!locked ? Palette.muted.opacity(0.55) : (warn ? Palette.warn : Palette.ink))
        .padding(.horizontal, 6).padding(.vertical, 3)
        .clipped()
        .background(warn ? Palette.warnSoft : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .animation(.easeInOut(duration: 0.5), value: warn)
        .task(id: target) { await run() }
    }

    private func run() async {
        // A recount keeps the last digits on screen until the new ones land.
        if locked {
            guard let target, target != shown else { return }
            if reduceMotion { shown = target; return }
            try? await Task.sleep(for: .milliseconds(index * 50))
            if Task.isCancelled { return }
            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.45)) {
                shown = target
                roll += 1
            }
            return
        }
        if reduceMotion {
            if let target { shown = target; locked = true }
            return
        }
        if !churning {
            try? await Task.sleep(for: Self.settle)
            if Task.isCancelled { return }
            churning = true
        }
        // Churn until the number arrives, then a few more turns (more for
        // later groups) so they settle left to right, row by row.
        var turns = target == nil ? Int.max : 1 + index / 2
        while turns > 0 {
            shown = String((0..<5).map { _ in "0123456789".randomElement()! })
            try? await Task.sleep(for: .milliseconds(60))
            if Task.isCancelled { return }
            if turns != .max { turns -= 1 }
        }
        guard let target else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
            shown = target
            locked = true
        }
    }
}
