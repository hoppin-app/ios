//
//  TextRoomView.swift
//  HopChat-1
//
//  One conversation — 1:1 or group, same view. Identified only by its
//  `conversationID` (a phone number, or "group:<uuid>").
//
//  Security surface, which is the point of this screen:
//   • An unacknowledged key change for any participant pins a `KeyChangeBanner`
//     above the composer and disables sending, because the service will throw
//     `keyChangeUnacknowledged` anyway — better to say so than to fail silently.
//   • `isEncryptionReady(for:)` false → an explicit "can't encrypt yet" state
//     rather than messages that quietly never leave.
//   • `connectionState != .online` → an offline note; messages still queue.
//

import SwiftUI
import UIKit

// MARK: - Row model

private enum ChatRowItem: Identifiable {
    case day(Date)
    case message(StoredMessage)
    /// Photos sent together, shown as one card stack.
    case album([StoredMessage])

    var id: String {
        switch self {
        case .day(let date):     return "day-\(Int(date.timeIntervalSince1970))"
        case .message(let msg):  return msg.id
        case .album(let photos): return photos[0].id
        }
    }
}

// MARK: - View

struct TextRoomView: View {

    let conversationID: String

    init(conversationID: String) {
        self.conversationID = conversationID
    }

    /// Convenience for callers that already have the contact in hand.
    init(contact: Contact) {
        self.conversationID = ConversationStore.conversationID(peer: contact.phone)
    }

    @StateObject private var store = ConversationStore.shared
    @StateObject private var kad = KademliaService.shared
    @ObservedObject private var trust = TrustStore.shared

    @State private var fullScreenPhotos: PhotoViewerItem?
    /// The contact or group card over the chat. Pass it on, don't read it in
    /// this view's body: that would redraw the whole chat with the card.
    @State private var cards = ChatCards()
    /// A group member whose card is open, from tapping their photo.
    @State private var memberCard: Contact?
    @State private var showSaveContact = false
    @State private var canAskForContacts = PhoneBook.canAsk
    @State private var canReadContacts = PhoneBook.canRead
    @State private var contactName = ""
    @State private var saveContactError: String?
    @State private var voiceSendError: String?
    @State private var savingContact = false
    /// Lets the header avatar fly into the contact panel.
    @Namespace private var contactAvatar
    /// Lets a photo zoom out of its bubble into the full-screen viewer.
    @Namespace private var photoZoom
    @State private var pendingDeleteForEveryone: StoredMessage?

    @State private var reply = ReplyState()

    @State private var swipe = MessageSwipe()
    @State private var scrollTarget: String?
    /// Which card is in front of each photo stack, by the stack's row id.
    @State private var albumFront: [String: Int] = [:]
    @State private var fluid = FluidScrollModel()
    /// What the jump-to-latest button needs to know. Only the button reads
    /// it, so scrolling past the threshold redraws the button, not the chat.
    @State private var jump = JumpButtonState()
    /// The whole thread fits on screen. Short threads stay pinned to the
    /// top; only a thread that overflows is kept scrolled to its newest end.
    @State private var threadFits = false
    /// Read only inside scroll callbacks and never drawn, so they live
    /// outside SwiftUI state: flipping them must not redraw the chat.
    @State private var scrollFlags = ScrollFlags()
    /// The thread's rows, worked out once per change to its messages.
    @State private var layoutCache = ThreadLayoutCache()
    /// Every jump to the newest (or oldest) message. Scrolling to an edge
    /// works even when the lazy list has only estimated the rows in between,
    /// where scrolling to the bottom marker by id did nothing.
    @State private var scrollPosition = ScrollPosition()
    /// Translated messages the user flipped back to the original text.
    @State private var showingOriginal: Set<String> = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    @Environment(\.dismiss) private var dismiss
    
    private static let replyThreshold: CGFloat = 56
    private static let replyMaxOffset: CGFloat = 80
    private static let timeRevealWidth: CGFloat = 72
    private static let bottomID = "thread-bottom"
    private static let topID = "thread-top"
    /// How far up (in points) before the jump-to-latest button appears.
    private static let jumpButtonThreshold: CGFloat = 400

    // MARK: Derived state

    private var isGroup: Bool { ConversationStore.groupID(from: conversationID) != nil }
    private var group: ChatGroup? {
        ConversationStore.groupID(from: conversationID).flatMap { store.group(id: $0) }
    }
    private var contact: Contact? {
        isGroup ? nil : store.contact(for: conversationID)
    }

    /// The person behind a 1:1 chat for the header card. Someone you never
    /// saved may have no record, so they get an unsaved stand-in and the card
    /// offers "Add as Contact".
    private var cardContact: Contact? {
        guard !isGroup else { return nil }
        return contact ?? Contact(phone: conversationID, name: conversationID, isPendingContact: true)
    }

    private var messages: [StoredMessage] {
        store.messages[conversationID] ?? []
    }

    private var participants: [String] {
        if let group { return group.members.filter { $0 != kad.myPhone } }
        return [conversationID]
    }

    /// Participants whose signing key changed and the user hasn't reviewed.
    private var keyChangePhones: [String] {
        participants.filter { trust.pendingKeyChanges.contains($0) }
    }

