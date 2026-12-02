//
//  ContactDetailSheet.swift
//  HopChat-1
//
//  Everything about one contact: message them, verify them, block, report,
//  delete. No IP or port — that was an internal detail v1 leaked to users.
//
//  Laid out as a bento: a big left-aligned name, a black Message tile, then
//  the trust card (the safety number itself, not a row about it), two facts,
//  and the destructive actions as quiet red pills.
//
//  Two ways in:
//   • `ContactDetailSheet` — a normal sheet (People tab).
//   • `.contactDetailBloom(…)` — from a chat: the chat blurs back, a panel
//     fades in, the header avatar flies into it and the tiles rise in turn.
//

import SwiftUI
import os

// MARK: - Sheet (People tab)

struct ContactDetailSheet: View {

    init(contact: Contact) {
        self.contact = contact
    }

    private let contact: Contact
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ContactDetailContent(contact: contact, style: .sheet)
                .background { AppBackground() }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

// MARK: - Bloom panel (from a chat)

extension Animation {
    /// The panel's open/close spring. Call sites that flip the binding must
    /// use it in `withAnimation` so the header avatar flies with the panel.
    static let contactBloom = Animation.spring(response: 0.5, dampingFraction: 0.82)
}

extension View {
    /// Presents the contact panel over this view. `namespace` must be the one
    /// given to `ChatHeader(avatarNamespace:)` so the avatar can fly across.
    func contactDetailBloom(contact: Contact?,
                            isPresented: Binding<Bool>,
                            namespace: Namespace.ID) -> some View {
        modifier(ContactBloom(contact: contact, isPresented: isPresented, namespace: namespace))
    }
}

private struct ContactBloom: ViewModifier {
    let contact: Contact?
    @Binding var isPresented: Bool
    let namespace: Namespace.ID

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the panel is being pulled down by its grabber.
    @State private var dragY: CGFloat = 0

    private var open: Bool { isPresented && contact != nil }

    func body(content: Content) -> some View {
        content
            .blur(radius: open ? 10 : 0)
            .scaleEffect(open && !reduceMotion ? 0.94 : 1)
            .allowsHitTesting(!open)
            .overlay {
                ZStack(alignment: .top) {
                    if open {
                        Color.black.opacity(0.22 * (1 - min(dragY / 400, 1)))
                            .ignoresSafeArea()
                            .onTapGesture { close() }
                            .transition(.opacity)
                            .accessibilityHidden(true)
                    }
                    if open, let contact {
                        panel(contact)
                    }
                }
            }
            .onChange(of: open) { _, isOpen in
                if isOpen {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                }
            }
    }

    private func panel(_ contact: Contact) -> some View {
        ContactDetailContent(contact: contact,
                             style: .panel(onClose: close),
                             avatarNamespace: reduceMotion ? nil : namespace)
            .padding(.top, 44)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
            .overlay(alignment: .top) { grabber }
            .overlay(alignment: .topTrailing) { closeButton }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .ignoresSafeArea(edges: .bottom)
            .offset(y: dragY)
            .transition(.asymmetric(
                insertion: reduceMotion ? .opacity : .scale(scale: 0.92, anchor: .top).combined(with: .opacity),
                removal: .opacity))
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { close() }
    }

    /// Pull the top of the panel down to close it.
    private var grabber: some View {
        Capsule()
            .fill(Palette.hairlineStrong)
            .frame(width: 40, height: 5)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .top)
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { dragY = max(0, $0.translation.height) }
                    .onEnded { value in
                        if value.translation.height > 120 || value.predictedEndTranslation.height > 300 {
                            close()
                        } else {
                            withAnimation(.contactBloom) { dragY = 0 }
                        }
                    }
            )
            .accessibilityHidden(true)
    }

    private var closeButton: some View {
        Button { close() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Palette.ink)
                .frame(width: 34, height: 34)
                .background(Palette.surfaceSunken, in: Circle())
                .frame(width: 44, height: 44)
        }
        .padding(8)
        .accessibilityLabel(Text("Close"))
    }

    private func close() {
        withAnimation(.contactBloom) {
            isPresented = false
            dragY = 0
        }
    }
}

// MARK: - Content

private struct ContactDetailContent: View {

    enum Style {
        case sheet
        case panel(onClose: () -> Void)
    }

    let contact: Contact
    let style: Style
    var avatarNamespace: Namespace.ID? = nil

