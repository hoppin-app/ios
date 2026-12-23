//
//  PushRegistration.swift
//  HopChat-1
//
//  The device half of push: getting an APNs token from iOS and telling the
//  relay about it — or telling the relay to forget it.
//
//  What the relay can do with the token is deliberately small. Its push
//  payload carries no sender and no text, only `mutable-content`, so all Apple
//  and the relay learn is that *something* arrived for this account. The real
//  sender and message are filled in on the device.
//
//  Registration is conditional on two things, re-checked every time:
//    • the in-app "Message notifications" switch, and
//    • the iOS permission.
//  Turning either off clears the token on the relay, so the phone stops being
//  woken at all rather than being woken for a notification that is suppressed.
//

import Foundation
import Combine
import UIKit
import UserNotifications
import os

@MainActor
final class PushRegistration: ObservableObject {

    static let shared = PushRegistration()

    /// Records that a token was sent, without persisting the token itself.
    private static let memoKey = "hoppin.push.registered"

    private let defaults: UserDefaults
    private let service: KademliaService
    private let authorization: @MainActor () async -> Bool
    private let registerToken: @MainActor (String, Bool) async -> Bool
    private var pendingToken: Data?
    private var registrationTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    @Published private(set) var registrationFailed = false

    init(defaults: UserDefaults = .standard, service: KademliaService = .shared,
         authorization: @escaping @MainActor () async -> Bool = {
             switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
             case .authorized, .provisional, .ephemeral: return true
             default: return false
             }
         },
         registerToken: (@MainActor (String, Bool) async -> Bool)? = nil) {
        self.defaults = defaults
        self.service = service
        self.authorization = authorization
        self.registerToken = registerToken ?? { token, sandbox in
            await service.registerPushToken(token, sandbox: sandbox)
        }
        if defaults.object(forKey: Self.memoKey) is String {
            defaults.set(true, forKey: Self.memoKey)
        }
    }

    /// Whether this install has registered a token that has not been withdrawn.
    var isRegisteredWithRelay: Bool {
        defaults.object(forKey: Self.memoKey) != nil
    }

    // MARK: - Entry points

    /// Asks iOS for a device token when the user has agreed to notifications,
    /// and withdraws the old one when they have not. Safe to call on every
    /// launch and whenever the notification settings change.
    func refresh() async {
        guard service.isRegistered else { return }

        guard notificationsEnabled, await authorization() else {
            await withdraw()
            return
        }

        // iOS answers on the app delegate, not here: the token arrives in
        // `didRegister(deviceToken:)` below, which may be several seconds later
        // or never (no network, no entitlement, Simulator without a paired Mac
        // push service).
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// iOS handed us a token. Re-register it even if it has not changed: the
    /// relay may have lost or discarded its copy.
    func didRegister(deviceToken: Data) {
        guard !deviceToken.isEmpty else { return }
        pendingToken = deviceToken
        guard registrationTask == nil else { return }
        registrationTask = Task { [weak self] in
            guard let self else { return }
            await self.sendPendingTokens()
        }
    }

    private func sendPendingTokens() async {
        while let deviceToken = pendingToken {
            pendingToken = nil
            guard service.isRegistered, notificationsEnabled, await authorization() else { continue }
            let token = deviceToken.map { String(format: "%02x", $0) }.joined()
            let phone = service.myPhone
            if await registerToken(token, APNsEnvironment.isSandbox) {
                defaults.set(true, forKey: Self.memoKey)
                registrationFailed = false
                retryTask?.cancel()
                retryTask = nil
                if service.myPhone == phone && !notificationsEnabled {
                    await clearRelayToken()
                }
            } else {
                registrationFailed = true
                scheduleRetry()
            }
        }
        registrationTask = nil
    }

    func didFailToRegister(_ error: Error) {
        Log.app.error("APNs registration failed: \(error.localizedDescription, privacy: .public)")
        registrationFailed = true
        scheduleRetry()
    }

    /// A push woke the app. The payload says nothing, so the only sensible
    /// response is to go and look in the mailbox.
    func handleRemoteNotification() async -> Bool {
        let result = await service.performBackgroundFetch()
        // Whatever arrived now has its own notification (or none, for a
        // receipt); the "New message" placeholder is no longer needed.
        NotificationService.shared.removePushPlaceholders()
        return result
    }

    // MARK: - Withdrawing

    /// Stops iOS sending us a token and asks the relay to forget the one it
    /// has. Both halves matter: unregistering alone would leave the relay
    /// pushing to a token Apple no longer routes.
    private func withdraw() async {
        retryTask?.cancel()
        retryTask = nil
        pendingToken = nil
        if let registrationTask { await registrationTask.value }
        retryTask?.cancel()
        retryTask = nil
        if notificationsEnabled, await authorization() { return }
        UIApplication.shared.unregisterForRemoteNotifications()
        registrationFailed = false
        await clearRelayToken()
    }

    private func clearRelayToken() async {
        guard defaults.object(forKey: Self.memoKey) != nil else { return }
        if await service.clearPushToken() {
            defaults.removeObject(forKey: Self.memoKey)
        } else {
            registrationFailed = true
            scheduleRetry()
        }
    }

    private var notificationsEnabled: Bool {
        defaults.object(forKey: AppConfig.Keys.notificationsEnabled) == nil
            || defaults.bool(forKey: AppConfig.Keys.notificationsEnabled)
    }

    private func scheduleRetry() {
        guard retryTask == nil else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, let self else { return }
            self.retryTask = nil
            await self.refresh()
        }
    }
}

// MARK: - Which APNs host the relay should use

/// Whether this build's tokens belong to Apple's sandbox.
///
/// A token minted against the development gateway is rejected by the
/// production one with `BadDeviceToken` and nothing else — no hint as to why.
/// Rather than guess from the build configuration (a Release build installed
/// straight from Xcode is still a development token), read what the signed
/// profile actually says.
enum APNsEnvironment {

    static let isSandbox: Bool = {
        switch apsEnvironment() {
        case "development": return true
        case "production": return false
        default:
            // No profile: the Simulator, or an App Store build where the value
            // was stripped. Trust the build configuration as a last resort.
            #if DEBUG
            return true
            #else
            return false
            #endif
        }
    }()

    /// `aps-environment` out of `embedded.mobileprovision`. The file is a
    /// CMS-signed blob with a plain XML plist in the middle of it; the
    /// signature is Apple's business, and all we need is one string.
    private static func apsEnvironment() -> String? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let blob = try? Data(contentsOf: url),
              let text = String(data: blob, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>") else { return nil }

        let plist = String(text[start.lowerBound..<end.upperBound])
        guard let data = plist.data(using: .isoLatin1),
              let root = try? PropertyListSerialization.propertyList(from: data,
                                                                    format: nil) as? [String: Any],
              let entitlements = root["Entitlements"] as? [String: Any] else { return nil }

        return entitlements["aps-environment"] as? String
    }
}