    private var isEncryptionReady: Bool {
        #if DEBUG
        // Screenshot contacts are made up and have no keys to verify.
        if DemoContent.isRequested { return true }
        #endif
        return kad.isEncryptionReady(for: conversationID)
    }

    private var isSendBlocked: Bool {
        !keyChangePhones.isEmpty || (isGroup && group?.isActive != true) || contact?.isBlocked == true
    }

    private var title: String {
        ConversationNaming.title(for: conversationID, store: store)
    }

    private var subtitle: String? {
        if let group {
            return group.isActive
                ? String(localized: "\(group.members.count) members")
                : String(localized: "You left this group")
        }
        return kad.presenceMap[conversationID]?.label
    }

    /// Incoming group messages that open a run: the first from a sender
    /// after someone else spoke or a new day began. Only these carry the
    /// sender's name and photo; the rest of the run sits under them.
    private static func runStarts(in messages: [StoredMessage], isGroup: Bool) -> Set<String> {
        guard isGroup else { return [] }
        var out: Set<String> = []
        var previous: StoredMessage?
        let calendar = Calendar.current
        for message in messages {
            let sameRun = previous.map {
                $0.fromPhone == message.fromPhone
                    && $0.isFromMe == message.isFromMe
                    && calendar.isDate($0.timestamp, inSameDayAs: message.timestamp)
            } ?? false
            if !message.isFromMe && !sameRun { out.insert(message.id) }
            previous = message
        }
        return out
    }

    private static func rows(for messages: [StoredMessage]) -> [ChatRowItem] {
        var out: [ChatRowItem] = []
        var lastDay: Date?
        let calendar = Calendar.current
        var photos: [StoredMessage] = []
        func flushPhotos() {
            if photos.count > 1 {
                out.append(.album(photos))
            } else if let photo = photos.first {
                out.append(.message(photo))
            }
            photos = []
        }
        for message in messages {
            let day = calendar.startOfDay(for: message.timestamp)
            if lastDay != day {
                flushPhotos()
                out.append(.day(day))
                lastDay = day
            }
            if canStack(message) {
                if let last = photos.last,
                   !belongTogether(last, message) || photos.count >= albumMaxPhotos {
                    flushPhotos()
                }
                photos.append(message)
            } else {
                flushPhotos()
                out.append(.message(message))
            }
        }
        flushPhotos()
        return out
    }

    /// Longest gap between photos that still counts as one batch: a batch
    /// goes out one photo after another, seconds apart.
    private static let albumGap: TimeInterval = 10
    private static let albumMaxPhotos = 10

    /// A plain photo, with no reply quote, can join a stack.
    private static func canStack(_ message: StoredMessage) -> Bool {
        message.kind == .image && !message.isDeleted
            && message.imageFilename != nil && message.replyToID == nil
    }

    private static func belongTogether(_ a: StoredMessage, _ b: StoredMessage) -> Bool {
        a.isFromMe == b.isFromMe && a.fromPhone == b.fromPhone
            && b.timestamp.timeIntervalSince(a.timestamp) <= albumGap
    }

    /// Rows, group runs, sender changes and which stack each photo sits in,
    /// from one pass each over the thread. Cached: every redraw used to redo
    /// them all, and the sender changes once per row.
    private var layout: ThreadLayout {
        let messages = messages
        let isGroup = isGroup
        return layoutCache.layout(for: messages, isGroup: isGroup) {
            let rows = Self.rows(for: messages)
            var albumIDs: [String: String] = [:]
            for case .album(let photos) in rows {
                for photo in photos { albumIDs[photo.id] = photos[0].id }
            }
            return ThreadLayout(rows: rows,
                                runStarts: Self.runStarts(in: messages, isGroup: isGroup),
                                senderChanges: Self.senderChanges(in: messages),
                                albumIDs: albumIDs)
        }
    }

    /// Reachable directly on the local network right now.
    private var allParticipantsNearby: Bool {
        !participants.isEmpty && participants.allSatisfy { kad.presenceMap[$0] == .online }
    }

    private var anyParticipantNearby: Bool {
        participants.contains { kad.presenceMap[$0] == .online }
    }

    private var isTyping: Bool { kad.typingPeers.contains(conversationID) }

    // MARK: Body

