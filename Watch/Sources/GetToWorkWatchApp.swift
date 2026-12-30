import SwiftUI

@main
struct GetToWorkWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
    @State private var commute = Commute()

    var body: some Scene {
        WindowGroup { WatchBoardView(commute: commute).live(commute).demoTextSize() }
    }
}

private extension View {
    /// `-largest-text YES`, for CI's screenshots: the Watch simulator can't change its own text size.
    @ViewBuilder func demoTextSize() -> some View {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "largest-text") { dynamicTypeSize(.accessibility3) } else { self }
        #else
        self
        #endif
    }
}
