import SwiftUI
import WidgetKit

/// Picks the layout for the widget's size. The line map is the only theme so far: another is another
/// set of these views, drawing the same Board.
struct NextTrainsView: View {
    let board: Board
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.colorScheme) private var scheme

    private var palette: Palette {
        if mode != .fullColor { return .monochrome }
        return scheme == .dark ? .dark : .light
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular: LockScreenLine(board: board)
            case .accessoryCircular: LockScreenCount(board: board)
            case .systemSmall: SmallLineMap(board: board, palette: palette)
            default: MediumLineMap(board: board, palette: palette)
            }
        }
        .containerBackground(palette.ground, for: .widget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(board.spoken)
    }
}