    var body: some View {
        messageList
        // The composer floats over the thread, Messages style: the messages
        // scroll on under the glass.
        .modifier(BottomBar {
            VStack(spacing: 8) {
                banners
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                ChatComposer(isSendBlocked: isSendBlocked,
                             blockedReason: blockedReason,
                             placeholder: String(localized: "Message"),
                             reply: reply,
                             onCancelReply: { withAnimation(.snappy) { reply.preview = nil } },
                             scrollToMessage: { scrollTarget = $0 },
                             conversationLanguage: translateLanguage,
                             onSend: send,
                             onImage: sendImage,
                             onAudio: sendAudio,
                             onTyping: notifyTyping)
            }
        })
        .appBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for:.navigationBar)
        .modifier(ChatCardPanels(cards: cards,
                                 contact: cardContact,
                                 groupID: group?.id,
                                 namespace: contactAvatar))
        .fullScreenCover(item: $fullScreenPhotos) { item in
            FullScreenImageViewer(urls: item.urls,
                                  startIndex: item.startIndex,
                                  onPageChange: { index in
                                      // The stack follows, so closing zooms
                                      // back into the photo being viewed.
                                      if let albumID = item.albumID { albumFront[albumID] = index }
                                  })
                .navigationTransition(.zoom(sourceID: item.sourceID, in: photoZoom))
        }
        .sheet(item: $memberCard) { ContactDetailSheet(contact: $0) }
        .alert("Delete for everyone?",
               isPresented: Binding(get: { pendingDeleteForEveryone != nil },
                                    set: { if !$0 { pendingDeleteForEveryone = nil } })) {
            Button("Delete", role: .destructive) {
                if let message = pendingDeleteForEveryone {
                    Task { await kad.deleteForEveryone(messageID: message.id,
                                                       conversationID: conversationID) }
                }
                pendingDeleteForEveryone = nil
            }
            Button("Cancel", role: .cancel) { pendingDeleteForEveryone = nil }
        } message: {
            Text("Everyone in this chat will see that the message was deleted.")
        }
        .alert("Save Contact", isPresented: $showSaveContact) {
            TextField("Name (optional)", text: $contactName)
            Button("Save") {
                Task { await saveContact() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Save this person to your hoppin contacts.")
        }
        .alert("Couldn't add this contact.",
               isPresented: Binding(get: { saveContactError != nil },
                                    set: { if !$0 { saveContactError = nil } })) {
            Button("Done") { saveContactError = nil }
        } message: {
            Text(saveContactError ?? "")
        }
        .alert("Couldn't send voice message",
               isPresented: Binding(get: { voiceSendError != nil },
                                    set: { if !$0 { voiceSendError = nil } })) {
            Button("Done") { voiceSendError = nil }
        } message: {
            Text(voiceSendError ?? "")
        }
        .onAppear {
            NotificationService.shared.activeConversationID = conversationID
            kad.markRead(conversationID: conversationID)
            Task { await kad.translateMissing(in: conversationID) }
            // Keeps a Wi-Fi Aware link to their iPhone, if it's paired.
            if !isGroup { kad.nearbyChatOpened(conversationID) }
        }
        .onDisappear {
            if !isGroup { kad.nearbyChatClosed(conversationID) }
            if NotificationService.shared.activeConversationID == conversationID {
                NotificationService.shared.activeConversationID = nil
            }
        }
        .onChange(of: group?.id) { previous, current in
            if previous != nil && current == nil { dismiss() }
        }
        .onChange(of: messages.count) { _, _ in
            // New mail while the thread is open counts as read.
            kad.markRead(conversationID: conversationID)
        }
    }


    // MARK: Translate menu

    private var translateLanguage: String? {
        store.translateLanguage(for: conversationID)
    }

    private var translateMenu: some View {
        Menu {
            Picker(selection: Binding(
                get: { translateLanguage },
                set: { language in
                    showingOriginal.removeAll()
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
            Image(systemName: "translate")
                .symbolVariant(translateLanguage == nil ? .none : .circle.fill)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(Text("Auto-translate"))
        .accessibilityValue(Text(translateLanguage.map { TranslateLanguage.name(for: $0) }
                                 ?? String(localized: "Off")))
    }

    // MARK: Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .top) {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        Color.clear
                            .frame(height: 0)
                            .id(Self.topID)

                        if messages.isEmpty {
                            emptyThread
                        }

                        let layout = layout
                        ForEach(layout.rows) { row in
                            switch row {
                            case .day(let date):
                                DaySeparator(date: date)
                            case .message(let message):
                                swipeableRow(for: message,
                                             startsRun: layout.runStarts.contains(message.id))
                                .sendHop(isNew: isFreshSend(message))
                                .padding(.top, layout.senderChanges.contains(message.id) ? 10 : 0)
                                    .fluidScrollRow(fluid)
                                    .id(message.id)
                            case .album(let photos):
                                albumRow(for: photos,
                                         startsRun: layout.runStarts.contains(photos[0].id))
                                .sendHop(isNew: photos.contains(where: isFreshSend))
                                .padding(.top, layout.senderChanges.contains(photos[0].id) ? 10 : 0)
                                    .fluidScrollRow(fluid)
                                    .id(row.id)
                            }
                        }

                        if isTyping {
                            TypingBubble(name: isGroup ? nil : title)
                                .fluidScrollRow(fluid)
                                .id("typing")
                        }

                        Color.clear
                            .frame(height: 1)
                            .id(Self.bottomID)
                            .onScrollVisibilityChange(threshold: 0.01) { visible in
                                withAnimation(.snappy) { jump.isEndVisible = visible }
                            }
                    }
                    .padding(.vertical, 12)
                    .frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
                }
                .scrollPosition($scrollPosition)
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                // Keeping the bottom in place on a size change (keyboard,
                // banner, sheet) is right for a long thread, but it pushed a
                // short one down and left a gap above it.
                .defaultScrollAnchor(threadFits ? .top : .bottom, for: .sizeChanges)
                .fluidScrollSource(fluid, enabled: !reduceMotion)
                .scrollDismissesKeyboard(.interactively)
                .onScrollGeometryChange(for: Bool.self) { geo in
                    // visibleRect is the scroll view's bounds in content
                    // space; containerSize is not, once a safe-area bar
                    // floats over the thread (iOS 26 leaves the bar out).
                    let distanceFromBottom = geo.contentSize.height + geo.contentInsets.bottom
                        - geo.visibleRect.maxY
                    return distanceFromBottom > Self.jumpButtonThreshold
                } action: { _, away in
                    withAnimation(.snappy) { jump.isAwayFromBottom = away }
                }
                .onScrollGeometryChange(for: ThreadFit.self) { geo in
                    let visible = geo.visibleRect.height - geo.contentInsets.top - geo.contentInsets.bottom
                    let distanceFromBottom = geo.contentSize.height + geo.contentInsets.bottom
                        - geo.visibleRect.maxY
                    return ThreadFit(fits: geo.contentSize.height <= visible + 1,
                                     offTop: abs(geo.contentOffset.y + geo.contentInsets.top) > 1,
                                     bottomInset: geo.contentInsets.bottom.rounded(),
                                     nearBottom: distanceFromBottom < 40)
                } action: { old, new in
                    if threadFits != new.fits { threadFits = new.fits }
                    if new.nearBottom {
                        scrollFlags.followsBottom = true
                    } else if !scrollFlags.isIdle {
                        // The reader scrolled away from the newest message.
                        scrollFlags.followsBottom = false
                    }
                    if old.bottomInset != new.bottomInset, !new.fits,
                       scrollFlags.followsBottom || old.fits, scrollFlags.isIdle {
                        // The floating composer changes the insets, not the
                        // size (keyboard, reply bar, banner), so the size
                        // anchor doesn't fire: keep the newest message in view.
                        // Never mid-scroll, or it yanks the thread away from
                        // the reader's finger.
                        // Not animated here: an opening bar already changes
                        // the inset on every frame. Starting an animation on
                        // each of them left the messages chasing the bar.
                        scrollPosition.scrollTo(edge: .bottom)
                    } else if new.fits, new.offTop, scrollFlags.isIdle {
                        // A short thread got pushed off the top: put it back.
                        withAnimation(.easeOut(duration: 0.2)) {
                            scrollPosition.scrollTo(edge: .top)
                        }
                    } else if old.fits, !new.fits {
                        // Just grew past the screen (a new message): show the end.
                        withAnimation(.easeOut(duration: 0.2)) {
                            scrollPosition.scrollTo(edge: .bottom)
                        }
                    }
                }
                .onScrollPhaseChange { _, phase in
                    // Our own animated scrolls count as idle: only the
                    // reader's finger (or its fling) must not be fought.
                    scrollFlags.isIdle = !(phase == .tracking || phase == .interacting
                                           || phase == .decelerating)
                    if phase == .interacting { scrollFlags.hasScrolled = true }
                }
                .overlay(alignment: .bottomTrailing) {
                    JumpToLatestButton(state: jump) {
                        withAnimation(.easeOut(duration: 0.3)) {
                            scrollPosition.scrollTo(edge: .bottom)
                        }
                    }
                }
                .task(id: conversationID) {
                    await Task.yield()
                    scrollToBottom()
                    try? await Task.sleep(for: .milliseconds(150))
                    // On a cold first load this can run late, after the
                    // reader has started scrolling: leave them where they are.
                    guard !scrollFlags.hasScrolled else { return }
                    scrollToBottom()
                }
                .onChange(of: messages.last?.id) { _, id in
                    // At the bottom already, the .sizeChanges anchor keeps the
                    // newest message in view. Scrolling again on top of it
                    // overshot and slid back on every send.
                    guard id != nil, !scrollFlags.followsBottom else { return }
                    withAnimation(.easeOut(duration: 0.2)) { scrollToBottom() }
                }
                .onChange(of: scrollTarget) { _, id in
                    guard let id else { return }
                    // A photo inside a stack scrolls to the stack.
                    let rowID = layout.albumIDs[id] ?? id
                    withAnimation { proxy.scrollTo(rowID, anchor: .center) }
                    scrollTarget = nil
                }
                .onChange(of: isTyping) { _, typing in
                    if typing { scrollToBottom() }
                }
                .modifier(TopBar {
                    ChatHeader(title: title,
                               subtitle: subtitle,
                               avatarURL: ConversationNaming.avatarURL(for: conversationID, store: store),
                               onBack: { dismiss() },
                               onTapTitle: {
                                   if isGroup {
                                       withAnimation(.contactBloom) { cards.group = true }
                                   } else if cardContact != nil {
                                       withAnimation(.contactBloom) { cards.contact = true }
                                   }
                               },
                               avatarNamespace: contactAvatar,
                               cards: cards){translateMenu}
                })
            }
        }
    }
    
