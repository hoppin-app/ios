//
//  ContactAddView.swift
//  HopChat-1
//
//  Add a contact by phone number (typed, or pre-filled from the address-book
//  picker). The number is normalized to E.164 before it is sent anywhere.
//

import SwiftUI
import os

nonisolated struct ContactPrefill: Identifiable, Hashable {
    let id = UUID()
    let phone: String
    let name: String
}

/// Laid out like a contact's own card (`ContactDetailSheet`): the big
/// two-line name with a live glass avatar on the right, the number in a
/// glass card, quick ways to fill it in, and the prominent glass Add button
/// within thumb reach. The blocks rise in turn, like the profile's.
struct ContactAddView: View {

    var prefill: ContactPrefill? = nil

    private let kad = KademliaService.shared
    @Environment(\.dismiss) private var dismiss

    @State private var rawPhone = ""
    @State private var name = ""
    @State private var isAdding = false
    @State private var errorMessage: String?
    @State private var notOnhoppin = false
    @State private var addedName: String?
    @State private var showPicker = false
    @State private var pickedContact: ImportedContact?
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Field?

    private enum Field { case phone, name }

    private var normalized: String? { PhoneNumber.normalize(rawPhone) }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasTypedPhone: Bool { !rawPhone.trimmingCharacters(in: .whitespaces).isEmpty }

