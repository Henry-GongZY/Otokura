import XCTest
@testable import PanMusicCloud

final class PanMusicCloudTests: XCTestCase {
    func testModuleVersionMatchesCore() {
        XCTAssertEqual(PanMusicCloudModule.version, "0.1.0")
    }
}
