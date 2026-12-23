//
//  ReportView.swift
//  HopChat-1
//
//  Report a contact to the operator, with an explicit opt-in before any message
//  text leaves the device, and a block-as-well option (on by default).
//

import SwiftUI
import os

nonisolated enum ReportReason: String, CaseIterable, Identifiable {
    case spam
    case harassment
    case impersonation
    case illegal
    case other

    nonisolated var id: String { rawValue }

    var title: String {
        switch self {
        case .spam:          return String(localized: "Spam or scam")
        case .harassment:    return String(localized: "Harassment or abuse")
        case .impersonation: return String(localized: "Pretending to be someone else")
        case .illegal:       return String(localized: "Illegal content")
        case .other:         return String(localized: "Something else")
        }
    }
}

struct ReportView: View {

    let contact: Contact

    @StateObject private var kad   = KademliaService.shared
    @StateObject private var store = ConversationStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var reason: ReportReason = .spam
    @State private var details = ""
    @State private var includeMessages = false
    @State private var blockToo = true
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var didSubmit = false

    private var evidence: [StoredMessage] {
        store.recentMessages(with: contact.phone, limit: 20)
    }

    private var needsDetails: Bool {
        reason == .other && details.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            CardPage(String(localized: "Report"), name: contact.displayName) { revealed in
                reasonSection.rise(1, revealed)
                detailsSection.rise(2, revealed)
                evidenceSection.rise(3, revealed)
                blockSection.rise(4, revealed)
            } accessory: {
                HeroAvatar(name: contact.displayName,
                           imageURL: contact.avatarFilename.map { store.avatarURL($0) })
            } bottom: {
                CardPageButton(Text("Submit Report"), isDestructive: true,
                               isWorking: isSubmitting, error: errorMessage) {
                    Task { await submit() }
                }
                .disabled(isSubmitting || needsDetails)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .alert("Report sent", isPresented: $didSubmit) {
                Button("Done") { dismiss() }
            } message: {
                Text(blockToo
                     ? "Thanks, we'll review it. This person is now blocked."
                     : "Thanks, we'll review it.")
            }
        }
    }

    // MARK: Reason

    private var reasonSection: some View {
        GlassCard {
            ForEach(Array(ReportReason.allCases.enumerated()), id: \.element) { index, option in
                if index > 0 { CardDivider(inset: 16) }
                let isSelected = option == reason
                Button {
                    withAnimation(.snappy) { reason = option }
                } label: {
                    HStack(spacing: 8) {
                        CardRowLabel(Text(option.title))
                        Spacer(minLength: 8)
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(Palette.accent)
                                .transition(.scale.combined(with: .opacity))
                                .accessibilityHidden(true)
                        }
                    }
                    .cardRow()
                }
                .buttonStyle(CardRowButtonStyle())
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    // MARK: Details

    private var detailsSection: some View {
        CardSection(footnote: Text(reason == .other
                                   ? "Tell us what happened so we can review it."
                                   : "Anything else we should know?")) {
            TextField("Add details (optional)", text: $details, axis: .vertical)
                .lineLimit(2...6)
                .padding(16)
                .accessibilityLabel(Text("Additional details, optional"))
        }
    }

    // MARK: Evidence

    private var evidenceSection: some View {
        CardSection(title: "Evidence", footnote: evidenceNote) {
            Toggle(isOn: $includeMessages.animation(.snappy)) {
                CardRowLabel("Include recent messages",
                             subtitle: Text("The ones this person sent you."),
                             symbol: "text.bubble")
            }
            .cardRow()

            if includeMessages && !evidence.isEmpty {
                CardDivider(inset: 16)
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(evidence) { message in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(message.body)
                                    .font(.footnote)
                                    .foregroundStyle(Palette.ink)
                                Text(message.timestamp, style: .date)
                                    .font(.caption2)
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10)
                } label: {
                    Text("Preview what would be sent (\(evidence.count))")
                        .font(.subheadline)
                        .foregroundStyle(Palette.ink)
                }
                .tint(Palette.muted)
                .padding(16)
            }
        }
    }

    /// What including messages means, said before anything leaves the phone.
    private var evidenceNote: Text {
        guard includeMessages else {
            return Text("Off by default. Your messages stay end-to-end encrypted and the operator cannot read them unless you turn this on.")
        }
        return Text(evidence.isEmpty
                    ? "You have no received messages from this person to include."
                    : "These messages will be sent to the hoppin operator in readable form. Nothing else from your chats is shared.")
    }

    // MARK: Block

    private var blockSection: some View {
        CardSection(footnote: Text("Blocking stops their messages from reaching you. You can unblock them later from their contact page.")) {
            Toggle(isOn: $blockToo) {
                CardRowLabel("Block this person too", symbol: "hand.raised")
            }
            .cardRow()
        }
    }

    private func submit() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        let trimmed = details.trimmingCharacters(in: .whitespacesAndNewlines)
        let reasonString = trimmed.isEmpty ? reason.rawValue : "\(reason.rawValue): \(trimmed)"
        do {
            try await kad.report(phone: contact.phone,
                                 reason: reasonString,
                                 includeRecentMessages: includeMessages)
            if blockToo { kad.block(phone: contact.phone) }
            Log.ui.notice("report submitted")
            didSubmit = true
        } catch let error as ServiceError {
            // Blocking is local, so honour it even when the report could not be sent.
            if blockToo { kad.block(phone: contact.phone) }
            let detail = error.errorDescription ?? String(localized: "Couldn't send the report.")
            errorMessage = String(localized: "\(detail) Your report wasn't sent. Try again when you're back online.")
        } catch {
            if blockToo { kad.block(phone: contact.phone) }
            errorMessage = String(localized: "Couldn't send the report. Check your connection and try again.")
        }
    }
}
