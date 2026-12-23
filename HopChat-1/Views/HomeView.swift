//
//  HomeView.swift
//  HopChat-1
//
//  `ChatListView` — the Chats tab. Lists 1:1 threads *and* groups, newest
//  activity first, with search, unread badges, presence, and swipe actions.
//  The ⋯ menu selects several chats (archive / read / delete together) or
//  marks everything read; archived chats live behind an "Archived" row.
//
//  Performance note: the whole list is derived in a single pass over
//  `store.messages` (see `conversations`), so no row calls `store.thread(...)`
//  or re-scans the store while scrolling.
//

import SwiftUI
import os

// MARK: - Conversation summary

/// One row's worth of pre-computed data.
struct ConversationSummary: Identifiable, Equatable {
    let id: String            // conversationID
    let title: String
    let avatarURL: URL?
    let isGroup: Bool
    let peerPhone: String?    // nil for groups
    let groupID: String?      // nil for 1:1
    let last: StoredMessage?
    let sortDate: Date
    let unread: Int
    let isBlocked: Bool
    let isArchived: Bool
    let searchHaystack: String
}

// MARK: - Naming helpers (shared with TextRoomView)

@MainActor
enum ConversationNaming {

    static func title(for conversationID: String, store: ConversationStore) -> String {
        if let groupID = ConversationStore.groupID(from: conversationID) {
            return store.group(id: groupID)?.name ?? String(localized: "Group")
        }
        return store.contact(for: conversationID)?.displayName ?? conversationID
    }

    static func avatarURL(for conversationID: String, store: ConversationStore) -> URL? {
        if let groupID = ConversationStore.groupID(from: conversationID) {
            return store.group(id: groupID)?.avatarFilename.map { store.avatarURL($0) }
        }
        guard let filename = store.contact(for: conversationID)?.avatarFilename else { return nil }
        return store.avatarURL(filename)
    }

    static func name(for phone: String, store: ConversationStore) -> String {
        store.contact(for: phone)?.displayName ?? phone
    }

    static func avatarURL(forPhone phone: String, store: ConversationStore) -> URL? {
        guard let filename = store.contact(for: phone)?.avatarFilename else { return nil }
        return store.avatarURL(filename)
    }

    /// Preview line for a conversation row.
    static func preview(_ message: StoredMessage?) -> String {
        guard let message else { return String(localized: "No messages yet") }
        if message.isDeleted { return String(localized: "This message was deleted") }
        if message.kind == .image { return String(localized: "📷 Photo") }
        if message.kind == .audio { return String(localized: "Voice message") }
        let body = message.translatedBody ?? message.body
        return body.isEmpty ? String(localized: "Message") : body
    }
}

// MARK: - Chat list

/// One action in the selection bar: its icon over its name, faded while there
/// is nothing it could act on.
private struct SelectionLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .frame(height: 24)
            Text(title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(color)
        .opacity(isEnabled ? 1 : 0.35)
        .frame(maxWidth: .infinity, minHeight: 60)
        .contentShape(Rectangle())
    }
}

struct ChatListView: View {

    @StateObject private var store = ConversationStore.shared
    @StateObject private var kad = KademliaService.shared

    @State private var path: [String] = []
    @State private var searchText = ""
    @State private var showCompose = false
    @State private var conversationToDelete: ConversationSummary?
    @State private var groupToLeave: ConversationSummary?
    @State private var contactToBlock: ConversationSummary?

    @State private var isSelecting = false
    @State private var selection: Set<String> = []
    @State private var showingArchived = false
    @State private var confirmBulkDelete = false
    /// The profile picture opened by tapping a row's avatar.
    @State private var avatarPhoto: AvatarPhoto?
    @Namespace private var avatarZoom

