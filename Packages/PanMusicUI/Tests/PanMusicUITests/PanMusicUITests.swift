import XCTest
@testable import PanMusicUI

final class PanMusicUITests: XCTestCase {
    @MainActor
    func testRootViewInitializes() {
        _ = PanMusicRootView()
    }
}
