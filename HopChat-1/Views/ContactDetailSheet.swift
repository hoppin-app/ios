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
//   • `.contactDetailBloom(…)` — from a chat: the chat dims, a frosted panel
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
        bloomPanel(isPresented: Binding(get: { isPresented.wrappedValue && contact != nil },
                                        set: { isPresented.wrappedValue = $0 }),
                   namespace: namespace) { onClose, avatarNamespace in
            if let contact {
                ContactDetailContent(contact: contact,
                                     style: .panel(onClose: onClose),
                                     avatarNamespace: avatarNamespace)
            }
        }
    }

    /// The chat-header panel itself, shared by the contact and group cards:
    /// the chat dims, a frosted panel grows out of the header, and
    /// it closes from its X, its grabber, a tap outside or Escape.
    /// `content` gets the close action and the avatar namespace (nil with
    /// Reduce Motion, so nothing flies).
    func bloomPanel<Panel: View>(isPresented: Binding<Bool>,
                                 namespace: Namespace.ID,
                                 @ViewBuilder content: @escaping (_ onClose: @escaping () -> Void,
                                                                  _ avatarNamespace: Namespace.ID?) -> Panel) -> some View {
        modifier(BloomPanel(isPresented: isPresented, namespace: namespace, panelContent: content))
    }
}

