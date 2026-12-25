import CommuteCore
import SwiftUI
import WidgetKit

@main
struct GetToWorkWidgets: WidgetBundle {
    var body: some Widget { NextTrainsWidget() }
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
    func placeholder(in context: Context) -> NextTrainsEntry { timeline(FeedStore.savedSchedule(), realtime: nil).entries[0] }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (NextTrainsEntry) -> Void) {
        completion(timeline(FeedStore.savedSchedule(), realtime: FeedStore().savedRealtime()).entries[0])
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<NextTrainsEntry>) -> Void) {
        Task {
            // With no connection the last copy stands, with its age. The request gives up after 15
            // seconds, inside what iOS allows a widget.
            let store = FeedStore()
            // Read once: two at a time could pass the memory iOS allows a widget.
            let schedule = FeedStore.savedSchedule()
            async let sighting: Void = updateSighting(in: schedule)
            async let forecasts: Void = updateForecasts(in: schedule)
            let realtime: Realtime? = if let latest = try? await store.realtime() { latest } else { store.savedRealtime() }
            _ = await (sighting, forecasts)
            completion(timeline(schedule, realtime: realtime))
        }
    }

    /// Without a position, the app's last Sighting stands.
    private func updateSighting(in schedule: Schedule) async {
        guard let places = AppGroup.places, let location = await WidgetLocation().current() else { return }
        let coordinate = Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        if let sighting = places.sighting(near: coordinate, at: location.timestamp, in: schedule) { AppGroup.sighting = sighting }
    }

    /// Asks about both ends of the Usual Trip. Up to a dozen small requests, so it gives up in time for
    /// iOS and leaves the saved ones.
    private func updateForecasts(in schedule: Schedule) async {
        guard let trip = (AppGroup.places ?? Places()).usualTrip else { return }
        let stations = [trip.origin, trip.destination].compactMap(schedule.station)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = await ForecastStore.refresh(stations) }
            group.addTask { try? await Task.sleep(for: .seconds(12)) }
            await group.next()
            group.cancelAll()
        }
    }

    private func timeline(_ schedule: Schedule, realtime: Realtime?) -> Timeline<NextTrainsEntry> {
        let now = Date.now, places = AppGroup.places ?? Places(), following = AppGroup.following
        let followed = following.flatMap { FollowedTimeline(from: now, following: $0, realtime: realtime, places: places) }
        let rides = followed.map { followed in
            followed.dates.map { NextTrainsEntry(date: $0, content: .ride(RideBoard(followed.ride, realtime: realtime, places: places, presence: following?.presence, at: $0))) }
        } ?? []
        // Then the next Trains again, in case nothing runs this once you've arrived.
        let timeline = NextTrainsTimeline(from: followed?.end ?? now, schedule: schedule, realtime: realtime, places: places, sighting: AppGroup.sighting)
        let forecasts = ForecastStore.saved()
        let trains = timeline.moments.map { NextTrainsEntry(date: $0.date, content: .trains(Board($0, in: schedule, forecasts: forecasts))) }
        // Often while you follow a Train, whose delay is all the news there is.
        return Timeline(entries: rides + trains, policy: .after(followed == nil ? timeline.refresh : now.addingTimeInterval(900)))
    }
}
