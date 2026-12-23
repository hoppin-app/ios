//
//  ChatMessageBubble.swift
//  HopChat-1
//
//  One message in a thread: text or image, translation marker, deleted
//  placeholder, and (for outgoing messages) a delivery-status tick.
//
//  Accessibility: the whole bubble is a single VoiceOver element that reads
//  "<sender>, <text>, <time>, <status>". Decoration (bubble tail, tick glyphs,
//  avatar colours) is hidden.
//
//  Dynamic Type: every size comes from a text style, so bubbles grow and wrap
//  at accessibility sizes instead of truncating.
//

import SwiftUI
import UIKit
import AVFoundation
import os

// MARK: - Formatters

nonisolated enum ChatFormatters {

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    private static let shortDate: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .none
        return f
    }()

    private static let daySeparator: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return f
    }()

    static func time(_ date: Date) -> String { time.string(from: date) }

    /// Compact stamp for a conversation row: time today, "Yesterday", else date.
    static func listStamp(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return time.string(from: date) }
        if cal.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return shortDate.string(from: date)
    }

    static func daySeparator(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return String(localized: "Today") }
        if cal.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return daySeparator.string(from: date)
    }
}

// MARK: - Day separator

struct DaySeparator: View {
    let date: Date

    var body: some View {
        Text(ChatFormatters.daySeparator(date))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
    }
}

// MARK: - Status tick

struct MessageStatusIcon: View {
    let status: MessageStatus

    var body: some View {
        switch status {
        case .pending:
            Image(systemName: "circle.dotted")
                .foregroundStyle(Color(.tertiaryLabel))
        case .sent:
            Image(systemName: "checkmark.circle")
                .foregroundStyle(Color(.tertiaryLabel))
        case .delivered:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(.tertiaryLabel))
        case .read:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(.systemBlue))
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Palette.warn)
        }
    }
}

enum RouteSymbol {
    static let localNetwork: String = "wifi"
    static let nearby = "antenna.radiowaves.left.and.right"
    static let mesh = "point.3.filled.connected.trianglepath.dotted"
}
struct RouteIcon: View {
    let route: MessageRoute?

    var body: some View {
        switch route {
        case .direct:
            Image(systemName: RouteSymbol.localNetwork)
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel(Text("Sent directly"))
        case .nearby:
            Image(systemName: RouteSymbol.nearby)
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel(Text("Sent nearby over Wi-Fi Aware"))
        case .mesh:
            Image(systemName: RouteSymbol.mesh)
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel(Text("Sent over Bluetooth"))
        case .relay, nil:
            EmptyView()
        }
    }
}

nonisolated func statusDescription(_ status: MessageStatus) -> String {
    switch status {
    case .pending:   return String(localized: "Sending")
    case .sent:      return String(localized: "Sent")
    case .delivered: return String(localized: "Delivered")
    case .read:      return String(localized: "Read")
    case .failed:    return String(localized: "Not sent")
    }
}

// MARK: - Reply preview

/// What a quoted reply shows: who wrote the original and a one-line snippet.
struct ReplyPreview: Equatable {
    let messageID: String
    let author: String
    let snippet: String
    let isImage: Bool
    /// The original isn't on this device (deleted, or sent before we joined).
    let isMissing: Bool
}

/// The quote block used inside a bubble and above the composer.
struct ReplyQuote: View {
    let preview: ReplyPreview
    /// The text colour of the bubble the quote sits on: your own bubbles are
    /// coloured, so the quote takes their text colour. Nil elsewhere.
    var onBubble: Color? = nil

    private var accent: Color {
        onBubble ?? Color.primary
    }

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accent)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                if !preview.isMissing {
                    Text(preview.author)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                }
                Label {
                    Text(preview.snippet)
                        .lineLimit(2)
                } icon: {
                    if preview.isImage { Image(systemName: "photo") }
                }
                .labelStyle(ReplySnippetLabelStyle(showsIcon: preview.isImage))
                .font(.caption)
                .italic(preview.isMissing)
                .foregroundStyle(onBubble.map { $0.opacity(0.85) } ?? Color.secondary)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ReplySnippetLabelStyle: LabelStyle {
    let showsIcon: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            if showsIcon { configuration.icon }
            configuration.title
        }
    }
}