    /// Scrolls to the newest message, but only when the thread is longer than
    /// the screen: on a short thread it would push the messages down.
    /// A message I sent a moment ago, while following the newest message:
    /// its row hops in (SendHop.swift). Messages are dated with
    /// ServerClock.now() when made, so this uses the same clock. Older
    /// messages, incoming ones, and rows rebuilt later never hop.
    private func isFreshSend(_ message: StoredMessage) -> Bool {
        message.isFromMe
            && scrollFlags.followsBottom
            && ServerClock.now().timeIntervalSince(message.timestamp) < 1.5
    }

    private func scrollToBottom() {
        guard !threadFits else { return }
        scrollPosition.scrollTo(edge: .bottom)
    }

    private static func senderChanges(in messages: [StoredMessage]) -> Set<String> {
        var out: Set<String> = []
        var previous: StoredMessage?
        for message in messages {
            if let previous, previous.isFromMe != message.isFromMe
                || previous.fromPhone != message.fromPhone {
                out.insert(message.id)
            }
            previous = message
        }
        return out
    }

    private func bubble(for message: StoredMessage, startsRun: Bool,
                        album: PhotoAlbum? = nil, showsFooter: Bool? = nil) -> some View {
        let showsSender = isGroup && !message.isFromMe
        let name = showsSender ? ConversationNaming.name(for: message.fromPhone, store: store) : nil
        return ChatMessageBubble(
            message: message,
            senderName: startsRun ? name : nil,
            senderAccessibilityName: name,
            leadingAvatar: !showsSender ? nil
                : startsRun ? .photo(name: name ?? "",
                                     url: ConversationNaming.avatarURL(forPhone: message.fromPhone, store: store))
                : .gap,
            imageURL: message.imageFilename.map { store.imageURL($0) },
            audioURL: message.audioFilename.map { store.audioURL($0) },
            replyPreview: message.replyToID.map { replyPreview(for: $0) },
            showsFooter: showsFooter ?? (message.id == messages.last?.id),
            showsOriginal: showingOriginal.contains(message.id),
            isOffline: isOffline,
            onTapImage: { url in
                if let album, let index = album.urls.firstIndex(of: url) {
                    fullScreenPhotos = PhotoViewerItem(urls: album.urls, startIndex: index,
                                                       sourceID: album.zoomID, albumID: album.zoomID)
                } else {
                    fullScreenPhotos = PhotoViewerItem(urls: [url], startIndex: 0,
                                                       sourceID: url, albumID: nil)
                }
            },
            imageTransition: photoZoom,
            onRetry: { retry(message) },
            onTapReply: { scrollTarget = $0 },
            onTapAvatar: { openMemberCard(message.fromPhone) },
            album: album,
            reply: reply
        )
        .contextMenu { menu(for: message) }
    }

