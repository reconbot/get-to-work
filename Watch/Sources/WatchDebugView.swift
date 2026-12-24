import SwiftUI

/// The iPhone copies this report, so the button is only for when it hasn't arrived by itself.
struct WatchDebugView: View {
    let commute: Commute
    @State private var lines: [String] = []

    var body: some View {
        List {
            Section {
                Button("Send to iPhone", systemImage: "iphone") {
                    commute.sendDebugReport()
                    load()
                }
            } footer: {
                Text("Then copy it from Debug in the iPhone app.")
            }
            Section("Now") {
                ForEach(commute.debugFacts) { fact in
                    VStack(alignment: .leading) {
                        Text(fact.name).font(.caption2).foregroundStyle(.secondary)
                        Text(fact.value).font(.footnote)
                    }
                }
            }
            Section("Log, newest first") {
                ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).font(.caption2) }
            }
        }
        .navigationTitle("Debug")
        .onAppear(perform: load)
    }

    private func load() { lines = Debug.log.tail(4_000).split(separator: "\n").reversed().map(String.init) }
}