private struct ReplyingBadge: View {
    let reply: ReplyState
    let messageID: String

    var body: some View {
        if reply.preview?.messageID == messageID {
            Image(systemName: "arrowshape.turn.up.left.fill")
                .font(.caption2)
                .foregroundStyle(Palette.onInk)
                .padding(6)
                .background(Palette.ink, in: Circle())
                .transition(.scale.combined(with: .opacity))
        }
    }
}

// MARK: - Bubble

struct ChatMessageBubble: View {

    let message: StoredMessage
    /// Sender name shown above incoming bubbles in groups (nil in 1:1 chats).
    let senderName: String?
    /// The sender's name for VoiceOver, also on bubbles that hide the label.
    var senderAccessibilityName: String? = nil
    /// The column left of incoming group bubbles: the sender's photo on the
    /// first of their run, an empty gap of the same width on the rest.
    var leadingAvatar: LeadingAvatar? = nil

    enum LeadingAvatar {
        case photo(name: String, url: URL?)
        case gap
    }

    static let avatarSize: CGFloat = 28

    /// Local file URL for an image message, resolved by the parent.
    let imageURL: URL?
    var audioURL: URL? = nil
    /// The message this one replies to, when it is a reply.
    var replyPreview: ReplyPreview? = nil
    /// Only the newest message in a thread shows its time under the bubble;
    /// the rest reveal theirs with a left swipe.
    var showsFooter = true
    /// The user tapped "Show original" on a translated message.
    var showsOriginal = false
    /// No internet path right now. A pending photo then says what it is
    /// waiting for, instead of looking like an upload that stalled — photos
    /// are too big for the mesh and wait for Wi-Fi or mobile data.
    var isOffline = false

    var onTapImage: (URL) -> Void = { _ in }
    /// When set, the full-screen viewer zooms out of this photo.
    var imageTransition: Namespace.ID? = nil
    var onRetry: () -> Void = {}
    var onTapReply: (String) -> Void = { _ in }
    /// Tapped the sender's photo beside an incoming group bubble.
    var onTapAvatar: () -> Void = {}
    /// Photos sent together with this one: drawn as a swipeable card stack
    /// instead of a bubble. `message` is then the card in front.
    var album: PhotoAlbum? = nil
    var reply: ReplyState? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Your bubbles' colour, from Settings › Bubble colour.
    @AppStorage(AppConfig.Keys.bubbleColor) private var bubbleHex = ""
    /// Their bubbles' colour, when Settings › Bubble colour has it on.
    @AppStorage(AppConfig.Keys.theirBubbleColorEnabled) private var colorsTheirs = false
    @AppStorage(AppConfig.Keys.theirBubbleColor) private var theirStored = ""
    @State private var playback = VoicePlayback.shared
    @State private var audioPlayer: AVAudioPlayer?
    @State private var audioError: String?
    @State private var audioDurationSeconds: Int?
    /// How loud the voice message is from start to end. Empty until it's read.
    @State private var audioShape: [CGFloat] = []

    private var isMine: Bool { message.isFromMe }
    private var bubbleText: Color { BubbleColor.textColor(from: bubbleHex) }
    /// Their colour, or nil while theirs stay on the plain surface.
    private var theirHex: String? {
        colorsTheirs ? BubbleColor.theirHex(from: theirStored, mine: bubbleHex) : nil
    }
    /// Text on this bubble when it is coloured; nil on the plain surface,
    /// where the usual primary and secondary apply.
    private var onBubble: Color? {
        isMine ? bubbleText : theirHex.map { BubbleColor.textColor(from: $0) }
    }
    private var playbackID: VoicePlayback.MessageID {
        VoicePlayback.MessageID(conversationID: message.conversationID, messageID: message.id)
    }
    private var isPlayingAudio: Bool { playback.currentID == playbackID && playback.isPlaying }
    /// How far it has played, or its length when it isn't playing or paused.
    private var audioTimeSeconds: Int? {
        playback.currentID == playbackID ? playback.elapsedSeconds : audioDurationSeconds
    }

