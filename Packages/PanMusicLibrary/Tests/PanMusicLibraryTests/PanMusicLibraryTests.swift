import XCTest
@testable import PanMusicLibrary

final class PanMusicLibraryTests: XCTestCase {
    func testModuleVersionMatchesCore() {
        XCTAssertEqual(PanMusicLibraryModule.version, "0.1.0")
    }
}
