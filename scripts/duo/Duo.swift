import XCTest

/// Folds the phone, turns it, and opens each screen. `run.sh` takes the pictures, because it can say of which display.
final class Duo: XCTestCase {
    private let folder = URL(filePath: ProcessInfo.processInfo.environment["SHOTS"]!)

    @MainActor func testScreens() throws {
        continueAfterFailure = true
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge, "This runtime can't be folded by a test")
        let device = XCUIDevice.shared

        // It starts closed.
        shoot("journey", 8, "-demo", "riding", "-steps", "YES", pose: "closed")
        shoot("journey-map", 8, "-demo", "riding", pose: "closed")
        hinge.angle = .pi
        for (pose, orientation) in [("open-portrait", UIDeviceOrientation.portrait), ("open-landscape", .landscapeLeft)] {
            sleep(5)
            device.orientation = orientation
            sleep(5)
            shoot("journey", 8, "-demo", "riding", "-steps", "YES", pose: pose)
            shoot("journey-map", 8, "-demo", "riding", pose: pose)
            shoot("look", 8, "-demo", "board", "-preview", "YES", pose: pose)
        }
        device.orientation = .portrait
        sleep(5)
        hinge.angle = 0
        sleep(8)
        for (name, steps) in [("journey", "YES"), ("journey-map", "NO")] {
            shoot(name, 8, "-demo", "riding", "-steps", steps, pose: "before-opening-closed")
            // The same Journey, as the phone opens, turns and closes.
            hinge.angle = .pi
            sleep(8)
            ask(for: "\(name)-opened")
            device.orientation = .landscapeLeft
            sleep(8)
            ask(for: "\(name)-turned")
            device.orientation = .portrait
            sleep(5)
            hinge.angle = 0
            sleep(8)
            ask(for: "\(name)-again-closed")
        }
    }

    @MainActor private func shoot(_ name: String, _ seconds: UInt32, _ arguments: String..., pose: String) {
        let app = XCUIApplication(bundleIdentifier: "net.rbrtr.gettowork")
        app.launchArguments = arguments
        app.launch()
        sleep(seconds)
        ask(for: "\(name)-\(pose)")
    }

    private func ask(for name: String) {
        let request = folder.appending(path: "request")
        try? Data("\(name)\n".utf8).write(to: request, options: .atomic)
        for _ in 0..<60 where FileManager.default.fileExists(atPath: request.path) { usleep(500_000) }
    }
}
