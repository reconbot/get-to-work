import CommuteCore
import SwiftUI

/// Whether to take an umbrella, across the screen like a service notice. A dry day gets one quiet line.
struct UmbrellaSign: View {
    let commute: Commute
    @Environment(\.palette) private var palette

    var body: some View {
        if let umbrella = commute.umbrella {
            if umbrella.isNeeded { notice(umbrella) } else {
                quiet(["\(umbrella.title). \(umbrella.detail)", commute.forecastAge].compactMap(\.self).joined(separator: ". "))
            }
        } else if let gap = commute.forecastGap {
            quiet(gap)
        }
    }

    private func notice(_ umbrella: Umbrella) -> some View {
        HStack(spacing: 16) {
            Image(systemName: "umbrella.fill").font(.system(size: 32)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(umbrella.title).font(.helvetica(22, bold: true))
                Text(umbrella.detail).font(.helvetica(15))
                if let age = commute.forecastAge { Text(age).font(.helvetica(13)) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(palette.ground)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(palette.text)
        .accessibilityElement(children: .combine)
    }

    private func quiet(_ words: String) -> some View {
        Text(words)
            .font(.helvetica(15))
            .foregroundStyle(palette.faint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
    }
}
