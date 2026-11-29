import XCTest
@testable import PanMusicCore

final class PanMusicCoreTests: XCTestCase {
    func testModuleVersionExists() {
        XCTAssertFalse(PanMusicCoreModule.version.isEmpty)
    }
}
