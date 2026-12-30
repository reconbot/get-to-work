#if DEBUG
import SwiftUI

/// Shows one `-demo` after another without the app opening again, for CI's screenshots (`-stage YES`):
/// opening it costs more than the picture. `scripts/screenshots.sh` writes a number and the launch arguments
/// to `tmp/stage`, a line each, and the number comes back in `tmp/stage-shown` once nothing is being searched for.
struct DemoStage: View {
    private struct Shot { let number: String, commute: Commute }
    @State private var shot: Shot?

    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "stage") }

    var body: some View {
        ZStack {
            // Between two, so that everything the last one opened is gone.
            Color(.systemBackground).ignoresSafeArea()
            if let shot { DemoScreen(commute: shot.commute).id(shot.number) }
        }
        .task {
            var last = ""
            while !Task.isCancelled {
                if let request = try? String(contentsOf: .temporaryDirectory.appending(path: "stage"), encoding: .utf8), request != last {
                    last = request
                    await show(request.split(separator: "\n").map(String.init))
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func show(_ request: [String]) async {
        guard let number = request.first else { return }
        shot = nil
        await closeSheets()
        // What launch arguments become: https://developer.apple.com/documentation/foundation/userdefaults/argumentdomain
        var arguments = ["stage": "YES"]
        for index in stride(from: 1, to: request.count - 1, by: 2) { arguments[String(request[index].dropFirst())] = request[index + 1] }
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        let commute = Commute()
        shot = Shot(number: number, commute: commute)
        // Long enough for the screen to appear and ask for what it needs.
        try? await Task.sleep(for: .milliseconds(500))
        await commute.finishSearching()
        // HomeView follows a Train only after that, and a slow runner took the picture first.
        if UserDefaults.standard.bool(forKey: "follow") {
            for _ in 0..<200 where commute.ride == nil { try? await Task.sleep(for: .milliseconds(50)) }
        }
        // BoardView taps Tomorrow after a while, which a slow runner makes longer.
        if UserDefaults.standard.bool(forKey: "tomorrow") {
            for _ in 0..<200 where !commute.isPlanningTomorrow { try? await Task.sleep(for: .milliseconds(50)) }
        }
        try? number.write(to: .temporaryDirectory.appending(path: "stage-shown"), atomically: true, encoding: .utf8)
    }

    /// A sheet outlives the view that opened it for as long as it takes to slide away, and iOS won't open another meanwhile.
    private func closeSheets() async {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        window?.endEditing(true)
        window?.rootViewController?.dismiss(animated: false)
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(50))
            if window?.rootViewController?.presentedViewController == nil { return }
        }
    }
}

struct DemoScreen: View {
    let commute: Commute

    var body: some View {
        if Demo.requested == .widget { WidgetGallery() } else { HomeView(commute: commute).live(commute) }
    }
}
#endif
