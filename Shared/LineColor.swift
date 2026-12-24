import SwiftUI

extension Color {
    /// The railroad's own line colors, from its Schedule's routes.txt.
    static func line(_ name: String) -> Color {
        switch name {
        case "Harlem": Color(red: 0, green: 0.224, blue: 0.651)
        case "Hudson": Color(red: 0, green: 0.608, blue: 0.227)
        default: Color(red: 0.933, green: 0, blue: 0.204)
        }
    }
}
