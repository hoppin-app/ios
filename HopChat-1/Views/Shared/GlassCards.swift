//
//  GlassCards.swift
//  HopChat-1
//
//  The pieces the app's pages are built from, so they all look like the
//  contact's card: a page with the big two-line title, glass cards of rows,
//  small labels and footnotes, fact tiles and the button pinned at the bottom.
//

import SwiftUI

// MARK: - Page

/// A page with the big two-line title and cards that rise in turn.
///
/// The content is given `revealed`, for each block's `.rise(_:_:)`. `accessory`
/// sits beside the title (an avatar), and `bottom` stays above the keyboard.
struct CardPage<Accessory: View, Content: View, Bottom: View>: View {

    private let lines: (first: String, second: String)
    private let spokenTitle: String
    private let subtitle: Text?
    private let content: (Bool) -> Content
    private let accessory: Accessory
    private let bottom: Bottom

    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// With a `name`, the title is the first line and the name the second.
    /// Without one, the title itself is split over the two.
    init(_ title: String, name: String? = nil, subtitle: Text? = nil,
         @ViewBuilder content: @escaping (Bool) -> Content,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() },
         @ViewBuilder bottom: () -> Bottom = { EmptyView() }) {
        self.lines = name.map { (title, $0) } ?? CardTitle.split(title)
        self.spokenTitle = name.map { "\(title) \($0)" } ?? title
        self.subtitle = subtitle
        self.content = content
        self.accessory = accessory()
        self.bottom = bottom()
    }

    var body: some View {
        page
            .appBackground()
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if reduceMotion { revealed = true; return }
                try? await Task.sleep(for: .milliseconds(100))
                withAnimation { revealed = true }
            }
    }

    @ViewBuilder private var page: some View {
        if Bottom.self == EmptyView.self {
            // No bottom bar at all: an empty one with a frame takes the whole
            // screen, and the page then scrolls that far past its end. A page
            // that fits doesn't scroll.
            scroll.scrollBounceBehavior(.basedOnSize)
        } else {
            scroll.safeAreaInset(edge: .bottom, spacing: 0) {
                bottom
                    .frame(maxWidth: 700)
            }
        }
    }

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                hero.rise(0, revealed)
                content(revealed)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var hero: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    line(lines.first, color: Palette.ink)
                    if !lines.second.isEmpty { line(lines.second, color: Palette.muted) }
                }
                // Read as one title, not two halves.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: spokenTitle))
                .accessibilityAddTraits([.isHeader, .isStaticText])
                if let subtitle {
                    subtitle
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
            accessory
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func line(_ text: String, color: Color) -> some View {
        Text(verbatim: text)
            .font(.system(size: 40, weight: .bold))
            .tracking(-1)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

nonisolated enum CardTitle {
    /// "Bubble colour" as "Bubble" over "colour", in any language. A first
    /// word of one or two letters takes the next along: "Os seus" over "dados".
    static func split(_ title: String) -> (first: String, second: String) {
        var words = title.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return (title, "") }
        var first = words.removeFirst()
        if first.count <= 2, words.count > 1 { first += " " + words.removeFirst() }
        return (first, words.joined(separator: " "))
    }
}

/// The big round avatar beside a page's title.
struct HeroAvatar: View {
    let name: String
    var imageURL: URL? = nil

    var body: some View {
        Group {
            if let imageURL {
                CachedFileImage(url: imageURL, maxPixel: 84 * 3)
                    .frame(width: 84, height: 84)
                    .clipShape(Circle())
            } else {
                Color.clear
                    .glassCircle(interactive: false)
                    .overlay(Text(AvatarView.initials(for: name))
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.muted))
                    .frame(width: 84, height: 84)
            }
        }
        .shadow(color: Palette.shadow, radius: 12, y: 6)
        .accessibilityHidden(true)
    }
}

// MARK: - Cards

/// Rows in one glass card. A `wash` colours it, for a warning.
struct GlassCard<Content: View>: View {
    var cornerRadius: CGFloat = 26
    var wash: Color? = nil
    var interactive = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(wash ?? .clear)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .cardSurface(cornerRadius: cornerRadius, interactive: interactive)
    }
}

/// A card with a label above it and a footnote below, both optional.
struct CardSection<Content: View>: View {
    var title: LocalizedStringKey? = nil
    var footnote: Text? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { CardLabel(title, top: 10) }
            GlassCard { content }
            if let footnote { CardFootnote(footnote) }
        }
    }
}

/// A small tile with one fact: an icon, what it is, and its value.
struct CardFact: View {
    let symbol: String
    let title: LocalizedStringKey
    let value: String
    var tint: Color = Palette.ink

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(title).font(.caption).foregroundStyle(Palette.muted)
            Text(value).font(.headline).foregroundStyle(Palette.ink)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: 20)
        .accessibilityElement(children: .combine)
    }
}

/// Two facts side by side, both as tall as the taller.
struct CardFacts<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) { content }
            .fixedSize(horizontal: false, vertical: true)
            .glassGroup(spacing: 4)
    }
}

// MARK: - Rows

/// The icon in its little circle, then the title and an optional second line.
struct CardRowLabel: View {
    private let title: Text
    private let subtitle: Text?
    private let symbol: String?
    private let tint: Color
    private let symbolTint: Color?

    init(_ title: Text, subtitle: Text? = nil, symbol: String? = nil,
         tint: Color = Palette.ink, symbolTint: Color? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
        self.symbolTint = symbolTint
    }

