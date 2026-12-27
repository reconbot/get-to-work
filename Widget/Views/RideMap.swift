import CommuteCore
import SwiftUI

/// The widget's words while you follow a Train.
struct RideBoard {
    let words: NextStepWords
    /// What's wrong with the Train, or else which one it is.
    let title: String
    let isWarning: Bool
    /// Nil while it's live.
    let freshness: String?
    let line: String
    /// Along the line, from 0 to 1. Nil before it leaves.
    let fraction: Double?
    let stationCount: Int
    /// When the last Train gets in.
    let arrival: String

    init(_ ride: Ride, realtime: Realtime?, places: Places, presence: Boarding.Presence?, hasSetOff: Bool = false, at now: Date) {
        let plan = Plan(ride, realtime: realtime, places: places), delay = ride.delay(at: now)
        words = NextStepWords(ride, realtime: realtime, places: places, presence: presence, hasSetOff: hasSetOff, at: now)
        let minutes = Int(bounded: ((delay?.seconds ?? 0) / 60).rounded()), leg = ride.option.legs[0]
        title = words.warning ?? (minutes > 1 ? "\(minutes) min late" : "\(leg.name(at: leg.departure.time))")
        isWarning = words.warning != nil || minutes > 1
        freshness = Freshness(asOf: delay?.measuredAt, now: now).notice
        line = leg.line
        fraction = ride.fraction(at: now)
        stationCount = ride.stops(at: now).count
        arrival = words.needsAnotherTrain ? "" : plan.trainArrival.time
    }

    var spoken: String {
        if words.needsAnotherTrain { return [title, words.title, words.detail].joined(separator: ". ") }
        return [title, "\(words.title) \(words.big)\(words.unit.isEmpty ? "" : words.big == "1" ? " minute" : " minutes")", words.detail, freshness].compactMap(\.self).joined(separator: ". ")
    }
}

/// The next step over the whole line, with the Train on it. The same grid as `MediumLineMap`.
struct MediumRideMap: View {
    let board: RideBoard
    let palette: Palette

    private static let track: CGFloat = 113, start: CGFloat = 26, end: CGFloat = 312

    private func x(_ fraction: Double) -> CGFloat { Self.start + CGFloat(fraction) * (Self.end - Self.start) }

    var body: some View {
        Scaled(size: CGSize(width: 338, height: 158)) {
            let train = board.fraction.map(x)
            stretch(from: train ?? -10, to: 348).stroke(palette.line(board.line), lineWidth: 12)
            if let train { stretch(from: -10, to: train).stroke(palette.past, lineWidth: 12) }
            Text(board.title).font(.sign(13)).foregroundStyle(board.isWarning ? palette.warning : palette.text)
                .minimumScaleFactor(0.7)
                .frame(width: 306, alignment: .leading)
                .position(x: 169, y: 20)
            HStack(spacing: 14) {
                BigNumber(big: board.words.big, unit: board.words.unit, size: 68).layoutPriority(1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(board.words.title).font(.sign(17))
                    Text(board.words.detail).font(.sign(14, bold: false)).lineLimit(2)
                }
                .minimumScaleFactor(0.7)
            }
            .frame(width: 306, height: 70, alignment: .leading)
            .position(x: 169, y: 67)
            ForEach(0..<board.stationCount, id: \.self) { index in
                let isEnd = index == 0 || index == board.stationCount - 1
                let place = x(Double(index) / Double(max(1, board.stationCount - 1)))
                // Clear of the Train, and only as many as there's room to tell apart.
                if train.map({ abs($0 - place) > 17 }) ?? true, isEnd || board.stationCount <= 20 {
                    Dot(isNext: isEnd, isPast: train.map { place < $0 } ?? false, palette: palette).position(x: place, y: Self.track)
                }
            }
            if let train { TrainDot(line: board.line, palette: palette).position(x: train, y: Self.track) }
            HStack {
                if let freshness = board.freshness { Text(freshness).font(.sign(11, bold: false)).minimumScaleFactor(0.8) }
                Spacer(minLength: 8)
                Text(board.arrival).font(.sign(14))
            }
            .frame(width: 306)
            .position(x: 169, y: 138)
        }
        .foregroundStyle(palette.text)
    }

    private func stretch(from start: CGFloat, to end: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: start, y: Self.track))
            path.addLine(to: CGPoint(x: end, y: Self.track))
        }
    }
}

/// The same, running down, with no room for every Station.
struct SmallRideMap: View {
    let board: RideBoard
    let palette: Palette

    var body: some View {
        Scaled(size: CGSize(width: 158, height: 158)) {
            stretch(from: 38, to: 168).stroke(palette.line(board.line), lineWidth: 12)
            stretch(from: -10, to: 38).stroke(board.fraction == nil ? palette.line(board.line) : palette.past, lineWidth: 12)
            if board.fraction == nil {
                Dot(isNext: true, palette: palette).position(x: 22, y: 38)
            } else {
                TrainDot(line: board.line, palette: palette).position(x: 22, y: 38)
            }
            Dot(isNext: false, palette: palette).position(x: 22, y: 121)
            row(y: 38) { BigNumber(big: board.words.big, unit: board.words.unit, size: board.words.unit.isEmpty ? 42 : 60) }
            row(y: 73) { Text(board.words.title).font(.sign(14)) }
            row(y: 95) { Text(board.words.detail).font(.sign(12, bold: false)).lineLimit(2) }
            row(y: 121) { Text(board.title).font(.sign(12)).foregroundStyle(board.isWarning ? palette.warning : palette.text) }
            if let freshness = board.freshness { row(y: 139) { Text(freshness).font(.sign(11, bold: false)) } }
        }
        .foregroundStyle(palette.text)
    }

    private func row(y: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        content().minimumScaleFactor(0.6).frame(width: 112, alignment: .leading).position(x: 97, y: y)
    }

    private func stretch(from start: CGFloat, to end: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 22, y: start))
            path.addLine(to: CGPoint(x: 22, y: end))
        }
    }
}

/// Below the Lock Screen's clock.
struct LockScreenRide: View {
    let board: RideBoard

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                BigNumber(big: board.words.big, unit: board.words.unit, size: 32).layoutPriority(1)
                Spacer(minLength: 0)
                if let freshness = board.freshness { Text(freshness).font(.sign(11, bold: false)) }
            }
            Text(board.words.title).font(.sign(13))
            Text(board.words.warning ?? board.words.detail).font(.sign(12, bold: false))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct TrainDot: View {
    let line: String
    let palette: Palette

    var body: some View {
        Image(systemName: "tram.fill")
            .font(.system(size: 11))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background { Circle().fill(palette.line(line)).stroke(palette.ring, lineWidth: 3) }
    }
}
