#if DEBUG
import CommuteCore
import SwiftUI

/// The widget's views at an iPhone's sizes, for CI's screenshots (`-demo widget`): the Simulator
/// can't be scripted to put a widget on its Home Screen.
struct WidgetGallery: View {
    private let schedule = FeedStore.savedSchedule()
    private let page = UserDefaults.standard.integer(forKey: "page")

    var body: some View {
        VStack(spacing: 14) {
            if page == 6 {
                live(at: -40, .light)
                live(at: -40, isStale: true, .dark)
                live(at: 12, late: 4, .light)
                live(at: -40, isCanceled: true, .dark)
                HStack(spacing: 16) {
                    watch(at: -40)
                    watch(at: 12, late: 4)
                }
            } else if page == 5 {
                asking(.light, isWide: true)
                asking(.dark, isWide: true)
                HStack(spacing: 22) {
                    asking(.light, isWide: false)
                    asking(.dark, isWide: false)
                }
                medium(board(17, 15), .light).overlay(alignment: .bottomTrailing) { ChangeButton().foregroundStyle(Palette.light.text) }
                HStack(spacing: 22) {
                    small(board(17, 15), .light).overlay(alignment: .bottomTrailing) { ChangeButton().foregroundStyle(Palette.light.text) }
                    small(board(17, 25), .dark).overlay(alignment: .bottomTrailing) { ChangeButton().foregroundStyle(Palette.dark.text) }
                }
            } else if page == 4 {
                medium(ride(at: -40, isCanceled: true), .light)
                small(ride(at: -40, isCanceled: true), .dark)
                HStack(spacing: 22) {
                    LockScreenRide(board: ride(at: -40, isCanceled: true)).foregroundStyle(.white).frame(width: 160, height: 72)
                    LockScreenCount(big: ride(at: -40, isCanceled: true).words.big, caption: ride(at: -40, isCanceled: true).words.unit).foregroundStyle(.white).frame(width: 72, height: 72)
                }
            } else if page == 3 {
                medium(ride(at: -40), .light)
                medium(ride(at: 12, late: 4), .dark)
                HStack(spacing: 22) {
                    small(ride(at: 12), .light)
                    small(ride(at: 12, presence: .elsewhere), .dark)
                }
                medium(ride(at: 12, presence: .elsewhere), .light)
                HStack(spacing: 22) {
                    LockScreenRide(board: ride(at: 12)).foregroundStyle(.white).frame(width: 160, height: 72)
                    LockScreenCount(big: ride(at: 12).words.big, caption: ride(at: 12).words.unit).foregroundStyle(.white).frame(width: 72, height: 72)
                }
            } else if page == 2 {
                medium(board(17, 15, canceling: true), .light)
                medium(board(15, 15, late: 4, rains: true, age: 720), .dark)
                HStack(spacing: 22) {
                    small(board(17, 25), .light)
                    small(board(2, 0, isLive: false), .dark)
                }
                // No Walk to count.
                medium(board(17, 15, places: standIn), .monochrome)
                HStack(spacing: 22) {
                    lockScreen(board(17, 15, rains: true))
                    ForEach([15, 25], id: \.self) { minute in
                        LockScreenCount(big: board(17, minute).big, caption: board(17, minute).shortCaption).foregroundStyle(.white).frame(width: 72, height: 72)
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

    private func medium(_ board: RideBoard, _ palette: Palette) -> some View {
        MediumRideMap(board: board, palette: palette).frame(width: 338, height: 158).background(palette.ground).clipShape(.rect(cornerRadius: 24))
    }

    /// Launched with `-asking YES`, for more saved destinations. At home for the evening.
    @ViewBuilder private func asking(_ palette: Palette, isWide: Bool) -> some View {
        let places = Demo.places(in: schedule), now = moment(20, 5), ends = places.usualEnds
        let timeline = NextTrainsTimeline(from: now, schedule: schedule, realtime: nil, places: places, destinations: ExpectedTrip.destinations(places).filter { $0.ends.destination != ends.origin },
                                          choosingUntil: now.addingTimeInterval(120))
        if let board = DestinationBoard(timeline.moments[0].choices, in: schedule, places: places, at: now) {
            DestinationMap(board: board, isWide: isWide, palette: palette).frame(width: isWide ? 338 : 158, height: 158).background(palette.ground).clipShape(.rect(cornerRadius: 24))
        }
    }

    private func live(at minutes: Double, late: Double = 0, isStale: Bool = false, isCanceled: Bool = false, _ palette: Palette) -> some View {
        let (card, now) = card(at: minutes, late: late, isCanceled: isCanceled)
        return JourneyLockScreen(card: card, isStale: isStale, palette: palette, shownAt: now).frame(width: 370).frame(maxHeight: 160).background(palette.ground).clipShape(.rect(cornerRadius: 24))
    }

    /// On the smallest Watch.
    private func watch(at minutes: Double, late: Double = 0) -> some View {
        let (card, now) = card(at: minutes, late: late)
        return JourneyWatchCard(card: card, isStale: false, shownAt: now).frame(width: 152, height: 69.5).clipShape(.rect(cornerRadius: 16))
    }

    private func card(at minutes: Double, late: Double = 0, isCanceled: Bool = false) -> (JourneyCard, Date) {
        let (ride, realtime, now) = demoRide(at: minutes, late: late, isCanceled: isCanceled)
        return (JourneyCard(ride, realtime: realtime, places: Demo.places(in: schedule), presence: minutes < 0 ? nil : .aboard, hasSetOff: false, at: now), now)
    }

    private func small(_ board: RideBoard, _ palette: Palette) -> some View {
        SmallRideMap(board: board, palette: palette).frame(width: 158, height: 158).background(palette.ground).clipShape(.rect(cornerRadius: 24))
    }

    /// The demo's Ride, some minutes after it leaves.
    private func ride(at minutes: Double, late: Double = 0, presence: Boarding.Presence? = .aboard, isCanceled: Bool = false) -> RideBoard {
        let (ride, realtime, now) = demoRide(at: minutes, late: late, isCanceled: isCanceled)
        return RideBoard(ride, realtime: realtime, places: Demo.places(in: schedule), presence: minutes < 0 ? nil : presence, at: now)
    }

    private func demoRide(at minutes: Double, late: Double, isCanceled: Bool) -> (Ride, Realtime, Date) {
        let option = Demo.riding.moment(in: schedule).2!.option
        var ride = Ride(option)
        let now = option.departure.addingTimeInterval(minutes * 60), leg = option.legs[0]
        let call = Realtime.Call(arrivalDelay: late * 60, departureDelay: late * 60, track: leg.track, isCanceled: isCanceled)
        let realtime = Realtime(asOf: now.addingTimeInterval(-20), calls: Dictionary(uniqueKeysWithValues: leg.calls.map {
            (Realtime.Key(train: leg.train, station: $0.station.id, scheduled: $0.departure), call)
        }))
        ride.update(from: realtime)
        return (ride, realtime, now)
    }

    private func small(_ board: Board, _ palette: Palette) -> some View {
        SmallLineMap(board: board, palette: palette).frame(width: 158, height: 158).background(palette.ground).clipShape(.rect(cornerRadius: 24))
    }

    private func lockScreen(_ board: Board) -> some View {
        LockScreenLine(board: board).foregroundStyle(.white).frame(width: 160, height: 72)
    }

    private var standIn: Places {
        var places = Places()
        places.standIn = Demo.places(in: schedule)[.home]?.station
        return places
    }

    private func moment(_ hour: Int, _ minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Schedule.timeZone
        return calendar.nextDate(after: .now, matching: DateComponents(hour: hour, minute: minute, weekday: 4), matchingPolicy: .nextTime)!
    }

    /// The coming Wednesday, changing the first Train you'd reach with minutes to spare.
    private func board(_ hour: Int, _ minute: Int, isLive: Bool = true, late: Double = 0, canceling: Bool = false, places: Places? = nil, rains: Bool = false, age: TimeInterval = 20) -> Board {
        let now = self.moment(hour, minute)
        let places = places ?? Demo.places(in: schedule)
        func moment(_ realtime: Realtime?) -> NextTrainsTimeline.Moment {
            NextTrainsTimeline(from: now, schedule: schedule, realtime: realtime, places: places).moments[0]
        }
        var calls: [Realtime.Key: Realtime.Call] = [:]
        if let leg = moment(nil).trains.next?.outlook.option.legs[0] {
            calls[Realtime.Key(train: leg.train, station: leg.origin.id, scheduled: leg.departure)] =
                .init(arrivalDelay: late * 60, departureDelay: late * 60, track: leg.track, isCanceled: canceling)
        }
        return Board(moment(isLive ? Realtime(asOf: now.addingTimeInterval(-age), calls: calls) : nil), in: schedule, forecasts: rains ? Demo.board.forecasts(from: now) : [:])
    }
}
#endif
