import XCTest

final class ReleasePackagingTests: XCTestCase {
    func testMakefileHasVersioning() throws {
        let makefilePath = URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Makefile")
        let content = try String(contentsOf: makefilePath, encoding: .utf8)
        XCTAssertTrue(content.contains("VERSION   ?="), "Makefile should define VERSION")
        XCTAssertTrue(content.contains("BUILD_NUM ?="), "Makefile should define BUILD_NUM")
        XCTAssertTrue(content.contains("BUNDLE_ID ?="), "Makefile should define BUNDLE_ID")
        XCTAssertTrue(content.contains("package:"), "Makefile should have package target")
        XCTAssertTrue(content.contains("dmg:"), "Makefile should have dmg target")
        XCTAssertTrue(content.contains("release:"), "Makefile should have release target")
    }

    func testAppIconExists() throws {
        let iconPath = URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Banjoman/Resources/AppIcon.icns")
        XCTAssertTrue(FileManager.default.fileExists(atPath: iconPath.path), "App icon should exist")
    }
}
