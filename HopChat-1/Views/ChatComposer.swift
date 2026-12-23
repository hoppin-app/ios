//
//  ChatComposer.swift
//  HopChat-1
//


import SwiftUI
import PhotosUI
import Photos
import UIKit
import AVFoundation
import Combine
import os

// MARK: - Composer
@Observable
final class ReplyState {
    var preview: ReplyPreview?
}
struct ChatComposer: View {

    /// The draft lives here, not in the chat screen: as the chat's state,
    /// every keystroke redrew the whole conversation.
    @State private var text = ""

    /// Sending is blocked (unacknowledged key change, keys not ready, …).
    var isSendBlocked: Bool = false
    var blockedReason: String? = nil
    var placeholder: String = String(localized: "Message")
    /// The message being replied to, shown above the field.
    var reply: ReplyState
    var onCancelReply: () -> Void = {}
    var scrollToMessage: (String) -> Void = {_ in }
    /// The chat's auto-translate language, if the user set one. It is the
    /// strongest hint about what language the draft is being written in.
    var conversationLanguage: String? = nil

    /// Gets the trimmed text; the field is cleared before it is called.
    var onSend: (String) -> Void
    var onImage: (Data) -> Void
    var onAudio: (Data) async -> Bool
    var onTyping: () -> Void = {}

    @FocusState private var isFocused: Bool
    /// Photos ticked in the inline grid, sent together with its Send button.
    @State private var selectedPhotos: [PhotosPickerItem] = []
    /// Photos picked in the full library sheet, sent as soon as it closes.
    @State private var libraryPhotos: [PhotosPickerItem] = []
    @State private var showAttachments = false
    @State private var attachmentPage: AttachmentPanel.Page = .menu
    @State private var showAllPhotos = false
    @State private var showCamera = false
    @State private var isPreparingImage = false
    @State private var imageError: String?
    @State private var lastTypingPing: Date = .distantPast
    @StateObject private var voice = VoiceRecorder()
    @State private var isSendingAudio = false
    @Environment(\.scenePhase) private var scenePhase


    @AppStorage(AppConfig.Keys.appLanguage) private var appLanguageRaw = ""
    /// The send button wears the colour of the bubble it is about to make.
    @AppStorage(AppConfig.Keys.bubbleColor) private var bubbleHex = ""



