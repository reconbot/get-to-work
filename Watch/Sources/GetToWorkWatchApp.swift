import SwiftUI

@main
struct GetToWorkWatchApp: App {
    @State private var commute = Commute()

    var body: some Scene {
        WindowGroup { WatchBoardView(commute: commute).live(commute) }
    }
}
