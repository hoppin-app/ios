//
//  AppDelegate.swift
//  HopChat-1
//
//  Launch-time wiring and the notification-center delegate.
//
//  Two things must happen before the app finishes launching:
//    • the BGTaskScheduler handler is registered (iOS refuses a late
//      registration for `com.hoppin.relay-fetch`),
//    • the UNUserNotificationCenter delegate is installed, so a tap on a
//      notification that launched the app is still routed.
//
//  It is also where APNs reports back: iOS delivers the device token (or the
//  failure to mint one) to the app delegate and nowhere else. The token is
//  passed straight to `PushRegistration`, which decides whether the relay needs
//  to hear about it.
//

import UIKit
import UserNotifications
import os

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if DEBUG
        // UI tests launch with -UITestResetState to start from a clean install.
        // Debug-only: a launch argument must never be able to wipe a user's data.
        if ProcessInfo.processInfo.arguments.contains("-UITestResetState") {
            KademliaService.shared.wipeLocalState()
            Log.app.info("UI test reset: local state wiped")
        }
        #endif
        AppConfig.registerDefaults()
        BackgroundRefresh.register()
        UNUserNotificationCenter.current().delegate = self
        Log.app.info("hoppin \(AppConfig.appVersion, privacy: .public) launched")
        return true
    }

    // MARK: - APNs

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushRegistration.shared.didRegister(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushRegistration.shared.didFailToRegister(error)
    }

    /// A push carries no content, so the only thing to do with one is drain the
    /// mailbox. iOS calls this only when the payload asks for it and the system
    /// has budget; the banner is shown either way.
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await PushRegistration.shared.handleRemoteNotification() ? .newData : .noData
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Foreground presentation, honouring `hoppin.notifications.*`.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: AppConfig.Keys.notificationsEnabled) == nil
            ? true : defaults.bool(forKey: AppConfig.Keys.notificationsEnabled)
        // The relay's contentless push is redundant in the foreground: the app
        // is already connected and posts its own notification with the real
        // sender and text.
        guard enabled, !NotificationService.isPushPlaceholder(notification) else {
            completionHandler([])
            return
        }
        let withSound = defaults.object(forKey: AppConfig.Keys.notificationsSound) == nil
            ? true : defaults.bool(forKey: AppConfig.Keys.notificationsSound)
        completionHandler(withSound ? [.banner, .sound] : [.banner])
    }

    /// A tap opens the conversation. The key is `conversationID` (v1 used
    /// `phone`); group conversations look like `group:<uuid>`.
    /// All notifications from that conversation are cleared.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let conversationID = response.notification.request.content.userInfo["conversationID"] as? String,
           !conversationID.isEmpty {
            NotificationCenter.default.post(name: .openChat,
                                            object: nil,
                                            userInfo: ["conversationID": conversationID])
            NotificationService.shared.clearNotifications(for: conversationID)
        }
        completionHandler()
    }
}
