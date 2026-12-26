import CommuteCore
import SwiftUI

/// What the app has been doing, to copy into a bug report.
struct DebugView: View {
    let commute: Commute
    @State private var crashes = CrashReports.saved
    @State private var log = ""
    @State private var widgetLog = ""
    @State private var watchReport: String?
    @State private var isCopied = false
    @State private var asksToCrash = false

    var body: some View {
        List {
            Group { sections }.mapRows()
        }
        .mapList()
        .mapTitle("Debug")
        .onAppear(perform: load)
    }

    @ViewBuilder private var sections: some View {
        Section {
            Button(isCopied ? "Copied" : "Copy debug report", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                load()
                UIPasteboard.general.string = report
                isCopied = true
            }
            if !crashes.isEmpty {
                ShareLink(items: crashes) { Label("Share full crash logs", systemImage: "square.and.arrow.up") }
            }
        } footer: {
            Text("Everything on this screen, with crash logs and what the Watch last sent. It names your stations and trains, but not your addresses or position.")
        }
        Section("Now") {
            ForEach(commute.debugFacts) { LabeledContent($0.name, value: $0.value) }
        }
        Section {
            ForEach(crashes, id: \.self) { file in
                NavigationLink(title(file)) { DebugText(title: "Crash log", text: CrashReports.text(file)) }
            }
            if crashes.isEmpty { Text("None").foregroundStyle(.secondary) }
        } header: {
            Text("Crash logs")
        } footer: {
            Text("iOS hands one over the next time the app opens after a crash or a hang.")
        }
        Section {
            NavigationLink("iPhone log") { DebugText(title: "iPhone log", text: log, opensAtEnd: true) }
            NavigationLink("Widget log") { DebugText(title: "Widget log", text: widgetLog, opensAtEnd: true) }
            if let watchReport {
                NavigationLink("Watch report") { DebugText(title: "Watch report", text: watchReport, opensAtEnd: true) }
            }
        } header: {
            Text("Logs")
        } footer: {
            if watchReport == nil { Text("The Watch sends its report when you leave the app there.") }
        }
        Section {
            Button("Clear logs", role: .destructive) {
                Debug.log.clear()
                AppGroup.widgetLog.clear()
                CrashReports.clear()
                try? FileManager.default.removeItem(at: WatchLink.watchReport)
                load()
            }
            Button("Crash the app", role: .destructive) { asksToCrash = true }
                .confirmationDialog("Crash the app?", isPresented: $asksToCrash, titleVisibility: .visible) {
                    Button("Crash", role: .destructive) { fatalError("Crashed from the Debug screen") }
                } message: {
                    Text("Tests crash logs: open the app again and one should be here.")
                }
        }
    }

    private var report: String {
        var parts = [Debug.report(commute, title: "Get to Work on iPhone")]
        // The newest few: a pasted message has its limits, and the rest can be shared as files.
        for file in crashes.prefix(3) { parts.append("## Crash log \(file.lastPathComponent)\n\(CrashReports.text(file))") }
        parts.append("## Widget log\n\(AppGroup.widgetLog.tail(5_000))")
        if let watchReport { parts.append(watchReport) }
        return parts.joined(separator: "\n\n")
    }

    private func load() {
        crashes = CrashReports.saved
        log = Debug.log.text
        widgetLog = AppGroup.widgetLog.text
        watchReport = try? String(contentsOf: WatchLink.watchReport, encoding: .utf8)
    }

    /// The file's name starts with when the report ended.
    private func title(_ file: URL) -> String {
        guard let seconds = file.lastPathComponent.split(separator: "-").first.flatMap({ TimeInterval($0) }) else { return file.lastPathComponent }
        return Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .shortened)
    }
}

private struct DebugText: View {
    let title: String
    let text: String
    /// A log is read from its newest line.
    var opensAtEnd = false

    var body: some View {
        ScrollView {
            // By line, since one Text of a whole log is slow to lay out.
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { Text($0.element) }
            }
            .font(.caption.monospaced())
            .textSelection(.enabled)
            .padding()
        }
        .defaultScrollAnchor(opensAtEnd ? .bottom : .top)
        .mapTitle(title)
    }
}