    /// A photo of ours that cannot move until there is a network path.
    private var isWaitingForNetwork: Bool {
        isMine && isOffline && message.status == .pending && (message.kind == .image || message.kind == .audio)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if isMine { Spacer(minLength: 48) }

            HStack(alignment: .top, spacing: 8) {
                if !isMine, let leadingAvatar {
                    switch leadingAvatar {
                    case .photo(let name, let url):
                        // Tapping the sender's photo opens their contact card.
                        Button(action: onTapAvatar) {
                            AvatarView(name: name, imageURL: url, size: Self.avatarSize)
                        }
                        .buttonStyle(.plain)
                    case .gap:
                        Color.clear.frame(width: Self.avatarSize, height: 1)
                    }
                }

                VStack(alignment: isMine ? .trailing : .leading, spacing: 0) {
                    if let senderName, !isMine {
                        Text(senderName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.bottom, 4)
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        if let replyPreview, !message.isDeleted {
                            Button {
                                onTapReply(replyPreview.messageID)
                            } label: {
                                ReplyQuote(preview: replyPreview, onBubble: onBubble)
                                    .padding(8)
                                    .background(quoteFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(replyPreview.isMissing)
                            .padding(.horizontal, 6)
                            .padding(.top, 6)
                            .padding(.bottom, isPlainImage ? 6 : 0)
                        }

                        content
                            .padding(.horizontal, isPlainImage ? 0 : 14)
                            .padding(.vertical, isPlainImage ? 0 : 10)
                    }
                    .modifier(BubbleBackground(isMine: isMine, fill: bubbleFill, isBare: isAlbum,
                                               outlined: !isMine && theirHex == nil))
                    .overlay(alignment: isMine ? .topLeading : .topTrailing) {
                        if let reply {
                            ReplyingBadge(reply: reply, messageID: message.id)
                                .offset(x: isMine ? -6 : 6, y: -10)
                        }
                    }
                    
                    if isMine && (showsFooter || message.status == .failed) {
                        footer
                    }
                }
            }

            if !isMine { Spacer(minLength: 48) }
        }
        .padding(.horizontal, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .modifier(SenderCardAction(senderName: hasAvatarPhoto ? senderAccessibilityName : nil,
                                   action: onTapAvatar))
        .modifier(VoiceMessageAction(enabled: message.kind == .audio && !message.isDeleted,
                                     isPlaying: isPlayingAudio, action: toggleAudio))
        .modifier(AlbumAccessibility(album: isAlbum ? album : nil))
        .task(id: audioURL) {
            guard message.kind == .audio, !message.isDeleted else { return }
            prepareAudio()
            if let audioURL {
                // Off the main thread, so scrolling stays smooth.
                audioShape = await Task.detached { (try? VoiceShape.read(from: audioURL)) ?? [] }.value
            }
        }
        .onDisappear {
            playback.stop(ifCurrent: playbackID)
        }
        .onChange(of: message.isDeleted) { _, deleted in
            if deleted {
                playback.stop(ifCurrent: playbackID)
            }
        }
    }

    /// The bubble shows the sender's tappable photo.
    private var hasAvatarPhoto: Bool {
        if !isMine, case .photo = leadingAvatar { true } else { false }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if message.isDeleted {
            Label {
                Text("This message was deleted")
            } icon: {
                Image(systemName: "trash.slash")
            }
            .font(.body.italic())
            .foregroundStyle(onBubble.map { $0.opacity(0.8) } ?? Color.secondary)
            .fixedSize(horizontal: false, vertical: true)

        } else if message.kind == .image, let album, album.urls.count > 1 {
            PhotoStack(urls: album.urls,
                       front: album.$front,
                       fansLeft: isMine,
                       onTap: onTapImage,
                       zoomNamespace: imageTransition,
                       zoomID: album.zoomID)

        } else if message.kind == .image {
            imageContent

        } else if message.kind == .audio {
            VStack(alignment: .leading) {
                Button(action: toggleAudio) {
                    HStack(spacing: 10) {
                        Image(systemName: isPlayingAudio ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .frame(width: 20)
                        // Small dots until the shape has been read.
                        PlaybackBars(levels: audioShape.isEmpty
                                        ? Array(repeating: 0, count: VoiceShape.barCount)
                                        : audioShape,
                                     id: playbackID,
                                     duration: audioPlayer?.duration ?? 0,
                                     color: onBubble ?? Palette.accent)
                        if let audioTimeSeconds {
                            Text(verbatim: VoiceDuration.format(audioTimeSeconds))
                                .font(.footnote.monospacedDigit())
                                .fixedSize()
                        }
                    }
                    // Reaches into the bubble's padding, so all of it is tappable.
                    .contentShape(Rectangle().inset(by: -10))
                }
                .buttonStyle(.plain)
                .disabled(audioURL == nil)
                .foregroundStyle(onBubble ?? Color.primary)
                if let audioError {
                    Text(audioError).font(.caption)
                        .foregroundStyle(onBubble ?? Color.secondary)
                }
            }

        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(displayedBody)
                    .font(.body)
                    .foregroundStyle(onBubble ?? Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)

                if message.translatedBody != nil {
                    Label {
                        Text(showsOriginal ? "Original" : "Translated")
                    } icon: {
                        Image(systemName: "character.bubble")
                    }
                    .font(.caption2)
                    .foregroundStyle(onBubble.map { $0.opacity(0.75) } ?? Color.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var imageContent: some View {
        if let imageURL {
            Button {
                onTapImage(imageURL)
            } label: {
                // Sized from the file before it loads: a bubble that grew
                // once its photo appeared changed the thread's height while
                // scrolling, and the thread jumped back to the bottom.
                let size = PhotoBubbleSize.size(for: message, url: imageURL)
                CachedFileImage(url: imageURL, maxPixel: 900)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .modifier(ZoomSource(id: imageURL, namespace: imageTransition))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Photo. Double tap to view full screen."))
        } else {
            Label {
                Text("Photo unavailable")
            } icon: {
                Image(systemName: "photo")
            }
            .font(.body)
            .foregroundStyle(onBubble.map { $0.opacity(0.85) } ?? Color.secondary)
        }
    }

    // MARK: Footer

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 5) {
            MessageStatusIcon(status: message.status)
                .font(.caption2)
                    
            if isMine, message.status == .failed {
                Button(action: onRetry) {
                    Text("Retry")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 6)
        .accessibilityHidden(true)
    }

    // MARK: Derivations

    private var isPlainImage: Bool {
        message.kind == .image && !message.isDeleted
    }

    /// A card stack draws its own cards, with no bubble around them.
    private var isAlbum: Bool {
        isPlainImage && (album?.urls.count ?? 0) > 1
    }

    private var quoteFill: Color {
        onBubble.map { $0.opacity(0.18) } ?? Palette.surfaceSunken
    }

    private var displayedBody: String {
        showsOriginal ? message.body : (message.translatedBody ?? message.body)
    }

    /// Ours in the chosen colour (the violet accent unless changed); theirs
    /// in their colour when that is on, else on the surface.
    private var bubbleFill: Color {
        let colored = isMine ? BubbleColor.color(from: bubbleHex) : theirHex.map { BubbleColor.color(from: $0) }
        guard let colored else { return Palette.surface }
        return message.isDeleted ? colored.opacity(0.55) : colored
    }

    private var accessibilityText: String {
        var parts: [String] = []
        parts.append(isMine ? String(localized: "You") : (senderAccessibilityName ?? senderName ?? String(localized: "Them")))
        if message.isDeleted {
            parts.append(String(localized: "This message was deleted"))
        } else if isAlbum, let album {
            let count = album.urls.count
            let shown = ((album.front % count) + count) % count + 1
            parts.append(String(localized: "\(count) photos, showing \(shown) of \(count)"))
        } else if message.kind == .image {
            parts.append(String(localized: "Photo"))
        } else if message.kind == .audio {
            parts.append(String(localized: "Voice message"))
            if let duration = audioDurationSeconds {
                parts.append(String(localized: "Duration \(VoiceDuration.format(duration))"))
            }
            if let audioError { parts.append(audioError) }
        } else {
            parts.append(displayedBody)
            if message.translatedBody != nil { parts.append(String(localized: "Translated")) }
        }
        if let replyPreview, !message.isDeleted, !replyPreview.isMissing {
            parts.append(String(localized: "Reply to \(replyPreview.author): \(replyPreview.snippet)"))
        }
        parts.append(ChatFormatters.time(message.timestamp))
        if isMine {
            parts.append(isWaitingForNetwork
                         ? String(localized: "Waiting for Wi-Fi or mobile data")
                         : statusDescription(message.status))
        }
        
        if message.route == .mesh {
            parts.append(String(localized: "Sent over Bluetooth"))
        }
        if message.route == .direct { parts.append(String(localized: "Sent directly")) }
        if message.route == .nearby { parts.append(String(localized: "Sent nearby over Wi-Fi Aware")) }
        return parts.joined(separator: ", ")
    }

    private func toggleAudio() {
        if audioPlayer == nil { prepareAudio() }
        guard let player = audioPlayer else { return }
        do {
            try playback.toggle(id: playbackID, player: player)
            audioError = nil
        } catch {
            Log.ui.error("Could not play voice message: \(String(describing: error), privacy: .public)")
            audioError = String(localized: "Couldn't play that voice message.")
        }
    }

    private func prepareAudio() {
        guard let audioURL else {
            audioError = String(localized: "Voice message unavailable.")
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: audioURL)
            guard let duration = VoiceDuration.seconds(player.duration, roundUp: true) else {
                throw AudioPlaybackError.invalidDuration
            }
            audioPlayer = player
            audioDurationSeconds = duration
            audioError = nil
        } catch {
            Log.ui.error("Could not load voice message: \(String(describing: error), privacy: .public)")
            audioPlayer = nil
            audioDurationSeconds = nil
            audioError = String(localized: "Voice message unavailable.")
        }
    }

    private enum AudioPlaybackError: Error { case invalidDuration }
}

private struct VoiceMessageAction: ViewModifier {
    let enabled: Bool
    let isPlaying: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityAction(named: Text(isPlaying ? "Pause voice message" : "Play voice message"), action)
        } else {
            content
        }
    }
}

// MARK: - Typing bubble

struct TypingBubble: View {
    let name: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animate = false

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Color(.systemGray3))
                    .frame(width: 8, height: 8)
                    .offset(y: (animate && !reduceMotion) ? -4 : 4)
                    .animation(
                        reduceMotion
                            ? nil
                            : .easeInOut(duration: 0.45)
                                .repeatForever(autoreverses: true)
                                .delay(Double(index) * 0.15),
                        value: animate
                    )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Palette.surface, in: BubbleShape(isFromMe: false))
        .overlay(BubbleShape(isFromMe: false).stroke(Palette.hairline, lineWidth: 1))
        .padding(.leading, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { animate = true }
        .onDisappear { animate = false }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name.map { String(localized: "\($0) is typing") } ?? String(localized: "Typing")))
    }
}

// MARK: - Bubble shape

struct BubbleShape: Shape {
    let isFromMe: Bool
    var radius: CGFloat = 18

