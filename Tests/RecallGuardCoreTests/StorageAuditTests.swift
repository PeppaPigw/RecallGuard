import Foundation
import XCTest
@testable import RecallGuardStorage

final class StorageAuditTests: XCTestCase {
    func testNoImageAuditPassesWhenNoImages() throws {
        let root = temporaryDirectory()
        let textFile = root.appendingPathComponent("log.txt")
        try "ok".data(using: .utf8)?.write(to: textFile)

        let result = NoImageAudit().scan(directories: [root])
        XCTAssertTrue(result.isClean)
        XCTAssertEqual(result.violations.count, 0)
    }

    func testNoImageAuditFindsImageFiles() throws {
        let root = temporaryDirectory()
        let imageFile = root.appendingPathComponent("frame.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imageFile)

        let result = NoImageAudit().scan(directories: [root])
        XCTAssertFalse(result.isClean)
        XCTAssertEqual(result.violations.first?.lastPathComponent, "frame.png")
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
