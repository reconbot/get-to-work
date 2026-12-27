import AppIntents
import CommuteCore
import SwiftUI

/// Where you could go, each a stop on the line that you can tap.
struct DestinationBoard {
    struct Row: Identifiable {
        let destination: ExpectedTrip
        let name: String
        /// "Leave by 5:42", or nil where a Train is never far off.
        let detail: String?
        var id: String { destination.id }
    }

    let rows: [Row]
    let line: String

    init?(_ choices: [NextTrainsTimeline.Choice], in schedule: Schedule, places: Places, at now: Date) {
        guard !choices.isEmpty else { return nil }
        rows = choices.map { choice in
            let name = switch choice.destination.destination {
            case .address(let place): place.name ?? place.address
            case .station(let id): places.ownName(of: id) ?? schedule.station(id)?.name ?? "Unknown station"
            case nil: "Unknown station"
            }
            let detail = choice.next.map { next in next.plan.leaveBy.map { "Leave by \($0.time)" } ?? "Train at \(next.outlook.departure.time)" }
            return Row(destination: choice.destination, name: name, detail: detail)
        }
        line = choices.lazy.compactMap(\.next).first?.outlook.option.legs[0].line ?? "Harlem"
    }
}

/// Three down the line on a small widget, and three more beside them on a medium one. Not `Scaled`, so that
/// what you tap is where it's drawn.
struct DestinationMap: View {
    let board: DestinationBoard
    let isWide: Bool
    let palette: Palette

    private static let inARow = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Where to?").font(.sign(14)).padding(.leading, 37)
            HStack(alignment: .top, spacing: 8) {
                column(board.rows.prefix(Self.inARow), isOnLine: true)
                if isWide, board.rows.count > Self.inARow { column(board.rows.dropFirst(Self.inARow).prefix(Self.inARow), isOnLine: false) }
            }
        }
        .padding(.vertical, 12)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(alignment: .leading) { Rectangle().fill(palette.line(board.line)).frame(width: 12).padding(.leading, 16) }
        .foregroundStyle(palette.text)
    }

    private func column(_ rows: ArraySlice<DestinationBoard.Row>, isOnLine: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                Button(intent: PickDestination(row.destination)) {
                    HStack(spacing: 9) {
                        if isOnLine { Dot(isNext: false, palette: palette).frame(width: 12) }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(row.name).font(.sign(15))
                            if let detail = row.detail { Text(detail).font(.sign(11, bold: false)) }
                        }
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, isOnLine ? 16 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .accessibilityHint("Shows its trains")
            }
            // So that fewer keep the same size.
            ForEach(rows.count..<Self.inARow, id: \.self) { _ in Color.clear }
        }
        .buttonStyle(.plain)
    }
}

/// In the corner of the widget's Trains.
struct ChangeButton: View {
    var body: some View {
        Button(intent: ChangeDestination()) {
            Image(systemName: "signpost.right.and.left.fill")
                .font(.system(size: 14))
                .padding([.trailing, .bottom], 13)
                .frame(width: 48, height: 48, alignment: .bottomTrailing)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Change destination")
    }
}