    /// A bubble plus both swipe behaviours. The reply arrow sits behind the
    /// bubble and fades in as it's dragged right; the time label waits just
    /// past the trailing edge and slides in as the whole row moves left.
    private func swipeableRow(for message: StoredMessage, startsRun: Bool) -> some View {
        SwipeableRow(messageID: message.id,
                     swipe: swipe,
                     replyThreshold: Self.replyThreshold,
                     timeRevealWidth: Self.timeRevealWidth) {
            bubble(for: message, startsRun: startsRun)
        } time: {
            revealedTime(for: message)
        }
        .contentShape(Rectangle())
        .gesture(HorizontalPanGesture(
            onChange: { dragChanged($0, on: message) },
            onEnd: { dragEnded($0, on: message) }
        ))
        .accessibilityAction(named: Text("Reply")) { startReply(to: message) }
    }

    /// A stack of photos sent together. The stack takes horizontal swipes
    /// itself, so the row has no swipe-to-reply; Reply and the rest act on
    /// the card in front, from the context menu.
    private func albumRow(for photos: [StoredMessage], startsRun: Bool) -> some View {
        let id = photos[0].id
        let frontBinding = Binding<Int>(
            get: { min(albumFront[id] ?? 0, photos.count - 1) },
            set: { albumFront[id] = $0 }
        )
        let front = photos[frontBinding.wrappedValue]
        let album = PhotoAlbum(urls: photos.compactMap { $0.imageFilename.map { store.imageURL($0) } },
                               front: frontBinding,
                               zoomID: id)
        return SwipeableRow(messageID: id, swipe: swipe, replyThreshold: Self.replyThreshold, timeRevealWidth: Self.timeRevealWidth) {
            bubble(for: front, startsRun: startsRun,
                   album: album,
                   showsFooter: photos.contains { $0.id == messages.last?.id})
        } time: {
            revealedTime(for: front)
        }
        .accessibilityAction (named: Text("Reply")) {startReply(to: front)}
    }

    private func revealedTime(for message: StoredMessage) -> some View {
        HStack(spacing: 3) {
            Text(ChatFormatters.time(message.timestamp))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            RouteIcon(route: message.route).font(.system(size: 8))
            if message.isFromMe {
                MessageStatusIcon(status: message.status)
                    .font(.system(size: 8))
            }
        }
        .accessibilityHidden(true)
    }

    private func canReply(to message: StoredMessage) -> Bool {
        !message.isDeleted && message.kind != .system && !isSendBlocked
    }

