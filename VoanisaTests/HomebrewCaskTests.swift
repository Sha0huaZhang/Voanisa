import XCTest
@testable import Voanisa

final class HomebrewCaskTests: XCTestCase {
    func testMatchesOnlyTheInstalledVersion() throws {
        let prefix = FileManager.default.temporaryDirectory
            .appendingPathComponent("caskroom-\(UUID().uuidString)")
        let installed = prefix.appendingPathComponent("Caskroom/voanisa/1.2.3")
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: prefix) }

        XCTAssertEqual(
            HomebrewCask.caskroomDirectory(for: "1.2.3", prefixes: [prefix.path])?.lastPathComponent,
            "1.2.3"
        )
        XCTAssertNil(HomebrewCask.caskroomDirectory(for: "1.2.4", prefixes: [prefix.path]))
    }

    func testUpgradeCommandNamesTheCask() {
        XCTAssertEqual(HomebrewCask.upgradeCommand, "brew upgrade --cask voanisa")
    }
}
