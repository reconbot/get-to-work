import SwiftUI

// What the accessibility text sizes change. Below them these do nothing.

/// Side by side, or one above the other at the accessibility sizes, where two columns leave no room for a word.
struct Beside<Content: View>: View {
    var alignment = VerticalAlignment.center
    var spacing: CGFloat?
    var stackedSpacing: CGFloat = 2
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: stackedSpacing))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout { content }
            // Or a list cuts the last line off, rather than make room for it.
            .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
    }
}

/// A name and its time on one line, or the time under the name when that's too long.
struct NameAndTime<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) { content }.lineLimit(1)
            VStack(alignment: .leading, spacing: 0) { content }.fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Keeps what's in a `Beside` at its two ends. Stacked, there's nothing to keep apart.
struct BesideSpacer: View {
    let minLength: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View { if !typeSize.isAccessibilitySize { Spacer(minLength: minLength) } }
}

extension View {
    /// At most that many lines, shrunk to fit when they must, or as many as it takes at the accessibility sizes.
    func lines(_ most: Int, shrinkingTo scale: CGFloat? = nil) -> some View { modifier(Lines(most: most, scale: scale)) }
}

private struct Lines: ViewModifier {
    let most: Int
    /// Nil leaves it to what's around it.
    let scale: CGFloat?
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let isLarge = typeSize.isAccessibilitySize
        content.lineLimit(isLarge ? nil : most)
            .transformEnvironment(\.minimumScaleFactor) { if isLarge { $0 = 1 } else if let scale { $0 = scale } }
    }
}
