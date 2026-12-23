//
//  BubbleColorView.swift
//  HopChat-1
//
//  Settings › Bubble colour: a few presets and a colour picker for your own
//  chat bubbles and, if you turn it on, for the other person's too, under a
//  two-line chat that shows the choice as it is made. The two are never the
//  same colour. Plain preferences (`hoppin.appearance.bubbleColor`,
//  `…theirBubbleColorEnabled`, `…theirBubbleColor`).
//

import SwiftUI

struct BubbleColorView: View {

    private enum Side: Hashable { case mine, theirs }

    @AppStorage(AppConfig.Keys.bubbleColor) private var bubbleHex = ""
    @AppStorage(AppConfig.Keys.theirBubbleColorEnabled) private var colorsTheirs = false
    @AppStorage(AppConfig.Keys.theirBubbleColor) private var theirStored = ""
    @State private var side: Side = .mine

    private let columns = [GridItem(.adaptive(minimum: 64), spacing: 12)]

    private var myHex: String { BubbleColor.hex(from: bubbleHex) }
    private var theirHex: String { BubbleColor.theirHex(from: theirStored, mine: bubbleHex) }

    /// Which bubbles the swatches colour: yours unless theirs are on and picked.
    private var editing: Side { colorsTheirs ? side : .mine }
    private var selectedHex: String { editing == .mine ? myHex : theirHex }
    /// The colour the other side has, which this side can't take.
    private var takenHex: String? {
        guard colorsTheirs else { return nil }
        return editing == .mine ? theirHex : myHex
    }

    var body: some View {
        CardPage(String(localized: "Bubble colour")) { revealed in
            preview.rise(1, revealed)

            VStack(alignment: .leading, spacing: 10) {
                if colorsTheirs {
                    Picker(selection: $side) {
                        Text("Yours").tag(Side.mine)
                        Text("Theirs").tag(Side.theirs)
                    } label: {
                        Text("Bubbles to colour")
                    }
                    .pickerStyle(.segmented)
                    .transition(.opacity)
                }
                CardSection(footnote: Text("Text on the bubbles turns white or black, whichever is easier to read.")) {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(BubbleColor.presets) { preset in
                            BubbleSwatch(preset: preset,
                                         isSelected: preset.hex == selectedHex,
                                         isTaken: preset.hex == takenHex) {
                                withAnimation(.snappy) { pick(preset.hex) }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 16)
                    CardDivider(inset: 0)
                    ColorPicker(selection: customBinding, supportsOpacity: false) {
                        CardRowLabel("Custom colour", symbol: "eyedropper")
                    }
                    .cardRow()
                }
            }
            .rise(2, revealed)

            CardSection(footnote: Text("Their messages get a colour of your choosing too, never the same as yours. Only you see it.")) {
                Toggle(isOn: $colorsTheirs.animation(.snappy)) {
                    CardRowLabel("Colour their bubbles", symbol: "bubble.left.and.bubble.right")
                }
                .cardRow()
            }
            .rise(3, revealed)
        }
    }

    /// Their message and yours, as a chat will show them.
    private var preview: some View {
        VStack(spacing: 8) {
            Group {
                if colorsTheirs {
                    Text("Did you make it to Sintra?")
                        .foregroundStyle(BubbleColor.textColor(from: theirHex))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(BubbleColor.color(from: theirHex), in: BubbleShape(isFromMe: false))
                } else {
                    Text("Did you make it to Sintra?")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Palette.surface, in: BubbleShape(isFromMe: false))
                        .overlay(BubbleShape(isFromMe: false).stroke(Palette.hairline, lineWidth: 1))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("Just got in. The train was late again.")
                .foregroundStyle(BubbleColor.textColor(from: bubbleHex))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(BubbleColor.color(from: bubbleHex), in: BubbleShape(isFromMe: true))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Preview of your chat bubbles"))
    }

    /// Sets the side being edited, unless the colour is the other side's.
    private func pick(_ hex: String) {
        guard hex != takenHex else { return }
        switch editing {
        case .mine:
            // Pin theirs first, so taking a colour theirs fell back from
            // doesn't move them.
            if colorsTheirs { theirStored = theirHex }
            bubbleHex = hex
        case .theirs:
            theirStored = hex
        }
    }

    private var customBinding: Binding<Color> {
        Binding(
            get: { BubbleColor.color(from: selectedHex) },
            set: { pick($0.hexString) }
        )
    }
}

private struct BubbleSwatch: View {
    let preset: BubbleColor.Preset
    let isSelected: Bool
    /// The other side's colour: shown, but it can't be picked.
    var isTaken = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Circle()
                    .fill(BubbleColor.color(from: preset.hex))
                    .frame(width: 40, height: 40)
                    .overlay {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(BubbleColor.textColor(from: preset.hex))
                        }
                    }
                    .padding(3)
                    .overlay(
                        Circle().strokeBorder(isSelected ? Palette.ink : Color.clear, lineWidth: 2)
                    )

                Text(preset.name)
                    .font(.caption)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(.plain)
        .disabled(isTaken)
        .opacity(isTaken ? 0.3 : 1)
        .accessibilityLabel(Text(preset.name))
        .accessibilityHint(isTaken ? Text("Used by the other bubbles") : Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

#Preview {
    NavigationStack { BubbleColorView() }
}
