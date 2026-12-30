import XCTest

/// Folds the phone, turns it, and opens each screen. `run.sh` takes the pictures, because it can say of which display.
final class Duo: XCTestCase {
    private let folder = URL(filePath: ProcessInfo.processInfo.environment["SHOTS"]!)

    @MainActor func testScreens() throws {
        continueAfterFailure = true
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge, "This runtime can't be folded by a test")
        let device = XCUIDevice.shared

        // It starts closed.
        shootMaps(pose: "closed")
        hinge.angle = .pi
        for (pose, orientation) in [("open-portrait", UIDeviceOrientation.portrait), ("open-landscape", .landscapeLeft)] {
            sleep(5)
            device.orientation = orientation
            sleep(5)
            shootMaps(pose: pose)
        }
    }

    @MainActor private func shootMaps(pose: String) {
        for (fix, name) in [("NO", "before"), ("YES", "after")] {
            shoot("journey-\(name)", 12, "-demo", "riding", "-steps", "YES", "-mapfix", fix, pose: pose)
            shoot("journey-map-\(name)", 12, "-demo", "riding", "-mapfix", fix, pose: pose)
            shoot("look-\(name)", 10, "-demo", "board", "-preview", "YES", "-mapfix", fix, pose: pose)
        }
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
