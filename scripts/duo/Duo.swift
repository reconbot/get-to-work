import XCTest

/// Folds the phone, turns it, and opens each screen. `run.sh` takes the pictures, because it can say of which display.
final class Duo: XCTestCase {
    private let folder = URL(filePath: ProcessInfo.processInfo.environment["SHOTS"]!)

    @MainActor func testScreens() throws {
        continueAfterFailure = true
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge, "This runtime can't be folded by a test")
        let device = XCUIDevice.shared

        hinge.angle = 0
        device.orientation = .portrait
        sleep(5)
        // Taken before, while they were still loading.
        shoot("settings", 20, "-demo", "board", "-places", "YES", pose: "closed")
        shoot("journey", 25, "-demo", "riding", "-steps", "YES", pose: "closed")
        shoot("journey-map", 25, "-demo", "riding", pose: "closed")
        shoot("search", 8, "-demo", "board", "-search", "YES", pose: "closed")

        hinge.angle = .pi
        for (pose, orientation) in [("open-portrait", UIDeviceOrientation.portrait), ("open-landscape", .landscapeLeft)] {
            sleep(5)
            device.orientation = orientation
            sleep(5)
            shoot("board", 12, "-demo", "board", pose: pose)
            shoot("asking", 6, "-demo", "board", "-asking", "YES", pose: pose)
            shoot("nearby", 6, "-demo", "nearby", pose: pose)
            shoot("journey", 20, "-demo", "riding", "-steps", "YES", pose: pose)
            shoot("journey-map", 20, "-demo", "riding", pose: pose)
            shoot("look", 12, "-demo", "board", "-preview", "YES", pose: pose)
            shoot("search", 8, "-demo", "board", "-search", "YES", pose: pose)
            shoot("settings", 16, "-demo", "board", "-places", "YES", pose: pose)
            shoot("when", 8, "-demo", "ahead", "-when", "YES", pose: pose)
            shoot("board-largest", 8, "-demo", "board", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL", pose: pose)
        }

        // Half folded, like a book.
        hinge.angle = .pi * 0.6
        sleep(5)
        shoot("board", 12, "-demo", "board", pose: "half")
        shoot("journey", 20, "-demo", "riding", "-steps", "YES", pose: "half")
    }

    @MainActor private func shoot(_ name: String, _ seconds: UInt32, _ arguments: String..., pose: String) {
        let app = XCUIApplication(bundleIdentifier: "net.rbrtr.gettowork")
        app.launchArguments = arguments
        app.launch()
        sleep(seconds)
        let request = folder.appending(path: "request")
        try? Data("\(name)-\(pose)\n".utf8).write(to: request, options: .atomic)
        for _ in 0..<60 where FileManager.default.fileExists(atPath: request.path) { usleep(500_000) }
    }
}
