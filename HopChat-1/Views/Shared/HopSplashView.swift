//
//  HopSplashView.swift
//  HopChat-1
//
//  The animated continuation of the launch screen ("Hop In"). On the plain
//  page colour, the empty speech bubble rises out of the page from its tail
//  (only its soft shadow shows: the bubble is the page's own colour). The
//  rabbit pushes off out of view and leaps in through the bubble's side,
//  leaving a short dotted hop trail, then lands: legs tuck, the body
//  compresses, the ears flop and spring back. It settles exactly on the logo
//  (docs/design/logo/out/hoppin-logo.png). If the app is still starting, an
//  ear twitches now and then so it never looks frozen.
//
//  Every number below comes from docs/design/logo/out/splash/rig.json, written
//  by docs/design/logo/make_logo.py. The artwork is the HopLogo* and
//  HopRabbit* template masks in the asset catalogue, all in the logo's
//  730 × 727 frame, so the parts line up by construction.
//

import SwiftUI
import UIKit

struct HopSplashView: View {

    /// Called once, when the logo comes to rest (at 650 ms under Reduce Motion).
    var onFinished: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?
    @State private var settled = false

    /// The logo's width on screen; its height follows the 730:727 frame.
    static let logoWidth: CGFloat = 148

    var body: some View {
        ZStack {
            Color("LaunchBackground")

            TimelineView(.animation(paused: start == nil || settled || Self.freezeMs != nil)) { context in
                HopLogoArt(pose: HopSplashTimeline.pose(at: elapsedMs(at: context.date),
                                                        reduceMotion: reduceMotion))
                    .frame(width: Self.logoWidth, height: Self.logoWidth * HopLogoRig.aspect)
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

    /// Starts the clock, taps a soft haptic as each trail dot pops and once
    /// more at rest, then reports the end. It reaches `onFinished` even if the
    /// task is cancelled: every sleep falls straight through then.
    private func run() async {
        if Self.freezeMs != nil { return }           // DEBUG frame inspection only
        let begin = Date()
        start = begin

        if reduceMotion {
            // No movement and no haptics: the logo dissolves in, then hands over.
            try? await Task.sleep(for: .milliseconds(Int(HopSplashTimeline.reduceMotionFinishMs)))
            settled = true
            onFinished()
            return
        }

        let haptics = UIImpactFeedbackGenerator(style: .soft)
        haptics.prepare()
        let taps = HopSplashTimeline.trailPopMs.map { ($0, 0.5) } + [(HopSplashTimeline.restMs, 0.9)]
        for (at, intensity) in taps {
            let wait = at / 1000 - Date().timeIntervalSince(begin)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            if Task.isCancelled { break }
            haptics.impactOccurred(intensity: intensity)
            haptics.prepare()
        }
        onFinished()
    }

    /// DEBUG: `-hoppinSplashFreezeMs 900` draws the pose at 900 ms and stays
    /// there (never finishing), so single frames can be inspected.
    static let freezeMs: Double? = {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "hoppinSplashFreezeMs") { return Double(raw) }
        #endif
        return nil
    }()
}

// MARK: - Drawing

/// The logo in one pose: the bubble's shadow, the rabbit (a gradient masked by
/// its six parts, clipped by the bubble) and the hop trail on the page.
private struct HopLogoArt: View {
    let pose: HopSplashPose

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                ForEach(HopLogoRig.trailDots.indices, id: \.self) { i in
                    let p = HopLogoRig.trailDots[i]
                    Circle()
                        .fill(Color("HopRabbitTop"))
                        .frame(width: HopLogoRig.trailDotDiameter * size.width,
                               height: HopLogoRig.trailDotDiameter * size.width)
                        .scaleEffect(pose.dotScale[i])
                        .opacity(pose.dotOpacity[i])
                        .position(x: p.x * size.width, y: p.y * size.height)
                }

                ZStack {
                    Image("HopLogoShadow")
                        .resizable()
                        .foregroundStyle(Color("HopLogoShadowColor"))
                        .opacity(pose.shadow)
                    rabbit(in: size)
                        .mask { Image("HopLogoBubble").resizable() }
                }
                .scaleEffect(pose.bump, anchor: HopLogoRig.tailTip)
                .scaleEffect(pose.bubbleScale, anchor: HopLogoRig.tailTip)
            }
            .opacity(pose.logoOpacity)
        }
    }

    /// The gradient travels with the rabbit; the part rotations happen inside its mask.
    private func rabbit(in size: CGSize) -> some View {
        LinearGradient(colors: [Color("HopRabbitTop"), Color("HopRabbitBottom")],
                       startPoint: HopLogoRig.gradientStart, endPoint: HopLogoRig.gradientEnd)
            .mask { rig }
            .scaleEffect(x: pose.squashX, y: pose.squashY, anchor: HopLogoRig.rabbitFeet)
            .rotationEffect(.degrees(pose.leapRotation), anchor: HopLogoRig.rabbitFeet)
            .offset(x: pose.leapX * size.width, y: pose.leapY * size.height)
    }

    /// squash > [ bend (rear, back leg), core (ears, head and chest, front leg) ].
    private var rig: some View {
        ZStack {
            ZStack {
                part("HopRabbitBackLeg", pose.backLeg, HopLogoRig.backLegPivot)
                part("HopRabbitRear", 0, HopLogoRig.bendPivot)
            }
            .rotationEffect(.degrees(pose.bend), anchor: HopLogoRig.bendPivot)
            ZStack {
                part("HopRabbitBackEar", pose.backEar, HopLogoRig.backEarPivot)
                part("HopRabbitFrontEar", pose.frontEar, HopLogoRig.frontEarPivot)
                part("HopRabbitFrontLeg", pose.frontLeg, HopLogoRig.frontLegPivot)
                part("HopRabbitCore", 0, HopLogoRig.bendPivot)
            }
        }
    }

    private func part(_ name: String, _ degrees: Double, _ pivot: UnitPoint) -> some View {
        Image(name).resizable().rotationEffect(.degrees(degrees), anchor: pivot)
    }
}

