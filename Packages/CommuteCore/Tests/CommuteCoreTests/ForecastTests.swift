@testable import CommuteCore
import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Hourly from midnight on Dec 23 for two days, raining in `wet` hours counted from then.
private func forecast(wet: Range<Int> = 0..<0, asOf: String = "2026-12-23 05:00", report: Report? = nil) -> Forecast {
    let midnight = at("2026-12-23 00:00")
    return Forecast(asOf: at(asOf), hours: (0..<48).map { hour in
        let start = midnight.addingTimeInterval(Double(hour) * 3_600)
        return .init(start: start, end: start.addingTimeInterval(3_600), rainChance: wet.contains(hour) ? 0.4 : 0.39, temperature: 40 + hour)
    }, report: report)
}

@Suite struct UmbrellaTests {
    private func umbrella(_ home: Forecast?, _ work: Forecast?, at time: String) -> Umbrella? {
        var forecasts: Forecasts = [:]
        (forecasts["74"], forecasts["1"]) = (home, work)
        return Umbrella(usualTrip, forecasts: forecasts, from: at(time))
    }

    @Test func saysHowLongItRains() {
        let now = umbrella(forecast(wet: 6..<9), forecast(), at: "2026-12-23 07:20")
        #expect(now?.answer == .rainNow(until: at("2026-12-23 09:00")) && now?.temperature == 47)
        #expect(now?.isNeeded == true)
    }

    @Test func rainLaterInTheDayCounts() {
        let later = umbrella(forecast(), forecast(wet: 16..<19), at: "2026-12-23 07:20")
        #expect(later?.answer == .rainLater(from: at("2026-12-23 16:00"), until: at("2026-12-23 19:00")) && later?.temperature == 56)
        #expect(later?.isNeeded == true)
    }

    @Test func rainAlreadyOverOrTomorrowDoesNot() {
        #expect(umbrella(forecast(wet: 6..<9), forecast(wet: 24..<30), at: "2026-12-23 09:00")?.answer == .dry)
    }

    @Test func rainPastMidnightLastsTheDay() {
        #expect(umbrella(forecast(wet: 20..<30), forecast(), at: "2026-12-23 21:00")?.answer == .rainNow(until: nil))
        #expect(umbrella(forecast(wet: 20..<24), forecast(), at: "2026-12-23 18:00")?.answer
            == .rainLater(from: at("2026-12-23 20:00"), until: nil))
    }

    @Test func rainThatMovesFromOneEndToTheOtherIsOneSpell() {
        #expect(umbrella(forecast(wet: 6..<9), forecast(wet: 8..<11), at: "2026-12-23 07:00")?.answer == .rainNow(until: at("2026-12-23 11:00")))
        // A dry hour between ends it.
        #expect(umbrella(forecast(wet: 6..<9), forecast(wet: 10..<11), at: "2026-12-23 07:00")?.answer == .rainNow(until: at("2026-12-23 09:00")))
    }

    @Test func planningAheadGoesByThatDay() {
        #expect(umbrella(forecast(wet: 30..<32), forecast(), at: "2026-12-24 07:00")?.answer == .rainNow(until: at("2026-12-24 08:00")))
    }

    @Test func aMissingForecastIsNeverTakenForDry() {
        #expect(umbrella(nil, nil, at: "2026-12-23 07:00") == nil)
        #expect(umbrella(forecast(), nil, at: "2026-12-23 07:00") == nil)
        #expect(umbrella(forecast(wet: 6..<9), nil, at: "2026-12-23 07:00")?.isNeeded == true)
    }

    @Test func measuredRainCountsWhateverWasForecast() {
        let raining = forecast(report: Report(time: at("2026-12-23 06:51"), isRaining: true))
        let now = umbrella(raining, forecast(), at: "2026-12-23 07:20")
        #expect(now?.isRaining == true && now?.isNeeded == true && now?.answer == .dry)
        // Even with nothing known about the other end.
        #expect(umbrella(raining, nil, at: "2026-12-23 07:20")?.isNeeded == true)
        // Too old to be now, or for another day.
        #expect(umbrella(raining, forecast(), at: "2026-12-23 08:15")?.isNeeded == false)
        #expect(umbrella(raining, forecast(), at: "2026-12-24 07:00")?.isNeeded == false)
    }

    @Test func measuredDryLeavesTheForecastStanding() {
        let dry = forecast(wet: 7..<9, report: Report(time: at("2026-12-23 06:51"), isRaining: false))
        let now = umbrella(dry, forecast(), at: "2026-12-23 07:20")
        #expect(now?.isRaining == false && now?.answer == .rainNow(until: at("2026-12-23 09:00")))
    }

    @Test func aSavedForecastWorksUntilItRunsOut() {
        let old = forecast(asOf: "2026-12-22 18:30")
        #expect(umbrella(old, forecast(), at: "2026-12-24 23:59")?.asOf == at("2026-12-22 18:30"))
        #expect(umbrella(old, forecast(), at: "2026-12-25 00:00") == nil)
    }
}

