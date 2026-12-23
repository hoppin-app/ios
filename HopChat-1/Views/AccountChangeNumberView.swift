//
//  AccountChangeNumberView.swift
//  HopChat-1
//
//  Moves the account's certificate to a new phone number. Presented from
//  Settings; initialisable with no arguments.
//

import SwiftUI

struct ChangeNumberView: View {

    @Environment(\.dismiss) private var dismiss
    @StateObject private var service = KademliaService.shared

    private enum Step: Equatable {
        case phone
        case code(phone: String, retryAfter: Int)
        case done(phone: String)
    }

    @State private var step: Step = .phone

    init() {}

    var body: some View {
        Group {
            switch step {
            case .phone:
                PhoneNumberStep(
                    title: String(localized: "Change number"),
                    explanation: currentNumber,
                    fieldLabel: "New Number",
                    isEnabled: service.isRegistered,
                    onSubmit: { raw in
                        let result = try await service.startNumberChange(newPhone: raw)
                        step = .code(phone: result.normalizedPhone, retryAfter: result.retryAfter)
                    },
                    intro: { revealed in points.rise(1, revealed) }
                )

            case .code(let phone, let retryAfter):
                VerificationCodeStep(
                    phone: phone,
                    retryAfter: retryAfter,
                    onConfirm: { code in
                        try await service.confirmNumberChange(newPhone: phone, code: code)
                        step = .done(phone: phone)
                    },
                    onResend: {
                        let result = try await service.startNumberChange(newPhone: phone)
                        return result.retryAfter
                    },
                    onBack: { step = .phone }
                )

            case .done(let phone):
                success(phone)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The number being left behind, under the title.
    private var currentNumber: String {
        service.isRegistered && !service.myPhone.isEmpty
            ? String(localized: "Currently \(service.myPhone)")
            : String(localized: "Verify a number first.")
    }

    // MARK: - What changes

    private var points: some View {
        GlassCard {
            CardInfoRow(CardRowLabel("Your chats and keys move with you",
                                     subtitle: Text("Only the number on your certificate changes."),
                                     symbol: "checkmark.seal.fill", symbolTint: Palette.accent))
            CardDivider()
            CardInfoRow(CardRowLabel("Your contacts are told automatically",
                                     subtitle: Text("Their app follows you to the new number, with no security warning."),
                                     symbol: "paperplane.fill", symbolTint: Palette.accent))
            CardDivider()
            CardInfoRow(CardRowLabel("The old number stops working",
                                     subtitle: Text("Messages sent to it won't reach you, and someone else can verify it later."),
                                     symbol: "xmark.circle.fill", symbolTint: Palette.warn))
        }
    }

    // MARK: - Success

    private func success(_ phone: String) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(Palette.accent)
                .frame(width: 96, height: 96)
                .glassCircle(interactive: false)
                .accessibilityHidden(true)
            Text("You're on \(phone)")
                .hopTitle(.title2)
                .multilineTextAlignment(.center)
            Text("Your contacts have been notified. Your old number no longer reaches this device.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24)
            Spacer()
            CardPageButton(Text("Done")) { dismiss() }
        }
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity)
        .appBackground()
        // The tab bar would sit on top of "Done", and there is nowhere else
        // to go from here anyway.
        .toolbar(.hidden, for: .tabBar)
    }
}

#Preview {
    NavigationStack { ChangeNumberView() }
}