    @StateObject private var store = ConversationStore.shared
    @StateObject private var kad   = KademliaService.shared
    @StateObject private var trust = TrustStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showEditName = false
    @State private var editedName = ""
    @State private var confirmDelete = false
    @State private var confirmBlock = false
    @State private var showReport = false
    @State private var showSafetyNumber = false
    @State private var showKeyChange = false
    @State private var safetyDigits: [String]?
    /// Drives the cascade: tiles rise in one after another once this flips.
    @State private var revealed = false
    /// Tapping the photo opens it full screen, zooming out of the avatar.
    @State private var showPhoto = false
    @Namespace private var photoZoom

    // MARK: Derived

    /// Always render the live record so blocking/renaming updates in place.
    private var live: Contact { store.contact(for: contact.phone) ?? contact }
    private var trustState: ContactTrustState { contactTrustState(for: live.phone, trust: trust) }
    private var isPanel: Bool { if case .panel = style { true } else { false } }
    private var encryptionReady: Bool { kad.isEncryptionReady(for: live.phone) }
    private var conversationID: String { ConversationStore.conversationID(peer: live.phone) }
    private var translateLanguage: String? { store.translateLanguage(for: conversationID) }

    private var avatarURL: URL? {
        live.avatarFilename.map { store.avatarURL($0) }
    }

    private var nameParts: (first: String, rest: String) {
        let words = live.displayName.split(separator: " ", maxSplits: 1).map(String.init)
        return (words.first ?? live.displayName, words.count > 1 ? words[1] : "")
    }

