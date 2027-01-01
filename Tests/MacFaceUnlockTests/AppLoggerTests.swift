import Foundation
import XCTest
@testable import MacFaceUnlockCore

final class AppLoggerTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacFaceUnlockLoggerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testCreatesFileWithOwnerOnlyPermissionsAndCollapsesNewlines() throws {
        let logURL = tempDir.appendingPathComponent("app.log")
        let logger = AppLogger(logFileURL: logURL, maxBytes: 4096)

        logger.log(category: "trusted-network", "line1\nline2\rline3")

        let content = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertTrue(content.contains("[trusted-network] line1 | line2 line3"))

        let attrs = try FileManager.default.attributesOfItem(atPath: logURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)
    }

    func testRotatesLogFileWhenExceedingMaxBytes() throws {
        let logURL = tempDir.appendingPathComponent("app.log")
        let logger = AppLogger(logFileURL: logURL, maxBytes: 1024)
        let payload = String(repeating: "x", count: 300)

        for i in 0..<6 {
            logger.log(category: "test", "entry-\(i)-\(payload)")
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: logger.backupLogFileURL.path))
        let current = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertTrue(current.contains("entry-5-"))
    }
}
