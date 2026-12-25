import CommuteCore
import Foundation

/// How the widget and the app's list put a Countdown.
struct CountdownWords {
    /// Minutes, "Now", or a time of day when a count would be long or could go stale.
    let big: String
    let unit: String
    /// What the big number is: "Until you leave".
    let headline: String

    init(_ countdown: Countdown, isByTheMinute: Bool = true) {
        let minutes = isByTheMinute ? countdown.minutes : nil
        if case .goingNow(let left) = countdown.goal {
            (big, unit) = ("Now", "")
            headline = !isByTheMinute ? "Go now" : left == 0 ? "No time to spare" : "\(left) min to spare"
            return
        }
        (big, unit) = minutes.map { $0 > 0 ? ("\($0)", "min") : ("Now", "") } ?? (countdown.date.time, "")
        headline = if countdown.goal == .train {
            minutes.map { $0 > 0 ? "Until the train" : "Train is leaving" } ?? "Next train"
        } else {
            (minutes ?? 0) > 0 ? "Until you leave" : "Time to leave"
        }
    }
}

/// The widget's words. Every theme draws the same ones.
struct Board {
    /// Minutes until you have to leave, "Now", or a time of day when a count would be long or could go stale.
    private(set) var big = ""
    private(set) var unit = ""
    /// What the big number is, then the Train it's for: "Until you leave", "for the 5:40".
    private(set) var headline = ""
    private(set) var detail = ""
    /// "Track 16" once it's posted, and "Planned track 16" until then.
    private(set) var track: String?
    private(set) var isTrackPosted = false
    /// The Leave-by time has gone.
    private(set) var isHurry = false
    /// When the Train it's for leaves, then those after.
    private(set) var departs: String?
    private(set) var later: [String] = []
    private(set) var line = "Harlem"
    private(set) var needsUmbrella = false
    /// "from 4:00", when the rain is still to come.
    private(set) var rain: String?
    /// Nil while it's live.
    let freshness: String?
    /// What's wrong with the Train, or else where it goes.
    let title: String
    let isWarning: Bool

    init(_ moment: NextTrainsTimeline.Moment, in schedule: Schedule, forecasts: Forecasts = [:]) {
        let now = moment.date
        guard schedule.covers(now) else {
            (freshness, title, isWarning) = ("Open the app", "Timetable out of date", true)
            return
        }
        guard let trip = moment.trip else {
            (freshness, title, isWarning) = ("Open the app", "Pick a station", false)
            return
        }
        let destination = schedule.station(trip.destination)?.name ?? "Unknown station"
        let countdown = moment.trains.countdown(at: now)
        let train = countdown?.entry.outlook
        freshness = moment.freshness.notice
        if let canceled = moment.trains.canceled {
            (title, isWarning) = ("\(canceled.option.departure.time) canceled", true)
        } else if let train, train.minutesLate > 0 {
            (title, isWarning) = ("\(train.minutesLate) min late, was \(train.option.departure.time)", true)
        } else if let train, train.departure.isTomorrow(from: now) {
            (title, isWarning) = ("Tomorrow to \(destination)", false)
        } else {
            (title, isWarning) = (train == nil ? "No trains to \(destination)" : "To \(destination)", false)
        }
        if let umbrella = Umbrella(trip, forecasts: forecasts, from: now), umbrella.isNeeded {
            needsUmbrella = true
            if !umbrella.isRaining, case .rainLater(let start, _) = umbrella.answer { rain = "from \(start.time)" }
        }
        guard let countdown, let train else { return }

        let leaves = train.departure.time
        departs = leaves
        let minutes = moment.isByTheMinute ? countdown.minutes : nil
        let words = CountdownWords(countdown, isByTheMinute: moment.isByTheMinute)
        (big, unit, headline) = (words.big, words.unit, words.headline)
        switch countdown.goal {
        case .goingNow:
            isHurry = true
            detail = "for the \(leaves)"
        case .leaving: detail = "for the \(leaves)"
        case .train: detail = minutes.map { $0 > 0 ? "leaves at \(leaves)" : "at \(leaves)" } ?? "arrives \(countdown.entry.journey.arrival.time)"
        }
        shortCaption = !unit.isEmpty ? unit : isHurry ? "go" : countdown.goal == .train ? "train" : "leave"
        later = countdown.later.prefix(2).map(\.outlook.departure.time)
        line = train.option.legs[0].line
        switch train.legs[0].track {
        case _ where train.option.legs[0].isBus: track = "Bus"
        case .posted(let name): (track, isTrackPosted) = ("Track \(name)", true)
        case .planned(let name): track = "Planned track \(name)"
        case nil: break
        }
    }

    /// Both lines about the big number, where there's room for only one.
    var caption: String { "\(headline) \(detail)" }

    /// Under the number in the smallest size: "min", or what a time of day stands for.
    private(set) var shortCaption = ""

    var spoken: String {
        var lines = [title]
        if !big.isEmpty { lines.append("\(big)\(unit.isEmpty ? "" : big == "1" ? " minute" : " minutes"), \(caption)") }
        if let track { lines.append(track) }
        if !later.isEmpty { lines.append("Then " + later.joined(separator: ", ")) }
        if needsUmbrella { lines.append(rain.map { "Take an umbrella, rain likely \($0)" } ?? "Take an umbrella") }
        return (lines + [freshness].compactMap(\.self)).joined(separator: ". ")
    }
}

extension Date {
    /// "5:48", in the railroad's time zone. AM and PM would crowd a widget, and FormatStyle without
    /// them writes "05:48", which reads as morning.
    var time: String {
        let is24Hour = [.zeroToTwentyThree, .oneToTwentyFour].contains(Locale.current.hourCycle)
        let calendar = Calendar(identifier: .gregorian)
        return formatted(is24Hour
            ? Date.VerbatimFormatStyle(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                       timeZone: Schedule.timeZone, calendar: calendar)
            : Date.VerbatimFormatStyle(format: "\(hour: .defaultDigits(clock: .twelveHour, hourCycle: .oneBased)):\(minute: .twoDigits)",
                                       timeZone: Schedule.timeZone, calendar: calendar))
    }

    /// Not for the last Trains of the evening, which are tonight's to anyone catching one.
    fileprivate func isTomorrow(from now: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Schedule.timeZone
        return !calendar.isDate(self, inSameDayAs: now) && timeIntervalSince(now) > 10_800
    }
}