    nonisolated func path(in rect: CGRect) -> Path {
        let r = min(radius, min(rect.width, rect.height) / 2)
        let tail: CGFloat = min(4, r)
        let corners = RectangleCornerRadii(
            topLeading: isFromMe ? r : tail,
            bottomLeading: r,
            bottomTrailing: r,
            topTrailing: isFromMe ? tail : r
        )
        return Path(roundedRect: rect, cornerRadii: corners, style: .continuous)
    }
}

// MARK: - Full-screen image viewer

/// Marks a photo as where the full-screen viewer zooms out of, when the
/// caller passed a namespace.
/// Swipe up or down with VoiceOver to move through a card stack.
private struct AlbumAccessibility: ViewModifier {
    let album: PhotoAlbum?

    func body(content: Content) -> some View {
        if let album, album.urls.count > 1 {
            let count = album.urls.count
            content.accessibilityAdjustableAction { direction in
                let step = direction == .decrement ? -1 : 1
                album.front = ((album.front + step) % count + count) % count
            }
        } else {
            content
        }
    }
}

/// The bubble shape behind a message; none behind a card stack, which also
/// must not be clipped (its cards fan out past the front one).
private struct BubbleBackground: ViewModifier {
    let isMine: Bool
    let fill: Color
    let isBare: Bool
    /// The hairline edge theirs get on the plain surface.
    var outlined = false

