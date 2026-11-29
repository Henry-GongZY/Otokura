import XCTest
@testable import PanMusicCore

final class EQPresetTests: XCTestCase {
    func testValidInitialization() throws {
        let gains = [Float](repeating: 0, count: EQPreset.bandCount)
        let preset = try EQPreset(name: "custom", gains: gains)
        XCTAssertEqual(preset.name, "custom")
        XCTAssertEqual(preset.gains.count, EQPreset.bandCount)
        XCTAssertFalse(preset.isBuiltIn)
    }

    func testRejectsWrongBandCount() {
        XCTAssertThrowsError(try EQPreset(name: "short", gains: [Float](repeating: 0, count: 9))) { error in
            guard case EQPresetError.invalidBandCount(let expected, let actual) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(expected, 10)
            XCTAssertEqual(actual, 9)
        }
        XCTAssertThrowsError(try EQPreset(name: "long", gains: [Float](repeating: 0, count: 11)))
    }

    func testRejectsOutOfRangeGain() {
        var gains = [Float](repeating: 0, count: 10)
        gains[4] = 12.5
        XCTAssertThrowsError(try EQPreset(name: "hot", gains: gains)) { error in
            guard case EQPresetError.gainOutOfRange(let gain, let allowed) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(gain, 12.5)
            XCTAssertEqual(allowed.lowerBound, -12)
            XCTAssertEqual(allowed.upperBound, 12)
        }
        gains[4] = -12.0001
        XCTAssertThrowsError(try EQPreset(name: "cold", gains: gains))
    }

    func testBoundaryGainsAreAccepted() throws {
        var gains = [Float](repeating: 0, count: 10)
        gains[0] = -12
        gains[9] = 12
        let preset = try EQPreset(name: "bounds", gains: gains)
        XCTAssertEqual(preset.gains[0], -12)
        XCTAssertEqual(preset.gains[9], 12)
    }

    func testBuiltInPresetsAreValid() {
        for kind in BuiltInPreset.allCases {
            let preset = EQPreset.builtIn(kind)
            XCTAssertTrue(EQPreset.isValidGains(preset.gains), "Invalid gains for \(kind)")
            XCTAssertTrue(preset.isBuiltIn)
            XCTAssertEqual(preset.gains.count, EQPreset.bandCount)
            XCTAssertEqual(preset.name, kind.rawValue)
        }
        XCTAssertEqual(BuiltInPreset.allCases.count, 10)
    }

    func testStandardFrequenciesMatchBandCount() {
        XCTAssertEqual(EQPreset.standardFrequenciesHz.count, EQPreset.bandCount)
        XCTAssertEqual(EQPreset.standardFrequenciesHz.first, 32)
        XCTAssertEqual(EQPreset.standardFrequenciesHz.last, 16000)
    }

    func testFlatPresetIsZeroGain() {
        let flat = EQPreset.builtIn(.flat)
        XCTAssertTrue(flat.gains.allSatisfy { $0 == 0 })
    }

    func testIsValidGainsHelper() {
        XCTAssertTrue(EQPreset.isValidGains([Float](repeating: 0, count: 10)))
        XCTAssertFalse(EQPreset.isValidGains([Float](repeating: 0, count: 5)))
        var gains = [Float](repeating: 0, count: 10)
        gains[7] = 13
        XCTAssertFalse(EQPreset.isValidGains(gains))
    }

    func testCodableRoundTripPreservesIdentity() throws {
        let preset = EQPreset.builtIn(.rock)
        let data = try JSONEncoder().encode(preset)
        let decoded = try JSONDecoder().decode(EQPreset.self, from: data)
        XCTAssertEqual(decoded, preset)
        XCTAssertEqual(decoded.id, preset.id)
    }
}