// MARK: - Rig (docs/design/logo/out/splash/rig.json)

/// Positions in the logo's 730 × 727 frame, as fractions of its width and height.
nonisolated enum HopLogoRig {
    static let aspect: CGFloat = 727.0 / 730.0
    /// The bubble's left wall, where the rabbit comes in.
    static let bubbleLeft: CGFloat = 0.068_49
    static let tailTip = UnitPoint(x: 0.365_07, y: 0.920_22)
    static let rabbitFeet = UnitPoint(x: 0.508_22, y: 0.702_89)
    /// The rabbit's right edge at rest (its nose).
    static let rabbitRight: CGFloat = 0.8
    static let gradientStart = UnitPoint(x: 0.216_44, y: 0.149_93)
    static let gradientEnd = UnitPoint(x: 0.426_06, y: 0.819_17)
    static let backEarPivot = UnitPoint(x: 0.646_58, y: 0.349_24)
    static let frontEarPivot = UnitPoint(x: 0.582_33, y: 0.380_06)
    static let frontLegPivot = UnitPoint(x: 0.655_34, y: 0.573_73)
    static let backLegPivot = UnitPoint(x: 0.337_26, y: 0.594_22)
    static let bendPivot = UnitPoint(x: 0.493_42, y: 0.528_20)
    static let trailDots: [CGPoint] = [
        CGPoint(x: -0.392_16, y: 0.750_48), CGPoint(x: -0.295_88, y: 0.635_68), CGPoint(x: -0.199_59, y: 0.551_79),
        CGPoint(x: -0.098_92, y: 0.494_39), CGPoint(x: 0.001_74, y: 0.472_31),
    ]
    static let trailDotDiameter: CGFloat = 0.037_09
}

// MARK: - Timeline

/// One frame of the animation. `rest` is the logo exactly.
nonisolated struct HopSplashPose: Equatable {
    var logoOpacity = 1.0
    var bubbleScale = 1.0
    var bump = 1.0
    /// 0…1, multiplies HopLogoShadowColor (whose alpha is the logo's shadow).
    var shadow = 1.0
    /// The leap, as fractions of the logo frame.
    var leapX = 0.0, leapY = 0.0
    var leapRotation = 0.0
    var squashX = 1.0, squashY = 1.0
    /// Hinge angles in degrees, positive clockwise.
    var bend = 0.0, backLeg = 0.0, frontLeg = 0.0, frontEar = 0.0, backEar = 0.0
    /// The hop trail: invisible (and back at full size) once it has faded.
    var dotOpacity = [Double](repeating: 0, count: 5)
    var dotScale = [Double](repeating: 1, count: 5)

    static let rest = HopSplashPose()
}

