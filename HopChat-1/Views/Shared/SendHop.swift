//
//  SendHop.swift
//  HopChat-1
//
//  The send animation: a message I just sent hops up from behind the
//  composer into its slot. It starts small, low and invisible near the send
//  button, springs up a little past its place, and settles with a soft tap.
//
//  Only drawing changes (scale, rotation, offset, opacity), never layout, so
//  the thread's scroll anchor sees exactly the size change it would without
//  the hop. Don't add .frame, .padding or a .transition here: animating the
//  row's layout brings back the overshoot fixed in TextRoomView.
//

import SwiftUI

private struct SendHop: ViewModifier {
    @State private var landed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isNew: Bool) {
        // Read once for the life of the row: a redraw keeps the first value.
        _landed = State(initialValue: !isNew)
    }

    func body(content: Content) -> some View {
        let away = !landed && !reduceMotion
        content
            .scaleEffect(away ? 0.72 : 1, anchor: .bottomTrailing)
            .rotationEffect(.degrees(away ? 3 : 0), anchor: .bottomTrailing)
            .offset(y: away ? 46 : 0)
            .opacity(landed ? 1 : 0)
            .onAppear {
                guard !landed else { return }
                withAnimation(reduceMotion ? .easeOut(duration: 0.2)
                                           : .spring(duration: 0.4, bounce: 0.4)) {
                    landed = true
                }
            }
            // Only rows that hop ever change `landed`, so only they tap.
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: landed)
    }
}

extension View {
    /// Hops this row in when `isNew`; otherwise does nothing.
    func sendHop(isNew: Bool) -> some View {
        modifier(SendHop(isNew: isNew))
    }
}
