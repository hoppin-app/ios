//
//  Glass.swift
//  HopChat-1
//
//  Liquid Glass on iOS 26, a thin material before that. Shared by the chat
//  header and the composer so both float the same way.
//

import SwiftUI

extension View {
    @ViewBuilder func glassCircle(interactive: Bool = true) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: .circle)
        } else {
            background(.ultraThinMaterial, in: Circle())
        }
    }

    @ViewBuilder func glassCapsule(interactive: Bool = true) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
        } else {
            background(.ultraThinMaterial, in: Capsule())
        }
    }

    /// A rounded glass card that stays a capsule while it is one line and
    /// softens into a rounded rectangle when it wraps.
    @ViewBuilder func glassPill(cornerRadius: CGFloat = 20, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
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
