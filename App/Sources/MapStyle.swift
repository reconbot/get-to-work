import SwiftUI

extension Font {
    /// `sign`, growing with the reader's text size.
    static func helvetica(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "HelveticaNeue-Bold" : "HelveticaNeue", size: size, relativeTo: size > 24 ? .title : .body)
    }
}

/// The one thing to do on a screen, across its width.
struct WideButtonStyle: ButtonStyle {
    enum Kind { case main, second, destructive }
    var kind = Kind.main
    @Environment(\.palette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        let color = kind == .destructive ? palette.hurry : palette.text
        configuration.label
            .font(.helvetica(18, bold: true))
            .foregroundStyle(kind == .main ? palette.ground : color)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background { if kind == .main { Capsule().fill(color) } else { Capsule().strokeBorder(color, lineWidth: 2.5) } }
            .contentShape(.capsule)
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
    }
}

private struct MapList: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background { Water() }
            .background(palette.ground)
            .tint(palette.text)
    }
}

/// The map's pale water, in the lower right corner behind a list.
struct Water: View {
    @Environment(\.palette) private var palette

    var body: some View {
        GeometryReader { space in
            let side = min(space.size.width, space.size.height * 0.5)
            Path { path in
                path.move(to: CGPoint(x: space.size.width, y: space.size.height - side))
                path.addLine(to: CGPoint(x: space.size.width, y: space.size.height))
                path.addLine(to: CGPoint(x: space.size.width - side, y: space.size.height))
            }
            .fill(palette.water)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
