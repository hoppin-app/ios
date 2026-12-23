//
//  ChatPreview.swift
//  HopChat-1
//
//  The peek shown when a chat-list row is long-pressed: the chat's header and
//  its latest messages, read-only. Looking at it does not mark anything read,
//  so no read receipt is sent; the sender sees it as read only once the chat
//  is actually opened.
//

import SwiftUI

struct ChatPreview: View {

    let conversation: ConversationSummary
    let store: ConversationStore

    /// Enough to fill the peek; older messages would be clipped anyway.
    private static let messageLimit = 20

    private var messages: [StoredMessage] {
        Array(store.thread(conversation.id).suffix(Self.messageLimit))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .frame(width: 340, height: 460)
        // The same backdrop as the chat itself: the user's theme, lava and
        // drawings, so the peek looks like the screen it opens.
        .appBackground()
    }

    private var header: some View {
        HStack(spacing: 10) {
            AvatarView(name: conversation.title,
                       imageURL: conversation.avatarURL,
                       size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(conversation.title)
                    .font(.headline)
                    .lineLimit(1)
                if conversation.isGroup,
                   let groupID = conversation.groupID,
                   let group = store.group(id: groupID) {
                    Text("\(group.members.count) members")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        let shown = messages
        if shown.isEmpty {
            Text("No messages yet")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // A peek can't scroll, so stack from the bottom and let the oldest
            // messages fall off the top, like the chat itself opens.
            VStack(spacing: 4) {
                Spacer(minLength: 0)
                ForEach(shown) { message in
                    ChatMessageBubble(
                        message: message,
                        senderName: (conversation.isGroup && !message.isFromMe)
                            ? ConversationNaming.name(for: message.fromPhone, store: store)
                            : nil,
                        imageURL: message.imageFilename.map { store.imageURL($0) },
                        showsFooter: message.id == shown.last?.id
                    )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 0 ,maxHeight: .infinity, alignment: .bottom)
            .clipped()
            .allowsHitTesting(false)
        }
    }
}
