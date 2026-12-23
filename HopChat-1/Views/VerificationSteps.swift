//
//  VerificationSteps.swift
//  HopChat-1
//
//  The two reusable halves of every SMS flow (first registration and number
//  change): "enter a phone number" and "enter the 6-digit code".
//
//  Both steps are dumb: they collect input, show progress and render errors.
//  The caller supplies the async work, so `VerificationView` and
//  `ChangeNumberView` share the exact same screens.
//

import SwiftUI
import os

// MARK: - Error copy

nonisolated enum VerificationErrorText {

    /// Turns a thrown `ServiceError` / `ServerError` into something a person
    /// can act on. Unknown server codes fall through to the server's own text.
    static func text(for error: Error) -> String {
        if let service = error as? ServiceError {
            switch service {
            case .invalidPhone:
                return String(localized: "That doesn't look like a valid phone number. Include the country code, like +351 912 345 678.")
            case .unavailable:
                return String(localized: "No connection to hoppin. Check your internet and try again.")
            case .offline, .serverDown, .untrustedServer, .notConfigured:
                return service.errorDescription ?? String(localized: "Something went wrong.")
            case .notRegistered, .notOnhoppin:
                return String(localized: "That number isn't verified yet. Request a new code and try again.")
            case .blocked:
                return String(localized: "This number can't be verified right now.")
            case .suspended:
                return service.errorDescription ?? String(localized: "Something went wrong.")
            case .server(let message):
                return serverText(message)
            case .keyChangeUnacknowledged, .tooManyMembers, .contactAlreadyExists:
                return service.errorDescription ?? String(localized: "Something went wrong.")
            }
        }
        if let server = error as? ServerError {
            switch server {
            case .server("suspended", _):
                return ServiceError.suspended.errorDescription ?? ""
            case .server("rate_limited", let message):
                return rateLimitedText(message)
            case .server(let code, let message):
                return serverText(message.isEmpty ? code : message)
            case .timeout, .transport:
                return String(localized: "No connection to hoppin. Check your internet and try again.")
            case .offline:
                return ServiceError.offline.errorDescription ?? ""
            case .refused:
                return ServiceError.serverDown.errorDescription ?? ""
            case .untrustedServer:
                return ServiceError.untrustedServer.errorDescription ?? ""
            case .notConfigured:
                return ServiceError.notConfigured.errorDescription ?? ""
            case .badServerSignature:
                return String(localized: "The server's reply couldn't be verified. Try again later.")
            case .badResponse:
                return String(localized: "Unexpected reply from the server. Try again.")
            }
        }
        return error.localizedDescription
    }

    private static func serverText(_ raw: String) -> String {
        let lower = raw.lowercased()

        if lower.contains("server key not configured") {
            return "This build has no pinned server key, so it can't verify anything. (Developer: set hoppin.dev.serverKey or ship AppConfig.serverSigningKeyBase64.)"
        }
        if lower.contains("rate_limited") || lower.contains("rate limited") || lower.contains("too many requests") {
            if let seconds = firstInteger(in: raw) {
                return String(localized: "Too many attempts. Try again in \(wait(seconds)).")
            }
            return String(localized: "Too many attempts. Wait a few minutes and try again.")
        }
        if lower.contains("too_many_attempts") || lower.contains("too many attempts") {
            return String(localized: "Too many wrong codes. Request a new code to start over.")
        }
        if lower.contains("code_expired") || lower.contains("expired") {
            return String(localized: "That code has expired. Request a new one.")
        }
        if lower.contains("invalid_code") || lower.contains("invalid code") {
            return String(localized: "That code isn't right. Check the SMS and try again.")
        }
        if lower.contains("invalid_phone") {
            return String(localized: "That doesn't look like a valid phone number. Include the country code.")
        }
        if lower.contains("not_registered") {
            return String(localized: "That number isn't verified yet. Request a new code and try again.")
        }
        if lower.contains("internal") || raw.isEmpty {
            return String(localized: "The server had a problem. Try again in a moment.")
        }
        return raw
    }

    /// The relay's `rate_limited` messages, from `start_verification` and
    /// `confirm_verification` in bootstrap.py. Its limits are per hour, sliding.
    private static func rateLimitedText(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("codes requested") {
            return String(localized: "Too many codes have been requested. Wait up to an hour, then try again.")
        }
        if lower.contains("attempts") {
            // The review number's lock after repeated wrong codes; it lasts a day.
            return String(localized: "Too many wrong codes for this number. Try again later.")
        }
        if let seconds = firstInteger(in: message) {
            return String(localized: "Too many attempts. Try again in \(wait(seconds)).")
        }
        return String(localized: "Too many attempts. Wait a few minutes and try again.")
    }

    private static func wait(_ seconds: Int) -> String {
        if seconds < 60 { return String(localized: "\(seconds) seconds") }
        let minutes = Int((Double(seconds) / 60).rounded(.up))
        return String(localized: "\(minutes) minutes")
    }

    private static func firstInteger(in s: String) -> Int? {
        var digits = ""
        for ch in s where ch.isASCII {
            if ch.isNumber { digits.append(ch) }
            else if !digits.isEmpty { break }
        }
        return Int(digits)
    }
}

