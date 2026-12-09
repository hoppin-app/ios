//
//  HopSplashView.swift
//  HopChat-1
//
//  The animated continuation of the launch screen. On the plain page colour
//  the rabbit sits, breathing. An ear flicks and a "!" pops up as if it heard
//  you; it turns its head to look at you, looks away, crouches and jumps. At
//  the top of the jump it is caught in the logo's pose: a soft glow shaped
//  like the bubble's shadow blooms around it and tightens into the bubble's
//  shadow with a small pop. The last frame is the logo exactly
//  (docs/design/logo/out/hoppin-logo.png).
//
//  docs/design/logo/make_splash.py draws it: a white mask per frame
//  (Assets.xcassets/HopSplash) and HopSplashData.swift, which says where each
//  mask sits, how its gradient runs, and per 60 fps tick which mask shows, how
//  opaque the rabbit is and how the shadow glows. This view only plays those
//  frames, in the theme's colours (HopRabbitTop/Bottom, HopLogoShadowColor).
//

import SwiftUI
import UIKit

struct HopSplashView: View {

    /// Called once, when the logo has settled (at 3 s; 650 ms under Reduce Motion).
    var onFinished: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?
    @State private var finished = false

    /// The logo's width on screen; its height follows the 730:727 frame.
    static let logoWidth: CGFloat = 148

    var body: some View {
        ZStack {
            Color("LaunchBackground")

            TimelineView(.animation(paused: start == nil || finished || Self.freezeMs != nil)) { context in
                HopSplashStage(frame: HopSplashTimeline.frame(at: elapsedMs(at: context.date),
                                                              reduceMotion: reduceMotion))
                    .frame(width: Self.logoWidth, height: Self.logoWidth * HopSplashData.stageAspect)
                    // The stage runs on below the logo's frame, where the rabbit
                    // sits; moving it down by half that keeps the logo centred.
                    .offset(y: Self.logoWidth * (HopSplashData.stageAspect - HopSplashData.logoAspect) / 2)
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Starting hoppin…"))
        .task { await run() }
    }

    private func elapsedMs(at date: Date) -> Double {
        if let freeze = Self.freezeMs { return freeze }
        guard let start else { return 0 }
        return max(0, date.timeIntervalSince(start) * 1000)
    }

    // MARK: Sequence

    /// The "!": a pretend warning, so a gentler take on the system's warning
    /// tap-tap. Two medium taps, the second softer, this far apart.
    static let bangEchoMs = 100.0

    /// Starts the clock and plays the haptics: a soft tap-tap as the "!" pops,
    /// a light tap as the rabbit jumps and a firm one as it is caught. Then it
    /// reports the end. It reaches `onFinished` even if the task is cancelled:
    /// every sleep falls straight through then.
    private func run() async {
        if Self.freezeMs != nil { return }           // DEBUG frame inspection only
        let begin = Date()
        start = begin

        if reduceMotion {
            // No movement and no haptics: the logo dissolves in, then hands over.
            try? await Task.sleep(for: .milliseconds(Int(HopSplashTimeline.reduceMotionFinishMs)))
            finished = true
            onFinished()
            return
        }

        let warn = UIImpactFeedbackGenerator(style: .medium)
        let light = UIImpactFeedbackGenerator(style: .light)
        let firm = UIImpactFeedbackGenerator(style: .heavy)
        warn.prepare()
        light.prepare()
        firm.prepare()
        let steps: [(ms: Double, tap: UIImpactFeedbackGenerator?, intensity: CGFloat)] = [
            (HopSplashData.bangTapMs, warn, 1.2),
            (HopSplashData.bangTapMs, warn, 1.2),
            (HopSplashData.bangTapMs + Self.bangEchoMs, warn, 0.55),
            (HopSplashData.takeoffTapMs, light, 1),
            (HopSplashData.captureTapMs, firm, 2),
            (HopSplashData.endMs, nil, 0),
        ]
        for step in steps {
            let wait = step.ms / 1000 - Date().timeIntervalSince(begin)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            if Task.isCancelled { break }
            step.tap?.impactOccurred(intensity: step.intensity)
            step.tap?.prepare()
        }
        finished = true
        onFinished()
    }

    /// DEBUG: `-hoppinSplashFreezeMs 1250` draws the frame at 1250 ms and stays
    /// there (never finishing), so single frames can be inspected.
    static let freezeMs: Double? = {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "hoppinSplashFreezeMs") { return Double(raw) }
        #endif
        return nil
    }()
}

// MARK: - Still logo

/// The logo, standing still: the splash's last frame (bubble shadow and
/// rabbit) in the theme's colours. Shown where the splash hands over, like
/// onboarding's first page, so the two read as one moment.
struct HopLogoView: View {
    var width: CGFloat = HopSplashView.logoWidth

    var body: some View {
        HopSplashStage(frame: .logo)
            .frame(width: width, height: width * HopSplashData.stageAspect)
            // The stage runs on below the logo; only the logo's frame counts
            // for layout.
            .frame(width: width, height: width * HopSplashData.logoAspect, alignment: .top)
            .accessibilityHidden(true)
    }
}

// MARK: - Curious rabbit

/// The splash's rabbit at the moment it turns to look at you, with a "?" by
/// its ears where the splash has its "!": who's there? The app switcher's
/// privacy cover shows it.
struct HopCuriousRabbitView: View {
    var width: CGFloat = 120