    private func dragChanged(_ x: CGFloat, on message: StoredMessage) {
        if x < 0 {
            // Left: rubber-band past the reveal width.
            let pull = -x
            let width = Self.timeRevealWidth
            swipe.timeReveal = pull <= width ? pull : width + (pull - width) * 0.15
            swipe.replyOffset = 0
        } else {
            swipe.timeReveal = 0
            guard canReply(to: message) else { return }
            let damped = x <= Self.replyThreshold ? x : Self.replyThreshold + (x - Self.replyThreshold) * 0.3
            let newOffset = min(damped, Self.replyMaxOffset)
            if swipe.replyOffset < Self.replyThreshold, newOffset >= Self.replyThreshold {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            swipe.replyID = message.id
            swipe.replyOffset = newOffset
        }
    }

    private func dragEnded(_ x: CGFloat, on message: StoredMessage) {
        let triggered = swipe.replyID == message.id && swipe.replyOffset >= Self.replyThreshold
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            swipe.replyOffset = 0
            swipe.timeReveal = 0
        }
        if triggered { startReply(to: message) }
    }

    private func startReply(to message: StoredMessage) {
        guard canReply(to: message) else { return }
        withAnimation(.snappy) { reply.preview = replyPreview(for: message.id) }
    }

    private func replyPreview(for id: String) -> ReplyPreview {
        guard let original = messages.first(where: { $0.id == id }), !original.isDeleted else {
            return ReplyPreview(messageID: id,
                                author: "",
                                snippet: String(localized: "Original message unavailable"),
                                isImage: false,
                                isMissing: true)
        }
        let author = original.isFromMe
            ? String(localized: "You")
            : ConversationNaming.name(for: original.fromPhone, store: store)
        let isImage = original.kind == .image
        return ReplyPreview(messageID: id,
                            author: author,
                            snippet: isImage ? String(localized: "Photo")
                                : original.kind == .audio ? String(localized: "Voice message")
                                : (original.translatedBody ?? original.body),
                            isImage: isImage,
                            isMissing: false)
    }