    private func send() {
        guard canSend else { return }
        let body = trimmed
        text = ""
        for image in pendingImages { onImage(image) }
        pendingImages = []
        if !body.isEmpty { onSend(body) }
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private var canSend: Bool {
        (!trimmed.isEmpty || !pendingImages.isEmpty) && !isSendBlocked
    }

    private var voiceTimerText: String {
        if voice.isRecording {
            return VoiceDuration.format(voice.elapsedSeconds)
        }
        if let duration = voice.recordedDurationSeconds {
            return VoiceDuration.format(duration)
        }
        return String(localized: "Voice message unavailable.")
    }
    
    @State private var isDroppedTargeted: Bool = false
    @State private var pendingImages: [Data] = []

    var body: some View {
        VStack(spacing: 6) {
            if let imageError {
                floatingNote(Text(imageError).font(.footnote).foregroundStyle(.red))
            }

            if let error = voice.error {
                floatingNote(Text(error).font(.footnote).foregroundStyle(.red))
            }

            if let preview = reply.preview {
                replyBar(preview)
            }

            Group {
                if voice.isRecording || voice.recording != nil {
                    voiceRow
                } else {
                    composeRow
                }
            }
            .glassGroup(spacing: 8)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)

            if let blockedReason, isSendBlocked {
                floatingNote(Text(blockedReason).font(.caption).foregroundStyle(.secondary),
                             alignment: .center)
                    .padding(.bottom, 4)
            }
        }
        .overlay(alignment: .top) {
            attachmentPanel
                .alignmentGuide(.top) { $0[.bottom] + 6 }
        }
        .onChange(of: text) { _, newValue in
            // Typing puts the panel away.
            closeAttachments()
            guard !newValue.isEmpty, !isSendBlocked else { return }
            // Local throttle (~1.5 s); the service throttles again at 3 s.
            let now = Date()
            guard now.timeIntervalSince(lastTypingPing) >= 1.5 else { return }
            lastTypingPing = now
            onTyping()
        }
        .onChange(of: reply.preview?.messageID) { _, id in
            guard id != nil else { return }
            closeAttachments()
            isFocused = true
        }
        .onChange(of: libraryPhotos) { _, items in
            guard !items.isEmpty else { return }
            Task { await prepare(items) }
        }
        .onChange(of: isFocused) { _, focused in
            // Opening the keyboard puts the panel away too.
            if focused { closeAttachments() }
        }
        .onChange(of: attachmentPage) { _, page in
            // The photo grid is too tall to fit above the keyboard.
            if page == .photos { isFocused = false }
        }
        .photosPicker(isPresented: $showAllPhotos, selection: $libraryPhotos,
                      maxSelectionCount: AttachmentPanel.maxPhotos,
                      selectionBehavior: .ordered,
                      matching: .images, photoLibrary: .shared())
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                showCamera = false
                if let image { Task { await prepare(image) } }
            }
            .ignoresSafeArea()
        }
        .onDisappear {
            voice.cancel()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { voice.cancel() }
        }
        .onChange(of: isSendBlocked) { _, blocked in
            if blocked && voice.isRequestingPermission { voice.cancel() }
            if blocked && voice.isRecording { voice.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            if voice.isRecording {
                voice.cancel()
                voice.error = String(localized: "Recording was interrupted.")
            }
        }
    }

    /// The + menu. It floats over the thread instead of taking room in the
    /// bar: as part of the bar it changed the thread's bottom inset on every
    /// frame it opened, and the messages lagged behind it.
    @ViewBuilder
    private var attachmentPanel: some View {
        if showAttachments {
            AttachmentPanel(page: $attachmentPage,
                            selection: $selectedPhotos,
                            isSending: isPreparingImage,
                            onSendSelection: {
                                let items = selectedPhotos
                                Task { await prepare(items) }
                            },
                            sendFill: BubbleColor.color(from: bubbleHex),
                            sendText: BubbleColor.textColor(from: bubbleHex),
                            onCamera: {
                                closeAttachments()
                                showCamera = true
                            },
                            onAllPhotos: {
                                closeAttachments()
                                showAllPhotos = true
                            })
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .transition(.scale(scale: 0.2, anchor: .bottomLeading).combined(with: .opacity))
        }
    }

    // MARK: Input rows

    /// Messages-style: a + button for photos beside one glass capsule that
    /// holds the field and a trailing button (voice when empty, send once
    /// there is text).
    private var composeRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                if showAttachments {
                    closeAttachments()
                } else {
                    // The keyboard stays: the panel floats, so both fit.
                    attachmentPage = .menu
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        showAttachments = true
                    }
                }
            } label: {
                Group {
                    if isPreparingImage {
                        ProgressView()
                    } else {
                        Image(systemName: "plus")
                            .font(.title3.weight(.medium))
                            .rotationEffect(.degrees(showAttachments ? 45 : 0))
                    }
                }
                .foregroundStyle(.primary)
                .frame(width: Self.barHeight, height: Self.barHeight)
                .glassCircle()
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(isSendBlocked || isPreparingImage)
            .accessibilityLabel(Text(showAttachments ? "Close attachments" : "Add a photo or voice message"))

            
            VStack(alignment: .leading, spacing: 0) {
                if !pendingImages.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(pendingImages.indices, id: \.self) { index in
                                pendingThumbnail(at: index)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                    }
                    .transition(.opacity)
                }

                HStack(alignment: .bottom, spacing: 4) {
                    TextField(placeholder, text: $text, axis: .vertical)
                        .font(.body)
                        .lineLimit(1...6)
                        .focused($isFocused)
                        .textInputAutocapitalization(.sentences)
                        .disabled(isSendBlocked)
                        .padding(.leading, 16)
                        .padding(.vertical, 11)
                        .accessibilityLabel(Text(placeholder))

                    trailingButton
                        .padding(.trailing, 5)
                        .padding(.bottom, 5)
                }
            }
            .animation(.snappy, value: pendingImages.count)
            .frame(minHeight: Self.barHeight)
            .glassPill(cornerRadius: Self.barHeight / 2)
            .animation(.snappy(duration: 0.2), value: canSend)
            .scaleEffect(isDroppedTargeted ? 1.05 : 1)
            .animation(.snappy, value: isDroppedTargeted)
            .dropDestination(for: Data.self) { items, _ in
                Task { await prepareDropped(items)}
                return true
            } isTargeted: { isDroppedTargeted = $0 }
            
        }
    }
    
    

    @ViewBuilder
    private var trailingButton: some View {
        if canSend {
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.bold))
                    .foregroundStyle(BubbleColor.textColor(from: bubbleHex))
                    .frame(width: 34, height: 34)
                    .background(BubbleColor.color(from: bubbleHex), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .transition(.scale(scale: 0.5).combined(with: .opacity))
            .accessibilityLabel(Text("Send"))
        } else {
            Button {
                Task { await voice.start() }
            } label: {
                Group {
                    if voice.isRequestingPermission {
                        ProgressView()
                    } else {
                        Image(systemName: "mic.fill")
                            .font(.body.weight(.semibold))
                    }
                }
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(isSendBlocked || voice.isRequestingPermission)
            .transition(.scale(scale: 0.5).combined(with: .opacity))
            .accessibilityLabel(Text("Record a voice message"))
        }
    }

    /// While recording or holding a recording: discard on the left, the
    /// timer and its controls in the capsule.
    private var voiceRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button { voice.cancel() } label: {
                Image(systemName: "trash")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: Self.barHeight, height: Self.barHeight)
                    .glassCircle()
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(isSendingAudio)
            .accessibilityLabel(Text("Cancel"))

            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    if voice.isRecording {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(.red)
                            .symbolEffect(.pulse)
                    }
                    Text(verbatim: voiceTimerText)
                        .font(.body.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(voice.isRecording && voice.elapsedSeconds >= 50 ? Color.red : Color.primary)
                    SoundBars(levels: voice.levels, isRecording: voice.isRecording, color: BubbleColor.color(from: bubbleHex))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(voice.isRecording ? "Recording" : "Voice message ready"))
                .accessibilityValue(Text(verbatim: voiceTimerText))

                if !voice.isRecording {
                    Button {
                        Task { await voice.start() }
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.body.weight(.semibold))
                            .frame(width: 34, height: 34)
                            .background(Palette.surfaceSunken, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSendBlocked || isSendingAudio)
                    .accessibilityLabel(Text("Record again"))
                    .accessibilityHint(Text("Discards this recording and starts a new one."))
                }

                Button {
                    if voice.isRecording {
                        voice.stop()
                    } else if let audio = voice.recording, !isSendBlocked {
                        isSendingAudio = true
                        Task {
                            if await onAudio(audio) { voice.cancel() }
                            isSendingAudio = false
                        }
                    }
                } label: {
                    Group {
                        if isSendingAudio {
                            ProgressView()
                                .tint(BubbleColor.textColor(from: bubbleHex))
                        } else {
                            Image(systemName: voice.isRecording ? "stop.fill" : "arrow.up")
                                .font(.body.weight(.bold))
                        }
                    }
                    .foregroundStyle(BubbleColor.textColor(from: bubbleHex))
                    .frame(width: 34, height: 34)
                    .background(BubbleColor.color(from: bubbleHex), in: Circle())
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isSendingAudio || (!voice.isRecording && isSendBlocked))
                .accessibilityLabel(Text(voice.isRecording ? "Stop" : (isSendingAudio ? "Sending" : "Send")))
            }
            .padding(.leading, 16)
            .padding(.trailing, 5)
            .frame(minHeight: Self.barHeight)
            .glassPill(cornerRadius: Self.barHeight / 2)
        }
    }

    private static let barHeight: CGFloat = 44

    /// Small text that floats over the thread, so it gets its own glass.
    private func floatingNote(_ content: some View, alignment: Alignment = .leading) -> some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassPill()
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    @ViewBuilder
    private func pendingThumbnail(at index: Int) -> some View {
        if let image = UIImage(data: pendingImages[index]) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    Button {
                        withAnimation(.snappy) { _ = pendingImages.remove(at: index) }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Palette.onInk, Palette.ink.opacity(0.7))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Remove image"))
                    .offset(x: 14, y: -14)
                }
        } else {
            Color.gray
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    // MARK: Reply bar

    private func replyBar(_ preview: ReplyPreview) -> some View {
        HStack(spacing: 10) {
            
            Button{
                scrollToMessage(preview.messageID)}
            label: {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                ReplyQuote(preview: preview)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Replying to \(preview.author): \(preview.snippet)"))
            }.contentShape(Rectangle())
                
          
            Button(action: onCancelReply) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Cancel reply"))
        }.buttonStyle(.plain)
        .padding(.leading, 14)
        .padding(.trailing, 0)
        .glassPill()
        .padding(.horizontal, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }


    private func closeAttachments() {
        guard showAttachments else { return }
        selectedPhotos = []
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) {
            showAttachments = false
        }
    }

    // MARK: Photo handling

    /// A photo straight from the camera.
    private func prepare(_ image: UIImage) async {
        isPreparingImage = true
        imageError = nil
        defer { isPreparingImage = false }
        let prepared = await Task.detached(priority: .userInitiated) {
            ImageDownscaler.prepareForSending(image)
        }.value
        guard let prepared else {
            imageError = String(localized: "That photo couldn't be prepared for sending.")
            return
        }
        onImage(prepared)
    }
    
    /// A dragable screenshot – there can be several screenshots dragging
    private func prepareDropped(_ items: [Data]) async {
        // Reject pending drop
        guard !isPreparingImage else { return }
        
        isPreparingImage = true
        imageError = nil
        defer { isPreparingImage = false }
        for item in items {
            let prepared = await Task.detached(priority: .userInitiated) {
                ImageDownscaler.prepareForSending(item)
            }.value
            guard let prepared else {
                imageError = String(localized: "That photo couldn't be prepared for sending.")
                continue
            }
            pendingImages.append(prepared)
        }
        
    }


    /// Library photos, sent one after another in the order they were picked.
    /// All of them are loaded before the panel closes: closing it removes the
    /// inline picker, and a photo still loading there (iCloud) would be lost.
    private func prepare(_ items: [PhotosPickerItem]) async {
        guard !isPreparingImage else { return }
        isPreparingImage = true
        imageError = nil
        defer {
            isPreparingImage = false
            selectedPhotos = []
            libraryPhotos = []
        }

        // Load all at once (each may wait on iCloud), then shrink all at
        // once; send in the order they were picked.
        let picked = Array(items.prefix(AttachmentPanel.maxPhotos))
        let raws = await withTaskGroup(of: (Int, Data?).self) { group in
            for (index, item) in picked.enumerated() {
                group.addTask {
                    do {
                        if let data = try await item.loadTransferable(type: Data.self), !data.isEmpty {
                            return (index, data)
                        }
                        Log.ui.error("PhotosPicker returned no data")
                    } catch {
                        Log.ui.error("PhotosPicker load failed: \(error.localizedDescription, privacy: .public)")
                    }
                    return (index, nil)
                }
            }
            var out = [Data?](repeating: nil, count: picked.count)
            for await (index, data) in group { out[index] = data }
            return out
        }
        closeAttachments()

        let prepared = await withTaskGroup(of: (Int, Data?).self) { group in
            for (index, raw) in raws.enumerated() {
                guard let raw else { continue }
                group.addTask(priority: .userInitiated) {
                    (index, ImageDownscaler.prepareForSending(raw))
                }
            }
            var out = [Data?](repeating: nil, count: raws.count)
            for await (index, jpeg) in group { out[index] = jpeg }
            return out
        }

        var failed = 0
        for jpeg in prepared {
            if let jpeg {
                onImage(jpeg)
            } else {
                failed += 1
            }
        }

        if failed == 1 {
            imageError = String(localized: "One photo couldn't be sent.")
        } else if failed > 1 {
            imageError = String(localized: "\(failed) photos couldn't be sent.")
        }
    }
}

