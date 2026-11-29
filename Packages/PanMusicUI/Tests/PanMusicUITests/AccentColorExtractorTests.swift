import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
import PanMusicCore
@testable import PanMusicUI

final class AccentColorExtractorTests: XCTestCase {
    /// Renders a solid-color JPEG with a small contrasting patch.
    private func makeJPEG(red: Double, green: Double, blue: Double, size: Int = 64) -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: size, height: size))

        let output = NSMutableData()
        if let image = context?.makeImage(),
           let destination = CGImageDestinationCreateWithData(
               output, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
        return output as Data
    }

    func testExtractsDominantRedAccent() throws {
        let data = makeJPEG(red: 0.85, green: 0.15, blue: 0.12)
        let accent = try XCTUnwrap(AccentColorExtractor.extract(from: data))
        XCTAssertGreaterThan(accent.red, accent.green, "Red must dominate")
        XCTAssertGreaterThan(accent.red, accent.blue, "Red must dominate")
        XCTAssertGreaterThan(accent.red, 0.4)
    }

    func testExtractsDominantBlueAccent() throws {
        let data = makeJPEG(red: 0.1, green: 0.2, blue: 0.8)
        let accent = try XCTUnwrap(AccentColorExtractor.extract(from: data))
        XCTAssertGreaterThan(accent.blue, accent.red)
        XCTAssertGreaterThan(accent.blue, accent.green)
    }

    func testComponentsAreNormalized() throws {
        let data = makeJPEG(red: 0.4, green: 0.6, blue: 0.2)
        let accent = try XCTUnwrap(AccentColorExtractor.extract(from: data))
        for component in [accent.red, accent.green, accent.blue] {
            XCTAssertGreaterThanOrEqual(component, 0)
            XCTAssertLessThanOrEqual(component, 1)
        }
    }

    func testInvalidDataReturnsNil() {
        XCTAssertNil(AccentColorExtractor.extract(from: Data("not an image".utf8)))
        XCTAssertNil(AccentColorExtractor.extract(from: Data()))
    }

    func testScorePrefersVividMidBrightness() {
        let vivid = AccentColorExtractor.score(for: AccentColor(red: 0.9, green: 0.2, blue: 0.3))
        let dull = AccentColorExtractor.score(for: AccentColor(red: 0.1, green: 0.1, blue: 0.1))
        let washed = AccentColorExtractor.score(for: AccentColor(red: 0.95, green: 0.95, blue: 0.95))
        XCTAssertGreaterThan(vivid, dull)
        XCTAssertGreaterThan(vivid, washed)
    }
}
