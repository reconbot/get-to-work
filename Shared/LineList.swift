import CommuteCore
import SwiftUI

extension EnvironmentValues {
    #if os(watchOS)
    var palette: Palette { .watch }
    #else
    var palette: Palette { colorScheme == .dark ? .dark : .light }
    #endif
}

extension Palette {
    /// Smaller print, still readable over the water.
    var faint: Color { text.opacity(0.65) }

    /// The stretch already behind you. Opaque, so two rows of it meet without a seam.
    var past: Color {
        #if os(watchOS)
        Color(red: 0.294, green: 0.333, blue: 0.373)
        #else
        Color(UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(red: 0.294, green: 0.333, blue: 0.373, alpha: 1)
            : UIColor(red: 0.718, green: 0.745, blue: 0.773, alpha: 1) })
        #endif
    }

    #if os(watchOS)
    /// Dark on the Watch's own black, which has no edge around the screen.
    static let watch = Palette(ground: .black, water: dark.water, text: dark.text, hurry: dark.hurry, warning: dark.warning,
                               next: dark.next, ring: .black, line: dark.line)
    #endif

    var chip: Color { text.opacity(0.08) }
}

extension VerticalAlignment {
    private enum Stop: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    /// Where a row's stop sits on the line.
    static let stop = VerticalAlignment(Stop.self)
}

extension View {
    /// Lines the row's stop up with the middle of this view, rather than of the whole row.
    func besideStop() -> some View { alignmentGuide(.stop) { $0[VerticalAlignment.center] } }
}

/// A stop on the line: a Train in the list, a Station in a Journey.
struct StopMark: View {
    enum Kind { case goNow, next, minor, past, canceled, train, place(Places.Kind) }
    let kind: Kind
    var line = "Harlem"
    @Environment(\.palette) private var palette

    var body: some View {
        switch kind {
        case .goNow: Circle().fill(palette.ground).stroke(palette.text, lineWidth: 3).frame(width: 15, height: 15)
        case .next: Circle().fill(palette.next).stroke(palette.ring, lineWidth: 3.5).frame(width: 26, height: 26)
        case .minor: Circle().fill(palette.next).frame(width: 10, height: 10)
        case .past: Circle().fill(palette.text.opacity(0.6)).frame(width: 10, height: 10)
        case .canceled:
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(palette.hurry)
                .frame(width: 18, height: 18)
                .background { Circle().fill(palette.ground).stroke(palette.hurry, lineWidth: 2.5) }
        case .train:
            Image(systemName: "tram.fill")
                .font(.system(size: 14))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background { Circle().fill(palette.line(line)).stroke(palette.ring, lineWidth: 4) }
        case .place(let place):
            Image(systemName: place.symbol)
                .font(.system(size: 13))
                .foregroundStyle(palette.ground)
                .frame(width: 28, height: 28)
                .background(palette.next, in: .rect(cornerRadius: 6))
        }
    }
}

enum LineTrack { case line(Color), walk, none }

/// One row of a list drawn as a line down the left. Its stretch of line is as tall as its words, so
/// rows stack into one unbroken line at any text size.
struct LineRow<Content: View>: View {
    var mark: StopMark?
    /// The line up to the stop, and on from it.
    let above, below: LineTrack
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .stop, spacing: LineRowMetrics.spacing) {
            ZStack { mark }.frame(width: 28).accessibilityHidden(true).anchorPreference(key: StopPlace.self, value: .bounds) { $0 }
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, LineRowMetrics.centre - 14)
        .padding(.trailing, LineRowMetrics.trailing)
        .backgroundPreferenceValue(StopPlace.self) { place in
            GeometryReader { row in
                if let place {
                    let stop = row[place].midY
                    TrackPiece(track: above, top: 0, bottom: stop)
                    TrackPiece(track: below, top: stop, bottom: row.size.height)
                }
            }
        }
        .contentShape(.rect)
    }
}

enum LineRowMetrics {
    /// `centre` is from the screen's edge to the middle of the line.
    #if os(watchOS)
    static let centre: CGFloat = 20, width: CGFloat = 11, spacing: CGFloat = 8, trailing: CGFloat = 6
    #else
    static let centre: CGFloat = 44, width: CGFloat = 14, spacing: CGFloat = 18, trailing: CGFloat = 16
    #endif
}

private struct StopPlace: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// A row's line from its edge to its stop, or on from there.
private struct TrackPiece: View {
    let track: LineTrack
    let top, bottom: CGFloat
    @Environment(\.palette) private var palette

    var body: some View {
        switch track {
        // Runs a little into the next row, so no seam shows between them.
        case .line(let color): line(from: top - 0.5, to: bottom + 0.5).stroke(color, lineWidth: LineRowMetrics.width)
        case .walk: dots.fill(palette.text)
        case .none: EmptyView()
        }
    }

    private func line(from start: CGFloat, to end: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: LineRowMetrics.centre, y: start))
            path.addLine(to: CGPoint(x: LineRowMetrics.centre, y: end))
        }
    }

    /// Spaced to fit, so that no dot is cut where two rows meet.
    private var dots: Path {
        let count = max(1, ((bottom - top) / 9).rounded()), gap = (bottom - top) / count
        return Path { path in
            for index in 0..<Int(count) {
                let y = top + (CGFloat(index) + 0.5) * gap
                path.addEllipse(in: CGRect(x: LineRowMetrics.centre - 2.5, y: y - 2.5, width: 5, height: 5))
            }
        }
    }
}

/// The line coming in from the screen's edge at 45 degrees, or going out to it.
struct LineBend: View {
    enum Way { case arriving, leaving }
    let way: Way
    let color: Color

    var body: some View {
        Path { path in
            let corner = LineRowMetrics.centre + 10
            path.move(to: CGPoint(x: -12, y: -2))
            path.addLine(to: CGPoint(x: LineRowMetrics.centre, y: corner))
            path.addLine(to: CGPoint(x: LineRowMetrics.centre, y: corner + 26))
        }
        .stroke(color, style: StrokeStyle(lineWidth: LineRowMetrics.width, lineJoin: .round))
        .frame(height: LineRowMetrics.centre + 18)
        .scaleEffect(y: way == .arriving ? 1 : -1)
        .clipped()
        .accessibilityHidden(true)
    }
}