/// The approved "Hop In" animation as a pure function of time, so it can be
/// tested and so a dropped frame skips ahead instead of stretching the story.
nonisolated enum HopSplashTimeline {

    static let restMs = 1400.0
    static let reduceMotionFinishMs = 650.0
    static let trailPopMs: [Double] = [300, 355, 410, 465, 520]
    static let trailFadeMs: [Double] = [760, 805, 850, 895, 940]
    static let touchdownMs = 880.0

    static func pose(at ms: Double, reduceMotion: Bool = false) -> HopSplashPose {
        var p = HopSplashPose.rest
        if reduceMotion {
            p.logoOpacity = segment(ms, from: 80, duration: 200, 0, 1, Curve.easeOut)
            return p
        }

        p.bubbleScale = segment(ms, from: 80, duration: 380, 0.62, 1, Curve(0.3, 1.32, 0.55, 1))
        p.shadow = segment(ms, from: 80, duration: 280, 0, 1, Curve.easeOut)

        // The leap: 260 → 880 ms, keyframes with their own curves.
        let leap = (ms - 260) / 620
        p.leapX = keyframes(leap, Leap.dx, Leap.curves)
        p.leapY = keyframes(leap, Leap.dy, Leap.curves)
        p.leapRotation = keyframes(leap, Leap.rotation, Leap.curves)

        // Stretched in flight, squashed on touchdown, springing back.
        if ms < touchdownMs {
            let f = (ms - 260) / 620
            p.squashX = keyframes(f, [(0, 1.03), (0.5, 1.05), (1, 1)], [.linear, .linear])
            p.squashY = keyframes(f, [(0, 0.97), (0.5, 0.95), (1, 1)], [.linear, .linear])
        } else if ms < touchdownMs + 70 {
            p.squashX = segment(ms, from: touchdownMs, duration: 70, 1, 1.06, Curve.easeOut)
            p.squashY = segment(ms, from: touchdownMs, duration: 70, 1, 0.92, Curve.easeOut)
            p.bump = segment(ms, from: touchdownMs, duration: 70, 1, 1.025, Curve.easeOut)
        } else {
            p.squashX = segment(ms, from: 950, duration: 300, 1.06, 1, Curve(0.3, 1.7, 0.6, 1))
            p.squashY = segment(ms, from: 950, duration: 300, 0.92, 1, Curve(0.3, 1.7, 0.6, 1))
            p.bump = segment(ms, from: 950, duration: 320, 1.025, 1, Curve(0.3, 1.5, 0.6, 1))
        }

        p.backLeg = track(ms, Tracks.backLeg)
        p.frontLeg = track(ms, Tracks.frontLeg)
        p.bend = track(ms, Tracks.bend)
        p.frontEar = track(ms, Tracks.frontEar)
        p.backEar = track(ms, Tracks.backEar)

        for i in 0..<5 {
            let pop = segment(ms, from: trailPopMs[i], duration: 140, 0, 1, Curve.easeOut)
            let fade = segment(ms, from: trailFadeMs[i], duration: 280, 1, 0, Curve.easeIn)
            p.dotScale[i] = pop
            p.dotOpacity[i] = 0.5 * pop * fade
        }

        if ms > restMs { addTwitch(&p, sinceRest: ms - restMs) }
        return p
    }

    /// While the app is still starting: alternately the back and the front ear
    /// give a quick flick (rotate, a small rebound, settle), every 1.2 s.
    private static func addTwitch(_ p: inout HopSplashPose, sinceRest t: Double) {
        let since = t - 500
        guard since >= 0 else { return }
        let n = Int(since / 1200)
        let local = since - Double(n) * 1200
        guard local < 380 else { return }
        let shape = keyframes(Curve.easeOut.value(local / 380), [(0, 0), (0.35, 1), (0.7, -0.25), (1, 0)], [.linear, .linear, .linear])
        if n.isMultiple(of: 2) { p.backEar = -9 * shape } else { p.frontEar = -7 * shape }
    }

    // MARK: Tracks (ms, degrees)

    enum Tracks {
        static let backLeg: [(Double, Double)] = [(0, -6), (260, -6), (380, 26), (600, 20), (780, 6), (880, -14), (960, -10), (1120, 3), (1300, 0)]
        static let frontLeg: [(Double, Double)] = [(0, 6), (260, 6), (380, -16), (600, -22), (780, -10), (880, 12), (950, 9), (1120, -3), (1300, 0)]
        static let bend: [(Double, Double)] = [(0, 1.3), (260, 1.3), (380, -3), (600, -1.7), (780, 0), (880, 2), (960, 1.3), (1150, -0.5), (1320, 0)]
        static let frontEar: [(Double, Double)] = [(0, 0), (260, -4), (420, -14), (700, -12), (860, -6), (880, -6), (960, -18), (1080, 6), (1220, -2), (1350, 0)]
        static let backEar: [(Double, Double)] = [(0, 0), (260, -3), (440, -12), (700, -11), (870, -5), (900, -5), (990, -22), (1110, 7), (1250, -2), (1380, 0)]
    }

    enum Leap {
        static let dx: [(Double, Double)] = [(0, -0.980_38), (0.46, -0.700_27), (0.8, -0.035_01), (1, 0)]
        static let dy: [(Double, Double)] = [(0, 0.194_28), (0.46, -0.052_98), (0.8, -0.013_25), (1, 0)]
        static let rotation: [(Double, Double)] = [(0, -15), (0.46, -11), (0.8, 2.5), (1, 0)]
        static let curves: [Curve] = [Curve(0.25, 0.1, 0.55, 1), Curve(0.4, 0, 0.75, 0.6), Curve.easeOut]
    }

    /// A hinge track: ease-out between keys, except the segments that end at
    /// the touchdown (880 ms), which ease in, so the limbs hit the ground.
    static func track(_ ms: Double, _ keys: [(Double, Double)]) -> Double {
        guard let last = keys.last, ms < last.0 else { return keys.last?.1 ?? 0 }
        guard ms > keys[0].0 else { return keys[0].1 }
        for i in 0..<(keys.count - 1) where ms <= keys[i + 1].0 {
            let (t0, v0) = keys[i], (t1, v1) = keys[i + 1]
            let curve = (t1 >= touchdownMs && t0 < touchdownMs) ? Curve.easeIn : Curve.easeOut
            return v0 + (v1 - v0) * curve.value((ms - t0) / (t1 - t0))
        }
        return last.1
    }

    /// `from` → `to` over `duration` ms starting at `start`; holds before and after.
    static func segment(_ ms: Double, from start: Double, duration: Double, _ from: Double, _ to: Double, _ curve: Curve) -> Double {
        if ms <= start { return from }
        if ms >= start + duration { return to }
        return from + (to - from) * curve.value((ms - start) / duration)
    }

    /// Keyframes over 0…1 progress; `curves[i]` shapes the segment after key i.
    static func keyframes(_ progress: Double, _ keys: [(Double, Double)], _ curves: [Curve]) -> Double {
        guard progress > keys[0].0 else { return keys[0].1 }
        guard let last = keys.last, progress < last.0 else { return keys.last?.1 ?? 0 }
        for i in 0..<(keys.count - 1) where progress <= keys[i + 1].0 {
            let (t0, v0) = keys[i], (t1, v1) = keys[i + 1]
            return v0 + (v1 - v0) * curves[i].value((progress - t0) / (t1 - t0))
        }
        return last.1
    }

    /// A CSS-style cubic Bézier timing curve (control points may overshoot).
    struct Curve {
        let unit: UnitCurve?
        init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
            unit = .bezier(startControlPoint: UnitPoint(x: x1, y: y1), endControlPoint: UnitPoint(x: x2, y: y2))
        }
        private init(linear: Void) { unit = nil }
        static let linear = Curve(linear: ())
        static let easeIn = Curve(0.42, 0, 1, 1)
        static let easeOut = Curve(0, 0, 0.58, 1)

        func value(_ x: Double) -> Double {
            let x = min(max(x, 0), 1)
            return unit?.value(at: x) ?? x
        }
    }
}

#Preview("Hop In") {
    HopSplashView()
}
