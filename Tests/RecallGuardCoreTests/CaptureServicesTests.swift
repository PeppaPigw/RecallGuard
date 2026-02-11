import CoreGraphics
import XCTest
@testable import RecallGuardCore

final class CaptureServicesTests: XCTestCase {
    func testTopLeftBoundsConvertToDisplaySpace() {
        let displayBoundsByID: [UInt32: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        ]
        let desktopTop = WindowGeometry.desktopTopY(displayBoundsByID: displayBoundsByID)
        let topLeftRect = CGRect(x: 100, y: 50, width: 640, height: 400)

        let converted = WindowGeometry.convertTopLeftToDisplaySpace(topLeftRect, desktopTopY: desktopTop)

        XCTAssertEqual(converted.origin.x, 100, accuracy: 0.001)
        XCTAssertEqual(converted.origin.y, 630, accuracy: 0.001)
        XCTAssertEqual(converted.width, 640, accuracy: 0.001)
        XCTAssertEqual(converted.height, 400, accuracy: 0.001)
    }

    func testTopLeftAnchorUsesMainDisplayNotGlobalMaxY() {
        let mainID = CGMainDisplayID()
        let secondaryID = mainID &+ 1
        let displayBoundsByID: [UInt32: CGRect] = [
            mainID: CGRect(x: 0, y: 0, width: 2000, height: 1000),
            secondaryID: CGRect(x: 0, y: 1000, width: 1600, height: 700), // Above main display.
        ]

        let topAnchor = WindowGeometry.desktopTopY(displayBoundsByID: displayBoundsByID)
        XCTAssertEqual(topAnchor, 1000, accuracy: 0.001)

        let topLeftRect = CGRect(x: 120, y: -420, width: 800, height: 300)
        let converted = WindowGeometry.convertTopLeftToDisplaySpace(topLeftRect, desktopTopY: topAnchor)
        XCTAssertEqual(converted.origin.y, 1120, accuracy: 0.001)
    }

    func testBestDisplayPrefersLargestIntersectionArea() {
        let displayBoundsByID: [UInt32: CGRect] = [
            11: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            22: CGRect(x: 1920, y: 0, width: 1920, height: 1080),
        ]
        let windowRect = CGRect(x: 1800, y: 100, width: 520, height: 500)

        let picked = WindowGeometry.bestDisplayID(for: windowRect, displayBoundsByID: displayBoundsByID, allowed: nil)

        XCTAssertEqual(picked, 22)
    }

    func testClipToSelectedDisplayProducesDisplayBoundedRect() {
        let displayBoundsByID: [UInt32: CGRect] = [
            11: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            22: CGRect(x: 1920, y: 0, width: 1920, height: 1080),
        ]
        let windowRect = CGRect(x: 1700, y: 80, width: 500, height: 400)
        let selectedDisplayOnly: [UInt32: CGRect] = [
            22: displayBoundsByID[22]!,
        ]

        let clipped = WindowGeometry.clip(rect: windowRect, to: selectedDisplayOnly)
        guard let clipped else {
            return XCTFail("Expected clipped rect")
        }

        XCTAssertEqual(clipped.origin.x, 1920, accuracy: 0.001)
        XCTAssertEqual(clipped.origin.y, 80, accuracy: 0.001)
        XCTAssertEqual(clipped.width, 280, accuracy: 0.001)
        XCTAssertEqual(clipped.height, 400, accuracy: 0.001)
    }

    func testSelectTopWindowEntriesByDisplayPrefersTopmostEachDisplay() {
        let displayBoundsByID: [UInt32: CGRect] = [
            11: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            22: CGRect(x: 1920, y: 0, width: 1920, height: 1080),
        ]

        let topLeftY = WindowGeometry.desktopTopY(displayBoundsByID: displayBoundsByID)
        let leftTop = makeWindowEntry(
            pid: 1001,
            number: 201,
            title: "Left Top",
            boundsDisplaySpace: CGRect(x: 200, y: 180, width: 800, height: 500),
            desktopTopY: topLeftY
        )
        let leftUnder = makeWindowEntry(
            pid: 1002,
            number: 202,
            title: "Left Under",
            boundsDisplaySpace: CGRect(x: 220, y: 200, width: 760, height: 460),
            desktopTopY: topLeftY
        )
        let rightTop = makeWindowEntry(
            pid: 2001,
            number: 301,
            title: "Right Top",
            boundsDisplaySpace: CGRect(x: 2100, y: 150, width: 900, height: 520),
            desktopTopY: topLeftY
        )

        let info: [[String: Any]] = [leftTop, leftUnder, rightTop]
        let matches = FrontmostContextCollector.selectTopWindowEntriesByDisplay(
            from: info,
            allowedDisplayIDs: [11, 22],
            displayBoundsByID: displayBoundsByID
        )

        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(matches[0].displayID, 11)
        XCTAssertEqual(matches[1].displayID, 22)
        XCTAssertEqual((matches[0].entry[kCGWindowName as String] as? String), "Left Top")
        XCTAssertEqual((matches[1].entry[kCGWindowName as String] as? String), "Right Top")
    }

    private func makeWindowEntry(
        pid: Int32,
        number: Int,
        title: String,
        boundsDisplaySpace: CGRect,
        desktopTopY: CGFloat
    ) -> [String: Any] {
        let topLeft = CGRect(
            x: boundsDisplaySpace.origin.x,
            y: desktopTopY - boundsDisplaySpace.maxY,
            width: boundsDisplaySpace.width,
            height: boundsDisplaySpace.height
        )

        return [
            kCGWindowOwnerPID as String: Int(pid),
            kCGWindowNumber as String: number,
            kCGWindowLayer as String: 0,
            kCGWindowAlpha as String: 1.0,
            kCGWindowIsOnscreen as String: true,
            kCGWindowName as String: title,
            kCGWindowBounds as String: [
                "X": topLeft.origin.x,
                "Y": topLeft.origin.y,
                "Width": topLeft.width,
                "Height": topLeft.height,
            ],
        ]
    }
}