    init(_ title: LocalizedStringKey, subtitle: Text? = nil, symbol: String? = nil,
         tint: Color = Palette.ink, symbolTint: Color? = nil) {
        self.init(Text(title), subtitle: subtitle, symbol: symbol, tint: tint, symbolTint: symbolTint)
    }

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(symbolTint ?? tint)
                    .frame(width: 34, height: 34)
                    .background(Palette.ink.opacity(0.07), in: Circle())
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.body)
                    .foregroundStyle(tint)
                if let subtitle {
                    subtitle
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        // Without an icon the text lines up with the footnotes instead.
        .padding(.leading, symbol == nil ? 6 : 0)
    }
}

/// A row that only says something: a label, with a quiet value on the right.
struct CardInfoRow: View {
    private let label: CardRowLabel
    private let value: String?

    init(_ label: CardRowLabel, value: String? = nil) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack(spacing: 8) {
            label
            Spacer(minLength: 8)
            if let value {
                Text(verbatim: value)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.trailing)
            }
        }
        .cardRow()
        .accessibilityElement(children: .combine)
    }
}

/// A hairline between rows, starting under the title so the icons stand on
/// their own.
struct CardDivider: View {
    var inset: CGFloat = 56

    var body: some View {
        Rectangle()
            .fill(Palette.hairline)
            .frame(height: 1)
            .padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

struct CardChevron: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Palette.muted)
            .accessibilityHidden(true)
    }
}

// MARK: - Text

/// The small label above a card.
struct CardLabel: View {
    private let title: LocalizedStringKey
    private let top: CGFloat

    init(_ title: LocalizedStringKey, top: CGFloat = 18) {
        self.title = title
        self.top = top
    }

    var body: some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .textCase(.uppercase)
            .tracking(0.8)
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 16)
            .padding(.top, top)
            .padding(.bottom, 2)
            // Not the capitals, which VoiceOver can spell out.
            .accessibilityLabel(Text(title))
            .accessibilityAddTraits(.isHeader)
    }
}

/// The quiet explanation under a card.
struct CardFootnote: View {
    private let text: Text

    init(_ text: Text) { self.text = text }

    var body: some View {
        text
            .font(.footnote)
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 4)
    }
}

// MARK: - Buttons

/// A row inside a card: a faint ink wash while it is pressed, as the card
/// itself doesn't move.
struct CardRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Palette.ink.opacity(configuration.isPressed ? 0.06 : 0))
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// A small button inside a card. Not glass: glass on a glass card turns muddy.
struct CardChipButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(Palette.ink.opacity(configuration.isPressed ? 0.16 : 0.09), in: Capsule())
            .opacity(isEnabled ? 1 : 0.4)
            // The capsule stays small; the touch area is the full 44 pt.
            .padding(.vertical, 5)
            .contentShape(Rectangle())
    }
}

/// The page's one main button, pinned at the bottom: the same glass as
/// Message on a contact's card, or red for something that can't be taken back. What went wrong shows right above it,
/// where it is seen however far the page is scrolled.
struct CardPageButton: View {
    private let title: Text
    private let isDestructive: Bool
    private let isWorking: Bool
    private let error: String?
    private let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: Text, isDestructive: Bool = false, isWorking: Bool = false,
         error: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.isDestructive = isDestructive
        self.isWorking = isWorking
        self.error = error
        self.action = action
    }

    var body: some View {
        VStack(spacing: 10) {
            if let error {
                ErrorNotice(text: error)
                    .padding(14)
                    .cardSurface(cornerRadius: 20)
                    .transition(.opacity)
            }
            if isDestructive {
                Button(role: .destructive, action: action) {
                    label(.white)
                        .glassCapsule(tint: .red)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .opacity(isEnabled || isWorking ? 1 : 0.35)
            } else {
                Button(action: action) {
                    label(Palette.ink)
                        .glassCapsule(tint: .glassProminent)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .opacity(isEnabled || isWorking ? 1 : 0.35)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .animation(.snappy, value: error)
    }

    private func label(_ color: Color) -> some View {
        Group {
            if isWorking {
                ProgressView().tint(color)
            } else {
                title.font(.headline)
            }
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, minHeight: 52)
    }
}

// MARK: - Modifiers

extension View {
    /// The padding and height every row in a card shares.
    func cardRow() -> some View {
        padding(.leading, 10)
            .padding(.trailing, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .contentShape(Rectangle())
    }

    /// A card's surface: glass over the lava, and the website's surface card
    /// on the plain page, where glass would have nothing to show through it.
    func cardSurface(cornerRadius: CGFloat = 26, interactive: Bool = false) -> some View {
        modifier(CardSurface(cornerRadius: cornerRadius, interactive: interactive))
    }
}

private struct CardSurface: ViewModifier {
    let cornerRadius: CGFloat
    let interactive: Bool
    @AppStorage(AppConfig.Keys.backgroundTheme) private var themeRaw = BackgroundTheme.plain.rawValue

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if BackgroundTheme.current(from: themeRaw) == .plain {
            content
                .background {
                    shape.fill(Palette.surface)
                        .shadow(color: Palette.shadow.opacity(0.5), radius: 10, y: 4)
                }
                .overlay(shape.stroke(Palette.hairline, lineWidth: 1))
        } else {
            content.glassPill(cornerRadius: cornerRadius, interactive: interactive)
        }
    }
}