@Suite struct NationalWeatherTests {
    @Test func asksForFourDecimalsAndNamesItself() {
        let request = NationalWeather.grid(at: Coordinate(latitude: 40.752998, longitude: -73.97700))
        #expect(request.url?.absoluteString == "https://api.weather.gov/points/40.753,-73.977")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "GetToWork")
    }

    @Test func followsTheGridOnlyToItsOwnServer() throws {
        func grid(_ url: String) -> Data {
            Data(#"{"properties": {"forecastHourly": "\#(url)", "observationStations": "https://api.weather.gov/gridpoints/OKX/34,44/stations"}}"#.utf8)
        }
        let url = "https://api.weather.gov/gridpoints/OKX/34,44/forecast/hourly"
        #expect(try NationalWeather.sources(from: grid(url)).forecastHourly.absoluteString == url)
        #expect(throws: URLError.self) { try NationalWeather.sources(from: grid("https://example.com/forecast")) }
    }

    @Test func asksTheNearestWeatherStations() throws {
        let stations = [("KNYC", 3_292), ("KLGA", 8_496), ("KTEB", 13_471), ("KEWR", 18_201), ("KJFK", 21_000)].map {
            #"{"properties": {"stationIdentifier": "\#($0.0)", "distance": {"unitCode": "wmoUnit:m", "value": \#($0.1)}}}"#
        }
        func list(_ features: some Sequence<String>) -> Data { Data(#"{"features": [\#(features.joined(separator: ","))]}"#.utf8) }
        #expect(try NationalWeather.reporters(from: list(stations)) == ["KNYC", "KLGA", "KTEB"])
        #expect(try NationalWeather.reporters(from: list(stations.suffix(1))).isEmpty)
        #expect(NationalWeather.reports(by: "KNYC").url?.absoluteString == "https://api.weather.gov/stations/KNYC/observations?limit=3")
    }

    @Test func readsTheLatestCompleteReport() throws {
        func observation(_ time: String, _ words: String, _ weather: String) -> String {
            #"{"properties": {"timestamp": "2026-12-24T\#(time):00+00:00", "textDescription": "\#(words)", "presentWeather": [\#(weather)]}}"#
        }
        func report(_ observations: String...) throws -> Report? {
            try NationalWeather.report(from: Data(#"{"features": [\#(observations.joined(separator: ","))]}"#.utf8))
        }
        let rain = #"{"intensity": "light", "modifier": null, "weather": "rain", "rawString": "-RA"}"#
        let near = #"{"intensity": null, "modifier": "showers", "weather": "rain", "rawString": "VCSH", "inVicinity": true}"#
        let halfPast = at("2026-12-24 00:55")
        #expect(try report(observation("05:55", "Light Rain", rain), observation("04:51", "Cloudy", "")) == Report(time: halfPast, isRaining: true))
        #expect(try report(observation("05:59", "", ""), observation("05:55", "Light Rain", rain)) == Report(time: halfPast, isRaining: true))
        #expect(try report(observation("05:55", "Cloudy", near)) == Report(time: halfPast, isRaining: false))
        #expect(try report(observation("05:59", "", "")) == nil)
    }

    @Test func readsAnHourlyForecast() throws {
        func period(_ hour: String, _ end: String, _ chance: String, _ words: String) -> String {
            """
            {"startTime": "2026-12-24T\(hour):00:00-05:00", "endTime": "2026-12-24T\(end):00:00-05:00", "temperature": 59,
             "probabilityOfPrecipitation": {"unitCode": "wmoUnit:percent", "value": \(chance)}, "shortForecast": "\(words)"}
            """
        }
        let periods = [period("00", "01", "68", "Light Rain Likely"), period("01", "02", "null", "Cloudy"),
                       period("02", "03", "80", "Light Snow Likely"), period("03", "04", "80", "Rain And Snow Likely")]
        let json = #"{"properties": {"generatedAt": "2026-12-24T05:57:38+00:00", "periods": [\#(periods.joined(separator: ","))]}}"#
        let forecast = try NationalWeather.forecast(from: Data(json.utf8))
        #expect(forecast.hours.map(\.rainChance) == [0.68, 0, 0, 0.8])
        #expect(forecast.hours[0].start == at("2026-12-24 00:00") && forecast.hours[0].end == at("2026-12-24 01:00"))
        #expect(forecast.hours[0].temperature == 59)
        #expect(forecast.asOf == at("2026-12-24 00:57").addingTimeInterval(38))
    }
}
