import XCTest
import PanMusicCore
@testable import PanMusicLibrary

final class PanMusicLibraryTests: XCTestCase {
    func testModuleVersionExists() {
        XCTAssertFalse(PanMusicLibraryModule.version.isEmpty)
    }

    func testFTSQueryBuilderSanitizesInput() {
        XCTAssertEqual(FTSQueryBuilder.query(from: "night cab"), "night* cab*")
        XCTAssertEqual(FTSQueryBuilder.query(from: "夜曲!"), "夜曲*")
        XCTAssertEqual(FTSQueryBuilder.query(from: "  a  b  "), "a* b*")
        XCTAssertEqual(FTSQueryBuilder.query(from: "!!! ???"), "")
        XCTAssertEqual(FTSQueryBuilder.query(from: ""), "")
    }
}
