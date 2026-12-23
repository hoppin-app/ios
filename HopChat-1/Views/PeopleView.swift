//
//  PeopleView.swift
//  HopChat-1
//
//  Contact list: search, who is online, per-contact verification state, add by
//  number or import from the system address book. Blocked contacts have their
//  own page.
//
//  Design Contract §7 — contacts never expose IP/port to the user.
//

import SwiftUI

// MARK: - Verification state

/// How much we trust the key we hold for a contact.
nonisolated enum ContactTrustState: Equatable {
    /// The contact's signing key changed and the user has not reviewed it.
    case keyChanged
    /// Safety number compared and marked verified.
    case verified
    /// Pinned on first sight, never compared.
    case unverified

    var label: String {
        switch self {
        case .keyChanged: return String(localized: "Security code changed")
        case .verified:   return String(localized: "Verified")
        case .unverified: return String(localized: "Not verified")
        }
    }

    var symbol: String {
        switch self {
        case .keyChanged: return "exclamationmark.triangle.fill"
        case .verified:   return "checkmark.shield.fill"
        case .unverified: return "shield"
        }
    }
}

@MainActor
func contactTrustState(for phone: String, trust: TrustStore) -> ContactTrustState {
    if trust.hasPendingKeyChange(phone) { return .keyChanged }
    return trust.isVerified(phone) ? .verified : .unverified
}

// MARK: - People

/// How the contact list is ordered (persisted as `hoppin.people.sort`).
enum PeopleSort: String, CaseIterable, Identifiable {
    case name, recent, online
    var id: String { rawValue }

    var title: String {
        switch self {
        case .name:   return String(localized: "Name")
        case .recent: return String(localized: "Recently Added")
        case .online: return String(localized: "Online First")
        }
    }

    var symbol: String {
        switch self {
        case .name:   return "textformat"
        case .recent: return "clock"
        case .online: return "circle.fill"
        }
    }
}

/// The pages People pushes. Value links put them on the path, so the root
/// knows when it's covered and can hide the tab bar, like Settings.
private enum PeoplePage: Hashable {
    case blocked
}

/// Who needs a look first, who is online, then everyone in one glass card.
struct PeopleView: View {

    @StateObject private var store = ConversationStore.shared
    @StateObject private var kad   = KademliaService.shared
    @StateObject private var trust = TrustStore.shared

    @State private var path: [PeoplePage] = []
    @State private var searchText = ""
    @State private var selectedContact: Contact?
    @State private var showAddByNumber = false
    @AppStorage(AppConfig.Keys.peopleSort) private var sortRaw = PeopleSort.name.rawValue

