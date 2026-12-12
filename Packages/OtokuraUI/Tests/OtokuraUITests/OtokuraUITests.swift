import XCTest
@testable import OtokuraUI

final class OtokuraUITests: XCTestCase {
    @MainActor
    func testRootViewInitializes() {
        _ = OtokuraRootView()
    }
}