// MARK: - Downscaling

nonisolated enum ImageDownscaler {

    /// Contract §4: ≤ 1600 px on the long edge and ≤ 600 KB decoded JPEG.
    static let maxDimension: CGFloat = 1600
    static var maxBytes: Int { ChatPayload.maxImageBytes }

    /// Returns JPEG data guaranteed to satisfy both limits, or `nil` when the
    /// input can't be decoded (or can't be squeezed small enough at all).
    static func prepareForSending(_ data: Data) -> Data? {
        // Decoded straight at the sending size, upright: a 12 MP photo never
        // becomes a 48 MB bitmap on the way.
        guard let image = LocalImageCache.downsample(data, maxPixel: maxDimension) else { return nil }
        return prepareForSending(image)
    }

    static func prepareForSending(_ image: UIImage) -> Data? {
        var dimension = maxDimension
        // Try progressively smaller geometries; within each, walk the quality
        // down. Four rounds takes 1600 → 200 px, which always fits.
        for _ in 0..<4 {
            let scaled = LocalImageCache.downscale(image, maxPixel: dimension)
            for quality in stride(from: 0.8, through: 0.3, by: -0.1) {
                guard let jpeg = scaled.jpegData(compressionQuality: CGFloat(quality)) else { continue }
                if jpeg.count <= maxBytes { return jpeg }
            }
            dimension /= 2
        }
        return nil
    }

    /// Avatars: 256 px, ≤ 64 KB (contract §4). Shared with the settings screen.
    static func prepareAvatar(_ data: Data) -> Data? {
        guard let scaled = LocalImageCache.downsample(data, maxPixel: 256) else { return nil }
        for quality in stride(from: 0.8, through: 0.2, by: -0.1) {
            guard let jpeg = scaled.jpegData(compressionQuality: CGFloat(quality)) else { continue }
            if jpeg.count <= ChatPayload.maxAvatarBytes { return jpeg }
        }
        return nil
    }
}

// MARK: - Saving to Photos

nonisolated enum PhotoSaver {

    enum Result: Equatable {
        case success
        case failure(String)
    }

    /// Adds a local JPEG to the user's library. Uses the add-only entitlement
    /// (`NSPhotoLibraryAddUsageDescription`) — we never read the library.
    static func save(fileURL: URL) async -> Result {
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<PHAuthorizationStatus, Never>) in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { continuation.resume(returning: $0) }
        }
        guard status == .authorized || status == .limited else {
            return .failure(String(localized: "hoppin needs permission to add photos. Enable it in Settings."))
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset()
                    .addResource(with: .photo, fileURL: fileURL, options: nil)
            }
            return .success
        } catch {
            return .failure(String(localized: "Couldn't save that photo."))
        }
    }
}