    private var sort: PeopleSort { PeopleSort(rawValue: sortRaw) ?? .name }
    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        // One sort and one pass per redraw, instead of a sort for each list.
        let groups = partitioned
        // A search covers blocked people too; otherwise they have their page.
        let listed = isSearching ? groups.active + groups.blocked : groups.active
        let online = isSearching ? [] : groups.active.filter { presence(of: $0) == .online }
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if !groups.pending.isEmpty {
                        attentionCard(groups.pending)
                    }
                    if !online.isEmpty {
                        CardLabel("Online now")
                        onlineRow(online)
                    }
                    if !listed.isEmpty {
                        CardLabel(isSearching ? "Results · \(listed.count)" : "Everyone · \(listed.count)")
                        contactCard(listed)
                    } else if groups.pending.isEmpty {
                        emptyCard
                    }
                    if !isSearching, !groups.blocked.isEmpty {
                        blockedLink(groups.blocked.count)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .animation(.snappy, value: online.map(\.id))
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .appBackground()
            .toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)
            .navigationTitle("People")
            .navigationDestination(for: PeoplePage.self) { page in
                switch page {
                case .blocked: SettingsBlockedContactsView()
                }
            }
            .searchable(text: $searchText, prompt: Text("Search contacts"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker(selection: $sortRaw) {
                            ForEach(PeopleSort.allCases) { option in
                                Label(option.title, systemImage: option.symbol).tag(option.rawValue)
                            }
                        } label: {
                            Label("Sort By", systemImage: "arrow.up.arrow.down")
                        }
                        .pickerStyle(.menu)

                        ShareLink(item: AppConfig.inviteURL,
                                  subject: Text("Join me on hoppin"),
                                  message: Text("I'm using hoppin for private, end-to-end encrypted messages. Get it here:")) {
                            Label("Invite a Friend", systemImage: "square.and.arrow.up")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(Text("More"))
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showAddByNumber = true
                    } label: {
                        Image(systemName: "plus")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(Text("Add contact"))
                }
            }
            .sheet(item: $selectedContact) { contact in
                ContactDetailSheet(contact: contact)
            }
            .sheet(isPresented: $showAddByNumber) {
                ContactAddView()
            }
        }
    }

    // MARK: Needs a look

    /// Contacts whose security code changed: sending to them is paused.
    private func attentionCard(_ contacts: [Contact]) -> some View {
        GlassCard(wash: Palette.warnSoft) {
            ForEach(Array(contacts.enumerated()), id: \.element.id) { index, contact in
                if index > 0 { CardDivider() }
                Button { selectedContact = contact } label: {
                    HStack(spacing: 8) {
                        CardRowLabel(Text(verbatim: contact.displayName),
                                     subtitle: Text("New security code. Check it before you write."),
                                     symbol: "exclamationmark.shield.fill",
                                     symbolTint: Palette.warn)
                        Spacer(minLength: 8)
                        CardChevron()
                    }
                    .cardRow()
                }
                .buttonStyle(CardRowButtonStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Opens contact details"))
            }
        }
        .padding(.top, 4)
    }

    // MARK: Online

    private func onlineRow(_ contacts: [Contact]) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(contacts) { contact in
                    Button { selectedContact = contact } label: {
                        VStack(spacing: 6) {
                            AvatarView(name: contact.displayName,
                                       imageURL: avatarURL(for: contact),
                                       size: 56)
                                .overlay(alignment: .bottomTrailing) { PresenceDot(status: .online) }
                            Text(firstName(contact.displayName))
                                .font(.caption)
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                        }
                        .frame(width: 64)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(contact.displayName), \(PresenceStatus.online.label)"))
                    .accessibilityHint(Text("Opens contact details"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        // Out to the screen's edges, so the faces scroll off it rather than
        // being cut at the margin.
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .padding(.horizontal, -16)
    }

    private func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    // MARK: Everyone

    private func contactCard(_ contacts: [Contact]) -> some View {
        GlassCard {
            LazyVStack(spacing: 0) {
                ForEach(Array(contacts.enumerated()), id: \.element.id) { index, contact in
                    if index > 0 { CardDivider(inset: 70) }
                    contactRow(contact)
                }
            }
        }
    }

    private func contactRow(_ contact: Contact) -> some View {
        Button {
            selectedContact = contact
        } label: {
            ContactRow(contact: contact,
                       presence: presence(of: contact),
                       trustState: contactTrustState(for: contact.phone, trust: trust),
                       avatarURL: avatarURL(for: contact))
        }
        .buttonStyle(CardRowButtonStyle())
        .accessibilityHint(Text("Opens contact details"))
    }

    private var emptyCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(isSearching ? "No contacts match" : "No contacts yet")
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                Text(isSearching
                     ? "Try a different name or number."
                     : "Add someone by their phone number, or import them from your address book.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .padding(.top, 4)
    }

    // MARK: Blocked

    private func blockedLink(_ count: Int) -> some View {
        NavigationLink(value: PeoplePage.blocked) {
            GlassCard {
                HStack(spacing: 8) {
                    CardRowLabel("Blocked contacts", symbol: "hand.raised")
                    Spacer(minLength: 8)
                    Text(verbatim: "\(count)")
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                    CardChevron()
                }
                .cardRow()
            }
        }
        .buttonStyle(.plain)
        .padding(.top, 12)
        .accessibilityLabel(Text("Blocked contacts, \(count)"))
    }

    // MARK: Data

    private func presence(of contact: Contact) -> PresenceStatus {
        kad.presenceMap[contact.phone] ?? .offline
    }

    private func avatarURL(for contact: Contact) -> URL? {
        guard let filename = contact.avatarFilename else { return nil }
        return store.avatarURL(filename)
    }

    private var matching: [Contact] {
        let contacts = store.contacts.filter { $0.isSaved || $0.isBlocked }
        let byName: (Contact, Contact) -> Bool = {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        let all: [Contact]
        switch sort {
        case .name:
            all = contacts.sorted(by: byName)
        case .recent:
            all = contacts.sorted { $0.addedAt != $1.addedAt ? $0.addedAt > $1.addedAt : byName($0, $1) }
        case .online:
            let rank: (Contact) -> Int = {
                switch kad.presenceMap[$0.phone] ?? .offline {
                case .online: return 0
                case .recently: return 1
                case .offline: return 2
                }
            }
            all = contacts.sorted { rank($0) != rank($1) ? rank($0) < rank($1) : byName($0, $1) }
        }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.displayName.localizedCaseInsensitiveContains(query) ||
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.phone.contains(query)
        }
    }

    /// The matching contacts split into the three sections, keeping order.
    private var partitioned: (pending: [Contact], active: [Contact], blocked: [Contact]) {
        var pending: [Contact] = [], active: [Contact] = [], blocked: [Contact] = []
        let changed = trust.pendingKeyChanges
        for contact in matching {
            if contact.isBlocked { blocked.append(contact) }
            else if changed.contains(contact.phone) { pending.append(contact) }
            else { active.append(contact) }
        }
        return (pending, active, blocked)
    }
}

// MARK: - Contact row

/// Avatar, name and number. The right side stays empty for someone offline:
/// only news is worth a word.
struct ContactRow: View {
    let contact: Contact
    let presence: PresenceStatus
    let trustState: ContactTrustState
    var avatarURL: URL? = nil

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(name: contact.displayName, imageURL: avatarURL, size: 44)
                .overlay(alignment: .bottomTrailing) {
                    if isAround { PresenceDot(status: presence) }
                }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(contact.displayName)
                        .font(.body)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if trustState == .verified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.footnote)
                            .foregroundStyle(Palette.accent)
                    }
                }
                if contact.displayName != contact.phone {
                    Text(contact.phone)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if contact.isBlocked {
                Text("Blocked")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if isAround {
                Text(presence.label)
                    .font(.caption)
                    .foregroundStyle(presence == .online ? Color.green : Palette.muted)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 62)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var isAround: Bool { presence != .offline && !contact.isBlocked }

    private var accessibilityText: String {
        var parts = [contact.displayName, contact.phone, trustState.label, presence.label]
        if contact.isBlocked { parts.append(String(localized: "Blocked")) }
        return parts.joined(separator: ", ")
    }
}

#Preview {
    PeopleView()
}
