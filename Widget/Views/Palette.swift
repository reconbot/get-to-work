import SwiftUI

/// The line map's colors: thick lines on white, as on the subway map.
struct Palette: Sendable {
    let ground, card, text: Color
    /// "Go now", and what's wrong with the next Train.
    let hurry, warning: Color
    /// The next Train's dot, and the ring around it.
    let next, ring: Color
    /// A smaller dot, inside the line. Black is hard to see on the railroad's blue.
    let stop: Color
    /// The stretch already behind you. Opaque, so two rows of it meet without a seam.
    let past: Color
    /// By line name.
    let line: @Sendable (String) -> Color

    static let light = Palette(ground: .white, card: Color(red: 0.86, green: 0.92, blue: 0.96), text: Color(white: 0.07),
                               hurry: Color(red: 0.70, green: 0.12, blue: 0.16), warning: Color(red: 0.70, green: 0.12, blue: 0.16),
                               next: Color(white: 0.07), ring: .white, stop: .white, past: Color(red: 0.718, green: 0.745, blue: 0.773), line: { Color.line($0) })

    private static let night = Color(red: 0.055, green: 0.071, blue: 0.086)

    /// The railroad's own line colors are too dark to read on black.
    static let dark = Palette(ground: night, card: Color(red: 0.082, green: 0.161, blue: 0.231), text: .white,
                              hurry: Color(red: 1, green: 0.498, blue: 0.541), warning: Color(red: 1, green: 0.69, blue: 0.337),
                              next: .white, ring: night, stop: .white, past: Color(red: 0.294, green: 0.333, blue: 0.373), line: { name in
        switch name {
        case "Harlem": Color(red: 0.247, green: 0.49, blue: 1)
        case "Hudson": Color(red: 0.13, green: 0.71, blue: 0.35)
        default: Color(red: 1, green: 0.30, blue: 0.39)
        }
    })

    /// For the Lock Screen and a clear or tinted Home Screen, where iOS keeps only the opacity.
    static let monochrome = Palette(ground: .clear, card: .clear, text: .white, hurry: .white, warning: .white,
                                    next: .white, ring: .clear, stop: .white, past: .white.opacity(0.15), line: { _ in .white.opacity(0.35) })
}

extension Font {
    /// The signs' typeface, near enough. iOS comes with it.
    static func sign(_ size: CGFloat, bold: Bool = true) -> Font { .custom(bold ? "HelveticaNeue-Bold" : "HelveticaNeue-Medium", fixedSize: size) }
}

extension Text {
    /// Big type, set closer together. The last letter keeps its own space, because SwiftUI clips it
    /// to the width that the tracking leaves.
    init(_ words: String, tightenedBy points: CGFloat) {
        var tight = AttributedString(words)
        if let last = tight.characters.indices.last { tight[..<last][AttributeScopes.SwiftUIAttributes.TrackingAttribute.self] = -points }
        self.init(tight)
    }
}