    func body(content: Content) -> some View {
        if isBare {
            content
        } else {
            content
                .background(fill, in: BubbleShape(isFromMe: isMine))
                .clipShape(BubbleShape(isFromMe: isMine))
                .overlay {
                    // Theirs sit on the page like the website's cards: a
                    // surface with a hairline edge.
                    if outlined {
                        BubbleShape(isFromMe: false).stroke(Palette.hairline, lineWidth: 1)
                    }
                }
        }
    }
}

/// The on-screen size of a single photo bubble, from the photo's pixel size,
/// so the bubble has its final size from its first frame.
enum PhotoBubbleSize {
    static let maxSize = CGSize(width: 240, height: 300)
    static let minSize = CGSize(width: 120, height: 90)

    private static let cache = NSCache<NSString, NSValue>()

    /// Uses the size stored on the message; only older messages, saved
    /// before it was recorded, read the file's header (once, then cached).
    static func size(for message: StoredMessage, url: URL) -> CGSize {
        if let stored = message.imageSize { return fitted(stored) }
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) { return cached.cgSizeValue }
        let size = fitted(ImagePixelSize.of(fileAt: url))
        cache.setObject(NSValue(cgSize: size), forKey: key)
        return size
    }

    /// Fits the photo's shape into the bubble's limits; very wide or tall
    /// photos are cropped to the minimum rather than becoming slivers.
    static func fitted(_ pixels: CGSize?) -> CGSize {
        guard let pixels, pixels.width > 0, pixels.height > 0 else { return maxSize }
        let aspect = pixels.width / pixels.height
        var width = maxSize.width
        var height = width / aspect
        if height > maxSize.height {
            height = maxSize.height
            width = height * aspect
        }
        return CGSize(width: max(width, minSize.width).rounded(),
                      height: max(height, minSize.height).rounded())
    }
}

