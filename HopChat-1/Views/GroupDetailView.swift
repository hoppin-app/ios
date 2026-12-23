//
//  GroupDetailView.swift
//  HopChat-1
//
//  The group card: members, admin actions (rename, add, remove) and leaving.
//  Opens from the chat header in the same panel as the contact card.
//
//  Admin state comes from the stored group, which the service only updates from
//  `groupUpdate` payloads signed by an existing admin — so the buttons below
//  mirror what the network will actually accept.
//

import SwiftUI
import os
import PhotosUI

// MARK: - Bloom panel (from a group chat)

extension View {
    /// Presents the group card over the chat, the same panel the contact card
    /// uses. `namespace` must be the one given to `ChatHeader(avatarNamespace:)`.
    func groupDetailBloom(groupID: String?,
                          isPresented: Binding<Bool>,
                          namespace: Namespace.ID) -> some View {
        bloomPanel(isPresented: Binding(get: { isPresented.wrappedValue && groupID != nil },
                                        set: { isPresented.wrappedValue = $0 }),
                   namespace: namespace) { onClose, avatarNamespace in
            if let groupID {
                GroupDetailContent(groupID: groupID, onClose: onClose, avatarNamespace: avatarNamespace)
            }
        }
    }
}

// MARK: - Content

/// Laid out like the contact card: a big name, a Message tile, the members
/// card, two facts, and Leave as a quiet red pill.
private struct GroupDetailContent: View {

    let groupID: String
    let onClose: () -> Void
    var avatarNamespace: Namespace.ID? = nil

    @StateObject private var store = ConversationStore.shared
    @StateObject private var kad = KademliaService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isRenaming = false
    @State private var newName = ""
    @State private var showAddMembers = false
    @State private var memberToRemove: String?
    @State private var showLeaveConfirmation = false
    @State private var errorMessage: String?
    @State private var isWorking = false
    /// Drives the cascade: tiles rise in one after another once this flips.
    @State private var revealed = false
    /// Everything below the first tiles joins a frame later and then rises,
    /// as on the contact card, so it doesn't hold up the opening.
    @State private var restBuilt = false
    @State private var restRevealed = false

    @State private var showPicker = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var showPhoto = false
    @Namespace private var photoZoom

    private var group: ChatGroup? { store.group(id: groupID) }
    private var isAdmin: Bool { group?.admins.contains(kad.myPhone) ?? false }
    private var conversationID: String { ConversationStore.conversationID(group: groupID) }
    private var translateLanguage: String? { store.translateLanguage(for: conversationID) }

    var body: some View {
        Group {
            if let group {
                content(group)
            } else {
                ContentUnavailableView("Group unavailable",
                                       systemImage: "person.2.slash",
                                       description: Text("This group is no longer on this device."))
            }
        }
        .onAppear {
            guard !revealed else { return }
            if reduceMotion {
                revealed = true
                restBuilt = true
                restRevealed = true
            } else {
                let frame = Duration.milliseconds(16)
                Task { @MainActor in
                    // Next run loop, so the cascade animates from its start state.
                    revealed = true
                    try? await Task.sleep(for: frame)
                    restBuilt = true
                    try? await Task.sleep(for: frame)
                    restRevealed = true
                }
            }
        }
    }

