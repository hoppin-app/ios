//
//  GroupCreateView.swift
//  HopChat-1
//
//  `NewGroupView` — name plus a multi-select of existing contacts.
//
//  Group membership is fanned out client-side, so the cap in
//  `AppConfig.maxGroupMembers` (32, *including* you) is enforced here as well as
//  in the service; the picker simply stops letting you add more.
//

import SwiftUI
import os

// MARK: - New group

/// Laid out like Add Contact and the profile: the big two-line name that
/// fills in as you type, a glass group face (then the people you picked) on
/// the right, picked people as glass pills you can remove, everyone in one
/// glass card, and the prominent glass Create button within reach.
struct NewGroupView: View {

    /// Called with the created group so the caller can open it.
    var onCreated: (ChatGroup) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    // Not observed: the store publishes on every message, and this screen
    // only cares when the contact list changes (see `.onReceive` below).
    private let store = ConversationStore.shared
    // Only used to create the group and read our own number: no need to
    // redraw on every presence or typing update.
    private let kad = KademliaService.shared

    @State private var name = ""
    @State private var selected: Set<String> = []
    @State private var isCreating = false
    @State private var errorMessage: String?
    @FocusState private var nameFocused: Bool
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Everyone you can add, sorted once per change to the contact list.
    @State private var candidates: [Contact] = []

    /// The creator counts toward the cap.
    private var maxOthers: Int { max(0, AppConfig.maxGroupMembers - 1) }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canCreate: Bool {
        !trimmedName.isEmpty && !selected.isEmpty && !isCreating
    }

    private var nameParts: (first: String, rest: String) {
        guard !trimmedName.isEmpty else {
            return (String(localized: "New"), String(localized: "group"))
        }
        let words = trimmedName.split(separator: " ", maxSplits: 1).map(String.init)
        return (words.first ?? trimmedName, words.count > 1 ? words[1] : "")
    }

    var body: some View {
        let picked = candidates.filter { selected.contains($0.phone) }

        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    hero(picked)
                    nameCard.rise(1, revealed)
                    if !picked.isEmpty {
                        PickedMemberPills(picked: picked, selected: $selected)
                    }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }
                    Text("Members · \(selected.count + 1) of \(AppConfig.maxGroupMembers)")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 4)
                        .padding(.top, 8)
                        .accessibilityAddTraits(.isHeader)
                        .rise(2, revealed)
                    MemberPickerCard(candidates: candidates, selected: $selected, limit: maxOthers)
                        .rise(3, revealed)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .animation(.snappy, value: selected)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)

            GroupActionButton(title: String(localized: "Create Group"),
                              isWorking: isCreating,
                              isEnabled: canCreate) {
                Task { await create() }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .appBackground()
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if reduceMotion { revealed = true; return }
            try? await Task.sleep(for: .milliseconds(100))
            withAnimation { revealed = true }
        }
        .onReceive(store.$contacts) { contacts in
            let me = kad.myPhone
            candidates = contacts
                .filter { $0.isSaved && !$0.isBlocked && $0.phone != me }
                .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
    }

    // MARK: Hero

    private func hero(_ picked: [Contact]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(nameParts.first)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if !nameParts.rest.isEmpty {
                    Text(nameParts.rest)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
            .font(.system(size: 40, weight: .bold))
            .tracking(-1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(trimmedName.isEmpty ? String(localized: "New group") : trimmedName))
            .accessibilityAddTraits(.isHeader)
            .rise(0, revealed)

            Spacer(minLength: 0)
            groupFace(picked)
                .accessibilityHidden(true)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .animation(.snappy, value: trimmedName.isEmpty)
    }

    /// A group icon until someone is picked, then the first two of them
    /// overlapping, the way a group shows in the chat list.
    @ViewBuilder
    private func groupFace(_ picked: [Contact]) -> some View {
        if picked.isEmpty {
            // The profile's quiet glass avatar.
            Color.clear
                .glassCircle(interactive: false)
                .overlay(Image(systemName: "person.3.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Palette.muted))
                .frame(width: 84, height: 84)
                .shadow(color: Palette.shadow, radius: 12, y: 6)
        } else {
            ZStack(alignment: .topLeading) {
                ForEach(Array(picked.prefix(2).enumerated()), id: \.element.id) { index, contact in
                    AvatarView(name: contact.displayName, imageURL: avatarURL(contact), size: 56)
                        .overlay(Circle().stroke(Palette.canvas, lineWidth: 3))
                        .offset(x: CGFloat(index) * 28, y: CGFloat(index) * 28)
                }
            }
            .frame(width: 84, height: 84, alignment: .topLeading)
            .shadow(color: Palette.shadow, radius: 12, y: 6)
        }
    }

    // MARK: Name

    private var nameCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Group name").font(.caption).foregroundStyle(Palette.muted)
            TextField("Weekend trip", text: $name)
                .font(.body)
                .textInputAutocapitalization(.words)
                .focused($nameFocused)
                .submitLabel(.done)
                .frame(minHeight: 32)
                .accessibilityLabel(Text("Group name"))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPill(cornerRadius: 20)
        .contentShape(Rectangle())
        .onTapGesture { nameFocused = true }
    }

    // MARK: Actions

    private func avatarURL(_ contact: Contact) -> URL? {
        contact.avatarFilename.map { store.avatarURL($0) }
    }

    private func create() async {
        nameFocused = false
        isCreating = true
        errorMessage = nil
        defer { isCreating = false }
        do {
            let group = try await kad.createGroup(name: trimmedName, members: Array(selected))
            Log.ui.info("Group created with \(group.members.count, privacy: .public) members")
            onCreated(group)
            dismiss()
        } catch {
            errorMessage = describe(error)
            Log.ui.error("Group creation failed: \(String(describing: error), privacy: .public)")
        }
    }
}

// MARK: - Shared member picking

/// The people picked so far, as pills you tap to remove.
struct PickedMemberPills: View {

    let picked: [Contact]
    @Binding var selected: Set<String>

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(picked) { contact in
                    Button { selected.remove(contact.phone) } label: {
                        HStack(spacing: 6) {
                            Text(firstName(contact.displayName))
                                .font(.subheadline)
                                .foregroundStyle(Palette.ink)
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Palette.muted)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .glassCapsule()
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Remove \(contact.displayName)"))
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)   // room for the glass edge
            .glassGroup(spacing: 4)
        }
        .scrollIndicators(.hidden)
    }

    private func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }
}

