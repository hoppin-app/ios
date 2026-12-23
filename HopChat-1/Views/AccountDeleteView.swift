//
//  AccountDeleteView.swift
//  HopChat-1
//
//  Account deletion + local wipe. Presented from Settings; initialisable with
//  no arguments. Deliberately explicit about what disappears — this is the one
//  screen in the app with no undo.
//

import SwiftUI
import os

struct DeleteAccountView: View {

    @Environment(\.dismiss) private var dismiss
    @StateObject private var service = KademliaService.shared

    @State private var confirmation = ""
    @State private var isWorking = false
    @State private var errorText: String?
    @State private var showFinalAlert = false
    @FocusState private var focused: Bool

    private var isConfirmed: Bool {
        confirmation.trimmingCharacters(in: .whitespaces).uppercased() == "DELETE"
    }

    init() {}

    var body: some View {
        CardPage(String(localized: "Delete account"),
                 subtitle: service.myPhone.isEmpty ? nil : Text("Signed in as \(service.myPhone)")) { revealed in
            CardSection(title: "Erased from this iPhone") {
                CardInfoRow(CardRowLabel("Chats, groups and photos", symbol: "bubble.left.and.bubble.right"))
                CardDivider()
                CardInfoRow(CardRowLabel("Contacts, blocks and verifications", symbol: "person.2"))
                CardDivider()
                CardInfoRow(CardRowLabel("Your encryption keys and every app setting", symbol: "key"))
            }
            .rise(1, revealed)

            CardSection(title: "Removed from the server") {
                CardInfoRow(CardRowLabel("Your number and certificate",
                                         subtitle: Text("Nobody can look you up, and the number is free for a new sign-up."),
                                         symbol: "person.text.rectangle"))
                CardDivider()
                CardInfoRow(CardRowLabel("Messages still waiting for you",
                                         subtitle: Text("Undelivered messages are lost."),
                                         symbol: "tray"))
            }
            .rise(2, revealed)

            GlassCard(wash: Color.red.opacity(0.12)) {
                CardInfoRow(CardRowLabel("This cannot be undone. hoppin keeps no backup, not on the server and not in iCloud.",
                                         symbol: "exclamationmark.triangle.fill", symbolTint: .red))
            }
            .padding(.top, 6)
            .rise(3, revealed)

            confirmField.rise(4, revealed)
        } bottom: {
            CardPageButton(Text("Delete My Account"), isDestructive: true,
                           isWorking: isWorking, error: errorText) {
                showFinalAlert = true
            }
            .disabled(!isConfirmed || isWorking || !service.isRegistered)
        }
        .alert(Text("Delete your hoppin account?"), isPresented: $showFinalAlert) {
            Button(role: .cancel) { } label: { Text("Cancel") }
            Button(role: .destructive) { performDelete() } label: { Text("Delete Everything") }
        } message: {
            Text("Your account and everything hoppin stores on this iPhone will be erased. This cannot be undone.")
        }
    }

    private var confirmField: some View {
        GlassCard(cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Type DELETE to confirm")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
                TextField("DELETE", text: $confirmation)
                    .font(.system(.title3, design: .monospaced))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .frame(minHeight: 32)
                    .accessibilityLabel(Text("Type the word DELETE to confirm"))
            }
            .padding(14)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }

    // MARK: - Delete

    private func performDelete() {
        guard isConfirmed, !isWorking else { return }
        focused = false
        errorText = nil
        isWorking = true
        Task {
            do {
                try await service.deleteAccountAndWipe()
                Log.ui.info("Account deleted and local state wiped")
                // The root view watches `isRegistered` and returns to onboarding.
                dismiss()
            } catch {
                errorText = offlineAwareText(for: error)
                Log.ui.error("Account deletion failed: \(String(describing: error), privacy: .public)")
            }
            isWorking = false
        }
    }

    private func offlineAwareText(for error: Error) -> String {
        if let service = error as? ServiceError, service.isUnreachable {
            return String(localized: "hoppin couldn't reach the server, so nothing was deleted. Your messages are still here. Connect to the internet and try again.")
        }
        return VerificationErrorText.text(for: error)
    }
}

#Preview {
    NavigationStack { DeleteAccountView() }
}
