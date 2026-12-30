import CommuteCore
import SwiftUI

/// While you're on one Train, the next to catch: when, from which Track, how long you have, and the one after it.
struct ThenNote: View {
    let commute: Commute
    let ride: Ride
    @State private var after: Date?
    @Environment(\.palette) private var palette

    var body: some View {
        if let leg = next {
            let outlook = Outlook(ride.option, realtime: commute.realtime), train = ride.option.legs[leg]
            let minutes = outlook.legs[leg].departure.minutes(from: ride.expected(ride.option.legs[leg - 1].calls.last!, leg: leg - 1).arrival)
            VStack(alignment: .leading, spacing: 4) {
                Beside(alignment: .firstTextBaseline, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Then")
                        TrainTag(leg: train, font: .helvetica(14, bold: true))
                    }
                    Text(outlook.trainWords(leg: leg, namesEnd: true))
                }
                .font(.helvetica(15, bold: true))
                Text(["\(minutes) min to change.", after.map { "The next one is \($0.time)." }].compactMap(\.self).joined(separator: " ")).font(.helvetica(15))
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.chip, in: .rect(cornerRadius: 10))
            // Kept, because the panel draws again at every step of a drag.
            .task(id: train.departure) { after = commute.departure(after: train, to: ride.option.legs.last!.destination) }
        }
    }

    /// Not a subway Train: they come every few minutes. Nor one you'd miss, which the panel says already.
    private var next: Int? {
        guard case .riding(let leg, _, _) = ride.progress(at: commute.now), leg + 1 < ride.option.legs.count, !ride.mayMissChange,
              ride.option.legs[leg + 1].system != .subway else { return nil }
        return leg + 1
    }
}
