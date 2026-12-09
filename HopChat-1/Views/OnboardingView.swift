//
//  OnboardingView.swift
//  HopChat-1
//
//  First-launch story + the Terms/Privacy gate.
//
//  The v1 copy claimed "messages never leave the local network" and "no
//  sign-ups". Neither is true in v2: there is an SMS verification step and an
//  encrypted store-and-forward relay. This screen says so plainly — App Review
//  and users both deserve the accurate version.
//
//  The look is the website's: the page colour, ink for text and the one
//  button, quiet grey for everything else, sentence-case titles, no violet.
//  The first page shows the logo exactly as the splash leaves it, so the
//  splash flows straight into onboarding. The button stays in the same place
//  on every page; on the terms page it becomes "Agree and continue".
//

import SwiftUI
import os

// MARK: - Slides

private struct OnboardingSlide: Identifiable {
    enum Art {
        case logo
        case symbol(String)
    }

    let id: Int
    let art: Art
    let title: String
    let body: String
}

private let onboardingSlides: [OnboardingSlide] = [
    OnboardingSlide(
        id: 0,
        art: .logo,
        title: String(localized: "Welcome to hoppin"),
        body: String(localized: "Private messaging for the people you actually know. Set-up takes one SMS and about a minute.")
    ),
    OnboardingSlide(
        id: 1,
        art: .symbol("checkmark.message"),
        title: String(localized: "Verify your number once"),
        body: String(localized: "We text a 6-digit code to your phone number so people can find you and nobody can pretend to be you. Your number is sent to the hoppin server only for that check.")
    ),
    OnboardingSlide(
        id: 2,
        art: .symbol("lock"),
        title: String(localized: "Encrypted end to end"),
        body: String(localized: "Every message is encrypted and signed on your device before it leaves. Only the people in the conversation hold the keys that open it.")
    ),
    OnboardingSlide(
        id: 3,
        art: .symbol("arrow.triangle.branch"),
        title: String(localized: "Two ways to arrive"),
        body: String(localized: "On the same Wi-Fi, messages hop straight from device to device. Otherwise a relay holds them sealed until you pick them up, and the people running it cannot read them.")
    ),
    OnboardingSlide(
        id: 4,
        art: .symbol("qrcode"),
        title: String(localized: "Check your contacts"),
        body: String(localized: "Each chat has a safety number you can compare in person or by QR code. If a contact's keys ever change, hoppin warns you before you send anything.")
    ),
    OnboardingSlide(
        id: 5,
        art: .symbol("iphone"),
        title: String(localized: "Stays on your device"),
        body: String(localized: "Messages, photos and contacts live on your iPhone. Nothing readable is kept off it, and deleting your account wipes all of it.")
    ),
]

// MARK: - Onboarding

struct OnboardingView: View {

    @AppStorage(AppConfig.Keys.hasSeenOnboarding) private var hasSeenOnboarding = false
    @AppStorage(AppConfig.Keys.hasAcceptedTerms) private var hasAcceptedTerms = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var page = 0
    @State private var agreed = false

    /// Index of the terms page, which always comes last.
    private var termsPage: Int { onboardingSlides.count }
    private var onTerms: Bool { page == termsPage }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            TabView(selection: $page) {
                ForEach(onboardingSlides) { slide in
                    OnboardingSlideView(slide: slide, reduceMotion: reduceMotion)
                        .tag(slide.id)
                }
                TermsPage(agreed: $agreed)
                    .tag(termsPage)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            bottomBar
        }
        .background(Palette.canvas.ignoresSafeArea())
        .frame(maxWidth: .infinity)
    }

    // MARK: Bars

    /// Skip, out of the way at the top. Gone on the terms page, which can't
    /// be skipped; its space stays so nothing below jumps.
    private var topBar: some View {
        HStack {
            Spacer()
            Button {
                go(to: termsPage)
            } label: {
                Text("Skip")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.muted)
            .opacity(onTerms ? 0 : 1)
            .disabled(onTerms)
            .accessibilityHidden(onTerms)
            .accessibilityIdentifier("onboarding.skip")
        }
        .padding(.horizontal, 12)
        .animation(.easeOut(duration: 0.2), value: onTerms)
    }

    private var bottomBar: some View {
        VStack(spacing: 24) {
            PageDots(count: termsPage + 1, current: page)

            Button {
                if onTerms { finish() } else { go(to: page + 1) }
            } label: {
                Text(onTerms ? "Agree and continue" : "Next")
                    .font(.headline)
                    .contentTransition(.opacity)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.ink)
            .disabled(onTerms && !agreed)
            .animation(.easeOut(duration: 0.2), value: onTerms)
            .accessibilityIdentifier(onTerms ? "onboarding.agree" : "onboarding.next")
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: 700)
    }

    private func go(to target: Int) {
        let next = min(max(target, 0), termsPage)
        if reduceMotion {
            page = next
        } else {
            withAnimation(.easeInOut(duration: 0.3)) { page = next }
        }
    }

    private func finish() {
        hasAcceptedTerms = true
        hasSeenOnboarding = true
        Log.ui.info("Onboarding completed and terms accepted")
    }
}

// MARK: - Page dots

