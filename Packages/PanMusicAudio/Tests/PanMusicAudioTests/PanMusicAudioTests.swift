import XCTest
@testable import PanMusicAudio

final class PanMusicAudioTests: XCTestCase {
    func testModuleVersionMatchesCore() {
        XCTAssertEqual(PanMusicAudioModule.version, "0.1.0")
    }
}
