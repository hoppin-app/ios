//
//  HopSplashTimelineTests.swift
//  HopChat-1Tests
//
//  The loading animation as a pure function of time
//  (docs/design/logo/make_splash.py draws its frames): it must open on the
//  empty page, keep the bubble hidden until the rabbit is caught, and end on
//  the logo exactly.
//

import Testing
import Foundation
import SwiftUI
import UIKit
@testable import HopChat_1

@Suite("Splash timeline")
struct HopSplashTimelineTests {

    private func frame(_ ms: Double, reduceMotion: Bool = false) -> HopSplashFrame {
        HopSplashTimeline.frame(at: ms, reduceMotion: reduceMotion)
    }

    @Test("it opens on the empty page: no rabbit yet, no bubble")
    func opensEmpty() {
        let f = frame(0)
        #expect(f.rabbitOpacity == 0)
        #expect(f.glowOpacity == 0)
    }

    @Test("the bubble stays hidden until the rabbit is caught", arguments: Array(stride(from: 0.0, to: 2400, by: 50)))
    func bubbleHiddenUntilCaught(ms: Double) {
        #expect(frame(ms).glowOpacity == 0)
    }

    @Test("the rabbit is fully there from the end of the fade-in on", arguments: Array(stride(from: 250.0, to: 3000, by: 125)))
    func rabbitStaysVisible(ms: Double) {
        #expect(frame(ms).rabbitOpacity == 1)
    }

    @Test("it is caught as the logo at the top of the jump")
    func caughtAtCapture() {
        #expect(frame(HopSplashData.captureMs).image == HopSplashFrame.logo.image)
        #expect(frame(HopSplashData.captureMs - 20).image != HopSplashFrame.logo.image)
        #expect(frame(HopSplashData.captureMs).glowOpacity == 0)    // the glow starts there
        #expect(frame(HopSplashData.captureMs + 100).glowOpacity > 0)
    }

    @Test("it ends on the logo exactly", arguments: [2800.0, 3000, 4500, 60_000])
    func endsOnTheLogo(ms: Double) {
        #expect(frame(ms) == .logo)
    }

    @Test("one mask per tick until the capture, then the logo's")
    func oneMaskPerTick() {
        let capture = Int(HopSplashData.captureMs * HopSplashData.fps / 1000)
        #expect(HopSplashData.images.count == capture + 1)
        #expect(HopSplashData.ticks.count == Int(HopSplashData.endMs * HopSplashData.fps / 1000) + 1)
        for (i, tick) in HopSplashData.ticks.enumerated() {
            #expect(tick.image == min(i, capture))
        }
    }

    @Test("every mask is in the asset catalogue")
    func masksExist() {
        for i in HopSplashData.images.indices {
            var f = HopSplashFrame.logo
            f.image = i
            #expect(UIImage(named: f.imageName) != nil, "missing \(f.imageName)")
        }
    }

    @Test("every mask sits on the stage")
    func masksOnStage() {
        for image in HopSplashData.images {
            #expect(image.x >= 0 && image.y >= 0)
            #expect(image.x + image.width <= 1.001 && image.y + image.height <= 1.001)
        }
    }

    @Test("the logo's mask carries the logo's own gradient")
    func logoGradient() {
        // docs/design/logo/out/splash/rig.json, in the 730 × 727 frame, on the 940-high stage.
        let last = HopSplashData.images[HopSplashData.images.count - 1]
        let stage = 727.0 / 940.0
        #expect(abs(last.gradientStart.x - 0.216_44) < 1e-4)
        #expect(abs(last.gradientStart.y - 0.149_93 * stage) < 1e-4)
        #expect(abs(last.gradientEnd.x - 0.426_06) < 1e-4)
        #expect(abs(last.gradientEnd.y - 0.819_17 * stage) < 1e-4)
    }

    @Test("a tap-tap as the \"!\" pops, a light tap as it jumps, a firm one as it is caught, all in order")
    func haptics() {
        // The rabbit is fully there when the "!" taps, and the tap-tap ends before the jump.
        #expect(frame(HopSplashData.bangTapMs).rabbitOpacity == 1)
        #expect(HopSplashData.bangTapMs + HopSplashView.bangEchoMs < HopSplashData.takeoffTapMs)
        #expect(HopSplashData.takeoffTapMs < HopSplashData.captureTapMs)
        #expect(HopSplashData.captureTapMs == HopSplashData.captureMs)
        #expect(HopSplashData.captureTapMs < HopSplashData.endMs)
    }

    @Test("Reduce Motion: the logo fades in and nothing moves")
    func reduceMotion() {
        #expect(frame(0, reduceMotion: true).rabbitOpacity == 0)
        for ms in stride(from: 0.0, through: 3000, by: 100) {
            let f = frame(ms, reduceMotion: true)
            #expect(f.image == HopSplashFrame.logo.image)
            #expect(f.glowBlur == 0 && f.glowScale == 1)
        }
        #expect(frame(300, reduceMotion: true) == .logo)
        #expect(HopSplashTimeline.reduceMotionFinishMs < HopSplashData.endMs)
    }
}
