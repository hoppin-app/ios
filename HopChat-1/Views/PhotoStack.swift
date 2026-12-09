//
//  PhotoStack.swift
//  HopChat-1
//
//  Several photos sent together, shown as a stack of cards. The ones behind
//  fan out sideways; swiping the front card sends it to the back.
//

import SwiftUI
import UIKit

/// The photos of one album row and which of them is in front.
struct PhotoAlbum {
    let urls: [URL]
    @Binding var front: Int
    /// Stays the same whichever photo is in front, so the full-screen viewer
    /// zooms back into the front card after swiping through the photos.
    let zoomID: String
}

struct PhotoStack: View {

    let urls: [URL]
    @Binding var front: Int
    let fansLeft: Bool
    var onTap: (URL) -> Void = { _ in }
    var zoomNamespace: Namespace.ID? = nil
    /// The front card's zoom source; the photo's URL when not set.
    var zoomID: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragX: CGFloat = 0

    static let cardSize = CGSize(width: 200, height: 250)
    /// How far each card behind shows past the one in front of it.
    private static let peek: CGFloat = 22
    /// Cards deeper than this hide behind the last visible one.
    private static let visibleDepth = 3
    /// Drag past this and the front card goes to the back.
    private static let swipeThreshold: CGFloat = 70

    private var count: Int { urls.count }
    private var frontIndex: Int { count == 0 ? 0 : ((front % count) + count) % count }
    private var direction: CGFloat { fansLeft ? -1 : 1 }

    var body: some View {
        let fanned = CGFloat(min(count, Self.visibleDepth + 1) - 1) * Self.peek
        ZStack(alignment: fansLeft ? .trailing : .leading) {
            ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                // An album holds up to ten photos; the ones hidden behind
                // the last visible card aren't built (or decoded) at all.
                let depth = depth(of: index)
                if depth <= Self.visibleDepth {
                    card(url: url, depth: depth)
                }
            }
        }
        .frame(width: Self.cardSize.width + fanned + 8,
               height: Self.cardSize.height + 16,
               alignment: fansLeft ? .trailing : .leading)
        .contentShape(Rectangle())
        .gesture(HorizontalPanGesture(onChange: { dragX = $0 }, onEnd: dragEnded))
    }

    private func depth(of index: Int) -> Int {
        ((index - frontIndex) % count + count) % count
    }

    @ViewBuilder
    private func card(url: URL, depth: Int) -> some View {
        let isFront = depth == 0
        let shown = CGFloat(min(depth, Self.visibleDepth))
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        Button {
            onTap(url)
        } label: {
            // The front card and the next one up are shown whole; the cards
            // further back only peek out, dimmed and smaller.
            CachedFileImage(url: url, maxPixel: depth <= 1 ? 900 : 600)
                .frame(width: Self.cardSize.width, height: Self.cardSize.height)
                .background(Palette.surfaceSunken)
                .clipShape(shape)
                .overlay(alignment: .topTrailing) {
                    if isFront {
                        Text(verbatim: "\(frontIndex + 1)/\(count)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .glassCapsule(interactive: false)
                            .padding(10)
                    }
                }
                .modifier(PhotoZoomSource(id: zoomID.map(AnyHashable.init) ?? AnyHashable(url),
                                          namespace: isFront ? zoomNamespace : nil))
        }
        .buttonStyle(.plain)
        .disabled(!isFront)
        .shadow(color: .black.opacity(isFront ? 0.18 : 0.10), radius: isFront ? 10 : 6, y: 4)
        .scaleEffect(1 - shown * 0.07, anchor: fansLeft ? .trailing : .leading)
        .rotationEffect(.degrees(isFront ? Double(dragX / 18) : Double(direction * shown * 3)),
                        anchor: .bottom)
        .offset(x: isFront ? dragX : direction * shown * Self.peek)
        .brightness(isFront ? 0 : -0.04 * shown)
        .zIndex(Double(-depth))
    }

    private func dragEnded(_ x: CGFloat) {
        if abs(x) > Self.swipeThreshold, count > 1 {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            advance(by: 1)
        } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { dragX = 0 }
        }
    }

    private func advance(by step: Int) {
        let animation: Animation = reduceMotion
            ? .easeInOut(duration: 0.2)
            : .spring(response: 0.45, dampingFraction: 0.78)
        withAnimation(animation) {
            front = (frontIndex + step + count) % count
            dragX = 0
        }
    }
}

private struct PhotoZoomSource: ViewModifier {
    let id: AnyHashable
    let namespace: Namespace.ID?
    func body(content: Content) -> some View {
        if let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}
