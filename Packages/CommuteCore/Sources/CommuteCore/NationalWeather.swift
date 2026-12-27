import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The National Weather Service's API: https://www.weather.gov/documentation/services-web-api
/// The only code that knows whose forecast it is (docs/adr/0008-forecasts-from-the-national-weather-service.md).
public enum NationalWeather {
    private static let host = "api.weather.gov"

    /// Asks which grid square covers a coordinate. The answer seldom changes, so it's worth keeping.
    public static func grid(at coordinate: Coordinate) -> URLRequest {
        // It redirects anything with more than four decimals, or with a trailing zero.
        func short(_ degrees: Double) -> String { "\((degrees * 10_000).rounded() / 10_000)" }
        return request(URL(string: "https://\(host)/points/\(short(coordinate.latitude)),\(short(coordinate.longitude))")!)
    }

    /// Any answer proves there's a connection: over HTTPS, a Wi-Fi sign-in page can't fake one.
    public static var ping: URLRequest {
        var ping = request(URL(string: "https://\(host)/")!)
        ping.httpMethod = "HEAD"
        return ping
    }

    /// Where a grid square's hourly forecast is, and the list of weather stations near it.
    public struct Sources: Sendable, Hashable, Codable {
        public let forecastHourly: URL
        public let observationStations: URL
    }

    public static func sources(from grid: Data) throws -> Sources {
        let sources = try JSONDecoder().decode(Properties<Sources>.self, from: grid).properties
        for url in [sources.forecastHourly, sources.observationStations] {
            guard url.host == host, url.scheme == "https" else { throw URLError(.badURL) }
        }
        return sources
    }

    /// The nearest few, from `Sources.observationStations`. Rain further off says little about here.
    public static func reporters(from stations: Data) throws -> [String] {
        try JSONDecoder().decode(List<Reporter>.self, from: stations).features.map(\.properties)
            .filter { ($0.distance.value ?? .infinity) < 20_000 }.prefix(3).map(\.stationIdentifier)
    }

    public static func reports(by reporter: String) -> URLRequest {
        request(URL(string: "https://\(host)/stations/")!.appendingPathComponent(reporter).appendingPathComponent("observations")
            .appending(queryItems: [URLQueryItem(name: "limit", value: "3")]))
    }

    /// The latest that says anything about the sky, or nil.
    public static func report(from observations: Data) throws -> Report? {
        try decoder.decode(List<Observation>.self, from: observations).features.map(\.properties)
            // A report that came through incomplete has no words, and its empty list doesn't mean dry.
            .filter { !($0.textDescription ?? "").isEmpty }
            .max { $0.timestamp < $1.timestamp }
            .map { observation in
                Report(time: observation.timestamp, isRaining: (observation.presentWeather ?? []).contains {
                    ["rain", "drizzle"].contains($0.weather) && $0.inVicinity != true
                })
            }
    }

    public static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        // It refuses a request that doesn't name its application.
        request.setValue("GetToWork", forHTTPHeaderField: "User-Agent")
        request.setValue("application/geo+json", forHTTPHeaderField: "Accept")
        return request
    }

    public static func forecast(from hourly: Data) throws -> Forecast {
        let properties = try decoder.decode(Properties<Hourly>.self, from: hourly).properties
        return Forecast(asOf: properties.generatedAt, hours: properties.periods.map { period in
            Forecast.Hour(start: period.startTime, end: period.endTime,
                          rainChance: isSnowOnly(period.shortForecast) ? 0 : (period.probabilityOfPrecipitation.value ?? 0) / 100,
                          temperature: period.temperature.map { Int(bounded: $0.rounded()) })
        })
    }

    /// The chance covers anything that falls, and only the words say what: "Chance Light Snow", "Rain And Snow Likely".
    private static func isSnowOnly(_ words: String) -> Bool {
        let words = words.lowercased()
        return ["snow", "flurries", "blizzard"].contains { words.contains($0) }
            && !["rain", "drizzle", "sleet", "freezing", "ice", "thunder", "wintry"].contains { words.contains($0) }
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private struct Properties<Content: Decodable>: Decodable { let properties: Content }
    private struct List<Content: Decodable>: Decodable { let features: [Properties<Content>] }
    /// A quantity, null when it's unknown.
    private struct Amount: Decodable { let value: Double? }

    private struct Reporter: Decodable {
        let stationIdentifier: String
        let distance: Amount
    }

    private struct Observation: Decodable {
        struct Phenomenon: Decodable {
            let weather: String
            let inVicinity: Bool?
        }
        let timestamp: Date
        let textDescription: String?
        let presentWeather: [Phenomenon]?
    }

    private struct Hourly: Decodable {
        let generatedAt: Date
        let periods: [Period]
        struct Period: Decodable {
            let startTime, endTime: Date
            let temperature: Double?
            let probabilityOfPrecipitation: Amount
            let shortForecast: String
        }
    }
}
