import XCTest
@testable import OtokuraCore

final class OtokuraCoreTests: XCTestCase {
    func testModuleVersionExists() {
        XCTAssertFalse(OtokuraCoreModule.version.isEmpty)
    }
}
