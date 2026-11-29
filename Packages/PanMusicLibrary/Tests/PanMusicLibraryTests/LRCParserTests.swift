import XCTest
import PanMusicCore
@testable import PanMusicLibrary

final class LRCParserTests: XCTestCase {
    private func times(_ content: LRCContent) -> [Double] {
        content.lines.map { $0.timeSeconds }
    }

    private func texts(_ content: LRCContent) -> [String] {
        content.lines.map { $0.text }
    }

    func testBasicTimestampWithCentiseconds() throws {
        let content = try XCTUnwrap(LRCParser.parse("[00:12.50]Hello world"))
        XCTAssertEqual(times(content), [12.5])
        XCTAssertEqual(texts(content), ["Hello world"])
    }

    func testThreeDigitMillisecondFraction() throws {
        let content = try XCTUnwrap(LRCParser.parse("[01:02.123]Precision"))
        XCTAssertEqual(times(content)[0], 62.123, accuracy: 1e-9)
    }

    func testTimestampWithoutFraction() throws {
        let content = try XCTUnwrap(LRCParser.parse("[01:02]Whole seconds"))
        XCTAssertEqual(times(content)[0], 62.0, accuracy: 1e-9)
    }

    func testMultipleTimestampsPerLine() throws {
        let content = try XCTUnwrap(LRCParser.parse("[00:01.00][00:05.00]Chorus"))
        XCTAssertEqual(times(content), [1.0, 5.0])
        XCTAssertEqual(texts(content), ["Chorus", "Chorus"])
    }

    func testMetaTagsAreRecorded() throws {
        let source = """
        [ti:夜曲]
        [ar:周杰伦]
        [al:十一月的萧邦]
        [00:10.00]Body
        """
        let content = try XCTUnwrap(LRCParser.parse(source))
        XCTAssertEqual(content.metadata["ti"], "夜曲")
        XCTAssertEqual(content.metadata["ar"], "周杰伦")
        XCTAssertEqual(content.metadata["al"], "十一月的萧邦")
        XCTAssertEqual(times(content), [10.0])
    }

    func testOffsetShiftsTimestampsEarlier() throws {
        let source = """
        [offset:+1000]
        [00:10.00]Shifted
        [00:20.00]Later
        """
        let content = try XCTUnwrap(LRCParser.parse(source))
        XCTAssertEqual(times(content), [9.0, 19.0])
    }

    func testNegativeOffsetShiftsLater() throws {
        let source = """
        [offset:-500]
        [00:10.00]Shifted
        """
        let content = try XCTUnwrap(LRCParser.parse(source))
        XCTAssertEqual(times(content)[0], 10.5, accuracy: 1e-9)
    }

    func testUnsortedInputIsSortedStable() throws {
        let source = """
        [00:30.00]Third
        [00:10.00]First
        [00:20.00]Second
        [00:20.00]Second duplicate
        """
        let content = try XCTUnwrap(LRCParser.parse(source))
        XCTAssertEqual(texts(content), ["First", "Second", "Second duplicate", "Third"])
    }

    func testEmptyLyricLinesAreKept() throws {
        let content = try XCTUnwrap(LRCParser.parse("[00:05.00]\n[00:06.00]After gap"))
        XCTAssertEqual(texts(content), ["", "After gap"])
    }

    func testChineseContentAndCRLF() throws {
        let source = "[ti:测试]\r\n[00:01.50]一句中文\r\n[00:03.00]又一句\r\n"
        let content = try XCTUnwrap(LRCParser.parse(source))
        XCTAssertEqual(texts(content), ["一句中文", "又一句"])
        XCTAssertEqual(content.metadata["ti"], "测试")
    }

    func testCurrentLineIndexBinarySearch() throws {
        let source = "[00:05.00]A\n[00:10.00]B\n[00:20.00]C"
        let content = try XCTUnwrap(LRCParser.parse(source))

        XCTAssertNil(content.currentLineIndex(at: 4.0))
        XCTAssertEqual(content.currentLineIndex(at: 5.0), 0)
        XCTAssertEqual(content.currentLineIndex(at: 9.9), 0)
        XCTAssertEqual(content.currentLineIndex(at: 10.0), 1)
        XCTAssertEqual(content.currentLineIndex(at: 15.0), 1)
        XCTAssertEqual(content.currentLineIndex(at: 100.0), 2)
        XCTAssertEqual(content.currentLine(at: 100.0)?.text, "C")
    }

    func testEmptyAndInvalidInputs() {
        XCTAssertNil(LRCParser.parse(""))
        XCTAssertNil(LRCParser.parse("no timestamps at all"))
        XCTAssertNil(LRCParser.parse("[ti:only meta]\n[ar:no lyrics]"))
    }

    func testJunkBetweenTimestampsIsTolerated() throws {
        let content = try XCTUnwrap(LRCParser.parse("[00:01.00]One\nrandom noise\n[00:02.00]Two"))
        XCTAssertEqual(texts(content), ["One", "Two"])
    }
}