    var body: some View {
        // Built once per redraw: it walks every thread, and the empty check,
        // toolbar, menu, selection bar and list all need it.
        let visible = visibleConversations
        NavigationStack(path: $path) {
            Group {
                if visible.isEmpty && archivedCount == 0 && !showingArchived {
                    emptyState
                } else {
                    list(visible)
                }
            }
            .appBackground()
            // The tab bar shows only on the list: not over a chat (the composer
            // sits there) nor in select mode (its action bar does). Set from
            // the path so it slides back as the pop starts.
            .toolbar(path.isEmpty && !isSelecting ? .visible : .hidden, for: .tabBar)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) { leadingToolbar(visible) }
                ToolbarItem(placement: .principal) { connectionBadge }
                ToolbarItem(placement: .primaryAction) {
                    if isSelecting {
                        Button {
                            let all = Set(visible.map(\.id))
                            selection = selection == all ? [] : all
                        } label: {
                            Text(selection.count == visible.count && !selection.isEmpty
                                 ? "Deselect All" : "Select All")
                        }
                    } else {
                        Button {
                            showCompose = true
                        } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        .accessibilityLabel(Text("New conversation"))
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isSelecting { selectionBar(visible) }
            }
            .alert(Text("Delete \(selection.count) chats?"), isPresented: $confirmBulkDelete) {
                Button("Delete", role: .destructive) {
                    for id in selection { store.deleteConversation(id) }
                    Log.ui.info("Deleted \(selection.count, privacy: .public) conversations")
                    endSelecting()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Messages in these chats will be removed from this device. This can't be undone.")
            }
            .fullScreenCover(item: $avatarPhoto) { photo in
                ZoomableImageViewer(url: photo.url, title: photo.title)
                    .navigationTransition(.zoom(sourceID: photo.id, in: avatarZoom))
            }
            .searchable(text: $searchText, prompt: Text("Search chats"))
            .navigationDestination(for: String.self) { conversationID in
                TextRoomView(conversationID: conversationID)
            }
            .sheet(isPresented: $showCompose) {
                NewConversationSheet { conversationID in
                    showCompose = false
                    open(conversationID)
                }
            }
            .alert("Delete conversation?",
                   isPresented: Binding(get: { conversationToDelete != nil },
                                        set: { if !$0 { conversationToDelete = nil } })) {
                Button("Delete", role: .destructive) {
                    if let target = conversationToDelete {
                        store.deleteConversation(target.id)
                        Log.ui.info("Conversation deleted by the user")
                    }
                    conversationToDelete = nil
                }
                Button("Cancel", role: .cancel) { conversationToDelete = nil }
            } message: {
                Text("Messages in this chat will be removed from this device. This can't be undone.")
            }
            .alert("Leave group?",
                   isPresented: Binding(get: { groupToLeave != nil },
                                        set: { if !$0 { groupToLeave = nil } })) {
                Button("Leave and Keep History") {
                    if let groupID = groupToLeave?.groupID {
                        Task { await kad.leaveGroup(groupID, keepHistory: true) }
                    }
                    groupToLeave = nil
                }
                Button("Leave and Delete History", role: .destructive) {
                    if let groupID = groupToLeave?.groupID {
                        Task { await kad.leaveGroup(groupID, keepHistory: false) }
                    }
                    groupToLeave = nil
                }
                Button("Cancel", role: .cancel) { groupToLeave = nil }
            } message: {
                Text("You'll stop receiving messages from this group. Do you want to keep the chat history?")
            }
            .alert("Block \(contactToBlock?.title ?? "")?",
                   isPresented: Binding(get: { contactToBlock != nil },
                                        set: { if !$0 { contactToBlock = nil } })) {
                       Button("Block", role:.destructive) {
                           if let phone = contactToBlock?.peerPhone {
                               kad.block(phone: phone)
                               Log.ui.info("Contact blocked from the chat preview")
                           }
                           contactToBlock = nil
                       }
                       Button("Cancel", role: .cancel) { contactToBlock = nil }
                   } message: {
                       Text("Their messages won't reach you. They aren't told that you blocked them.")
                   }
            
            .onAppear {
                NotificationService.shared.setBadge(store.totalUnreadCount)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openChat)) { note in
                guard let conversationID = note.userInfo?["conversationID"] as? String else { return }
                open(conversationID)
            }
        }
    }

