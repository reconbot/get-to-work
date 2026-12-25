import SwiftUI
import WidgetKit

/// Picks the layout for the widget's size. The line map is the only theme so far: another is another
/// set of these views, drawing the same Board.
struct NextTrainsView: View {
    enum Content { case trains(Board), ride(RideBoard) }
    let content: Content
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.colorScheme) private var scheme

    private var palette: Palette {
        if mode != .fullColor { return .monochrome }
        return scheme == .dark ? .dark : .light
    }

    var body: some View {
        Group {
            switch content {
            case .trains(let board): trains(board)
            case .ride(let board): ride(board)
            }
        }
        .containerBackground(palette.ground, for: .widget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        switch content {
        case .trains(let board): board.spoken
        case .ride(let board): board.spoken
        }
    }

    @ViewBuilder private func trains(_ board: Board) -> some View {
        switch family {
        case .accessoryRectangular: LockScreenLine(board: board)
        case .accessoryCircular: LockScreenCount(big: board.big, caption: board.shortCaption)
        case .systemSmall: SmallLineMap(board: board, palette: palette)
        default: MediumLineMap(board: board, palette: palette)
        }
    }

    @ViewBuilder private func ride(_ board: RideBoard) -> some View {
        switch family {
        case .accessoryRectangular: LockScreenRide(board: board)
        case .accessoryCircular: LockScreenCount(big: board.words.big, caption: board.words.unit)
        case .systemSmall: SmallRideMap(board: board, palette: palette)
        default: MediumRideMap(board: board, palette: palette)
        }
    }
}
