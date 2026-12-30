import CommuteCore
import SwiftUI

/// Whether to take an umbrella, across the screen like a service notice. A dry day goes without
/// saying, so not knowing gets a quiet line.
struct UmbrellaSign: View {
    let commute: Commute
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let umbrella = commute.umbrella {
            if umbrella.isNeeded { if typeSize.isAccessibilitySize { short(umbrella) } else { notice(umbrella) } }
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

    /// One line, which leaves the screen to the Trains.
    private func short(_ umbrella: Umbrella) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "umbrella.fill").font(.system(size: 28)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(umbrella.brief).font(.helvetica(17, bold: true)).lineLimit(1).minimumScaleFactor(0.8)
                if let age = commute.forecastAge { Text(age).font(.helvetica(13)) }
            }
            Spacer(minLength: 0)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .foregroundStyle(palette.ground)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(palette.text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([umbrella.title, umbrella.detail, commute.forecastAge].compactMap(\.self).joined(separator: ", "))
    }

    private func quiet(_ words: String) -> some View {
        Text(words)
            .font(.helvetica(15))
            .foregroundStyle(palette.faint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}