/// Where you are: a dot per page, the current one stretched into a short
/// ink capsule.
private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Palette.ink : Palette.hairlineStrong)
                    .frame(width: index == current ? 20 : 6, height: 6)
            }
        }
        .animation(.snappy(duration: 0.3), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Page \(current + 1) of \(count)"))
    }
}

// MARK: - Slide

private struct OnboardingSlideView: View {
    let slide: OnboardingSlide
    let reduceMotion: Bool

    /// Rises in once, when the page is first built. The pager builds the
    /// next page just before you reach it, so it's in place by the time it
    /// slides in; the first page's reveal is what you see after the splash.
    @State private var shown = false

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    // Art at the same height on every page, whatever the
                    // length of the text below, so nothing jumps as you swipe.
                    Color.clear.frame(height: max(24, geo.size.height * 0.16))

                    // Every page's art takes the logo's height, so the titles
                    // line up as you swipe.
                    art
                        .frame(height: HopSplashView.logoWidth * HopSplashData.logoAspect)
                        .padding(.bottom, 40)

                    VStack(spacing: 12) {
                        Text(slide.title)
                            .hopTitle(.title)
                            .foregroundStyle(Palette.ink)

                        Text(slide.body)
                            .font(.body)
                            .foregroundStyle(Palette.muted)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
                    .accessibilityElement(children: .combine)
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown || reduceMotion ? 0 : 12)

                    Spacer(minLength: 24)
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .onAppear(perform: reveal)
    }

    @ViewBuilder
    private var art: some View {
        switch slide.art {
        case .logo:
            HopLogoView()
                .scaleEffect(shown || reduceMotion ? 1 : 0.96)
                .opacity(shown ? 1 : 0)
        case .symbol(let name):
            SymbolTile(systemName: name)
                .scaleEffect(shown || reduceMotion ? 1 : 0.9)
                .opacity(shown ? 1 : 0)
        }
    }

    private func reveal() {
        guard !shown else { return }
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.2)) { shown = true }
        } else {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.85).delay(0.05)) { shown = true }
        }
    }
}

/// An outline symbol in ink on a small raised tile, like a card on the
/// website: one colour, no wash.
private struct SymbolTile: View {
    let systemName: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        Image(systemName: systemName)
            .font(.system(size: 32, weight: .regular))
            .foregroundStyle(Palette.ink)
            .frame(width: 84, height: 84)
            .background(Palette.surface, in: shape)
            .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
            .shadow(color: Palette.shadow, radius: 18, y: 8)
            .accessibilityHidden(true)
    }
}

// MARK: - Terms page

private struct TermsPage: View {

    @Binding var agreed: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Before you start")
                        .hopTitle(.title)
                        .foregroundStyle(Palette.ink)

                    Text("hoppin has a zero-tolerance policy for abusive content and abusive users. Anything you send is your responsibility.")
                        .font(.body)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                TermsCard(spacing: 14) {
                    TermsPoint(icon: "flag",
                               text: Text("You can report a message or a contact from any chat. Reports are reviewed and accounts can be removed."))
                    Divider().overlay(Palette.hairline)
                    TermsPoint(icon: "hand.raised",
                               text: Text("You can block anyone. A blocked contact cannot reach you again."))
                    Divider().overlay(Palette.hairline)
                    TermsPoint(icon: "exclamationmark.shield",
                               text: Text("Harassment, threats, and illegal or abusive content are not allowed and there is no appeal for the worst of them."))
                }

                TermsCard(spacing: 0) {
                    TermsLink(title: "Terms of Service (EULA)", url: AppConfig.termsURL)
                    Divider().overlay(Palette.hairline)
                    TermsLink(title: "Privacy Policy", url: AppConfig.privacyURL)
                }

                Toggle(isOn: $agreed) {
                    Text("I have read and agree to the Terms of Service and the Privacy Policy, and I accept the zero-tolerance policy for abusive content.")
                        .font(.subheadline)
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(CheckToggleStyle())
                .accessibilityIdentifier("onboarding.termsToggle")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        // On small screens or large text the page scrolls; fade its bottom
        // edge so the cut reads as "more below", not as a clipped line.
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0),
                                   .init(color: .black, location: 0.93),
                                   .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// The website's card: the surface colour, a hairline, soft corners.
private struct TermsCard<Content: View>: View {
    var spacing: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .padding(.horizontal, 16)
        .padding(.vertical, spacing == 0 ? 0 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: shape)
        .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
    }
}

private struct TermsPoint: View {
    let icon: String
    let text: Text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(Palette.ink)
                .frame(width: 22)
                .accessibilityHidden(true)
            text
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TermsLink: View {
    let title: LocalizedStringKey
    let url: URL

    var body: some View {
        Link(destination: url) {
            HStack {
                Text(title)
                    .font(.body)
                    .foregroundStyle(Palette.ink)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
    }
}

/// A round check instead of a switch: agreeing to something reads as ticking
/// it, and it stays in the ink, not the system's green.
private struct CheckToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(configuration.isOn ? Palette.ink : Palette.muted)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                configuration.label
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: configuration.isOn)
        .accessibilityAddTraits(configuration.isOn ? [.isSelected] : [])
        .accessibilityValue(Text(configuration.isOn ? "Selected" : "Not selected"))
    }
}

#Preview { OnboardingView() }
#Preview("Dark") { OnboardingView().preferredColorScheme(.dark) }
