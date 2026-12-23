//
//  SettingsProfileView.swift
//  HopChat-1
//
//  Display name + profile photo. Both are broadcast to contacts through
//  `KademliaService.updateProfile(displayName:avatarJPEG:)` (contract §4
//  `profile` payload: avatar ≤ 64 KB, 256 px).
//

import SwiftUI
import PhotosUI
import UIKit
import os

/// Where our own avatar JPEG lives. It sits in the conversation store's
/// avatars directory so account deletion wipes it with everything else.
nonisolated enum SelfProfilePhoto {

    static let key = "hoppin.self-profile.jpg"
    
    static var filename: String? {
        UserDefaults.standard.string(forKey: key)
    }

    @MainActor
    static var url: URL? {
        guard let filename else {return nil}
        let url = ConversationStore.shared.avatarURL(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    @MainActor
    static func write(_ jpeg: Data) {
        let name = "self-profile-\(UUID().uuidString.prefix(8)).jpg"
        let url = ConversationStore.shared.avatarURL(name)
        do{
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try jpeg.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                remove()
                UserDefaults.standard.set(name, forKey: key)
            }catch {
                Log.ui.error("Could not save profile error:\(String(describing:error), privacy:.public)")
            }
        }

    @MainActor static func remove() {
        if let filename { try? FileManager.default.removeItem(at: ConversationStore.shared.avatarURL(filename)) }
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// Scales to a 256 px square-ish image and compresses until it fits the
    /// contract's 64 KB avatar budget. Returns `nil` when the data is not an
    /// image or cannot be squeezed small enough.
    nonisolated static func prepare(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }

        let maxEdge: CGFloat = 256
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxEdge ? maxEdge / longest : 1
        let target = CGSize(width: max(1, (image.size.width * scale).rounded()),
                            height: max(1, (image.size.height * scale).rounded()))

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }

        for quality in stride(from: 0.8, through: 0.3, by: -0.1) {
            if let jpeg = resized.jpegData(compressionQuality: quality),
               jpeg.count <= ChatPayload.maxAvatarBytes {
                return jpeg
            }
        }
        return nil
    }
}

/// Your own card, laid out like a contact's (`ContactDetailSheet`): the big
/// two-line name with the photo on the right, a black Change photo tile,
/// small tiles beside it, two facts and a quiet pill at the bottom.
///
/// Name and photo both apply straight away; there's no Save button.
struct SettingsProfileView: View {

    private let kad = KademliaService.shared
    @State private var myPhone = ""
    @AppStorage(AppConfig.Keys.displayName) private var displayName = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var editedName = ""
    @State private var showEditName = false
    @State private var showPicker = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var avatarURL: URL?
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var revealed = false

    @State private var showPhoto = false
    @Namespace private var photoZoom

    private var nameParts: (first: String, rest: String) {
        let name = displayName.isEmpty ? String(localized: "Your name") : displayName
        let words = name.split(separator: " ", maxSplits: 1).map(String.init)
        return (words.first ?? name, words.count > 1 ? words[1] : "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                hero
                actions.rise(1, revealed)
                facts.rise(2, revealed)
                footnote.rise(3, revealed)
                if let errorMessage {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 4)
                }
                changeNumber.rise(4, revealed)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .appBackground()
        .navigationTitle(Text("Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            avatarURL = SelfProfilePhoto.url
            if reduceMotion { revealed = true; return }
            try? await Task.sleep(for: .milliseconds(100))
            withAnimation { revealed = true }
        }
        .onReceive(kad.$myPhone) { myPhone = $0}
        .photosPicker(isPresented: $showPicker, selection: $pickedItem,
                      matching: .images, photoLibrary: .shared())
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task { await handlePicked(item) }
        }
        .fullScreenCover(isPresented: $showPhoto) {
            if let avatarURL {
                ZoomableImageViewer(url: avatarURL, title: displayName)
                    .navigationTransition(.zoom(sourceID: "profile-photo", in: photoZoom))
            }
        }
        .alert("Edit Name", isPresented: $showEditName) {
            TextField("Your name", text: $editedName)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
            Button("Save") { saveName() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your contacts see this name.")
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
                    .foregroundStyle(displayName.isEmpty ? Palette.muted : Palette.ink)
                HStack(spacing: 6) {
                    if !nameParts.rest.isEmpty {
                        Text(nameParts.rest)
                            .font(.system(size: 40, weight: .bold))
                            .tracking(-1)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    if !myPhone.isEmpty {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title3)
                            .foregroundStyle(Palette.accent)
                            .accessibilityLabel(Text("Verified number"))
                    }
                }
                Text(myPhone.isEmpty ? String(localized: "Not verified") : myPhone)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Palette.muted)
                    .padding(.top, 6)
                    .accessibilityLabel(Text(myPhone.isEmpty ? String(localized: "Not verified")
                                                                 : spacedDigits(myPhone)))
            }
            .accessibilityElement(children: .combine)
            .rise(0, revealed)
            Spacer(minLength: 0)
            photoMenu
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    /// Tap the photo for everything you can do with it.
    private var photoMenu: some View {
        Menu {
            if avatarURL != nil {
                Button { showPhoto = true } label: { Label("View Photo", systemImage: "eye") }
            }
            Button { showPicker = true } label: {
                Label(avatarURL == nil ? "Add Photo" : "Choose Photo", systemImage: "photo")
            }
            if avatarURL != nil {
                Button(role: .destructive) { removePhoto() } label: {
                    Label("Remove Photo", systemImage: "trash")
                }
            }
        } label: {
            avatarFace
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 30, height: 30)
                        .glassCircle(interactive: false)
                        .offset(x: 2, y: 2)
                }
        }
        .disabled(isBusy)
        .accessibilityLabel(Text("Your profile photo"))
        .accessibilityHint(Text("Shows photo options"))
    }

    private var avatarFace: some View {
        Group {
            if let avatarURL {
                CachedFileImage(url: avatarURL, maxPixel: 84 * 3)
                    .frame(width: 84, height: 84)
                    .clipShape(Circle())
                    .avatarZoomSource(id: "profile-photo", in: photoZoom, size: 84, shadow: true)
            } else {
                // AvatarView's quiet look, with initials sized for a hero.
                Color.clear
                    .glassCircle(interactive: false)
                    .overlay(Text(AvatarView.initials(for: displayName.isEmpty ? "?" : displayName))
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.muted))
                    .frame(width: 84, height: 84)
            }
        }
        .shadow(color: Palette.shadow, radius: 12, y: 6)
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 12) {
            Button { showPicker = true } label: {
                VStack(alignment: .leading) {
                    Image(systemName: "photo.fill").font(.title2)
                    Spacer()
                    Text(avatarURL == nil ? "Add photo" : "Change photo").font(.headline)
                }
                .foregroundStyle(Palette.ink)
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
                .glassPill(cornerRadius: 24, interactive: true, tint: .glassProminent)
                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isBusy)

            if avatarURL != nil {
                VStack(spacing: 12) {
                    editNameButton { smallTile(String(localized: "Edit name"), symbol: "pencil") }

                    Button(role: .destructive) { removePhoto() } label: {
                        smallTile(String(localized: "Remove photo"), symbol: "trash", tint: .red)
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                }
                .frame(maxWidth: .infinity)
            } else {
                // Alone, Edit name is a full-height tile beside Add photo
                // rather than a small one with a gap under it.
                editNameButton {
                    VStack(alignment: .leading) {
                        Image(systemName: "pencil").font(.title2)
                        Spacer()
                        Text("Edit name").font(.headline)
                    }
                    .foregroundStyle(Palette.ink)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .glassPill(cornerRadius: 24, interactive: true)
                    .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // Rendered together; a small spacing so the tiles don't melt into
        // each other across the 12 pt gaps.
        .glassGroup(spacing: 4)
    }

    private func editNameButton<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        Button {
            editedName = displayName
            showEditName = true
        } label: {
            label()
        }
        .buttonStyle(.plain)
    }

    private func smallTile(_ title: String, symbol: String, tint: Color = Palette.ink) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 49)
        .glassPill(cornerRadius: 18, interactive: true)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Facts

    private var facts: some View {
        HStack(spacing: 12) {
            fact(symbol: "person.2.fill",
                 title: String(localized: "Visible to"),
                 value: String(localized: "Contacts and senders"))
            fact(symbol: "lock.fill",
                 title: String(localized: "On the relay"),
                 value: String(localized: "Never"))
        }
        .fixedSize(horizontal: false, vertical: true)   // both tiles as tall as the taller
        .glassGroup(spacing: 4)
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

    private var footnote: some View {
        Text("Your name and photo are sent, encrypted, to your contacts and people who message you. They are never stored on the relay server.")
            .font(.footnote)
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 4)
    }

    // MARK: Change number

    private var changeNumber: some View {
        NavigationLink {
            ChangeNumberView()
        } label: {
            Label("Change number", systemImage: "phone.arrow.up.right")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, minHeight: 48)
                .glassCapsule()
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }

    // MARK: - Actions

    private func saveName() {
        let name = editedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != displayName else { return }
        displayName = name
        broadcast(avatar: nil)
    }

    private func handlePicked(_ item: PhotosPickerItem) async {
        isBusy = true
        errorMessage = nil
        defer {
            isBusy = false
            pickedItem = nil
        }

        let loaded: Data?
        do {
            loaded = try await item.loadTransferable(type: Data.self)
        } catch {
            Log.ui.error("Photo load failed: \(String(describing: error), privacy: .public)")
            loaded = nil
        }

        guard let raw = loaded,
              let jpeg = await Task.detached(priority: .userInitiated, operation: {
                  SelfProfilePhoto.prepare(raw)
              }).value else{
            return
        }

        SelfProfilePhoto.write(jpeg)
        avatarURL = SelfProfilePhoto.url
        await kad.updateProfile(displayName: displayName, avatarJPEG: jpeg)
        Log.ui.info("Profile photo updated (\(jpeg.count, privacy: .public) bytes)")
    }

    private func removePhoto() {
        SelfProfilePhoto.remove()
        avatarURL = nil
        broadcast(avatar: nil)
    }

    private func broadcast(avatar: Data?) {
        isBusy = true
        Task {
            await kad.updateProfile(displayName: displayName, avatarJPEG: avatar)
            isBusy = false
        }
    }
}

#Preview {
    NavigationStack { SettingsProfileView() }
}
