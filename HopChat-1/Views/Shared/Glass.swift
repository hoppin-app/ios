//
//  Glass.swift
//  HopChat-1
//
//  Liquid Glass on iOS 26, a thin material before that. Shared by the chat
//  header and the composer so both float the same way.
//

import SwiftUI

extension View {
    /// A `tint` colours the glass, for a button like send.
    @ViewBuilder func glassCircle(interactive: Bool = true, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(Glass.hop(interactive: interactive, tint: tint), in: .circle)
        } else if let tint {
            background(tint, in: Circle())
        } else {
            background(.ultraThinMaterial, in: Circle())
        }
    }

    @ViewBuilder func glassCapsule(interactive: Bool = true, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(Glass.hop(interactive: interactive, tint: tint), in: .capsule)
        } else if let tint {
            background(.ultraThinMaterial, in: Capsule())
                .background(tint, in: Capsule())
        } else {
            background(.ultraThinMaterial, in: Capsule())
        }
    }

    /// A rounded glass card that stays a capsule while it is one line and
    /// softens into a rounded rectangle when it wraps.
    /// A `tint` makes it the prominent glass of a primary action.
    @ViewBuilder func glassPill(cornerRadius: CGFloat = 20, interactive: Bool = false,
                                tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(Glass.hop(interactive: interactive, tint: tint), in: shape)
        } else if let tint {
            background(.ultraThinMaterial, in: shape)
                .background(tint.opacity(0.35), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }

    /// Groups nearby glass so the shapes blend into each other.
    @ViewBuilder func glassGroup(spacing: CGFloat = 10) -> some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
    }
}

extension Color {
    /// The tint of a screen's one prominent glass tile (Change photo, Message):
    /// light grey in light mode, a slightly lighter grey in dark so it lifts
    /// off the other tiles. Not opaque, or the glass turns into a flat block.
    static let glassProminent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemGray2.resolvedColor(with: traits).withAlphaComponent(0.5)
            : UIColor.systemGray4.resolvedColor(with: traits).withAlphaComponent(0.6)
    })
}

@available(iOS 26.0, *)
extension Glass {
    /// Regular glass, optionally tinted and reacting to touch.
    static func hop(interactive: Bool, tint: Color?) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}
