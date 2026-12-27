import CommuteCore
import Foundation

/// Fetches the forecast at each end of a Trip and keeps the last good one, which covers about six
/// more days with no connection.
struct ForecastStore: Sendable {
    private struct Saved: Codable {
        var forecast: Forecast
        /// Where to ask for the next one.
        var sources: NationalWeather.Sources
        var reporters: [String]
    }

    private static let file = AppGroup.caches.appending(path: "forecasts.json")
    /// The hourly forecast is reissued about once an hour.
    private static let refreshAfter: TimeInterval = 1_800

    private static func load() -> [Station.ID: Saved] {
        (try? Data(contentsOf: file)).flatMap { try? SavedJSON.read([Station.ID: Saved].self, from: $0) } ?? [:]
    }

    static func saved() -> Forecasts { load().mapValues(\.forecast) }

    /// Fetches what's missing or old, and returns everything held. A Station that fails doesn't stop
    /// the others: `problem` is the last one's.
    static func refresh(_ stations: [Station]) async -> (forecasts: Forecasts, problem: (any Error)?) {
        var problem: (any Error)?
        for station in stations {
            let old = load()[station.id]
            do {
                var new = if let old, abs(old.forecast.asOf.timeIntervalSinceNow) < refreshAfter { old } else {
                    try await fetch(station, replacing: old)
                }
                new.forecast.report = await report(by: new.reporters) ?? old?.forecast.report
                // Read again: the app or the widget may have saved another Station's meanwhile.
                var all = load()
                all[station.id] = new
                try JSONEncoder().encode(all).write(to: file, options: .atomic)
            } catch {
                problem = error
            }
        }
        return (saved(), problem)
    }

    private static func fetch(_ station: Station, replacing old: Saved?) async throws -> Saved {
        // The weather service redraws its grid now and then, so a source that fails is looked up again.
        if var saved = old, let forecast = try? await forecast(from: saved.sources) {
            saved.forecast = forecast
            return saved
        }
        let sources = try NationalWeather.sources(from: await data(for: NationalWeather.grid(at: station.coordinate)))
        let reporters = try NationalWeather.reporters(from: await data(for: NationalWeather.request(sources.observationStations)))
        return Saved(forecast: try await forecast(from: sources), sources: sources, reporters: reporters)
    }

    private static func forecast(from sources: NationalWeather.Sources) async throws -> Forecast {
        try NationalWeather.forecast(from: await data(for: NationalWeather.request(sources.forecastHourly)))
    }

    /// From the nearest weather station with a current one. The forecast does without it.
    private static func report(by reporters: [String]) async -> Report? {
        for reporter in reporters {
            guard let observations = try? await data(for: NationalWeather.reports(by: reporter)),
                  let report = try? NationalWeather.report(from: observations), report.isCurrent(at: .now) else { continue }
            return report
        }
        return nil
    }

    private static func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request, atMost: 8_000_000)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