    /// Counts the picked chats in select mode.
    private var title: Text {
        if isSelecting, !selection.isEmpty { return Text("\(selection.count) selected") }
        return showingArchived ? Text("Archived") : Text("Chats")
    }

    // MARK: Menu and selection

    @ViewBuilder
    private func leadingToolbar(_ visible: [ConversationSummary]) -> some View {
        if isSelecting {
            Button {
                endSelecting()
            } label: {
                Text("Done").fontWeight(.semibold)
            }
        } else {
            if showingArchived {
                Button {
                    withAnimation { showingArchived = false }
                } label: {
                    Image(systemName: "chevron.backward")
                }
                .accessibilityLabel(Text("Back to chats"))
            }

            Menu {
                Button {
                    withAnimation { isSelecting = true }
                    store.setSelectingChats(true)
                } label: {
                    Label("Select Chats", systemImage: "checkmark.circle")
                }
                .disabled(visible.isEmpty)

                Button {
                    kad.markAllRead()
                } label: {
                    Label("Read All", systemImage: "envelope.open")
                }
                .disabled(store.totalUnreadCount == 0)

                if !showingArchived {
                    Button {
                        withAnimation { showingArchived = true }
                    } label: {
                        Label("Archived Chats", systemImage: "archivebox")
                    }
                    .disabled(archivedCount == 0)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(Text("More"))
        }
    }

    /// The actions for the picked chats, floating where the tab bar was.
    private func selectionBar(_ visible: [ConversationSummary]) -> some View {
        let empty = selection.isEmpty
        let hasUnread = visible.contains { selection.contains($0.id) && $0.unread > 0 }
        return HStack(spacing: 0) {
            Button {
                store.setArchived(!showingArchived, for: Array(selection))
                endSelecting()
            } label: {
                SelectionLabel(title: showingArchived ? "Unarchive" : "Archive",
                               symbol: showingArchived ? "tray.and.arrow.up" : "archivebox",
                               color: Palette.ink)
            }
            .disabled(empty)

            Button {
                for id in selection { kad.markRead(conversationID: id) }
                endSelecting()
            } label: {
                SelectionLabel(title: "Read", symbol: "envelope.open", color: Palette.ink)
            }
            .disabled(empty || !hasUnread)

            Button(role: .destructive) {
                confirmBulkDelete = true
            } label: {
                SelectionLabel(title: "Delete", symbol: "trash", color: .red)
            }
            .disabled(empty)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .frame(maxWidth: 420)
        .glassCapsule()
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func endSelecting() {
        withAnimation {
            isSelecting = false
            selection = []
        }
        store.setSelectingChats(false)
    }

    private var archivedRow: some View {
        Button {
            withAnimation { showingArchived = true }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "archivebox.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 52)
                Text("Archived")
                    .font(.body.weight(.semibold))
                Spacer()
                if archivedUnread > 0 {
                    Text("\(archivedUnread)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Palette.violet, in: Capsule())
                }
                Text("\(archivedCount)")
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Archived chats, \(archivedCount)"))
    }

    // MARK: Navigation

    private func open(_ conversationID: String) {
        // Groups and 1:1 chats use the same destination.
        if path.last == conversationID { return }
        path = [conversationID]
    }

    // MARK: Rows

    private func list(_ visible: [ConversationSummary]) -> some View {
        List {
            if !showingArchived, !isSelecting, archivedCount > 0, searchText.isEmpty {
                archivedRow
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    .listRowBackground(Color.clear)
            }

            if visible.isEmpty, showingArchived {
                Text("No archived chats")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .listRowBackground(Color.clear)
            }

            ForEach(visible) { conversation in
                row(for: conversation)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button {
                        store.setArchived(!conversation.isArchived, for: [conversation.id])
                    } label: {
                        if conversation.isArchived {
                            Label("Unarchive", systemImage: "tray.and.arrow.up")
                        } else {
                            Label("Archive", systemImage: "archivebox")
                        }
                    }
                    .tint(.gray)

                    if conversation.unread > 0 {
                        Button {
                            kad.markRead(conversationID: conversation.id)
                        } label: {
                            Label("Read", systemImage: "envelope.open")
                        }
                        .tint(Palette.violet)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button {
                        conversationToDelete = conversation
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .tint(.red)

                    if let groupID = conversation.groupID,
                       store.group(id: groupID)?.isActive == true {
                        Button {
                            groupToLeave = conversation
                        } label: {
                            Label("Leave", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                        .tint(.orange)
                    } else if conversation.peerPhone != nil, !conversation.isBlocked {
                        Button {
                            contactToBlock = conversation
                        } label: {
                            Label("Block", systemImage: "hand.raised")
                        }
                        .tint(.orange)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// Opens the chat normally; in select mode the same tap toggles a checkmark.
    /// (A `List(selection:)` would swallow the taps that open chats.)
    @ViewBuilder
    private func row(for conversation: ConversationSummary) -> some View {
        // Tapping the avatar shows the profile picture instead of opening the
        // chat, when there is one and the list isn't selecting.
        let onTapAvatar: (() -> Void)? = isSelecting ? nil : conversation.avatarURL.map { url in
            { avatarPhoto = AvatarPhoto(id: conversation.id, url: url, title: conversation.title) }
        }
        let content = ChatListRow(conversation: conversation,
                                  presence: conversation.peerPhone.flatMap { kad.presenceMap[$0] },
                                  onTapAvatar: onTapAvatar,
                                  avatarZoom: avatarZoom)
        if isSelecting {
            let isSelected = selection.contains(conversation.id)
            Button {
                if isSelected {
                    selection.remove(conversation.id)
                } else {
                    selection.insert(conversation.id)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    content
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        } else {
            // Hidden link keeps the row free of the disclosure chevron.
            ZStack {
                NavigationLink(value: conversation.id) { EmptyView() }
                    .opacity(0)
                content
            }
            // Long-press: peek at the chat without opening it (and without
            // marking it read), with the row's actions underneath.
            .contextMenu {
                previewMenu(for: conversation)
            } preview: {
                ChatPreview(conversation: conversation, store: store)
            }
        }
    }

    @ViewBuilder
    private func previewMenu(for conversation: ConversationSummary) -> some View {
        Button {
            path.append(conversation.id)
        } label: {
            Label("Open", systemImage: "bubble.left.and.bubble.right")
        }

        if conversation.unread > 0 {
            Button {
                kad.markRead(conversationID: conversation.id)
            } label: {
                Label("Mark as Read", systemImage: "envelope.open")
            }
        }

        Button {
            store.setArchived(!conversation.isArchived, for: [conversation.id])
        } label: {
            if conversation.isArchived {
                Label("Unarchive", systemImage: "tray.and.arrow.up")
            } else {
                Label("Archive", systemImage: "archivebox")
            }
        }

        if let groupID = conversation.groupID,
           store.group(id: groupID)?.isActive == true {
            Button(role: .destructive) {
                groupToLeave = conversation
            } label: {
                Label("Leave Group", systemImage: "rectangle.portrait.and.arrow.right")
            }
        } else if conversation.peerPhone != nil, !conversation.isBlocked {
            Button(role: .destructive) {
                contactToBlock = conversation
            } label: {
                Label("Block", systemImage: "hand.raised")
            }
        }

        Button(role: .destructive) {
            conversationToDelete = conversation
        } label: {
            Label("Delete Chat", systemImage: "trash")
        }
    }

    // MARK: Connection badge

    @ViewBuilder
    private var connectionBadge: some View {
        switch kad.connectionState {
        case .online:
            EmptyView()
        case .connecting:
            Label {
                Text("Connecting…")
            } icon: {
                ProgressView().controlSize(.mini)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        case .offline:
            Label("Offline", systemImage: "network.slash")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .error(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(Palette.warn)
                .lineLimit(1)
        }
    }

    // MARK: Empty state

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No chats yet", systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text("Add someone by phone number, then start a chat. Everything you send is end-to-end encrypted.")
        } actions: {
            Button {
                showCompose = true
            } label: {
                Text("Start a chat")
                    .font(.body.weight(.semibold))
                    .frame(minHeight: 44)
                    .padding(.horizontal, 24)
            }
            .buttonStyle(.ink)
        }
    }

    // MARK: Derivation

    /// What the list shows: the archive or everything else.
    private var visibleConversations: [ConversationSummary] {
        conversations.filter { $0.isArchived == showingArchived }
    }

    private var archivedCount: Int {
        store.contacts.filter { $0.isArchived == true && store.messages[$0.phone]?.isEmpty == false }.count
            + store.groups.filter { $0.isArchived == true }.count
    }

    private var archivedUnread: Int {
        store.contacts.filter { $0.isArchived == true }.reduce(0) { $0 + store.unreadCount($1.phone) }
            + store.groups.filter { $0.isArchived == true }
                .reduce(0) { $0 + store.unreadCount(ConversationStore.conversationID(group: $1.id)) }
    }

    /// Single pass over the store: every thread plus every active group.
    private var conversations: [ConversationSummary] {
        var summaries: [ConversationSummary] = []
        var seenGroupConversations = Set<String>()

        for (conversationID, thread) in store.messages {
            let last = thread.last
            if let groupID = ConversationStore.groupID(from: conversationID) {
                guard let group = store.group(id: groupID) else { continue }
                seenGroupConversations.insert(conversationID)
                summaries.append(summary(for: group,
                                         conversationID: conversationID,
                                         last: last))
            } else {
                summaries.append(summary(forPeer: conversationID, last: last))
            }
        }

        // Groups with no messages yet still belong in the list.
        for group in store.groups {
            let conversationID = ConversationStore.conversationID(group: group.id)
            guard !seenGroupConversations.contains(conversationID) else { continue }
            summaries.append(summary(for: group, conversationID: conversationID, last: nil))
        }

        summaries.sort { $0.sortDate > $1.sortDate }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return summaries }
        return summaries.filter { $0.searchHaystack.localizedCaseInsensitiveContains(query) }
    }

    private func summary(forPeer phone: String, last: StoredMessage?) -> ConversationSummary {
        let contact = store.contact(for: phone)
        let title = contact?.displayName ?? phone
        return ConversationSummary(
            id: phone,
            title: title,
            avatarURL: contact?.avatarFilename.map { store.avatarURL($0) },
            isGroup: false,
            peerPhone: phone,
            groupID: nil,
            last: last,
            sortDate: last?.timestamp ?? contact?.addedAt ?? .distantPast,
            unread: store.unreadCount(phone),
            isBlocked: contact?.isBlocked ?? false,
            isArchived: contact?.isArchived ?? false,
            searchHaystack: [title, phone, last?.body ?? ""].joined(separator: " ")
        )
    }

    private func summary(for group: ChatGroup,
                         conversationID: String,
                         last: StoredMessage?) -> ConversationSummary {
        ConversationSummary(
            id: conversationID,
            title: group.name.isEmpty ? String(localized: "Group") : group.name,
            avatarURL: group.avatarFilename.map { store.avatarURL($0) },
            isGroup: true,
            peerPhone: nil,
            groupID: group.id,
            last: last,
            sortDate: last?.timestamp ?? group.createdAt,
            unread: store.unreadCount(conversationID),
            isBlocked: false,
            isArchived: group.isArchived ?? false,
            searchHaystack: [group.name, last?.body ?? ""].joined(separator: " ")
        )
    }
}

// MARK: - Row

/// A profile picture shown full screen from the chat list.
struct AvatarPhoto: Identifiable {
    let id: String      // conversationID, also the zoom transition's source
    let url: URL
    let title: String
}

struct ChatListRow: View {

    let conversation: ConversationSummary
    let presence: PresenceStatus?
    /// Set when the avatar should open the profile picture rather than the chat.
    var onTapAvatar: (() -> Void)? = nil
    var avatarZoom: Namespace.ID? = nil

    private var hasUnread: Bool { conversation.unread > 0 }

    var body: some View {
        HStack(spacing: 14) {
            avatar

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if conversation.isGroup {
                        Image(systemName: "person.2.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    Text(conversation.title)
                        .font(.body.weight(hasUnread ? .bold : .semibold))
                        .lineLimit(1)
                    if conversation.isBlocked {
                        Image(systemName: "hand.raised.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }

                Text(ConversationNaming.preview(conversation.last))
                    .font(.subheadline)
                    .foregroundStyle(hasUnread ? .primary : .secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 6) {
                if let last = conversation.last {
                    Text(ChatFormatters.listStamp(last.timestamp))
                        .font(.caption2)
                        .foregroundStyle(hasUnread ? Color.accentColor : Color(.tertiaryLabel))
                }
                if hasUnread {
                    Text(conversation.unread > 99 ? "99+" : "\(conversation.unread)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(Palette.violet, in: Capsule())
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityAddTraits(.isButton)
        .accessibilityActions {
            if let onTapAvatar {
                Button("View Profile Picture", action: onTapAvatar)
            }
        }
    }

    @ViewBuilder
    private var avatar: some View {
        let face = AvatarView(name: conversation.title,
                              imageURL: conversation.avatarURL,
                              size: 52)
        // The photo itself is the zoom's source, round, without the presence
        // dot, so the full-screen photo flies back into the circle.
        let picture = ZStack(alignment: .bottomTrailing) {
            if let avatarZoom, onTapAvatar != nil {
                face.avatarZoomSource(id: conversation.id, in: avatarZoom, size: 52)
            } else {
                face
            }
            if let presence {
                PresenceDot(status: presence)
            }
        }
        if let onTapAvatar {
            // Borderless, so only the avatar takes this tap and the rest of
            // the row still opens the chat.
            Button(action: onTapAvatar) { picture }
            .buttonStyle(.borderless)
        } else {
            picture
        }
    }

    private var accessibilityLabel: String {
        var parts = [conversation.isGroup ? String(localized: "Group, \(conversation.title)") : conversation.title]
        parts.append(ConversationNaming.preview(conversation.last))
        if let last = conversation.last {
            parts.append(ChatFormatters.listStamp(last.timestamp))
        }
        if hasUnread {
            parts.append(String(localized: "\(conversation.unread) unread"))
        }
        if let presence, !conversation.isGroup {
            parts.append(presence.label)
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - New conversation sheet

/// Laid out like the profile and a contact's card: the big two-line title,
/// a prominent glass New group tile beside an Add contact tile, the people
/// you talked to last, then everyone in one glass card, rising in turn.
struct NewConversationSheet: View {

    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    // Not observed: the store publishes on every message, and this sheet
    // only cares when the contact list changes (see `.onReceive` below).
    private let store = ConversationStore.shared
    @State private var searchText = ""
    @State private var showNewGroup = false
    @State private var showAddContact = false
    /// Unblocked contacts, sorted once per change to the list rather than
    /// on every redraw or keystroke.
    @State private var available: [Contact] = []
    @State private var recent: [Contact] = []
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Below this many contacts the Recent row would only repeat the list.
    private static let recentThreshold = 4
    private static let recentLimit = 8

    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let shown = query.isEmpty ? available : available.filter {
            $0.displayName.localizedCaseInsensitiveContains(query) || $0.phone.contains(query)
        }

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    hero.rise(0, revealed)
                    tiles.rise(1, revealed)
                    if query.isEmpty && !recent.isEmpty {
                        Group {
                            sectionLabel(String(localized: "Recent"))
                            recentRow(recent)
                        }
                        .rise(2, revealed)
                    }
                    if !available.isEmpty {
                        sectionLabel(query.isEmpty
                                     ? String(localized: "All contacts · \(available.count)")
                                     : String(localized: "Results · \(shown.count)"))
                            .rise(3, revealed)
                    }
                    contactCard(shown, hasContacts: !available.isEmpty)
                        .rise(3, revealed)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .appBackground()
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if reduceMotion { revealed = true; return }
                try? await Task.sleep(for: .milliseconds(100))
                withAnimation { revealed = true }
            }
            .onReceive(store.$contacts) { contacts in
                available = contacts
                    .filter { $0.isSaved && !$0.isBlocked }
                    .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
                recent = available.count >= Self.recentThreshold ? recentContacts(available) : []
            }
            .searchable(text: $searchText, prompt: Text("Search contacts"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .navigationDestination(isPresented: $showNewGroup) {
                NewGroupView { group in
                    onPick(ConversationStore.conversationID(group: group.id))
                }
            }
            .sheet(isPresented: $showAddContact) {
                ContactAddView()
            }
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Its own key: Portuguese needs "Nova conversa" but "Novo grupo".
            Text(String(localized: "New (chat)", defaultValue: "New"))
                .foregroundStyle(Palette.ink)
            Text("chat")
                .foregroundStyle(Palette.muted)
        }
        .font(.system(size: 40, weight: .bold))
        .tracking(-1)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("New conversation"))
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Tiles

    private var tiles: some View {
        HStack(spacing: 12) {
            Button { showNewGroup = true } label: {
                tile(String(localized: "New group"), symbol: "person.3.fill", prominent: true)
            }
            .buttonStyle(.plain)

            Button { showAddContact = true } label: {
                tile(String(localized: "Add contact"), symbol: "person.crop.circle.badge.plus", prominent: false)
            }
            .buttonStyle(.plain)
        }
        .fixedSize(horizontal: false, vertical: true)
        // Rendered together, like the profile's tiles.
        .glassGroup(spacing: 4)
    }

    /// The profile's big glass tile; `prominent` tints the screen's main one.
    private func tile(_ title: String, symbol: String, prominent: Bool) -> some View {
        VStack(alignment: .leading) {
            Image(systemName: symbol).font(.title2)
            Spacer(minLength: 12)
            Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(Palette.ink)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
        .glassPill(cornerRadius: 24, interactive: true, tint: prominent ? .glassProminent : nil)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: Recent

    /// Contacts with a 1:1 thread, latest message first.
    private func recentContacts(_ available: [Contact]) -> [Contact] {
        let dated = available.compactMap { contact -> (Contact, Date)? in
            guard let last = store.lastMessage(ConversationStore.conversationID(peer: contact.phone))
            else { return nil }
            return (contact, last.timestamp)
        }
        return dated.sorted { $0.1 > $1.1 }.prefix(Self.recentLimit).map(\.0)
    }

    private func recentRow(_ recent: [Contact]) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(recent) { contact in
                    Button { pick(contact) } label: {
                        VStack(spacing: 6) {
                            AvatarView(name: contact.displayName,
                                       imageURL: avatarURL(contact),
                                       size: 56)
                            Text(firstName(contact.displayName))
                                .font(.caption)
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                        }
                        .frame(width: 64)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(contact.displayName))
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: All contacts

    @ViewBuilder
    private func contactCard(_ shown: [Contact], hasContacts: Bool) -> some View {
        if shown.isEmpty {
            Text(hasContacts
                 ? String(localized: "No contacts match “\(query)”.")
                 : String(localized: "No contacts yet. Add someone to start chatting."))
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPill(cornerRadius: 20)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, contact in
                    if index > 0 {
                        Rectangle()
                            .fill(Palette.hairline)
                            .frame(height: 1)
                            .padding(.leading, 66)
                    }
                    contactRow(contact)
                }
            }
            .glassPill(cornerRadius: 20)
        }
    }

    private func contactRow(_ contact: Contact) -> some View {
        Button { pick(contact) } label: {
            HStack(spacing: 12) {
                AvatarView(name: contact.displayName, imageURL: avatarURL(contact), size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(contact.displayName)
                        .font(.body)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if contact.displayName != contact.phone {
                        Text(contact.phone)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Palette.muted)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    // MARK: Helpers

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 4)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private func avatarURL(_ contact: Contact) -> URL? {
        contact.avatarFilename.map { store.avatarURL($0) }
    }

    private func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    private func pick(_ contact: Contact) {
        onPick(ConversationStore.conversationID(peer: contact.phone))
    }
}

#Preview {
    ChatListView()
}
