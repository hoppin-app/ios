//
//  LavaBackground.swift
//  HopChat-1
//
//  What sits behind every screen. By default that is the website's plain page
//  colour (`AppBackground`); anyone who picks a colour theme in Settings ›
//  Background colours gets the lava instead: a few large, softly coloured
//  blobs drifting slowly, like a lava lamp seen through frosted glass.
//
//  Cost is kept near zero on purpose:
//   • each blob is one radial-gradient layer that already fades to clear at
//     its edge, so nothing is blurred at run time;
//   • Core Animation plays the motion (see `ClockLayerView`): the app does no
//     work per frame, so copies on screens you can't see cost nothing;
//   • motion is a pure function of the clock, so every screen that shows the
//     background shows the same frame and switching tabs never "jumps";
//   • it holds still under Reduce Motion, in Low Power Mode, or when the
//     user turns it off.
//

import SwiftUI
import UIKit

struct LavaBackground: View {

    @AppStorage(AppConfig.Keys.animatedBackground) private var animated = true
    @AppStorage(AppConfig.Keys.backgroundTheme) private var themeRaw = BackgroundTheme.plain.rawValue
    @AppStorage(AppConfig.Keys.backgroundCustomColors) private var customHex = ""
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        LavaLayer(base: UIColor(baseColor),
                  colors: palette.map { UIColor($0).withAlphaComponent(isDark ? 0.15 : 0.55) },
                  moving: animated && !reduceMotion && !lowPower,
                  stillAtStart: !animated)
            .overlay(scrim)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }

    private var isDark: Bool { colorScheme == .dark }

    private var baseColor: Color {
        isDark ? Color(red: 0.04, green: 0.03, blue: 0.09) : Color(red: 0.96, green: 0.95, blue: 0.99)
    }

    /// A translucent wash on top that keeps text readable over the colours.
    private var scrim: some View {
        (isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.35))
    }

    /// Palette for this mode: as chosen in dark mode, lightened to pastels in light mode.
    private var palette: [Color] {
        let base = BackgroundTheme.current(from: themeRaw).colors(customHex: customHex)
        return isDark ? base : base.map { $0.mix(with: .white, by: 0.45) }
    }
}

private struct LavaLayer: UIViewRepresentable {
    let base: UIColor
    let colors: [UIColor]
    let moving: Bool
    let stillAtStart: Bool

    func makeUIView(context: Context) -> LavaLayerView { LavaLayerView() }

    func updateUIView(_ view: LavaLayerView, context: Context) {
        view.update(base: base, colors: colors, moving: moving, stillAtStart: stillAtStart)
    }
}

private final class LavaLayerView: ClockLayerView {

    private var colors: [UIColor] = []
    private var stillAtStart = false
    private var blobLayers: [CAGradientLayer] = []

    func update(base: UIColor, colors: [UIColor], moving: Bool, stillAtStart: Bool) {
        backgroundColor = base
        let changed = colors != self.colors || stillAtStart != self.stillAtStart
        self.colors = colors
        self.stillAtStart = stillAtStart
        isMoving = moving
        if changed { setNeedsRebuild() }
    }

    override func rebuild(size: CGSize, now: TimeInterval) {
        blobLayers.forEach { $0.removeFromSuperlayer() }
        blobLayers = []
        guard !colors.isEmpty else { return }
        let unit = min(size.width, size.height)
        // How far the soft edge reaches either side of the blob's outline;
        // stands in for the blur the canvas version applied.
        let feather = unit * Self.feather
        let still = stillAtStart ? 0 : now

        for blob in Self.blobs {
            let radius = unit * blob.radius
            let color = colors[blob.paletteIndex % colors.count]
            let motion = blob.motion(in: size)

            let gradient = CAGradientLayer()
            gradient.type = .radial
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.bounds = CGRect(x: 0, y: 0,
                                     width: 2 * (radius + feather),
                                     height: 2 * (radius * 1.1 + feather))
            (gradient.colors, gradient.locations) = Self.softEdge(color: color, radius: radius, feather: feather)
            gradient.position = CGPoint(x: motion.x.value(at: still), y: motion.y.value(at: still))
            let scale = motion.breath.value(at: still)
            gradient.transform = CATransform3DMakeScale(scale, scale, 1)
            layer.addSublayer(gradient)
            blobLayers.append(gradient)

            guard isMoving else { continue }
            gradient.add(motion.x.animation(keyPath: "position.x", on: gradient, now: now), forKey: "x")
            gradient.add(motion.y.animation(keyPath: "position.y", on: gradient, now: now), forKey: "y")
            gradient.add(motion.breath.animation(keyPath: "transform.scale", on: gradient, now: now),
                         forKey: "breath")
        }
    }