/// Everyone you can pick, in one card, with a check on the right. Stops
/// letting you pick once `limit` people are selected.
struct MemberPickerCard: View {

    let candidates: [Contact]
    @Binding var selected: Set<String>
    let limit: Int
    var emptyText: String = String(localized: "No contacts available. Add people from the People tab first.")

    private let store = ConversationStore.shared

    var body: some View {
        if candidates.isEmpty {
            Text(emptyText)
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPill(cornerRadius: 20)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(candidates.enumerated()), id: \.element.id) { index, contact in
                    if index > 0 {
                        Rectangle()
                            .fill(Palette.hairline)
                            .frame(height: 1)
                            .padding(.leading, 66)
                    }
                    row(contact)
                }
            }
            .glassPill(cornerRadius: 20)
        }
    }

    private func row(_ contact: Contact) -> some View {
        let isSelected = selected.contains(contact.phone)
        let isDisabled = !isSelected && selected.count >= limit

        return Button { toggle(contact.phone) } label: {
            HStack(spacing: 12) {
                AvatarView(name: contact.displayName,
                           imageURL: contact.avatarFilename.map { store.avatarURL($0) },
                           size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(contact.displayName)
                        .font(.body)
                        .foregroundStyle(isDisabled ? Palette.muted : Palette.ink)
                        .lineLimit(1)
                    if contact.displayName != contact.phone {
                        Text(contact.phone)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Palette.muted)
                    }
                }
                Spacer(minLength: 0)
                ZStack {
                    Circle()
                        .strokeBorder(Palette.hairlineStrong, lineWidth: 1.5)
                        .opacity(isSelected ? 0 : 1)
                    Circle()
                        .fill(Palette.ink)
                        .overlay(Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Palette.onInk))
                        .opacity(isSelected ? 1 : 0)
                }
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(Text(contact.displayName))
        .accessibilityValue(Text(isSelected ? "Selected" : "Not selected"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func toggle(_ phone: String) {
        if selected.contains(phone) {
            selected.remove(phone)
        } else if selected.count < limit {
            selected.insert(phone)
        }
    }
}

/// The prominent glass capsule at the bottom of the group screens, like
/// Message on a contact's card.
struct GroupActionButton: View {

    let title: String
    let isWorking: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isWorking {
                    ProgressView().tint(Palette.ink)
                } else {
                    Text(title)
                }
            }
            .font(.headline)
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .glassCapsule(tint: .glassProminent)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isWorking)
        .opacity(isEnabled || isWorking ? 1 : 0.35)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
}

// MARK: - Error text

@MainActor
func describe(_ error: Error) -> String {
    if let serviceError = error as? ServiceError {
        return serviceError.errorDescription ?? String(localized: "Something went wrong.")
    }
    return error.localizedDescription
}
