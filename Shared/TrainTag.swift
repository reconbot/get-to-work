import CommuteCore
import SwiftUI

/// What takes you, in its line's color: a bus or a train by its picture, then "40 bus", "4 train" or "Train".
/// The picture alone isn't enough, because iOS draws both from the front.
struct TrainTag: View {
    let leg: Option.Leg
    let font: Font
    var isCanceled = false
    /// Without the words, where others say it.
    var isPicture = false
    @Environment(\.palette) private var palette

    var body: some View {
        let color = isCanceled ? palette.past : palette.line(leg.line)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: leg.symbol).imageScale(.small).accessibilityHidden(true)
            if !isPicture { Text(leg.kind) }
        }
        .font(font)
        .lineLimit(1)
        .foregroundStyle(color.ink)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color, in: .rect(cornerRadius: 5))
        .fixedSize()
    }
}

extension Option.Leg {
    /// The words with its picture in front as if it were one of them, so that large ones wrap across the whole row.
    func pictured(_ words: Text, in color: Color) -> Text {
        Text(Image(systemName: symbol)).foregroundStyle(color) + Text("\u{a0}") + words
    }

    var symbol: String { isBus ? "bus.fill" : "tram.fill" }
}

extension Color {
    /// Black or white, for words on it. White needs three times its brightness, as WCAG asks of bold print:
    /// https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html
    var ink: Color {
        let color = resolve(in: EnvironmentValues())
        let brightness = 0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
        return 1.05 / (brightness + 0.05) < 3 ? .black : .white
    }
}