// MARK: - Phone step

/// Collects a phone number, previews the normalized E.164 form, and hands the
/// raw text to `onSubmit`. `intro` goes between the title and the field.
struct PhoneNumberStep<Intro: View>: View {

    let title: String
    let explanation: String
    var prefill: String = ""
    /// The small label above the field, when `intro` separates it from the title.
    var fieldLabel: LocalizedStringKey? = nil
    var submitTitle: String = String(localized: "Send Code")
    var isEnabled = true
    /// Returns the normalized phone and the seconds until a resend is allowed.
    let onSubmit: (String) async throws -> Void
    @ViewBuilder var intro: (Bool) -> Intro

    @State private var raw = ""
    @State private var isWorking = false
    @State private var errorText: String?
    @FocusState private var focused: Bool

    private var normalized: String? { PhoneNumber.normalize(raw) }
    private var canSubmit: Bool { normalized != nil && !isWorking && isEnabled }

    var body: some View {
        CardPage(title, subtitle: Text(explanation)) { revealed in
            intro(revealed)

            VStack(alignment: .leading, spacing: 6) {
                if let fieldLabel { CardLabel(fieldLabel, top: 10) }
                GlassCard(cornerRadius: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Phone number")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                            .accessibilityHidden(true)
                        phoneField
                    }
                    .padding(14)
                }
                .contentShape(Rectangle())
                .onTapGesture { focused = true }

                phoneStatus
                    .font(.footnote)
                    .padding(.horizontal, 16)
            }
            .rise(2, revealed)

            CardFootnote(Text("Your number is sent to the hoppin server so it can text you a code and issue your certificate. It is never shared with other services."))
                .rise(3, revealed)
        } bottom: {
            CardPageButton(Text(submitTitle), isWorking: isWorking, error: errorText) { submit() }
                .disabled(!canSubmit)
                .accessibilityIdentifier("verification.submit")
        }
        .onAppear {
            if raw.isEmpty, !prefill.isEmpty { raw = prefill }
        }
    }

    private var phoneField: some View {
        TextField("+351 912 345 678", text: $raw)
            .font(.title3.monospacedDigit())
            // The phone pad hides "+" behind a long-press on 0 (and
            // hardware keyboards type it as "*"), which made
            // international numbers impossible to enter.
            .keyboardType(.numbersAndPunctuation)
            .textContentType(.telephoneNumber)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onChange(of: raw) { _, new in
                let clean = PhoneNumber.sanitizeInput(new)
                if clean != new { raw = clean }
            }
            .focused($focused)
            .frame(minHeight: 32)
            .accessibilityLabel(Text("Phone number, including country code"))
            .accessibilityIdentifier("verification.phoneField")
            .onSubmit { submit() }
    }

    @ViewBuilder private var phoneStatus: some View {
        if let normalized {
            Label {
                Text("We'll verify \(normalized)")
            } icon: {
                Image(systemName: "checkmark.circle.fill")
            }
            .foregroundStyle(Palette.muted)
        } else if !raw.isEmpty {
            Label {
                Text("Add your country code, like +351 or +1.")
            } icon: {
                Image(systemName: "exclamationmark.circle.fill")
            }
            .foregroundStyle(Palette.warn)
        }
    }

    private func submit() {
        guard canSubmit else { return }
        focused = false
        errorText = nil
        isWorking = true
        Task {
            do {
                try await onSubmit(raw)
            } catch {
                errorText = VerificationErrorText.text(for: error)
                Log.ui.error("Verification request failed: \(String(describing: error), privacy: .public)")
            }
            isWorking = false
        }
    }
}

extension PhoneNumberStep where Intro == EmptyView {
    init(title: String, explanation: String, prefill: String = "",
         submitTitle: String = String(localized: "Send Code"),
         onSubmit: @escaping (String) async throws -> Void) {
        self.init(title: title, explanation: explanation, prefill: prefill,
                  submitTitle: submitTitle, onSubmit: onSubmit) { _ in EmptyView() }
    }
}

// MARK: - Code step

/// Six-digit OTP entry with auto-submit, a resend countdown and a way back.
struct VerificationCodeStep: View {

    let phone: String
    var retryAfter: Int
    let onConfirm: (String) async throws -> Void
    /// Returns a fresh `retryAfter`.
    let onResend: () async throws -> Int
    let onBack: () -> Void

    @State private var code = ""
    @State private var isWorking = false
    @State private var errorText: String?
    /// Changes only when a countdown starts. The ticking lives in `ResendRow`.
    @State private var countdown = ResendRow.Countdown(seconds: 0, token: 0)
    @FocusState private var focused: Bool