    private func content(_ group: ChatGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                hero(group)
                if let errorMessage { errorBox(errorMessage) }
                actions(group).rise(1, revealed)
                if restBuilt {
                    membersCard(group).rise(2, restRevealed)
                    facts(group).rise(3, restRevealed)
                    if group.isActive {
                        leavePill.rise(4, restRevealed)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, pulled in
            if pulled < -90 { onClose() }
        }
        .disabled(isWorking)
        .alert("Rename group", isPresented: $isRenaming) {
            TextField("Group name", text: $newName)
            Button("Save") { Task { await rename() } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Remove member?",
               isPresented: Binding(get: { memberToRemove != nil },
                                    set: { if !$0 { memberToRemove = nil } })) {
            Button("Remove", role: .destructive) {
                if let phone = memberToRemove { Task { await remove(phone) } }
                memberToRemove = nil
            }
            Button("Cancel", role: .cancel) { memberToRemove = nil }
        } message: {
            Text("They'll stop receiving new messages in this group.")
        }
        .confirmationDialog("Leave \(group.name)?",
                            isPresented: $showLeaveConfirmation,
                            titleVisibility: .visible) {
            Button("Leave and Keep History") {
                Task {
                    await kad.leaveGroup(groupID, keepHistory: true)
                    onClose()
                }
            }
            Button("Leave and Delete History", role: .destructive) {
                Task {
                    await kad.leaveGroup(groupID, keepHistory: false)
                    onClose()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll stop receiving messages from this group. Do you want to keep the chat history?")
        }
        .sheet(isPresented: $showAddMembers) {
            NavigationStack {
                AddGroupMembersView(groupID: groupID)
            }
        }
        .photosPicker(isPresented: $showPicker, selection: $pickedItem,
                      matching: .images, photoLibrary: .shared())
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task { await handlePicked(item) }
        }
        .fullScreenCover(isPresented: $showPhoto) {
            if let url = groupPhotoURL {
                ZoomableImageViewer(url: url, title: group.name)
                    .navigationTransition(.zoom(sourceID: "group-photo", in: photoZoom))
            }
        }
    }

    private var groupPhotoURL: URL? {
        group?.avatarFilename.map { store.avatarURL($0) }
    }
    
    private func handlePicked(_ item: PhotosPickerItem) async {
        isWorking = true
        errorMessage = nil
        defer {
            isWorking = false
            // Cleared so picking the same photo again still fires onChange.
            pickedItem = nil
        }

        let loaded: Data?
        do {
            loaded = try await item.loadTransferable(type: Data.self)
        } catch {
            Log.ui.error("Photo load failed: \(String(describing: error), privacy: .public)")
            loaded = nil
        }

        // Same 256 px / 64 KB squeeze as your own profile photo.
        guard let raw = loaded,
              let jpeg = await Task.detached(priority: .userInitiated, operation: {
                  SelfProfilePhoto.prepare(raw)
              }).value else {
            errorMessage = String(localized: "Couldn't use that photo.")
            return
        }

        do {
            try await kad.setGroupPhoto(jpeg, for: groupID)
            Log.ui.info("Group photo updated (\(jpeg.count, privacy: .public) bytes)")
        } catch {
            errorMessage = describe(error)
            Log.ui.error("Group photo update failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func removePhoto() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await kad.setGroupPhoto(nil, for: groupID)
        } catch {
            errorMessage = describe(error)
            Log.ui.error("Group photo removal failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Hero

    private func hero(_ group: ChatGroup) -> some View {
        let words = group.name.split(separator: " ", maxSplits: 1).map(String.init)
        let first = words.first ?? group.name
        let rest = words.count > 1 ? words[1] : ""
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(first)
                    .font(.system(size: 40, weight: .bold))
                    .tracking(-1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if !rest.isEmpty {
                    Text(rest)
                        .font(.system(size: 40, weight: .bold))
                        .tracking(-1)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                Text("\(group.members.count) members")
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .padding(.top, 6)
                if !group.isActive {
                    Label("You left this group", systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .glassCapsule(interactive: false)
                        .padding(.top, 8)
                }
            }
            .accessibilityElement(children: .combine)
            // Only the text rises; the avatar is where the header photo lands.
            .rise(0, revealed)
            Spacer(minLength: 0)
            heroAvatar(group)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    /// Admins tap the photo for everything they can do with it; everyone
    /// else taps it to see it full screen.
    @ViewBuilder private func heroAvatar(_ group: ChatGroup) -> some View {
        let canEdit = isAdmin && group.isActive
        let hasPhoto = groupPhotoURL != nil

        if canEdit {
            Menu {
                if hasPhoto {
                    Button { showPhoto = true } label: { Label("View Photo", systemImage: "eye") }
                }
                Button { showPicker = true } label: {
                    Label(hasPhoto ? "Choose Photo" : "Add Photo", systemImage: "photo")
                }
                if hasPhoto {
                    Button(role: .destructive) {
                        Task { await removePhoto() }
                    } label: {
                        Label("Remove Photo", systemImage: "trash")
                    }
                }
            } label: {
                heroFace(group)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .frame(width: 30, height: 30)
                            .glassCircle(interactive: false)
                            .offset(x: 2, y: 2)
                    }
            }
            .accessibilityLabel(Text("Group photo"))
            .accessibilityHint(Text("Shows photo options"))
        } else if hasPhoto {
            Button { showPhoto = true } label: { heroFace(group) }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Group photo"))
                .accessibilityHint(Text("Opens the photo"))
        } else {
            heroFace(group)
                .accessibilityHidden(true)
        }
    }

    /// The photo, or the initials, at hero size. Shared with the chat
    /// header's avatar so it lands here when the panel opens.
    @ViewBuilder private func heroFace(_ group: ChatGroup) -> some View {
        let face = Group {
            if let url = groupPhotoURL {
                CachedFileImage(url: url, maxPixel: 84 * 3)
                    .frame(width: 84, height: 84)
                    .clipShape(Circle())
                    .avatarZoomSource(id: "group-photo", in: photoZoom, size: 84, shadow: true)
            } else {
                // AvatarView's quiet look, with initials sized for a hero.
                Color.clear
                    .glassCircle(interactive: false)
                    .overlay(Text(AvatarView.initials(for: group.name))
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.muted))
                    .frame(width: 84, height: 84)
            }
        }
        .shadow(color: Palette.shadow, radius: 12, y: 6)

        if let avatarNamespace {
            face.matchedGeometryEffect(id: ChatHeaderIDs.avatar, in: avatarNamespace)
        } else {
            face
        }
    }

    private func errorBox(_ message: String) -> some View {
        Label {
            Text(message)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
        }
        .foregroundStyle(.red)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPill(cornerRadius: 18)
    }

    // MARK: Actions

    private func actions(_ group: ChatGroup) -> some View {
        HStack(spacing: 12) {
            // Already in the chat: Message just goes back to it.
            Button(action: onClose) {
                VStack(alignment: .leading) {
                    Image(systemName: "bubble.left.and.bubble.right.fill").font(.title2)
                    Spacer()
                    Text("Message").font(.headline)
                }
                .foregroundStyle(Palette.ink)
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
                // The one prominent action, like Message on a contact.
                .glassPill(cornerRadius: 24, interactive: true, tint: .glassProminent)
                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .buttonStyle(.plain)

            VStack(spacing: 12) {
                translateTile
                if isAdmin, group.isActive {
                    Button {
                        newName = group.name
                        isRenaming = true
                    } label: {
                        smallTile(String(localized: "Rename"), symbol: "pencil")
                    }
                    .buttonStyle(.plain)
                } else {
                    smallTile(String(localized: "\(group.admins.count) admins"), symbol: "person.badge.shield.checkmark")
                        .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity)
        }
        // Rendered together; a small spacing so the tiles don't melt into
        // each other across the 12 pt gaps.
        .glassGroup(spacing: 4)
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

    // MARK: Members

    private func membersCard(_ group: ChatGroup) -> some View {
        let atLimit = group.members.count >= AppConfig.maxGroupMembers
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "person.2").accessibilityHidden(true)
                Text("Members").font(.headline)
                Spacer()
                Text("\(group.members.count) of \(AppConfig.maxGroupMembers)")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Palette.surfaceSunken, in: Capsule())
            }
            .padding(.bottom, 6)

            ForEach(group.members, id: \.self) { phone in
                memberRow(phone: phone, group: group)
                if phone != group.members.last {
                    Divider().overlay(Palette.hairline).padding(.leading, 52)
                }
            }

            if isAdmin, group.isActive {
                Button { showAddMembers = true } label: {
                    Label("Add Members", systemImage: "person.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .glassCapsule(tint: .glassProminent)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(atLimit)
                .opacity(atLimit ? 0.4 : 1)
                .padding(.top, 10)
                if atLimit {
                    Text("This group is at the \(AppConfig.maxGroupMembers) member limit.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
            }
        }
        .padding(16)
        .glassPill(cornerRadius: 24)
    }

    @ViewBuilder
    private func memberRow(phone: String, group: ChatGroup) -> some View {
        let isMe = phone == kad.myPhone
        let name = isMe ? String(localized: "You") : ConversationNaming.name(for: phone, store: store)
        let memberIsAdmin = group.admins.contains(phone)
        let canRemove = isAdmin && !isMe && group.isActive

        HStack(spacing: 12) {
            AvatarView(name: name,
                       imageURL: isMe ? nil : ConversationNaming.avatarURL(forPhone: phone, store: store),
                       size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if name != phone {
                    Text(phone)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Palette.muted)
                }
            }
            Spacer(minLength: 0)
            if memberIsAdmin {
                Text("Admin")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Palette.surfaceSunken, in: Capsule())
            }
            if canRemove {
                Menu {
                    Button(role: .destructive) {
                        memberToRemove = phone
                    } label: {
                        Label("Remove from Group", systemImage: "person.badge.minus")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(memberIsAdmin ? String(localized: "\(name), admin") : name))
        .accessibilityActions {
            if canRemove {
                Button("Remove from Group") { memberToRemove = phone }
            }
        }
    }

    // MARK: Facts

    private func facts(_ group: ChatGroup) -> some View {
        HStack(spacing: 12) {
            fact(symbol: "lock.fill",
                 title: String(localized: "Encryption"),
                 value: String(localized: "End-to-end"))
            fact(symbol: "calendar",
                 title: String(localized: "Created"),
                 value: group.createdAt.formatted(.dateTime.month(.abbreviated).year()))
        }
        .fixedSize(horizontal: false, vertical: true)   // both tiles as tall as the taller
        .glassGroup(spacing: 4)
    }

    private func fact(symbol: String, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(Palette.ink).accessibilityHidden(true)
            Text(title).font(.caption).foregroundStyle(Palette.muted)
            Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .glassPill(cornerRadius: 20)
        .accessibilityElement(children: .combine)
    }

    // MARK: Leave

    private var leavePill: some View {
        Button { showLeaveConfirmation = true } label: {
            Label("Leave Group", systemImage: "rectangle.portrait.and.arrow.right")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, minHeight: 44)
                .glassCapsule()
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }

    // MARK: Actions

    private func rename() async {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await kad.renameGroup(groupID, name: trimmed)
        } catch {
            errorMessage = describe(error)
            Log.ui.error("Group rename failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func remove(_ phone: String) async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await kad.removeMember(phone, from: groupID)
        } catch {
            errorMessage = describe(error)
            Log.ui.error("Removing a group member failed: \(String(describing: error), privacy: .public)")
        }
    }
}

// MARK: - Adding members

/// Laid out like New group, without the name: the group's name as the
/// headline, the people you picked stacked on the right and as pills you
/// can remove, everyone not yet in the group in one card, and the black Add
/// button within reach.
struct AddGroupMembersView: View {

    let groupID: String

    @Environment(\.dismiss) private var dismiss
    // Not observed: the store publishes on every message, and this screen
    // only cares when the contacts or this group change (see `.onReceive`).
    private let store = ConversationStore.shared
    private let kad = KademliaService.shared

    @State private var selected: Set<String> = []
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var group: ChatGroup?
    /// Saved contacts not in the group yet, sorted once per change.
    @State private var candidates: [Contact] = []

    private var memberCount: Int { group?.members.count ?? AppConfig.maxGroupMembers }

    private var remainingSlots: Int { max(0, AppConfig.maxGroupMembers - memberCount) }

    private var addTitle: String {
        switch selected.count {
        case 0:  return String(localized: "Add Members")
        case 1:  return String(localized: "Add 1 Person")
        default: return String(localized: "Add \(selected.count) People")
        }
    }

    var body: some View {
        let picked = candidates.filter { selected.contains($0.phone) }

        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    hero(picked)
                    if !picked.isEmpty {
                        PickedMemberPills(picked: picked, selected: $selected)
                    }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }
                    Text("Members · \(memberCount + selected.count) of \(AppConfig.maxGroupMembers)")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 4)
                        .padding(.top, 8)
                        .accessibilityAddTraits(.isHeader)
                    MemberPickerCard(candidates: candidates,
                                     selected: $selected,
                                     limit: remainingSlots,
                                     emptyText: emptyText)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .animation(.snappy, value: selected)
            }
            .scrollIndicators(.hidden)

            GroupActionButton(title: addTitle,
                              isWorking: isWorking,
                              isEnabled: !selected.isEmpty) {
                Task { await add() }
            }
        }
        .appBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel(Text("Cancel"))
            }
        }
        // `$x` fires before the store holds the new value, so use the one sent.
        .onReceive(store.$groups) { refresh(groups: $0, contacts: store.contacts) }
        .onReceive(store.$contacts) { refresh(groups: store.groups, contacts: $0) }
    }

    // MARK: Hero

    private func hero(_ picked: [Contact]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Add to")
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(group?.name ?? String(localized: "group"))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .font(.system(size: 40, weight: .bold))
            .tracking(-1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Add members to \(group?.name ?? "")"))
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)
            face(picked)
                .accessibilityHidden(true)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    /// The group's own avatar until someone is picked, then the first two
    /// of them overlapping, as on New group.
    @ViewBuilder
    private func face(_ picked: [Contact]) -> some View {
        if picked.isEmpty {
            AvatarView(name: group?.name ?? "",
                       imageURL: group?.avatarFilename.map { store.avatarURL($0) },
                       size: 72)
                .background(Circle().fill(Palette.canvas))
                .shadow(color: Palette.shadow, radius: 12, y: 6)
        } else {
            ZStack(alignment: .topLeading) {
                ForEach(Array(picked.prefix(2).enumerated()), id: \.element.id) { index, contact in
                    AvatarView(name: contact.displayName,
                               imageURL: contact.avatarFilename.map { store.avatarURL($0) },
                               size: 48)
                        .overlay(Circle().stroke(Palette.canvas, lineWidth: 3))
                        .offset(x: CGFloat(index) * 24, y: CGFloat(index) * 24)
                }
            }
            .frame(width: 72, height: 72, alignment: .topLeading)
        }
    }

    private var emptyText: String {
        remainingSlots == 0
            ? String(localized: "This group is full.")
            : String(localized: "Everyone you've saved is already in this group. Add people from the People tab first.")
    }

    // MARK: Actions

    private func refresh(groups: [ChatGroup], contacts: [Contact]) {
        group = groups.first { $0.id == groupID }
        let existing = Set(group?.members ?? [])
        let me = kad.myPhone
        candidates = contacts
            .filter { $0.isSaved && !$0.isBlocked && !existing.contains($0.phone) && $0.phone != me }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        selected.formIntersection(candidates.map(\.phone))
    }

    private func add() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await kad.addMembers(Array(selected), to: groupID)
            dismiss()
        } catch {
            errorMessage = describe(error)
            Log.ui.error("Adding group members failed: \(String(describing: error), privacy: .public)")
        }
    }
}
