#if DEBUG
import CommuteCore
import SwiftUI

/// The widget's views at an iPhone's sizes, for CI's screenshots (`-demo widget`): the Simulator
/// can't be scripted to put a widget on its Home Screen.
struct WidgetGallery: View {
    private let schedule = FeedStore.savedSchedule()
    private let isSecondPage = UserDefaults.standard.integer(forKey: "page") == 2

    var body: some View {
        VStack(spacing: 14) {
            if isSecondPage {
                medium(board(17, 15, canceling: true), .light)
                medium(board(17, 15, late: 4), .dark)
                HStack(spacing: 22) {
                    small(board(17, 25), .light)
                    small(board(2, 0, isLive: false), .dark)
                }
                // No Walk to count.
                medium(board(17, 15, places: standIn), .monochrome)
                HStack(spacing: 22) {
                    lockScreen(board(17, 15, rains: true))
                    ForEach([15, 25], id: \.self) { minute in
                        LockScreenCount(board: board(17, minute)).foregroundStyle(.white).frame(width: 72, height: 72)
                    }
                }
            } else {
                medium(board(15, 15, rains: true), .light)
                medium(board(17, 15), .dark)
                HStack(spacing: 22) {
                    small(board(17, 15, rains: true), .light)
                    small(board(17, 15, late: 4), .dark)
                }
                medium(board(17, 25), .light)
                medium(board(2, 0, isLive: false), .dark)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.27, green: 0.32, blue: 0.42))
    }

    private func medium(_ board: Board, _ palette: Palette) -> some View {
        MediumLineMap(board: board, palette: palette).frame(width: 338, height: 158).background(palette.ground).clipShape(.rect(cornerRadius: 24))
    }

    private func small(_ board: Board, _ palette: Palette) -> some View {
        SmallLineMap(board: board, palette: palette).frame(width: 158, height: 158).background(palette.ground).clipShape(.rect(cornerRadius: 24))
    }

    private func lockScreen(_ board: Board) -> some View {
        LockScreenLine(board: board).foregroundStyle(.white).frame(width: 160, height: 72)
    }

    private var standIn: Places {
        var places = Places()
        places.standIn = Demo.places(in: schedule).home?.station
        return places
    }

    /// The coming Wednesday, changing the first Train you'd reach with minutes to spare.
    private func board(_ hour: Int, _ minute: Int, isLive: Bool = true, late: Double = 0, canceling: Bool = false, places: Places? = nil, rains: Bool = false) -> Board {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Schedule.timeZone
        let now = calendar.nextDate(after: .now, matching: DateComponents(hour: hour, minute: minute, weekday: 4), matchingPolicy: .nextTime)!
        let places = places ?? Demo.places(in: schedule)
        func moment(_ realtime: Realtime?) -> NextTrainsTimeline.Moment {
            NextTrainsTimeline(from: now, schedule: schedule, realtime: realtime, places: places).moments[0]
        }
        var calls: [Realtime.Key: Realtime.Call] = [:]
        if let leg = moment(nil).trains.next?.outlook.option.legs[0] {
            calls[Realtime.Key(train: leg.train, station: leg.origin.id, scheduled: leg.departure)] =
                .init(arrivalDelay: late * 60, departureDelay: late * 60, track: leg.track, isCanceled: canceling)
        }
        return Board(moment(isLive ? Realtime(asOf: now.addingTimeInterval(-20), calls: calls) : nil), in: schedule, forecasts: rains ? Demo.board.forecasts(from: now) : [:])
    }
}
#endif
