import XCTest
import OtokuraCore
@testable import OtokuraLibrary

final class OtokuraLibraryTests: XCTestCase {
    func testModuleVersionExists() {
        XCTAssertFalse(OtokuraLibraryModule.version.isEmpty)
    }

    func testFTSQueryBuilderSanitizesInput() {
        XCTAssertEqual(FTSQueryBuilder.query(from: "night cab"), "night* cab*")
        XCTAssertEqual(FTSQueryBuilder.query(from: "夜曲!"), "夜曲*")
        XCTAssertEqual(FTSQueryBuilder.query(from: "  a  b  "), "a* b*")
        XCTAssertEqual(FTSQueryBuilder.query(from: "!!! ???"), "")
        XCTAssertEqual(FTSQueryBuilder.query(from: ""), "")
    }
}
