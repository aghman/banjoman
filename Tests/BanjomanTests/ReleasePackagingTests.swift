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
        XCTAssertTrue(content.contains("$(VERSION)"), "Makefile should wire VERSION into Info.plist")
        XCTAssertTrue(content.contains("$(BUILD_NUM)"), "Makefile should wire BUILD_NUM into Info.plist")
        XCTAssertTrue(content.contains("$(BUNDLE_ID)"), "Makefile should wire BUNDLE_ID into Info.plist")
        XCTAssertFalse(content.contains("|| echo \"⚠️ hdiutil not available"), "dmg target should not swallow errors")
    }

    func testAppIconExists() throws {
        let iconPath = URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Banjoman/Resources/AppIcon.icns")
        XCTAssertTrue(FileManager.default.fileExists(atPath: iconPath.path), "App icon should exist")
        let attrs = try FileManager.default.attributesOfItem(atPath: iconPath.path)
        let size = attrs[.size] as? NSNumber ?? 0
        XCTAssertGreaterThan(size.intValue, 0, "App icon should not be empty")
        let packagePath = URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Package.swift")
        let pkg = try String(contentsOf: packagePath, encoding: .utf8)
        XCTAssertTrue(pkg.contains("AppIcon.icns"), "Package.swift should reference AppIcon.icns")
    }
}
