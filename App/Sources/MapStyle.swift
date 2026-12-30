import SwiftUI

extension Font {
    /// `sign`, growing with the reader's text size as Apple's style nearest in size does: the larger, the less.
    static func helvetica(_ size: CGFloat, bold: Bool = false) -> Font {
        let style: TextStyle = size > 30 ? .largeTitle : size > 24 ? .title : size > 21 ? .title2 : size > 17 ? .title3 : .body
        return .custom(bold ? "HelveticaNeue-Bold" : "HelveticaNeue", size: size, relativeTo: style)
    }
}

/// The one thing to do on a screen, across its width.
struct WideButtonStyle: ButtonStyle {
    enum Kind { case main, second }
    var kind = Kind.main
    @Environment(\.palette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.helvetica(18, bold: true))
            .foregroundStyle(kind == .main ? palette.ground : palette.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background { if kind == .main { Capsule().fill(palette.text) } else { Capsule().strokeBorder(palette.text, lineWidth: 2.5) } }
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Takes something away for good, at the end of its own screen.
struct DeleteButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.helvetica(18, bold: true))
            .foregroundStyle(palette.hurry)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A round button with only a symbol, which needs an accessibility label.
struct RoundLabel: View {
    let symbol: String
    @Environment(\.palette) private var palette

    var body: some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .bold)).frame(width: 48, height: 48).background(palette.chip, in: .circle)
    }
}

extension View {
    /// Apple's own lists, in the map's colors and type. Goes on the rows; the List takes `mapList()`.
    func mapRows() -> some View { modifier(MapRows()) }

    func mapList() -> some View { modifier(MapList()) }

    /// Fades what scrolls under the bar at the top. iOS 27 cuts it off with a hard edge unless asked:
    /// https://developer.apple.com/documentation/swiftui/view/scrolledgeeffectstyle(_:for:)
    @ViewBuilder func fadesUnderBar() -> some View {
        if #available(iOS 26, *) { scrollEdgeEffectStyle(.soft, for: .top) } else { self }
    }

    /// A title for a screen with a map up to its top edge. Under a bar with a title of its own, iOS 27 covers the map
    /// with a hard-edged band that neither `scrollEdgeEffectStyle` nor `scrollEdgeEffectHidden` removes.
    @ViewBuilder func titledOverMap(_ title: String) -> some View {
        if #available(iOS 26, *) {
            navigationTitle("").overlay(alignment: .top) {
                Text(title)
                    .font(.headline)
                    // As in a bar, whose height doesn't change.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityAddTraits(.isHeader)
                    // Level with the bar's buttons: 44 high, in a bar of 54.
                    .frame(height: 44)
                    .padding(.top, -54)
                    .allowsHitTesting(false)
            }
        } else {
            navigationTitle(title)
        }
    }

    /// A title in the signs' typeface, in place of the navigation bar's own.
    func mapTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { Text(title).font(.helvetica(18, bold: true)).accessibilityAddTraits(.isHeader) } }
    }
}

private struct MapRows: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        Group { content }
            .font(.helvetica(17))
            .foregroundStyle(palette.text)
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(palette.past)
            // It would start at the row's first words, past any symbol.
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

private struct MapList: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            // A plain list pins each heading as you scroll, with nothing behind it to hide the rows underneath.
            .listStyle(.grouped)
            // Before iOS 26 a grouped list capitalizes its headings.
            .textCase(nil)
            .scrollContentBackground(.hidden)
            .fadesUnderBar()
            .background(palette.ground)
            .tint(palette.text)
    }
}
