//
//  ClockLayerView.swift
//  HopChat-1
//
//  The moving backgrounds (lava blobs and floating drawings) as Core
//  Animation layers instead of a SwiftUI canvas redrawn every frame.
//
//  Every motion is a sine of `BackgroundClock`: value = centre + amplitude ·
//  sin(2π·t / period + phase). Each one becomes a repeating keyframe
//  animation whose start is shifted back by (now mod period), so any number
//  of copies, on any screen, made at any moment, show the same frame. The
//  render server plays them: the app does no work per frame, nothing has to
//  pause off screen, and it runs at the display's full rate.
//

import UIKit

/// One sine wave of the background's clock.
struct ClockSine {
    var center: CGFloat
    var amplitude: CGFloat
    /// Seconds for one full swing.
    var period: Double
    var phase: Double

    /// The value at a moment, for a still frame.
    func value(at time: TimeInterval) -> CGFloat {
        center + amplitude * CGFloat(sin(2 * .pi * time / period + phase))
    }

    /// A forever-repeating animation of `keyPath` that matches `value(at:)`
    /// while the clock runs, on `layer`'s timeline.
    func animation(keyPath: String, on layer: CALayer, now: TimeInterval) -> CAKeyframeAnimation {
        let samples = 48
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = (0...samples).map { index -> NSNumber in
            let angle = 2 * .pi * Double(index) / Double(samples) + phase
            return NSNumber(value: Double(center + amplitude * CGFloat(sin(angle))))
        }
        animation.keyTimes = (0...samples).map { NSNumber(value: Double($0) / Double(samples)) }
        animation.calculationMode = .cubic
        animation.duration = period
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // Started (now mod period) ago, so it sits where the clock says.
        animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
            - now.truncatingRemainder(dividingBy: period)
        return animation
    }
}

/// A view that rebuilds its layers when its size changes or it comes back
/// on screen. iOS can strip running animations from views that leave the
/// window or while the app is in the background, so they are put back then.
class ClockLayerView: UIView {

    /// True: layers move with the clock. False: they hold where it stopped.
    var isMoving = true {
        didSet { if oldValue != isMoving { setNeedsRebuild() } }
    }

    private var builtSize: CGSize = .zero
    private var needsRebuild = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        NotificationCenter.default.addObserver(self, selector: #selector(cameBack),
                                               name: UIApplication.willEnterForegroundNotification,
                                               object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Ask for the layers to be laid out and animated again.
    final func setNeedsRebuild() {
        needsRebuild = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        guard needsRebuild || bounds.size != builtSize else { return }
        needsRebuild = false
        builtSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rebuild(size: bounds.size, now: BackgroundClock.shared.time)
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { setNeedsRebuild() }
    }

    @objc private func cameBack() { setNeedsRebuild() }

    /// Subclasses place their layers for `size` and, when `isMoving`, add the
    /// clock animations. Runs with implicit animations off.
    func rebuild(size: CGSize, now: TimeInterval) {}
}
