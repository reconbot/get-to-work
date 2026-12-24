import SwiftUI

/// How long until you leave, over the line with the Trains after. Drawn on a 338 by 158 grid, an
/// iPhone 16's medium widget, and scaled to the phone's.
struct MediumLineMap: View {
    let board: Board
    let palette: Palette

    private static let track: CGFloat = 113

    var body: some View {
        Scaled(size: CGSize(width: 338, height: 158)) {
            water
            line.stroke(palette.line(board.line), style: StrokeStyle(lineWidth: 12, lineJoin: .round))
            HStack(spacing: 5) {
                Text(board.title).font(.sign(13)).foregroundStyle(board.isWarning ? palette.warning : palette.text)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                if board.needsUmbrella {
                    Image(systemName: "umbrella.fill").font(.system(size: 16))
                    if let rain = board.rain { Text(rain).font(.sign(13)) }
                }
            }
            .frame(width: 306)
            .position(x: 169, y: 20)

            if !board.big.isEmpty {
                HStack(spacing: 14) {
                    BigNumber(board: board, size: 68).layoutPriority(1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(board.headline).font(.sign(17)).foregroundStyle(board.isHurry ? palette.hurry : palette.text)
                        Text(board.detail).font(.sign(14, bold: false))
                        if let track = board.track { Text(track).font(.sign(14, bold: board.isTrackPosted)) }
                    }
                    .minimumScaleFactor(0.7)
                }
                .frame(width: 306, height: 70, alignment: .leading)
                .position(x: 169, y: 67)
                Dot(isNext: true, palette: palette).position(x: 34, y: Self.track)
            }
            ForEach(Array(zip(board.later, [CGFloat(180), 246])), id: \.1) { time, x in
                Dot(isNext: false, palette: palette).position(x: x, y: Self.track)
                Text(time).font(.sign(14)).position(x: x, y: 137)
            }
            Text(board.freshness).font(.sign(11, bold: false)).minimumScaleFactor(0.8)
                .frame(width: 130, alignment: .leading)
                .position(x: 81, y: 137)
        }
        .foregroundStyle(palette.text)
    }

    private var line: Path {
        Path { path in
            path.move(to: CGPoint(x: -10, y: Self.track))
            path.addLine(to: CGPoint(x: 300, y: Self.track))
            path.addLine(to: CGPoint(x: 350, y: 63))
        }
    }

    private var water: some View {
        Path { path in
            path.move(to: CGPoint(x: 250, y: 158))
            path.addLine(to: CGPoint(x: 338, y: 70))
            path.addLine(to: CGPoint(x: 338, y: 158))
        }
        .fill(palette.water)
    }
}

/// The same line, running down.
struct SmallLineMap: View {
    let board: Board
    let palette: Palette

    var body: some View {
        Scaled(size: CGSize(width: 158, height: 158)) {
            line.stroke(palette.line(board.line), style: StrokeStyle(lineWidth: 12, lineJoin: .round))
            if !board.big.isEmpty {
                Dot(isNext: true, palette: palette).position(x: 22, y: 38)
                row(y: 38) { BigNumber(board: board, size: board.unit.isEmpty ? 42 : 60) }
                row(y: 73) { Text(board.headline).font(.sign(14)).foregroundStyle(board.isHurry ? palette.hurry : palette.text) }
                row(y: 88) { Text(board.detail).font(.sign(12, bold: false)) }
                row(y: 102) { Text(board.track ?? "").font(.sign(12, bold: board.isTrackPosted)) }
            }
            if board.needsUmbrella { Image(systemName: "umbrella.fill").font(.system(size: 16)).position(x: 138, y: 19) }
            if !board.later.isEmpty { Dot(isNext: false, palette: palette).position(x: 22, y: 121) }
            row(y: 121) {
                // There's no room to say where the Trains go unless there are none.
                if board.isWarning || board.big.isEmpty {
                    Text(board.title).font(.sign(13)).foregroundStyle(board.isWarning ? palette.warning : palette.text)
                } else {
                    Text(board.later.first ?? "").font(.sign(13))
                }
            }
            row(y: 139) { Text(board.freshness).font(.sign(11, bold: false)) }
        }
        .foregroundStyle(palette.text)
    }

    private func row(y: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        content().minimumScaleFactor(0.7).frame(width: 108, alignment: .leading).position(x: 95, y: y)
    }

    private var line: Path {
        Path { path in
            path.move(to: CGPoint(x: 22, y: -10))
            path.addLine(to: CGPoint(x: 22, y: 124))
            path.addLine(to: CGPoint(x: -20, y: 166))
        }
    }
}

/// Below the Lock Screen's clock, in the one color iOS allows there.
struct LockScreenLine: View {
    let board: Board

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if !board.big.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    BigNumber(board: board, size: 32).layoutPriority(1)
                    Spacer(minLength: 0)
                    if board.needsUmbrella { Image(systemName: "umbrella.fill").font(.system(size: 14)) }
                    if let track = board.track { Text(track).font(.sign(12, bold: board.isTrackPosted)) }
                }
                Text(board.caption).font(.sign(13))
            }
            HStack(spacing: 6) {
                Text(board.isWarning || board.later.isEmpty ? board.title : "then \(board.later[0])").font(.sign(12))
                Spacer(minLength: 0)
                Text(board.freshness).font(.sign(11, bold: false))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// The number and little else, in the Lock Screen's round spot.
struct LockScreenCount: View {
    let board: Board

    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.15))
            VStack(spacing: -2) {
                Text(board.big.isEmpty ? "–" : board.big, tightenedBy: 1).font(.sign(30))
                Text(board.shortCaption).font(.sign(11))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(6)
        }
    }
}

private struct BigNumber: View {
    let board: Board
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(board.big, tightenedBy: size / 24).font(.sign(size))
            if !board.unit.isEmpty { Text(board.unit).font(.sign(max(14, size / 3))) }
        }
    }
}

private struct Dot: View {
    let isNext: Bool
    let palette: Palette

    var body: some View {
        if isNext {
            Circle().fill(palette.next).stroke(palette.ring, lineWidth: 3).frame(width: 19, height: 19)
        } else {
            Circle().fill(palette.next).frame(width: 8, height: 8)
        }
    }
}

/// Lays its content out at `size` and scales it to fill the space: widgets differ by phone.
private struct Scaled<Content: View>: View {
    let size: CGSize
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { space in
            ZStack { content }
                .lineLimit(1)
                .frame(width: size.width, height: size.height)
                .scaleEffect(x: space.size.width / size.width, y: space.size.height / size.height, anchor: .topLeading)
        }
    }
}