    var body: some View {
        CardPage(String(localized: "Enter Your Code"),
                 subtitle: Text("We sent a 6-digit code by SMS to \(phone). It expires in 10 minutes.")) { revealed in
            // There from the start: it takes the keyboard as the page opens.
            codeField

            if let errorText {
                ErrorNotice(text: errorText)
                    .padding(.horizontal, 4)
            }

            if isWorking {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else if code.count == 6 {
                // Six digits confirm on their own. This is for the rare time
                // they were typed while another request was running.
                Button("Verify") { confirm() }
                    .buttonStyle(CardChipButtonStyle())
                    .frame(maxWidth: .infinity)
            }

            ResendRow(countdown: countdown,
                      isWorking: isWorking,
                      onResend: resend,
                      onBack: onBack)
                .rise(1, revealed)
        }
        .onAppear {
            focused = true
            if countdown.token == 0 { startCountdown(retryAfter) }
        }
    }

    /// Six boxes drawn over one real field. The field stays a single plain
    /// `TextField`, so the keyboard's "From Messages" code still fills it.
    private var codeField: some View {
        TextField(text: $code) { Text(verbatim: "") }
            .font(.system(.title, design: .monospaced))
            .foregroundStyle(.clear)
            .tint(.clear)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .focused($focused)
            .frame(maxWidth: .infinity, minHeight: 60)
            .accessibilityLabel(Text("Six digit verification code"))
            .onChange(of: code) { _, new in
                let digits = String(new.filter(\.isNumber).prefix(6))
                if digits != new { code = digits }
                if digits.count == 6, !isWorking { confirm() }
            }
            .background {
                CodeBoxes(code: code, isFocused: focused)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
    }

    private func startCountdown(_ seconds: Int) {
        countdown = ResendRow.Countdown(seconds: max(0, seconds), token: countdown.token + 1)
    }

    private func confirm() {
        guard code.count == 6, !isWorking else { return }
        focused = false
        errorText = nil
        isWorking = true
        let entered = code
        Task {
            do {
                try await onConfirm(entered)
            } catch {
                errorText = VerificationErrorText.text(for: error)
                code = ""
                Log.ui.error("Code confirmation failed: \(String(describing: error), privacy: .public)")
            }
            isWorking = false
        }
    }

    private func resend() {
        guard !isWorking else { return }
        errorText = nil
        isWorking = true
        Task {
            do {
                let next = try await onResend()
                startCountdown(next)
                code = ""
                focused = true
            } catch {
                errorText = VerificationErrorText.text(for: error)
            }
            isWorking = false
        }
    }
}

/// The resend countdown and "Wrong number?". Kept apart from the code field on
/// purpose: a tick that re-renders the field resets the keyboard session, and
/// iOS then drops the "From Messages" code when it is tapped.
private struct ResendRow: View {

    struct Countdown: Equatable {
        var seconds: Int
        /// Bumped to restart the countdown, even with the same `seconds`.
        var token: Int
    }

    let countdown: Countdown
    let isWorking: Bool
    let onResend: () -> Void
    let onBack: () -> Void

    @State private var remaining = 0

    var body: some View {
        HStack(spacing: 12) {
            if remaining > 0 {
                pill(Text("Resend in \(remaining)s"), color: Palette.muted)
                    .monospacedDigit()
                    .accessibilityLabel(Text("You can request a new code in \(remaining) seconds"))
            } else {
                Button {
                    onResend()
                } label: {
                    pill(Text("Send a new code"), color: Palette.ink, interactive: true)
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
            }

            Button {
                onBack()
            } label: {
                pill(Text("Wrong number?"), color: Palette.ink, interactive: true)
            }
            .buttonStyle(.plain)
        }
        .glassGroup(spacing: 4)
        .task(id: countdown) {
            remaining = countdown.seconds
            while remaining > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                remaining -= 1
            }
        }
    }

    private func pill(_ text: Text, color: Color, interactive: Bool = false) -> some View {
        text
            .font(.subheadline.weight(.medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .glassCapsule(interactive: interactive)
            .contentShape(Capsule())
    }
}

/// The code's six boxes, with a violet ring round the next one to fill.
private struct CodeBoxes: View {
    let code: String
    let isFocused: Bool

    var body: some View {
        let digits = Array(code)
        HStack(spacing: 8) {
            ForEach(0..<6, id: \.self) { index in
                Text(verbatim: index < digits.count ? String(digits[index]) : "")
                    .font(.system(.title, design: .rounded, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .cardSurface(cornerRadius: 16)
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Palette.accent, lineWidth: 2)
                            .opacity(isFocused && index == digits.count ? 1 : 0)
                    }
            }
        }
        .animation(.snappy(duration: 0.15), value: digits.count)
    }
}

// MARK: - Shared error notice

struct ErrorNotice: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundStyle(.red)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
