import XCTest
@testable import OtokuraCloud

final class OtokuraCloudTests: XCTestCase {
    func testModuleVersionMatchesCore() {
        XCTAssertEqual(OtokuraCloudModule.version, "0.1.0")
    }
}
