//
//  ContentView.swift
//  HopChat-1
//
//  Root routing: onboarding (with the terms gate) → SMS verification → tabs.
//  Also owns the three things that must sit above every screen: the app-lock
//  gate, the privacy cover for the app switcher, and the connection banner.
//

import SwiftUI

extension View {
    @ViewBuilder
    func minimizeTabBarOnScroll() -> some View {
        if #available(iOS 26, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

// MARK: - Content View

struct ContentView: View {

    @StateObject private var service = KademliaService.shared
    @StateObject private var store   = ConversationStore.shared
    @StateObject private var appLock = AppLock.shared

    @AppStorage(AppConfig.Keys.hasSeenOnboarding) private var hasSeenOnboarding = false
    @AppStorage(AppConfig.Keys.hasAcceptedTerms)  private var hasAcceptedTerms  = false

    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab = 0


    @State private var didStartService = false
    @State private var splashFinished = false
    @State private var splashDismissed = false

    private var needsOnboarding: Bool { !hasSeenOnboarding || !hasAcceptedTerms }
    /// The animated launch continues until the service is up and the rabbit
    /// has been caught as the logo. First launch goes straight to onboarding instead.
    private var showsSplash: Bool { !splashDismissed && !needsOnboarding }
    private var coverForPrivacy: Bool { appLock.isEnabled && scenePhase != .active }

    
    var body: some View {
        ZStack {
            root
                .environmentObject(service)

            if showsSplash {
                HopSplashView { splashFinished = true }
                    .transition(.opacity)
                    .zIndex(0.5)
            }

            if appLock.isLocked {
                LockScreen(appLock: appLock)
                    .transition(.opacity)
                    .zIndex(1)
            }

            if coverForPrivacy {
                PrivacyCover()
                    .zIndex(2)
            }
        }
        .onChange(of: didStartService && splashFinished) { _, ready in
            guard ready else { return }
            withAnimation(.easeOut(duration: 0.30)) { splashDismissed = true }
        }
        .task {
            guard !didStartService else { return }
            await service.start()
            didStartService = true
            #if DEBUG
            if service.isRegistered { DemoContent.seedIfRequested(store: store, me: service.myPhone) }
            #endif
            await PushRegistration.shared.refresh()
        }
        .onChange(of: service.isRegistered) { _, registered in
            // Just verified: there was no account to attach a token to before.
            guard registered else { return }
            #if DEBUG
            DemoContent.seedIfRequested(store: store, me: service.myPhone)
            #endif
            Task { await PushRegistration.shared.refresh() }
        }
    }

    @ViewBuilder
    private var root: some View {
        if needsOnboarding {
            OnboardingView()
        } else if !didStartService && !service.isRegistered {
            // Covered by the splash; matches the launch screen underneath it.
            Color("LaunchBackground").ignoresSafeArea()
        } else if !service.isRegistered {
            VerificationView()
        } else {
            mainTabView
        }
    }

    // MARK: - Main tabs

    private var mainTabView: some View {
        // The system tab bar (Liquid Glass on iOS 26). It shows only on each
        // tab's first screen; each root hides it while a page is pushed.
        TabView(selection: $selectedTab) {
            Tab("Chats", systemImage: "bubble.left", value: 0) {
                ChatListView()
                    .screenTint()
            }
            .badge(store.totalUnreadCount)
            .accessibilityIdentifier("tab.chats")

            Tab("People", systemImage: "person", value: 1) {
                PeopleView()
                    .screenTint()
            }
            .accessibilityIdentifier("tab.people")

            Tab("Settings", systemImage: "gearshape", value: 2) {
                SettingsView()
                    .screenTint()
            }
            .accessibilityIdentifier("tab.settings")
        }
        // Violet for the selected tab. Only a SwiftUI tint reaches the glass
        // bar (UIKit's tintColor is ignored), so it is set here and each
        // screen above puts its own tint back with `screenTint()`.
        .tint(Palette.violet)
        .safeAreaInset(edge: .top, spacing: 0) {
            ConnectionBanner(state: service.connectionState)
        }
        .overlay(alignment: .center) {
            // Drives the Translation session; owned by the chat agent.
            TranslationBridgeView()
                .allowsHitTesting(false)
                .frame(width: 0, height: 0)
                .clipped()
                .accessibilityHidden(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openChat)) { _ in
            selectedTab = 0
        }
        .minimizeTabBarOnScroll()
    }
}

// MARK: - Screen tint

private extension View {
    /// What the screens looked like before the tab bar's violet: ink for
    /// buttons and links, and iOS's green for switches (a tint would make
    /// them ink too).
    func screenTint() -> some View {
        tint(Color("AccentColor"))
            .toggleStyle(SwitchToggleStyle(tint: Color(.systemGreen)))
    }
}

// MARK: - Connection banner

private struct ConnectionBanner: View {
    let state: ConnectionState

    var body: some View {
        switch state {
        case .error(let message):
            banner(text: message, systemImage: "exclamationmark.triangle.fill",
                   tint: Palette.warn, showsProgress: false)
        case .connecting:
            banner(text: String(localized: "Connecting…"), systemImage: nil,
                   tint: .secondary, showsProgress: true)
        case .offline, .online:
            EmptyView()
        }
    }

    private func banner(text: String, systemImage: String?, tint: Color, showsProgress: Bool) -> some View {
        HStack(spacing: 8) {
            if showsProgress {
                ProgressView().controlSize(.small)
            } else if let systemImage {
                Image(systemName: systemImage).accessibilityHidden(true)
            }
            Text(text)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .accessibilityElement(children: .combine)
    }
}


// MARK: - App lock

private struct LockScreen: View {

    @ObservedObject var appLock: AppLock

    @State private var isAuthenticating = false
    @State private var failed = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                Text("hoppin is locked")
                    .hopTitle(.title2)

                Text("Unlock to read your messages.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if failed {
                    Text("Unlock failed. Try again.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                Button {
                    authenticate()
                } label: {
                    Group {
                        if isAuthenticating {
                            ProgressView()
                        } else {
                            Label("Unlock", systemImage: "faceid").font(.headline)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.ink)
                .disabled(isAuthenticating)
                .padding(.horizontal, 32)
                .padding(.top, 8)
            }
            .frame(maxWidth: 420)
            .padding(24)
        }
        .onAppear { authenticate() }
    }

    private func authenticate() {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        Task {
            let ok = await appLock.authenticate()
            failed = !ok
            isAuthenticating = false
        }
    }
}

// MARK: - Privacy cover

private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
        }
        .accessibilityHidden(true)
    }
}

#Preview { ContentView() }
#Preview("Dark") { ContentView().preferredColorScheme(.dark) }
