import SwiftUI

extension Color {
    /// Each System's own line colors, from its Schedule's routes.txt.
    static func line(_ name: String) -> Color { Color(hex: hex(line: name)) }

    /// Lighter where the MTA's own would be too dark to see on black.
    static func lineAtNight(_ name: String) -> Color {
        switch name {
        case "Harlem": Color(red: 0.247, green: 0.49, blue: 1)
        case "Hudson": Color(red: 0.13, green: 0.71, blue: 0.35)
        case "New Haven", "New Canaan", "Danbury", "Waterbury": Color(red: 1, green: 0.30, blue: 0.39)
        default: Color(hex: hex(line: name), whitened: 0.2)
        }
    }

    private static func hex(line name: String) -> Int {
        switch name {
        // The Bee-Line numbers its lines, and the city's start with a letter: "6 bus" and "M15 bus".
        case _ where name.hasSuffix(" bus"): name.first?.isNumber == true ? 0x0080C0 : 0x00AEEF
        case "Harlem": 0x0039A6
        case "Hudson": 0x009B3A
        case "1", "2", "3": 0xD82233
        case "4", "5", "6", "6X": 0x009952
        case "7", "7X": 0x9A38A1
        case "A", "C", "E": 0x0062CF
        case "B", "D", "F", "FX", "M": 0xEB6800
        case "G": 0x799534
        case "J", "Z": 0x8E5C33
        case "L", "S": 0x7C858C
        case "N", "Q", "R", "W": 0xF6BC26
        case "SIR": 0x08179C
        case "Babylon Branch": 0x00985F
        case "Hempstead Branch": 0xCE8E00
        case "Oyster Bay Branch": 0x00AF3F
        case "Ronkonkoma Branch", "Greenport Service": 0xA626AA
        case "Montauk Branch": 0x00B2A9
        case "Long Beach Branch": 0xFF6319
        case "Far Rockaway Branch": 0x6E3219
        case "West Hempstead Branch": 0x00A1DE
        case "Port Washington Branch": 0xC60C30
        case "Port Jefferson Branch": 0x006EC7
        case "Belmont Park": 0x60269E
        case "City Terminal Zone": 0x4D5357
        // The New Haven line and its branches.
        default: 0xEE0034
        }
    }

    private init(hex: Int, whitened: Double = 0) {
        let part = { (shift: Int) in
            let value = Double(hex >> shift & 0xFF) / 255
            return value + (1 - value) * whitened
        }
        self.init(red: part(16), green: part(8), blue: part(0))
    }
}
