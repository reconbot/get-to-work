import CommuteCore
import SwiftUI

/// The app's first screen: the Journey you're on, with the other Trains one tap away, or else the list of Trains.
struct HomeView: View {
    let commute: Commute
    @State private var showsOthers = UserDefaults.standard.bool(forKey: "others")

    var body: some View {
        Group {
            if let ride = commute.ride {
                NavigationStack { JourneyView(commute: commute, ride: ride, isCovered: showsOthers) { showsOthers = true } }
                    .sheet(isPresented: $showsOthers) { BoardView(commute: commute) { showsOthers = false } }
            } else {
                BoardView(commute: commute)
            }
        }
        // You followed another, or this one ended. One the app took for you leaves the sheet alone.
        .onChange(of: commute.ride?.option) { if commute.ride == nil || commute.recentSwitch == nil { showsOthers = false } }
        #if DEBUG
        .task { await photograph() }
        #endif
    }

    #if DEBUG
    /// `-follow` sets out on the first Train of a demo's list, `-skip` minutes after it leaves, or with `-arrived` at the end.
    private func photograph() async {
        guard commute.isDemo, UserDefaults.standard.bool(forKey: "follow") else { return }
        while commute.isSearching { try? await Task.sleep(for: .milliseconds(100)) }
        guard let first = commute.upcoming.first else { return }
        commute.follow(first.option)
        let skip = UserDefaults.standard.double(forKey: "skip")
        if skip > 0 { commute.skip(to: first.departure.addingTimeInterval(skip * 60)) }
        if UserDefaults.standard.bool(forKey: "arrived"), let ride = commute.ride { commute.skip(to: ride.arrival.addingTimeInterval(30)) }
    }
    #endif
}
