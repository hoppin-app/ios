//
//  HopSplashTimelineTests.swift
//  HopChat-1Tests
//
//  The loading animation as a pure function of time: it must start on the
//  plain launch screen, end exactly on the logo, and hit the approved poses
//  in between (docs/design/logo/out/splash/rig.json).
//

import Testing
import Foundation
@testable import HopChat_1

@Suite("Splash timeline")
struct HopSplashTimelineTests {

    @Test("frame 0 is the plain launch screen: no shadow, no dots, rabbit outside the bubble")
    func firstFrameIsEmpty() {
        let p = HopSplashTimeline.pose(at: 0)
        #expect(p.shadow == 0)
        #expect(p.dotOpacity.allSatisfy { $0 == 0 })
        // The rabbit's nose after the leap offset stays left of the bubble's wall.
        #expect(HopLogoRig.rabbitRight + p.leapX < HopLogoRig.bubbleLeft)
        // Still hidden just before it reaches the wall, as the last trail dot pops.
        let before = HopSplashTimeline.pose(at: 480)
        #expect(HopLogoRig.rabbitRight + before.leapX < HopLogoRig.bubbleLeft + 0.03)
    }

    @Test("at rest it is exactly the logo", arguments: [1400.0, 1450.0, 1880.0])
    func restIsTheLogo(ms: Double) {
        #expect(HopSplashTimeline.pose(at: ms) == .rest)
    }

    @Test("every hinge track ends on 0", arguments: [
        HopSplashTimeline.Tracks.backLeg, HopSplashTimeline.Tracks.frontLeg, HopSplashTimeline.Tracks.bend,
        HopSplashTimeline.Tracks.frontEar, HopSplashTimeline.Tracks.backEar,
    ].map { $0.map(\.1) })
    func tracksEndAtRest(values: [Double]) {
        #expect(values.last == 0)
    }

    @Test("ears flop on landing, back ear a beat after the front")
    func earsFlop() {
        let front = HopSplashTimeline.pose(at: 960).frontEar
        let back = HopSplashTimeline.pose(at: 990).backEar
        #expect(abs(front - (-18)) < 0.01)
        #expect(abs(back - (-22)) < 0.01)
        // ...then spring past rest before settling.
        #expect(HopSplashTimeline.pose(at: 1080).frontEar > 0)
        #expect(HopSplashTimeline.pose(at: 1110).backEar > 0)
    }

    @Test("legs trail in flight and tuck on touchdown")
    func legs() {
        let flight = HopSplashTimeline.pose(at: 600)
        #expect(abs(flight.backLeg - 20) < 0.01)
        #expect(abs(flight.frontLeg - (-22)) < 0.01)
        let landing = HopSplashTimeline.pose(at: 880)
        #expect(abs(landing.backLeg - (-14)) < 0.01)
        #expect(abs(landing.frontLeg - 12) < 0.01)
    }

    @Test("touchdown squashes the rabbit and bumps the bubble")
    func touchdown() {
        let p = HopSplashTimeline.pose(at: 950)
        #expect(abs(p.squashX - 1.06) < 0.001)
        #expect(abs(p.squashY - 0.92) < 0.001)
        #expect(abs(p.bump - 1.025) < 0.001)
    }

    @Test("the bubble overshoots a little as it rises, then settles")
    func bubbleOvershoot() {
        let peak = stride(from: 80.0, through: 460, by: 5).map { HopSplashTimeline.pose(at: $0).bubbleScale }.max() ?? 0
        #expect(peak > 1 && peak < 1.04)
        #expect(HopSplashTimeline.pose(at: 460).bubbleScale == 1)
    }

    @Test("trail dots pop to half opacity and are gone before rest")
    func trail() {
        let p = HopSplashTimeline.pose(at: 700)
        #expect(p.dotOpacity.allSatisfy { abs($0 - 0.5) < 0.001 })
        #expect(HopSplashTimeline.pose(at: 1300).dotOpacity.allSatisfy { $0 == 0 })
    }

    @Test("a resting twitch only after rest, alternating ears")
    func twitch() {
        #expect(HopSplashTimeline.pose(at: 1400 + 400) == .rest)
        // Each flick peaks about 90 ms in: back ear first, then the front ear 1.2 s later.
        #expect(HopSplashTimeline.pose(at: 1400 + 500 + 90).backEar < -8)
        #expect(HopSplashTimeline.pose(at: 1400 + 500 + 90).frontEar == 0)
        #expect(HopSplashTimeline.pose(at: 1400 + 1700 + 90).frontEar < -6)
        #expect(HopSplashTimeline.pose(at: 1400 + 500 + 400) == .rest)
    }

    @Test("Reduce Motion: no movement, only a fade to the logo")
    func reduceMotion() {
        #expect(HopSplashTimeline.pose(at: 0, reduceMotion: true).logoOpacity == 0)
        var expected = HopSplashPose.rest
        expected.logoOpacity = 1
        #expect(HopSplashTimeline.pose(at: 300, reduceMotion: true) == expected)
        #expect(HopSplashTimeline.pose(at: 2600, reduceMotion: true) == expected)
        #expect(HopSplashTimeline.reduceMotionFinishMs < HopSplashTimeline.restMs)
    }
}