    private var nameParts: (first: String, rest: String) {
        guard !trimmedName.isEmpty else {
            return (String(localized: "New"), String(localized: "contact"))
        }
        let words = trimmedName.split(separator: " ", maxSplits: 1).map(String.init)
        return (words.first ?? trimmedName, words.count > 1 ? words[1] : "")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    hero
                    phoneCard.rise(1, revealed)
                    nameCard.rise(2, revealed)
                    Group {
                        if notOnhoppin {
                            inviteCard
                        } else {
                            quickFill
                        }
                    }
                    .rise(3, revealed)
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }
                    Label("Only you see this name. Messages are end-to-end encrypted.", systemImage: "lock.fill")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                        .rise(4, revealed)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .compositingGroup()
            }
            .scrollIndicators(.hidden)
            // The form is shorter than the screen: let it bounce anyway, so a
            // pull down always drags the keyboard away (the number pad has no
            // return key).
            .scrollBounceBehavior(.always)
            .scrollDismissesKeyboard(.interactively)
            // At the top of a sheet a pull down closes the sheet first. While
            // typing, it should put the keyboard away instead; once it's gone,
            // the same pull closes the sheet as usual.
            .interactiveDismissDisabled(focus != nil)

                // Below the content, not floating over it, and pinned to the
                // bottom of the page: the keyboard covers it rather than
                // pushing it up over the text.
                addButton
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .appBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if let prefill, rawPhone.isEmpty {
                    rawPhone = prefill.phone
                    name = prefill.name
                }
            }
            .task {
                if reduceMotion { revealed = true } else {
                    try? await Task.sleep(for: .milliseconds(100))
                    withAnimation { revealed = true }
                }
                guard prefill == nil else {return }
                try? await Task.sleep(for: .milliseconds(250))
                focus = .phone
            }
            .onChange(of: rawPhone) { _, new in
                let clean = PhoneNumber.sanitizeInput(new)
                if clean != new { rawPhone = clean }
                notOnhoppin = false
                errorMessage = nil
            }
            .contactPicker(isPresented: $showPicker) { picked in
                guard let picked else { return }
                if picked.numbers.count == 1 {
                    fill(phone: picked.numbers[0], name: picked.name)
                } else if picked.numbers.count > 1 {
                    pickedContact = picked
                }
            }
            .sheet(item: $pickedContact) { picked in
                ContactNumberChooser(contact: picked) { number in
                    pickedContact = nil
                    guard let number else { return }
                    fill(phone: number, name: picked.name)
                }
            }
            .alert("Contact added",
                   isPresented: Binding(get: { addedName != nil },
                                        set: { if !$0 { addedName = nil } })) {
                Button("Done") {
                    addedName = nil
                    dismiss()
                }
            } message: {
                Text("\(addedName ?? "") was added. Messages to them are end-to-end encrypted.")
            }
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
                if !nameParts.rest.isEmpty {
                    Text(nameParts.rest)
                        .font(.system(size: 40, weight: .bold))
                        .tracking(-1)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
            .accessibilityHidden(true)
            .rise(0, revealed)
            Spacer(minLength: 0)
            // The profile's quiet glass avatar; fills in with their
            // initials as you type the name.
            Color.clear
                .glassCircle(interactive: false)
                .overlay {
                    if trimmedName.isEmpty {
                        Image(systemName: "person.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(Palette.muted)
                    } else {
                        Text(AvatarView.initials(for: trimmedName))
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .foregroundStyle(Palette.muted)
                    }
                }
                .frame(width: 84, height: 84)
                .shadow(color: Palette.shadow, radius: 12, y: 6)
                .accessibilityHidden(true)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .animation(.snappy, value: trimmedName.isEmpty)
    }

    // MARK: Fields

    private var phoneCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Phone number").font(.caption).foregroundStyle(Palette.muted)
                TextField("+351 912 345 678", text: $rawPhone)
                    .font(.title3.monospacedDigit())
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($focus, equals: .phone)
                    .frame(minHeight: 32)
                    .accessibilityLabel(Text("Phone number"))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassPill(cornerRadius: 20)
            .contentShape(Rectangle())
            .onTapGesture { focus = .phone }

            phoneStatus
                .font(.footnote)
                .padding(.horizontal, 4)
        }
    }

    @ViewBuilder private var phoneStatus: some View {
        if let normalized {
            Label("Will be added as \(normalized)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityLabel(Text("Will be added as \(spacedDigits(normalized))"))
        } else if hasTypedPhone {
            Text("That doesn't look like a valid phone number. Include the country code, for example +351 912 345 678.")
                .foregroundStyle(.red)
        } else {
            Text("Include the country code, for example +351 912 345 678.")
                .foregroundStyle(Palette.muted)
        }
    }

    private var nameCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Name · optional").font(.caption).foregroundStyle(Palette.muted)
            TextField("How you'll see them", text: $name)
                .font(.body)
                .textContentType(.name)
                .textInputAutocapitalization(.words)
                .focused($focus, equals: .name)
                .submitLabel(.done)
                .onSubmit { if normalized != nil { Task { await add() } } }
                .frame(minHeight: 32)
                .accessibilityLabel(Text("Name, optional"))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPill(cornerRadius: 20)
        .contentShape(Rectangle())
        .onTapGesture { focus = .name }
    }

    // MARK: Quick fill

    private var quickFill: some View {
        HStack(spacing: 12) {
            Button { showPicker = true } label: {
                smallTile(String(localized: "From Contacts"), symbol: "person.crop.circle.badge.plus")
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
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

    // MARK: Not on hoppin

    private var inviteCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("They're not on hoppin yet", systemImage: "person.crop.circle.badge.questionmark")
                .font(.headline)
            Text("Send them an invite and try again once they've joined.")
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
            ShareLink(item: AppConfig.inviteURL) {
                Label("Invite them", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .glassCapsule(tint: .glassProminent)
                    .contentShape(Capsule())
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPill(cornerRadius: 24)
        .padding(.top, 4)
    }

    // MARK: Add

    private var addButton: some View {
        Button {
            Task { await add() }
        } label: {
            Group {
                if isAdding {
                    ProgressView().tint(Palette.ink)
                } else {
                    Text(notOnhoppin ? "Try Again" : "Add Contact")
                }
            }
            .font(.headline)
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            // The screen's one prominent action, like Message on a contact.
            .glassCapsule(tint: .glassProminent)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(normalized == nil || isAdding)
        .opacity(normalized == nil ? 0.35 : 1)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    // MARK: Actions

    private func fill(phone: String, name picked: String) {
        rawPhone = PhoneNumber.sanitizeInput(phone)
        if trimmedName.isEmpty { name = picked }
    }

    private func add() async {
        guard let phone = normalized else { return }
        focus = nil
        isAdding = true
        errorMessage = nil
        notOnhoppin = false
        defer { isAdding = false }

        do {
            let contact = try await kad.addContact(phone: phone,
                                                   name: trimmedName.isEmpty ? nil : trimmedName)
            Log.ui.notice("contact added")
            addedName = contact.displayName
        } catch ServiceError.notOnhoppin {
            notOnhoppin = true
        } catch let error as ServiceError {
            errorMessage = error.errorDescription ?? String(localized: "Couldn't add this contact.")
        } catch {
            errorMessage = String(localized: "Couldn't add this contact. Check your connection and try again.")
        }
    }
}

/// Reads a number/digit string aloud one character at a time for VoiceOver.
nonisolated func spacedDigits(_ s: String) -> String {
    s.map { String($0) }.joined(separator: " ")
}