    /// Solid in the middle, then a smoothstep fade to clear across the
    /// feather: the profile a heavily blurred disc has.
    private static func softEdge(color: UIColor, radius: CGFloat,
                                 feather: CGFloat) -> ([CGColor], [NSNumber]) {
        let inner = max(0, (radius - feather) / (radius + feather))
        let steps = 8
        var colors: [CGColor] = [color.cgColor]
        var locations: [NSNumber] = [0]
        var alpha: CGFloat = 0
        color.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        for step in 0...steps {
            let s = CGFloat(step) / CGFloat(steps)
            let fade = 1 - s * s * (3 - 2 * s)
            colors.append(color.withAlphaComponent(alpha * fade).cgColor)
            locations.append(NSNumber(value: Double(inner + (1 - inner) * s)))
        }
        return (colors, locations)
    }

    // MARK: Blobs

    /// Edge softness as a fraction of the short side.
    private static let feather: CGFloat = 0.3

    private struct Blob {
        let paletteIndex: Int
        /// Fraction of the short side.
        let radius: CGFloat
        /// Seconds for one horizontal swing.
        let period: TimeInterval
        /// Vertical frequency relative to horizontal (Lissajous path).
        let ratio: Double
        let phase: Double
        /// Swing as a fraction of the view size.
        let amplitude: CGSize

        /// A Lissajous path, and a radius that breathes a little, which
        /// makes neighbours merge and split.
        func motion(in size: CGSize) -> (x: ClockSine, y: ClockSine, breath: ClockSine) {
            (x: ClockSine(center: size.width * 0.5, amplitude: size.width * amplitude.width,
                          period: period, phase: phase),
             y: ClockSine(center: size.height * 0.5, amplitude: size.height * amplitude.height,
                          period: period / ratio, phase: phase * 1.7),
             breath: ClockSine(center: 1, amplitude: 0.12, period: period / 1.9, phase: phase))
        }
    }

    /// Each blob takes one colour from the chosen palette.
    private static let blobs: [Blob] = [
        Blob(paletteIndex: 0, radius: 0.55, period: 34, ratio: 0.63, phase: 0.0, amplitude: CGSize(width: 0.35, height: 0.38)),
        Blob(paletteIndex: 1, radius: 0.45, period: 27, ratio: 0.81, phase: 2.1, amplitude: CGSize(width: 0.40, height: 0.33)),
        Blob(paletteIndex: 2, radius: 0.38, period: 41, ratio: 1.27, phase: 4.0, amplitude: CGSize(width: 0.30, height: 0.42)),
        Blob(paletteIndex: 3, radius: 0.50, period: 30, ratio: 0.52, phase: 5.3, amplitude: CGSize(width: 0.38, height: 0.30)),
        Blob(paletteIndex: 4, radius: 0.32, period: 23, ratio: 1.12, phase: 1.2, amplitude: CGSize(width: 0.33, height: 0.40)),
    ]
}

// MARK: - The page behind every screen

/// The website's plain page colour, or the lava for anyone who picked a
/// colour theme, with the user's own drawings floating over either.
struct AppBackground: View {

    @AppStorage(AppConfig.Keys.backgroundTheme) private var themeRaw = BackgroundTheme.plain.rawValue

    var body: some View {
        ZStack {
            if BackgroundTheme.current(from: themeRaw) == .plain {
                Palette.canvas.ignoresSafeArea()
            } else {
                LavaBackground()
            }
            FloatingDrawings()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A grouped list row's background: a solid surface on the plain page, the
/// way the website's cards sit on it, and frosted glass over the lava.
private struct BackdropRowBackground: View {

    @AppStorage(AppConfig.Keys.backgroundTheme) private var themeRaw = BackgroundTheme.plain.rawValue

    var body: some View {
        if BackgroundTheme.current(from: themeRaw) == .plain {
            Palette.surface
        } else {
            Rectangle().fill(.ultraThinMaterial)
        }
    }
}

extension View {
    /// Puts the app's backdrop behind a screen and clears the system
    /// list/scroll background so it shows through.
    func appBackground() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background { AppBackground() }
    }

    /// Row backgrounds for grouped lists and forms shown over the backdrop.
    /// Apply to the list *content* (row backgrounds are per row).
    func backdropListRows() -> some View {
        listRowBackground(BackdropRowBackground())
    }
}

#Preview("Dark") {
    LavaBackground().preferredColorScheme(.dark)
}

#Preview("Light") {
    LavaBackground().preferredColorScheme(.light)
}