    // MARK: Body

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                hero.rise(0, revealed)
                actions.rise(1, revealed)
                trustCard.rise(2, revealed)
                facts.rise(3, revealed)
                dangerZone.rise(4, revealed)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, pulled in
            // Pulling past the top closes the panel, like a sheet.
            if case .panel(let onClose) = style, pulled < -90 { onClose() }
        }
        .onAppear {
            guard !revealed else { return }
            if isPanel && !reduceMotion {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { revealed = true }
            } else {
                revealed = true
            }
        }
        .task(id: trust.pinnedSigningKey(for: live.phone)) { await computeSafetyNumber() }
        .fullScreenCover(isPresented: $showPhoto) {
            if let avatarURL {
                ZoomableImageViewer(url: avatarURL, title: live.displayName)
                    .navigationTransition(.zoom(sourceID: "hero-photo", in: photoZoom))
            }
        }
        .sheet(isPresented: $showReport) { ReportView(contact: live) }
        .sheet(isPresented: $showSafetyNumber) {
            pushedSheet { SafetyNumberView(contact: live) }
        }
        .sheet(isPresented: $showKeyChange) {
            pushedSheet { ContactKeyChangeView(contact: live) }
        }
        .alert("Edit Name", isPresented: $showEditName) {
            TextField("Display name", text: $editedName)
            Button("Save") {
                let trimmed = editedName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                store.renameContact(phone: live.phone, newName: trimmed)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This name is only visible to you.")
        }
        .confirmationDialog("Block \(live.displayName)?",
                            isPresented: $confirmBlock,
                            titleVisibility: .visible) {
            Button("Block", role: .destructive) {
                kad.block(phone: live.phone)
                Log.ui.notice("contact blocked")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their messages won't reach you. They aren't told that you blocked them.")
        }
        .confirmationDialog("Delete \(live.displayName)?",
                            isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete Contact and Messages", role: .destructive) {
                store.removeContact(phone: live.phone, deleteMessages: true)
                leave()
            }
            Button("Delete Contact Only", role: .destructive) {
                store.removeContact(phone: live.phone, deleteMessages: false)
                leave()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Do you want to delete your conversation with them as well? Deleted messages can't be recovered.")
        }
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(nameParts.first)
                    .font(.system(size: 40, weight: .bold))
                    .tracking(-1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                HStack(spacing: 6) {
                    if !nameParts.rest.isEmpty {
                        Text(nameParts.rest)
                            .font(.system(size: 40, weight: .bold))
                            .tracking(-1)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    if trustState == .verified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title3)
                            .foregroundStyle(Palette.accent)
                            .accessibilityLabel(Text("Verified"))
                    }
                }
                Text(live.phone)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Palette.muted)
                    .padding(.top, 6)
                    .accessibilityLabel(Text(spacedDigits(live.phone)))
                if live.isBlocked {
                    Label("Blocked", systemImage: "hand.raised.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.red.opacity(0.1), in: Capsule())
                        .padding(.top, 8)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            heroAvatar
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var heroAvatar: some View {
        if let avatarNamespace {
            avatarFace.matchedGeometryEffect(id: ChatHeaderIDs.avatar, in: avatarNamespace)
        } else {
            avatarFace
        }
    }

    private var avatarFace: some View {
        Group {
            if let avatarURL {
                CachedFileImage(url: avatarURL, maxPixel: 84 * 3)
                    .frame(width: 84, height: 84)
                    .clipShape(Circle())
                    .matchedTransitionSource(id: "hero-photo", in: photoZoom)
                    .onTapGesture { showPhoto = true }
                    .accessibilityElement()
                    .accessibilityLabel(Text("Profile photo"))
                    .accessibilityHint(Text("Opens the photo full screen"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { showPhoto = true }
            } else {
                // AvatarView's quiet look, with initials sized for a hero.
                Circle().fill(Palette.canvas)
                    .overlay(Circle().fill(Palette.ink.opacity(0.08)))
                    .overlay(Text(AvatarView.initials(for: live.displayName))
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.muted))
                    .frame(width: 84, height: 84)
                    .accessibilityHidden(true)
            }
        }
        .shadow(color: Palette.shadow, radius: 12, y: 6)
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 12) {
            messageTile
                .disabled(live.isBlocked)
                .opacity(live.isBlocked ? 0.4 : 1)

            VStack(spacing: 12) {
                translateTile
                Button {
                    editedName = live.name
                    showEditName = true
                } label: {
                    smallTile(String(localized: "Edit Name"), symbol: "pencil")
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var messageLabel: some View {
        VStack(alignment: .leading) {
            Image(systemName: "bubble.left.fill").font(.title2)
            Spacer()
            Text("Message").font(.headline)
        }
        .foregroundStyle(Palette.onInk)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
        .background(Palette.ink, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    @ViewBuilder private var messageTile: some View {
        switch style {
        case .panel(let onClose):
            // Already in the chat: Message just goes back to it.
            Button(action: onClose) { messageLabel }.buttonStyle(.plain)
        case .sheet:
            NavigationLink { TextRoomView(contact: live) } label: { messageLabel }.buttonStyle(.plain)
        }
    }

    private var translateTile: some View {
        Menu {
            Picker(selection: Binding(
                get: { translateLanguage },
                set: { language in
                    Task { await kad.setAutoTranslate(language, for: conversationID) }
                }
            )) {
                Label("Off", systemImage: "nosign").tag(String?.none)
                ForEach(TranslateLanguage.all) { language in
                    Text("\(language.flag) \(language.name)").tag(Optional(language.code))
                }
            } label: {
                Text("Auto-translate")
            }
            .pickerStyle(.inline)
        } label: {
            smallTile(translateLanguage.map { TranslateLanguage.name(for: $0) } ?? String(localized: "Translate"),
                      symbol: translateLanguage == nil ? "translate" : "checkmark.circle.fill")
        }
        .accessibilityLabel(Text("Auto-translate"))
        .accessibilityValue(Text(translateLanguage.map { TranslateLanguage.name(for: $0) }
                                 ?? String(localized: "Off")))
    }

    private func smallTile(_ title: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 49)
        .hopCard(18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Trust

    private var trustTint: Color {
        switch trustState {
        case .verified:   Palette.accent
        case .unverified: Palette.muted
        case .keyChanged: Palette.warn
        }
    }

    private var trustTitle: String {
        switch trustState {
        case .verified:   String(localized: "Encryption verified")
        case .unverified: String(localized: "Not verified yet")
        case .keyChanged: String(localized: "Security code changed")
        }
    }

    private var trustButtonTitle: String {
        switch trustState {
        case .verified:   String(localized: "View safety number")
        case .unverified: String(localized: "Verify safety number")
        case .keyChanged: String(localized: "Review change")
        }
    }

    private var trustCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: trustState.symbol).foregroundStyle(trustTint)
                Text(trustTitle).font(.headline)
                Spacer()
                Image(systemName: encryptionReady ? "lock.fill" : "lock.open")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .accessibilityLabel(Text(encryptionReady ? "End-to-end encrypted" : "Waiting for their key"))
            }

            safetyGrid

            Button {
                if trustState == .keyChanged { showKeyChange = true } else { showSafetyNumber = true }
            } label: {
                Text(trustButtonTitle)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .modifier(TrustButtonStyle(prominent: trustState != .verified))
        }
        .padding(16)
        .hopCard(24)
        .overlay {
            if trustState == .keyChanged {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Palette.warn.opacity(0.5), lineWidth: 1)
            }
        }
    }

    private var safetyGrid: some View {
        Group {
            if let safetyDigits, trustState != .keyChanged {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 6) {
                    ForEach(Array(safetyDigits.prefix(6).enumerated()), id: \.offset) { _, group in
                        Text(group)
                            .font(.system(.callout, design: .monospaced, weight: .medium))
                            .foregroundStyle(trustState == .verified ? Palette.ink : Palette.muted)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Safety number preview"))
            } else {
                Text(safetyPlaceholder)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .background(Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var safetyPlaceholder: String {
        if trustState == .keyChanged {
            return String(localized: "Their security code changed — maybe a new phone. Check it before sending anything sensitive.")
        }
        return encryptionReady
            ? String(localized: "Working out your safety number…")
            : String(localized: "Waiting for their key.")
    }

    // MARK: Facts

    private var facts: some View {
        HStack(spacing: 12) {
            fact(symbol: encryptionReady ? "lock.fill" : "lock.open",
                 title: String(localized: "Encryption"),
                 value: encryptionReady ? String(localized: "On") : String(localized: "Waiting"))
            fact(symbol: "calendar",
                 title: String(localized: "Added"),
                 value: live.addedAt.formatted(.dateTime.month(.abbreviated).year()))
        }
    }

    private func fact(symbol: String, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(Palette.ink).accessibilityHidden(true)
            Text(title).font(.caption).foregroundStyle(Palette.muted)
            Text(value).font(.headline)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hopCard(20)
        .accessibilityElement(children: .combine)
    }

    // MARK: Danger zone

    private var dangerZone: some View {
        HStack(spacing: 8) {
            dangerPill(live.isBlocked ? "Unblock" : "Block",
                       symbol: live.isBlocked ? "hand.raised.slash" : "hand.raised") {
                if live.isBlocked {
                    kad.unblock(phone: live.phone)
                    Log.ui.notice("contact unblocked")
                } else {
                    confirmBlock = true
                }
            }
            dangerPill("Report", symbol: "flag") { showReport = true }
            dangerPill("Delete", symbol: "trash") { confirmDelete = true }
        }
        .padding(.top, 6)
    }

    private func dangerPill(_ title: LocalizedStringKey, symbol: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.red.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Helpers

    /// Detail screens that used to be pushed, shown as their own sheet so the
    /// panel stays a plain view (the avatar can't fly into a navigation stack).
    private func pushedSheet<V: View>(@ViewBuilder _ view: () -> V) -> some View {
        NavigationStack {
            view()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            showSafetyNumber = false
                            showKeyChange = false
                        }
                    }
                }
        }
    }

    private func leave() {
        switch style {
        case .panel(let onClose): onClose()
        case .sheet: dismiss()
        }
    }

    private func computeSafetyNumber() async {
        let myPhone = kad.myPhone
        let myKey = CryptoManager.shared.signingPublicKeyBase64
        guard !myPhone.isEmpty, !myKey.isEmpty,
              let theirKey = trust.pinnedSigningKey(for: live.phone) else { return }
        let theirPhone = live.phone
        // ~10 400 SHA-512 rounds — never on the main thread.
        let digits = await Task.detached(priority: .userInitiated) {
            TrustStore.safetyNumber(myPhone: myPhone, myKey: myKey,
                                    theirPhone: theirPhone, theirKey: theirKey)
        }.value
        safetyDigits = TrustStore.formattedSafetyNumber(digits)
            .split(separator: " ").map(String.init)
    }
}

// MARK: - Styling

private struct TrustButtonStyle: ViewModifier {
    let prominent: Bool
    func body(content: Content) -> some View {
        if prominent {
            content.buttonStyle(.ink)
        } else {
            content
                .buttonStyle(.plain)
                .foregroundStyle(Palette.ink)
                .background(Palette.surfaceSunken, in: Capsule())
        }
    }
}

private struct Rise: ViewModifier {
    let index: Int
    let revealed: Bool
    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed ? 0 : 28)
            .blur(radius: revealed ? 0 : 8)
            .scaleEffect(revealed ? 1 : 0.96)
            .animation(.spring(response: 0.55, dampingFraction: 0.8).delay(Double(index) * 0.07),
                       value: revealed)
    }
}

private extension View {
    /// Cascade: each block rises, unblurs and fades in a beat after the one above.
    func rise(_ index: Int, _ revealed: Bool) -> some View {
        modifier(Rise(index: index, revealed: revealed))
    }

    /// The website's card: solid surface, one-point hairline, violet-tinted shadow.
    func hopCard(_ radius: CGFloat) -> some View {
        background(Palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Palette.hairline, lineWidth: 1))
            .shadow(color: Palette.shadow, radius: 14, y: 6)
    }
}
