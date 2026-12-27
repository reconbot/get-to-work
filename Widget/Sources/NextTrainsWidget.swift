import CommuteCore
import SwiftUI
import WidgetKit

@main
struct GetToWorkWidgets: WidgetBundle {
    var body: some Widget {
        NextTrainsWidget()
        JourneyActivityWidget()
    }
}

struct NextTrainsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "nextTrains", provider: Provider()) { entry in
            NextTrainsView(content: entry.content)
        }
        .configurationDisplayName("Next trains")
        .description("How long until you have to leave for your next train, and the trains after it. While you follow a train, how long until you get there.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
        // The line runs to the widget's edges.
        .contentMarginsDisabled()
    }
}

struct NextTrainsEntry: TimelineEntry {
    let date: Date
    let content: NextTrainsView.Content
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> NextTrainsEntry { timeline(FeedStore.widgetSchedule(), realtime: nil, for: context.family).entries[0] }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (NextTrainsEntry) -> Void) {
        let schedule = FeedStore.widgetSchedule(), wanted = liveFeeds(in: schedule)
        completion(timeline(schedule, realtime: FeedStore().saved(wanted, in: schedule).merged(wanted), for: context.family).entries[0])
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<NextTrainsEntry>) -> Void) {
        let family = context.family
        Task {
            // With no connection the last copy stands, with its age. The request gives up after 15
            // seconds, inside what iOS allows a widget.
            let store = FeedStore()
            // Read once: two at a time could pass the memory iOS allows a widget.
            let schedule = FeedStore.widgetSchedule(), wanted = liveFeeds(in: schedule)
            // You're looking at it, so show what's here now and ask the network after.
            guard AppGroup.tappedAt.timeIntervalSinceNow < -5 else {
                let saved = timeline(schedule, realtime: store.saved(wanted, in: schedule).merged(wanted), for: family)
                return completion(Timeline(entries: saved.entries, policy: .after(.now.addingTimeInterval(30))))
            }
            async let forecasts: Void = updateForecasts(in: schedule)
            var live = store.saved(wanted, in: schedule)
            try? await store.refresh(&live, wanted, in: schedule)
            _ = await forecasts
            completion(timeline(schedule, realtime: live.merged(wanted), for: family))
        }
    }

    private func expectedTrips(at now: Date) -> [ExpectedTrip] {
        let known = AppGroup.expectedTrips, expected = known.isEmpty ? ExpectedTrip.unseen(AppGroup.places ?? Places(), from: now) : known
        // The app may not have run since you picked it.
        guard let pick = AppGroup.widgetPick, now.timeIntervalSince(pick.madeAt) < Picks.lifetime,
              let destination = pick.destination, let picked = AppGroup.destinations.first(where: { $0.destination?.isSame(as: destination) == true }) else { return expected }
        return expected.picking(picked, at: pick.madeAt)
    }

    /// With the next hour's Trains, and those of the Ride.
    private func liveFeeds(in schedule: Schedule) -> Set<LiveFeed> {
        let now = Date.now, trip = expectedTrips(at: now).current(at: now)?.trip
        let next = trip.map { schedule.options(for: $0, leaving: now...now.addingTimeInterval(3_600)) } ?? []
        return LiveFeed.covering(next + [AppGroup.following?.ride.option].compactMap(\.self))
    }

    /// Asks about both ends of the Trip it shows. Up to a dozen small requests, so it gives up in time for
    /// iOS and leaves the saved ones.
    private func updateForecasts(in schedule: Schedule) async {
        guard let trip = expectedTrips(at: .now).current(at: .now)?.trip else { return }
        let stations = [trip.origin, trip.destination].compactMap(schedule.station)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = await ForecastStore.refresh(stations) }
            group.addTask { try? await Task.sleep(for: .seconds(12)) }
            await group.next()
            group.cancelAll()
        }
    }

    private func timeline(_ schedule: Schedule, realtime: Realtime?, for family: WidgetFamily) -> Timeline<NextTrainsEntry> {
        let now = Date.now, places = AppGroup.places ?? Places(), following = AppGroup.following
        let followed = following.flatMap { FollowedTimeline(from: now, following: $0, realtime: realtime, places: places) }
        let rides = followed.map { followed in
            followed.dates.map { NextTrainsEntry(date: $0, content: .ride(RideBoard(followed.ride, realtime: realtime, places: places, presence: following?.presence, hasSetOff: following?.hasSetOff ?? false, at: $0))) }
        } ?? []
        // Then the next Trains again, in case nothing runs this once you've arrived.
        let start = followed?.end ?? now, destinations = AppGroup.destinations, isOnLockScreen = family != .systemSmall && family != .systemMedium
        let expected = expectedTrips(at: now)
        let timeline = NextTrainsTimeline(from: start, schedule: schedule, realtime: realtime, places: places,
                                          expectedTrips: isOnLockScreen ? expected.filled(with: destinations.first) : expected,
                                          destinations: isOnLockScreen ? [] : destinations, choosingUntil: isOnLockScreen ? .distantPast : AppGroup.choosingUntil)
        let forecasts = ForecastStore.saved()
        let trains = timeline.moments.map { moment in
            let asked = schedule.covers(moment.date) ? DestinationBoard(moment.choices, in: schedule, places: places, at: moment.date) : nil
            return NextTrainsEntry(date: moment.date, content: asked.map { .destinations($0) } ?? .trains(Board(moment, in: schedule, forecasts: forecasts)))
        }
        // Often while you follow a Train, whose delay is all the news there is.
        return Timeline(entries: rides + trains, policy: .after(followed == nil ? timeline.refresh : now.addingTimeInterval(900)))
    }
}