    @ViewBuilder
    private func menu(for message: StoredMessage) -> some View {
        if canReply(to: message) {
            Button {
                startReply(to: message)
            } label: {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }
        }

        if !message.isDeleted, message.kind == .text, !message.body.isEmpty {
            Button {
                UIPasteboard.general.string = showingOriginal.contains(message.id)
                    ? message.body
                    : (message.translatedBody ?? message.body)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
        }

        if message.translatedBody != nil, !message.isDeleted {
            let original = showingOriginal.contains(message.id)
            Button {
                if original {
                    showingOriginal.remove(message.id)
                } else {
                    showingOriginal.insert(message.id)
                }
            } label: {
                Label(original ? "Show translation" : "Show original",
                      systemImage: "character.bubble")
            }
        }

        if message.isFromMe, message.status == .failed {
            Button {
                retry(message)
            } label: {
                Label("Retry", systemImage: "arrow.clockwise")
            }
        }

        Button(role: .destructive) {
            store.deleteMessageLocally(messageID: message.id, conversationID: conversationID)
        } label: {
            Label("Delete for me", systemImage: "trash")
        }

        if message.isFromMe, !message.isDeleted {
            Button(role: .destructive) {
                pendingDeleteForEveryone = message
            } label: {
                Label("Delete for everyone", systemImage: "trash.slash")
            }
        }
    }

    private var emptyThread: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Messages here are end-to-end encrypted.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text("Say hello to start the conversation.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .padding(.top, 48)
        .padding(.bottom, 24)
    }

    // MARK: Banners

    @ViewBuilder
    private var banners: some View {
        if let phone = keyChangePhones.first {
            KeyChangeBanner(
                phone: ConversationNaming.name(for: phone, store: store),
                onVerify: {
                    if isGroup {
                        withAnimation(.contactBloom) { cards.group = true }
                    } else {
                        withAnimation(.contactBloom) { cards.contact = true }
                    }
                },
                onAccept: {
                    Task { await kad.acceptKeyChange(phone: phone) }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 16)
        } else if !isEncryptionReady {
            inlineNote(icon: "lock.trianglebadge.exclamationmark",
                       text: String(localized: "Can't encrypt yet: verifying \(title)'s keys."),
                       tint: Palette.warn)
        } else if isOffline {
            if allParticipantsNearby {
                inlineNote(icon: RouteSymbol.localNetwork,
                           text: String(localized: "Sending directly (P2P)."),
                           tint: .secondary)
            } else if anyParticipantNearby {
                inlineNote(icon: "network.slash",
                           text: String(localized: "No internet: nearby members get messages now, the rest when you're back online."),
                           tint: .secondary)
            } else if hasPendingMedia {
                // Text can hop over the mesh; a photo cannot, so say so once
                // here rather than leaving it sitting on "Sending".
                inlineNote(icon: "photo.badge.exclamationmark",
                           text: String(localized: "Photos and voice messages need Wi-Fi or mobile data. They'll send when you're back online."),
                           tint: .secondary)
            } else if MeshNode.shared.isRunning {
                inlineNote(icon: RouteSymbol.mesh, text: String(localized: "No internet. With Bluetooth on, your texts can still go through phones nearby."), tint: .secondary)
            } else {
                inlineNote(icon: "network.slash",
                           text: String(localized: "Messages will send when you're back online."),
                           tint: .secondary)
            }
        }
        if let contact, !contact.isSaved, messages.contains(where: { !$0.isFromMe }) {
            Button {
                contactName = contact.phoneBookName ?? contact.profileName ?? ""
                showSaveContact = true
            } label: {
                Label("Save Contact", systemImage: "person.crop.circle.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .glassPill(interactive: true)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .disabled(savingContact)
            
            if canAskForContacts || canReadContacts {
                Button {
                    Task { await findInPhoneBook(contact.phone) }
                } label: {
                    Label("Find in iPhone contacts", systemImage: "person.crop.circle.badge.questionmark")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .glassPill(interactive: true)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
            }
        }
    }
    
    private func findInPhoneBook(_ phone: String) async {
        let allowed = await PhoneBook.ask()
        
        canAskForContacts = PhoneBook.canAsk
        canReadContacts = PhoneBook.canRead
        
        guard allowed else { return }
        let name = await Task.detached { PhoneBook.name(for: phone)}.value
        store.setPhoneBookName(phone: phone, name: name)
        
        contactName = name ?? contact?.profileName ?? ""
        showSaveContact = true
    }

    /// One of ours is a photo that has not gone anywhere yet.
    private var hasPendingMedia: Bool {
        messages.contains { $0.isFromMe && ($0.kind == .image || $0.kind == .audio) && $0.status == .pending }
    }

    private func inlineNote(icon: String, text: String, tint: Color) -> some View {
        Label {
            Text(text)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassPill()
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
    }

    private var isOffline: Bool {
        switch kad.connectionState {
        case .online, .connecting: return false
        case .offline, .error: return true
        }
    }
    
    private var blockedReason: String? {
        if contact?.isBlocked == true {
            return String(localized: "You've blocked this contact.")
        }
        
        if !keyChangePhones.isEmpty {
            return String(localized: "Review the security code change before sending.")
        }
       
        if group?.isActive == false {
            return String(localized: "You left this group.")
        }
        return nil
    }

    // MARK: Actions

    /// Opens a group member's card. Someone you never saved may have no
    /// record at all, so they get an unsaved stand-in; the card then offers
    /// "Add as Contact".
    private func openMemberCard(_ phone: String) {
        memberCard = store.contact(for: phone)
            ?? Contact(phone: phone, name: phone, isPendingContact: true)
    }

    private func saveContact() async {
        guard let contact else { return }
        savingContact = true
        defer { savingContact = false }
        let name = contactName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await kad.addContact(phone: contact.phone, name: name.isEmpty ? nil : name)
        } catch {
            saveContactError = error.localizedDescription
        }
    }

    private func send(_ body: String) {
        guard !body.isEmpty, !isSendBlocked else { return }
        let replyTo = reply.preview?.messageID
        reply.preview = nil
        Task { await kad.sendText(body, to: conversationID, replyingTo: replyTo) }
    }

    private func sendImage(_ jpeg: Data) {
        guard !isSendBlocked else { return }
        let replyTo = reply.preview?.messageID
        reply.preview = nil
        Task { await kad.sendImage(jpeg, to: conversationID, replyingTo: replyTo) }
    }

    private func sendAudio(_ audio: Data) async -> Bool {
        guard !isSendBlocked else { return false }
        let replyTo = reply.preview?.messageID
        kad.lastError = nil
        let saved = await kad.sendAudio(audio, to: conversationID, replyingTo: replyTo)
        if saved {
            reply.preview = nil
        } else {
            voiceSendError = kad.lastError ?? String(localized: "Couldn't save that voice message.")
        }
        return saved
    }

    private func retry(_ message: StoredMessage) {
        Task { await kad.retry(messageID: message.id, conversationID: conversationID) }
    }

    private func notifyTyping() {
        guard UserDefaults.standard.bool(forKey: AppConfig.Keys.sendTypingIndicators) else { return }
        kad.userIsTyping(in: conversationID)
    }
}

/// Whether the thread fits on screen, and whether it has drifted off the top.
private struct ThreadFit: Equatable {
    var fits: Bool
    var offTop: Bool
    var bottomInset: CGFloat
    var nearBottom: Bool
}

// MARK: - Cards over the chat

/// Presents the contact and group cards. Its own modifier so that it, not the
/// chat around it, is what reads `cards` and redraws when one opens.
private struct ChatCardPanels: ViewModifier {
    @Bindable var cards: ChatCards
    let contact: Contact?
    let groupID: String?
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        content
            .contactDetailBloom(contact: contact, isPresented: $cards.contact, namespace: namespace)
            .groupDetailBloom(groupID: groupID, isPresented: $cards.group, namespace: namespace)
    }
}

// MARK: - Swipe rows

/// Where the current swipe is. Only `SwipeableRow` reads it, so a drag
/// redraws the visible rows, not the chat screen around them.
@Observable
final class MessageSwipe {
    var replyID: String?
    var replyOffset: CGFloat = 0
    /// How far every row has slid left to show its time.
    var timeReveal: CGFloat = 0
}

/// A bubble plus both swipe behaviours. The reply arrow sits behind the
/// bubble and fades in as it's dragged right; the time label waits just
/// past the trailing edge and slides in as the whole row moves left.
private struct SwipeableRow<Bubble: View, Time: View>: View {
    let messageID: String
    let swipe: MessageSwipe
    let replyThreshold: CGFloat
    let timeRevealWidth: CGFloat
    @ViewBuilder let bubble: Bubble
    @ViewBuilder let time: Time

    var body: some View {
        let offset = swipe.replyID == messageID ? swipe.replyOffset : 0
        let progress = min(offset / replyThreshold, 1)
        let reveal = swipe.timeReveal

        ZStack(alignment: .leading) {
            Image(systemName: "arrowshape.turn.up.left.fill")
                .font(.body)
                .foregroundStyle(.secondary)
                .padding(8)
                .background(Color(.tertiarySystemFill), in: Circle())
                .scaleEffect(0.6 + 0.4 * progress)
                .opacity(progress)
                .padding(.leading, 14)
                .accessibilityHidden(true)

            bubble
                .offset(x: offset)
        }
        .offset(x: -reveal)
        .overlay(alignment: .trailing) {
            time
                .frame(width: timeRevealWidth - 8, alignment: .leading)
                .offset(x: timeRevealWidth - reveal)
                .opacity(reveal / timeRevealWidth)
        }
    }
}

// MARK: - Full-screen photos

/// What the full-screen viewer shows: one photo, or a stack's photos opened
/// at the one tapped.
private struct PhotoViewerItem: Identifiable {
    let urls: [URL]
    let startIndex: Int
    /// The bubble or stack the viewer zooms out of and back into.
    let sourceID: AnyHashable
    /// The album row whose front card follows the viewer, if any.
    let albumID: String?

    var id: AnyHashable { sourceID }
}

// MARK: - URL as a sheet item

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}


// MARK: - Scroll edge effect (iOS 26+)

private struct NoTopEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

private struct TopBar<Bar: View>: ViewModifier {
    @ViewBuilder let bar: Bar
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .safeAreaBar(edge: .top) { bar }
                .scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content.safeAreaInset(edge: .top) { bar }
        }
    }
}

private struct BottomBar<Bar: View>: ViewModifier {
    @ViewBuilder let bar: Bar
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // Not a safeAreaBar: that one ignores taps outside the bar, where
            // the attachment panel floats.
            content
                .safeAreaInset(edge: .bottom, spacing: 0) { bar }
                .scrollEdgeEffectHidden(true, for: .bottom)
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) { bar }
        }
    }
}