private struct ZoomSource: ViewModifier {
    let id: URL
    let namespace: Namespace.ID?
    func body(content: Content) -> some View {
        if let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

struct FullScreenImageViewer: View {

    /// One photo, or the photos of a stack to swipe through.
    let urls: [URL]
    var startIndex: Int = 0
    var onPageChange: (Int) -> Void = { _ in }

    @State private var saveStates: [URL: SaveState] = [:]
    @State private var current: URL?

    private enum SaveState: Equatable {
        case idle, saving, saved, failed(String)
    }

    private func state(for url: URL) -> SaveState { saveStates[url] ?? .idle }

    /// Pinch, double-tap and pan to zoom; drag down to close; swipe sideways
    /// between photos (see ZoomableImageViewer). Save to Photos sits top
    /// right and saves the photo showing.
    var body: some View {
        ZoomableImageViewer(urls: urls, startIndex: startIndex,
                            onPageChange: { index in
                                current = urls[index]
                                onPageChange(index)
                            }) { url in
            let saveState = state(for: url)
            Button {
                Task { await save(url) }
            } label: {
                if saveState == .saving {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: saveState == .saved
                          ? "checkmark.circle.fill"
                          : "square.and.arrow.down")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
            }
            .disabled(saveState == .saving || saveState == .saved)
            .accessibilityLabel(Text("Save to Photos"))
        }
        .overlay(alignment: .bottom) {
            if let current, case .failed(let message) = state(for: current) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.red.opacity(0.85))
            }
        }
        .onAppear {
            if current == nil, urls.indices.contains(startIndex) { current = urls[startIndex] }
        }
    }

    private func save(_ url: URL) async {
        saveStates[url] = .saving
        let result = await PhotoSaver.save(fileURL: url)
        switch result {
        case .success:
            saveStates[url] = .saved
        case .failure(let message):
            Log.ui.error("Saving a photo failed: \(message, privacy: .public)")
            saveStates[url] = .failed(message)
        }
    }
}

/// The bubble is one VoiceOver element, so the avatar button inside it is
/// unreachable; this offers the same thing as a named action.
private struct SenderCardAction: ViewModifier {
    let senderName: String?
    let action: () -> Void

    func body(content: Content) -> some View {
        if let senderName {
            content.accessibilityAction(named: Text("View \(senderName)"), action)
        } else {
            content
        }
    }
}