    /// The splash frame with the head turned to us and the "!" gone (1467 ms).
    static let lookingFrame = 88

    var body: some View {
        let height = width * HopSplashData.stageAspect
        HopSplashStage(frame: HopSplashFrame(image: Self.lookingFrame, rabbitOpacity: 1,
                                             glowBlur: 0, glowScale: 1, glowOpacity: 0))
            .frame(width: width, height: height)
            .overlay(alignment: .topLeading) {
                Text(verbatim: "?")
                    .font(.system(size: width * 0.24, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [Color("HopRabbitTop"), Color("HopRabbitBottom")],
                                                    startPoint: .top, endPoint: .bottom))
                    .rotationEffect(.degrees(14))
                    .position(x: width * 0.68, y: height * 0.54)
            }
            // The stage is mostly empty above the sitting rabbit; lay out only
            // the rabbit and its "?", centred.
            .offset(x: width * 0.07)
            .padding(.top, -height * 0.42)
            .padding(.bottom, -height * 0.03)
            .accessibilityHidden(true)
    }
}

// MARK: - Drawing

/// One frame on the stage: the bubble's shadow (it glows in once the rabbit is
/// caught) and the rabbit, the theme's gradient seen through that frame's mask.
private struct HopSplashStage: View {
    let frame: HopSplashFrame

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let image = HopSplashData.images[frame.image]
            ZStack(alignment: .topLeading) {
                Image("HopLogoShadow")
                    .resizable()
                    .foregroundStyle(Color("HopLogoShadowColor"))
                    .frame(width: size.width, height: size.width * HopSplashData.logoAspect)
                    .blur(radius: frame.glowBlur * size.width / HopSplashData.logoFrameWidth)
                    .scaleEffect(frame.glowScale, anchor: HopSplashData.tailTip)
                    .opacity(frame.glowOpacity)

                LinearGradient(colors: [Color("HopRabbitTop"), Color("HopRabbitBottom")],
                               startPoint: image.gradientStart, endPoint: image.gradientEnd)
                    .mask(alignment: .topLeading) {
                        Image(frame.imageName)
                            .resizable()
                            .frame(width: image.width * size.width, height: image.height * size.height)
                            .offset(x: image.x * size.width, y: image.y * size.height)
                    }
                    .opacity(frame.rabbitOpacity)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }
}

// MARK: - Frames (the data is in HopSplashData.swift)

/// Where one mask sits on the stage and how its gradient runs, as fractions of
/// the stage (the logo's 730 × 727 frame, extended down to 940).
nonisolated struct HopSplashImage: Equatable {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat
    let gradientStart: UnitPoint
    let gradientEnd: UnitPoint
}

/// One 60 fps tick: which mask shows, how opaque the rabbit is, and the glow
/// (blur in logo-frame pixels, scale about the bubble's tail, opacity).
nonisolated struct HopSplashTick: Equatable {
    let image: Int
    let alpha: Double
    let glowBlur: CGFloat
    let glowScale: CGFloat
    let glowOpacity: Double
}

/// What to draw at one moment.
nonisolated struct HopSplashFrame: Equatable {
    var image: Int
    var rabbitOpacity: Double
    var glowBlur: CGFloat
    var glowScale: CGFloat
    var glowOpacity: Double

    var imageName: String { String(format: "HopSplash/%03d", image) }

    /// The logo exactly: the last mask, the bubble's shadow settled.
    static let logo = HopSplashFrame(image: HopSplashData.images.count - 1, rabbitOpacity: 1,
                                     glowBlur: 0, glowScale: 1, glowOpacity: 1)
}

/// The animation as a pure function of time, so it can be tested and so a
/// dropped frame skips ahead instead of stretching the story.
nonisolated enum HopSplashTimeline {

    static let reduceMotionFinishMs = 650.0

    static func frame(at ms: Double, reduceMotion: Bool = false) -> HopSplashFrame {
        if reduceMotion {
            // The logo, faded in from 80 to 280 ms; nothing moves.
            let u = min(max((ms - 80) / 200, 0), 1)
            let eased = 1 - pow(1 - u, 3)
            var f = HopSplashFrame.logo
            f.rabbitOpacity = eased
            f.glowOpacity = eased
            return f
        }
        let ticks = HopSplashData.ticks
        let t = max(ms, 0) * HopSplashData.fps / 1000
        let i = min(Int(t), ticks.count - 1)
        let a = ticks[i], b = ticks[min(i + 1, ticks.count - 1)]
        let u = min(max(t - Double(i), 0), 1)
        // The mask changes on the tick; opacity and glow ease between ticks,
        // so 120 Hz screens get in-between values.
        return HopSplashFrame(image: a.image,
                              rabbitOpacity: a.alpha + (b.alpha - a.alpha) * u,
                              glowBlur: a.glowBlur + (b.glowBlur - a.glowBlur) * u,
                              glowScale: a.glowScale + (b.glowScale - a.glowScale) * u,
                              glowOpacity: a.glowOpacity + (b.glowOpacity - a.glowOpacity) * u)
    }
}