// MARK: - Thread layout

/// The thread as rows, with the facts the rows need, worked out together.
private struct ThreadLayout {
    let rows: [ChatRowItem]
    /// Group messages that carry their sender's name and photo.
    let runStarts: Set<String>
    /// Messages where the other side starts talking, which get extra space.
    let senderChanges: Set<String>
    /// The stack each stacked photo sits in, by message id.
    let albumIDs: [String: String]
}

/// Keeps the last layout and the messages it came from. Comparing the
/// messages is cheap when they haven't changed (the arrays share storage),
/// so the layout is only rebuilt when the thread really changes.
private final class ThreadLayoutCache {
    private var source: [StoredMessage]?
    private var isGroup = false
    private var layout: ThreadLayout?

    func layout(for messages: [StoredMessage], isGroup: Bool,
                make: () -> ThreadLayout) -> ThreadLayout {
        if let layout, self.isGroup == isGroup, source == messages { return layout }
        let fresh = make()
        source = messages
        self.isGroup = isGroup
        layout = fresh
        return fresh
    }
}

// MARK: - Scroll state

/// Scroll facts for callbacks only. A plain class, so writing them never
/// redraws anything.
private final class ScrollFlags {
    /// No drag or fling in progress, so the list may be moved for the user.
    var isIdle = true
    /// The newest message was in view and the reader hasn't scrolled away
    /// since. Survives our own scrolls, so a bar that grows over several
    /// frames (the attachment panel) keeps the thread following it.
    var followsBottom = true
    /// The reader has touched the thread since it opened.
    var hasScrolled = false
}

@Observable
private final class JumpButtonState {
    /// Scrolled up into older messages.
    var isAwayFromBottom = false
    /// The very end of the thread is on screen. Ground truth for "at the
    /// newest message": the distance check uses the thread's height, which
    /// a lazy list only estimates and can be off by hundreds of points.
    var isEndVisible = true

    var isShown: Bool { isAwayFromBottom && !isEndVisible }
}

/// Its own view, so only it reads the jump state and only it redraws.
private struct JumpToLatestButton: View {
    let state: JumpButtonState
    let action: () -> Void

    var body: some View {
        if state.isShown {
            Button(action: action) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44)
                    .background {
                        Circle()
                            .fill(Palette.surface)
                            .shadow(color: Palette.shadow, radius: 10, y: 4)
                    }
                    .overlay(Circle().stroke(Palette.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Jump to latest messages"))
            .padding(.trailing, 16)
            .padding(.bottom, 12)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }
}
