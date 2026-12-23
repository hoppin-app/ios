//
//  BackgroundClock.swift
//  HopChat-1
//
//  The one clock every moving background reads (lava blobs and floating
//  drawings), so all screens show the same frame. It stops with the Animated
//  background switch, Reduce Motion and Low Power Mode, and later carries on
//  from the moment it stopped: nothing jumps either way.
//

import SwiftUI
import UIKit
import Combine

@MainActor
final class BackgroundClock: ObservableObject {

    static let shared = BackgroundClock()

    @Published private(set) var isRunning: Bool

    /// The moment the background shows. Holds still while stopped.
    var time: TimeInterval { stoppedAt ?? Self.now - behind }

    /// Where it stopped, or nil while it runs. Saved, so a stopped background
    /// is still in the same place the next time the app opens.
    private var stoppedAt: TimeInterval? {
        didSet { UserDefaults.standard.set(stoppedAt, forKey: AppConfig.Keys.backgroundStoppedAt) }
    }
    /// How far it is behind the real clock, from the time spent stopped.
    private var behind: TimeInterval = 0
    private var changes: AnyCancellable?

    private init() {
        let saved = UserDefaults.standard.object(forKey: AppConfig.Keys.backgroundStoppedAt) as? Double
        isRunning = Self.shouldRun
        if isRunning {
            if let saved {
                behind = Self.now - saved
                UserDefaults.standard.removeObject(forKey: AppConfig.Keys.backgroundStoppedAt)
            }
        } else {
            // Never stopped before: the first frame. The App Store screenshots
            // count on it looking the same every time.
            stoppedAt = saved ?? 0
        }

        let center = NotificationCenter.default
        changes = center.publisher(for: UserDefaults.didChangeNotification)
            .merge(with: center.publisher(for: UIAccessibility.reduceMotionStatusDidChangeNotification),
                   center.publisher(for: .NSProcessInfoPowerStateDidChange))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        let shouldRun = Self.shouldRun
        guard shouldRun != isRunning else { return }
        if shouldRun {
            behind = Self.now - time
            stoppedAt = nil
        } else {
            stoppedAt = time
        }
        isRunning = shouldRun
    }

    private static var now: TimeInterval { Date().timeIntervalSinceReferenceDate }

    private static var shouldRun: Bool {
        UserDefaults.standard.bool(forKey: AppConfig.Keys.animatedBackground)
            && !UIAccessibility.isReduceMotionEnabled
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}