private struct BloomPanel<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let namespace: Namespace.ID
    let panelContent: (_ onClose: @escaping () -> Void, _ avatarNamespace: Namespace.ID?) -> Panel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the panel is being pulled down by its grabber.
    @State private var dragY: CGFloat = 0

    private var open: Bool { isPresented }

    func body(content: Content) -> some View {
        // No blur or scale on the chat itself: animating a full-screen blur
        // over a live list and the lava dropped frames, and keeping those
        // filters on the chat broke the header's scroll edge blur.
        content
            .allowsHitTesting(!open)
            .overlay {
                ZStack(alignment: .top) {
                    if open {
                        Color.black.opacity(0.3 * (1 - min(dragY / 400, 1)))
                            .ignoresSafeArea()
                            .onTapGesture { close() }
                            .transition(.opacity)
                            .accessibilityHidden(true)
                        // Pinned above the dim. While they are being removed
                        // SwiftUI keeps no order of its own: the dim jumped
                        // in front and closing flashed the card grey.
                        AppBackground()
                            .transition(PanelWindow(dragY: dragY, grows: !reduceMotion))
                            .zIndex(1)
                        panel.zIndex(2)
                    }
                }
                // Here and not on the panel: a view that is scaled or dragged
                // stops reaching into the safe area, so the panel's bottom
                // edge jumped as opening ended and as closing began.
                .ignoresSafeArea(edges: .bottom)
            }
            .onChange(of: open) { _, isOpen in
                if isOpen {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                }
            }
    }

    private var panel: some View {
        panelContent(close, reduceMotion ? nil : namespace)
            .padding(.top, 44)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { grabber }
            .overlay(alignment: .topTrailing) { closeButton }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .offset(y: dragY)
            // Closing is opening in reverse: it shrinks back into the header.
            .transition(reduceMotion ? .opacity
                        : .scale(scale: PanelWindow.closedScale, anchor: .top).combined(with: .opacity))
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
                .glassCircle()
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

/// Shows the panel's backdrop through a window the shape of the panel. The
/// backdrop is the same full-screen lava and drawings as the chat behind. The
/// drawings find their place from the size of the view they are in, so a
/// backdrop the size of the panel put them somewhere else: opening and
/// closing showed every drawing twice, sliding apart.
///
/// Only the window grows, in step with the panel. A plain scale transition
/// would grow the drawings too, and slide them about.
private struct PanelWindow: Transition {
    static let closedScale: CGFloat = 0.92

    /// The window follows the panel's drag; what is behind it stays put.
    let dragY: CGFloat
    /// False with Reduce Motion: it only fades.
    let grows: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .mask {
                // The panel's own insets, so the two edges are one.
                RoundedRectangle(cornerRadius: 44, style: .continuous)
                    .padding(8)
                    .offset(y: dragY)
                    .scaleEffect(grows && !phase.isIdentity ? Self.closedScale : 1, anchor: .top)
            }
            .opacity(phase.isIdentity ? 1 : 0)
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
    @State private var showNearbyPairing = false
    @State private var showAddContact = false
    @State private var addContactName = ""
    @State private var addingContact = false
    @State private var addContactError: String?
    /// Drives the cascade: tiles rise in one after another once this flips.
    @State private var revealed = false
    /// From a chat, everything below the first tiles joins a frame later and
    /// then rises. Built in one go, the card held up the first frame of its
    /// own opening.
    @State private var restBuilt = false
    @State private var restRevealed = false
    /// Tapping the photo opens it full screen, zooming out of the avatar.
    @State private var showPhoto = false
    @Namespace private var photoZoom

    // MARK: Derived

    /// Always render the live record so blocking/renaming updates in place.
    private var live: Contact { store.contact(for: contact.phone) ?? contact }
    private var trustState: ContactTrustState { contactTrustState(for: live.phone, trust: trust) }
    /// Someone you have only met in a group: no saved contact yet.
    private var isSaved: Bool { store.contact(for: contact.phone)?.isSaved == true }
    private var hasRecord: Bool { store.contact(for: contact.phone) != nil }
    private var isPanel: Bool { if case .panel = style { true } else { false } }
    private var buildsInStages: Bool { isPanel && !reduceMotion }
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
                hero
                actions.rise(1, revealed)
                if restBuilt || !buildsInStages {
                    ContactTrustCard(contact: live).rise(2, restRevealed)
                    facts.rise(3, restRevealed)
                    nearby.rise(3, restRevealed)
                    dangerZone.rise(4, restRevealed)
                }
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
            if buildsInStages {
                let frame = Duration.milliseconds(16)
                Task { @MainActor in
                    // Next run loop, so the cascade animates from its start state.
                    revealed = true
                    try? await Task.sleep(for: frame)
                    restBuilt = true
                    try? await Task.sleep(for: frame)
                    restRevealed = true
                }
            } else {
                revealed = true
                restBuilt = true
                restRevealed = true
            }
        }
        .fullScreenCover(isPresented: $showPhoto) {
            if let avatarURL {
                ZoomableImageViewer(url: avatarURL, title: live.displayName)
                    .navigationTransition(.zoom(sourceID: "hero-photo", in: photoZoom))
            }
        }
        .sheet(isPresented: $showReport) { ReportView(contact: live) }
        .sheet(isPresented: $showNearbyPairing) {
            if #available(iOS 26, *) { NearbyPairingSheet(contact: live) }
        }
        .alert("Add as Contact", isPresented: $showAddContact) {
            TextField("Name", text: $addContactName)
            Button("Save") { Task { await addAsContact() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(live.phone)
        }
        .alert("Couldn't Add Contact",
               isPresented: Binding(get: { addContactError != nil },
                                    set: { if !$0 { addContactError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(addContactError ?? "")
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
                        .glassCapsule(interactive: false)
                        .padding(.top, 8)
                }
            }
            .accessibilityElement(children: .combine)
            // Only the text rises. The avatar is the matched-geometry target
            // the header photo flies to; moving it with the cascade made the
            // flight bend and hop up at the end.
            .rise(0, revealed)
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
                    .avatarZoomSource(id: "hero-photo", in: photoZoom, size: 84, shadow: true)
                    .onTapGesture { showPhoto = true }
                    .accessibilityElement()
                    .accessibilityLabel(Text("Profile photo"))
                    .accessibilityHint(Text("Opens the photo full screen"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { showPhoto = true }
            } else {
                // AvatarView's quiet look, with initials sized for a hero.
                Color.clear
                    .glassCircle(interactive: false)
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
                if isSaved {
                    Button {
                        editedName = live.name
                        showEditName = true
                    } label: {
                        smallTile(String(localized: "Edit Name"), symbol: "pencil")
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        // Prefill with the name they gave themselves.
                        addContactName = live.displayName == live.phone ? "" : live.displayName
                        showAddContact = true
                    } label: {
                        smallTile(String(localized: "Add as Contact"),
                                  symbol: "person.crop.circle.badge.plus")
                    }
                    .buttonStyle(.plain)
                    .disabled(addingContact)
                }
            }
            .frame(maxWidth: .infinity)
        }
        // Rendered together; a small spacing so the tiles don't melt into
        // each other across the 12 pt gaps.
        .glassGroup(spacing: 4)
    }

    private var messageLabel: some View {
        VStack(alignment: .leading) {
            Image(systemName: "bubble.left.fill").font(.title2)
            Spacer()
            Text("Message").font(.headline)
        }
        .foregroundStyle(Palette.ink)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
        // The one prominent action, like Change photo on your own profile.
        .glassPill(cornerRadius: 24, interactive: true, tint: .glassProminent)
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
        .glassPill(cornerRadius: 18, interactive: true)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Facts

    private var facts: some View {
        HStack(spacing: 12) {
            fact(symbol: encryptionReady ? "lock.fill" : "lock.open",
                 title: String(localized: "Encryption"),
                 value: encryptionReady ? String(localized: "On") : String(localized: "Waiting"))
            fact(symbol: isSaved ? "calendar" : "person.crop.circle.badge.questionmark",
                 title: String(localized: "Added"),
                 value: isSaved ? live.addedAt.formatted(.dateTime.month(.abbreviated).year())
                                : String(localized: "Not saved"))
        }
        .fixedSize(horizontal: false, vertical: true)   // both tiles as tall as the taller
        .glassGroup(spacing: 4)
    }

    /// Wi-Fi Aware pairing, on iPhones that have it (iOS 26+).
    @ViewBuilder
    private var nearby: some View {
        if #available(iOS 26, *) {
            if AwareRoute.isSupported, isSaved, !live.isBlocked {
                let paired = kad.nearbyPairedPhones.contains(live.phone)
                Button { showNearbyPairing = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: RouteSymbol.nearby)
                            .foregroundStyle(Palette.ink)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(paired ? "Paired for nearby sending" : "Pair for nearby sending")
                                .font(.headline)
                            Text(paired ? "Straight phone to phone when you're close"
                                        : "Faster when you're close, even with no internet")
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(Palette.muted)
                            .accessibilityHidden(true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassPill(cornerRadius: 20)
                    .contentShape(RoundedRectangle(cornerRadius: 20))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func fact(symbol: String, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(Palette.ink).accessibilityHidden(true)
            Text(title).font(.caption).foregroundStyle(Palette.muted)
            Text(value).font(.headline)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .glassPill(cornerRadius: 20)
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
            if hasRecord {
                dangerPill("Delete", symbol: "trash") { confirmDelete = true }
            }
        }
        .glassGroup(spacing: 4)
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
                .glassCapsule()
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Helpers

    private func addAsContact() async {
        addingContact = true
        defer { addingContact = false }
        let name = addContactName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await kad.addContact(phone: live.phone, name: name.isEmpty ? nil : name)
        } catch {
            addContactError = error.localizedDescription
        }
    }

    private func leave() {
        switch style {
        case .panel(let onClose): onClose()
        case .sheet: dismiss()
        }
    }
}

// MARK: - Styling

struct Rise: ViewModifier {
    let index: Int
    let revealed: Bool
    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed ? 0 : 20)
            .scaleEffect(revealed ? 1 : 0.97)
            .animation(.spring(response: 0.45, dampingFraction: 0.85).delay(Double(index) * 0.04),
                       value: revealed)
    }
}

extension View {
    /// Cascade: each block rises and fades in a beat after the one above.
    /// No blur: five animated blurs at once were part of the lag.
    func rise(_ index: Int, _ revealed: Bool) -> some View {
        modifier(Rise(index: index, revealed: revealed))
    }
}

extension View {
    /// The website's card: solid surface, one-point hairline, violet-tinted shadow.
    func hopCard(_ radius: CGFloat) -> some View {
        // Shadow on the shape only, so the text inside stays crisp.
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Palette.surface)
                .shadow(color: Palette.shadow, radius: 14, y: 6)
        }
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .stroke(Palette.hairline, lineWidth: 1))
    }
}
