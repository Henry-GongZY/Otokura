import XCTest
@testable import OtokuraAudio

final class OtokuraAudioTests: XCTestCase {
    func testModuleVersionMatchesCore() {
        XCTAssertEqual(OtokuraAudioModule.version, "0.1.0")
    }
}
