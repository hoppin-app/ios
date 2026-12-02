//
//  ChatHeader.swift
//  HopChat-1
//
//  Created by Rodrigo Loução on 02/12/2026.
//


import SwiftUI

struct ChatHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let avatarURL: URL?
    let onBack: () -> Void
    let onTapTitle: () -> Void
    /// Shared with the contact panel so the avatar can fly into it.
    var avatarNamespace: Namespace.ID? = nil
    /// True while the contact panel shows the avatar instead.
    var hidesAvatar: Bool = false
    @ViewBuilder let trailing: Trailing

    var body: some View {
        ZStack(alignment: .top) {
            // Side buttons
            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .glassCircle()
                }
                .accessibilityLabel("Back")
                Spacer()
                trailing
                    .frame(width: 44, height: 44)
                    .glassCircle()
            }
            .padding(.horizontal, 16)

            // Centre: avatar + name pill
            Button(action: onTapTitle) {
                VStack(spacing: -10) {
                    avatar
                    HStack(spacing: 4) {
                        Text(title).font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassCapsule()
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text([title, subtitle].compactMap { $0 }.joined(separator: ", ")))
        }
        .foregroundStyle(.primary)

    }

    @ViewBuilder private var avatar: some View {
        if hidesAvatar {
            Color.clear.frame(width: 74, height: 74)
        } else if let avatarNamespace {
            AvatarView(name: title, imageURL: avatarURL, size: 74)
                .matchedGeometryEffect(id: ChatHeaderIDs.avatar, in: avatarNamespace)
        } else {
            AvatarView(name: title, imageURL: avatarURL, size: 74)
        }
    }
}

/// Identifiers shared between the chat header and the contact panel.
enum ChatHeaderIDs {
    static let avatar = "chat-header-avatar"
}

// Liquid Glass on iOS 26, material before that.
private extension View {
    @ViewBuilder func glassCircle() -> some View {
        if #available(iOS 26.0, *) { glassEffect(.regular.interactive(), in: .circle) }
        else { background(.ultraThinMaterial, in: Circle()) }
    }
    @ViewBuilder func glassCapsule() -> some View {
        if #available(iOS 26.0, *) { glassEffect(.regular.interactive(), in: .capsule) }
        else { background(.ultraThinMaterial, in: Capsule()) }
    }
}
