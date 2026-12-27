import SwiftUI

@main
struct GetToWorkWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
    @State private var commute = Commute()

    var body: some Scene {
        WindowGroup { WatchBoardView(commute: commute).live(commute) }
    }
}
