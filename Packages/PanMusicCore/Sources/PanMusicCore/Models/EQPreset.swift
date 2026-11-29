import Foundation

/// Errors raised when constructing an `EQPreset` from invalid input.
public enum EQPresetError: Error, Hashable, Sendable {
    case invalidBandCount(expected: Int, actual: Int)
    case gainOutOfRange(gain: Float, allowed: ClosedRange<Float>)
}

/// Built-in equalizer presets shipped with the app.
public enum BuiltInPreset: String, CaseIterable, Codable, Hashable, Sendable {
    case flat
    case bassBoost
    case trebleBoost
    case vocalBoost
    case pop
    case rock
    case jazz
    case classical
    case electronic
    case hipHop
}

/// A 10-band equalizer preset whose gains are ordered by
/// `EQPreset.standardFrequenciesHz` (32 Hz ... 16 kHz).
public struct EQPreset: Identifiable, Codable, Hashable, Sendable {
    /// Number of EQ bands PanMusic exposes.
    public static let bandCount = 10
    /// Standard band center frequencies in Hz.
    public static let standardFrequenciesHz: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    /// Allowed per-band gain range in dB.
    public static let gainRange: ClosedRange<Float> = -12.0...12.0

    public var id: UUID
    public var name: String
    /// Per-band gains in dB, ordered by `standardFrequenciesHz`.
    public var gains: [Float]
    public var isBuiltIn: Bool

    /// Creates a validated preset; throws when the gain array is malformed.
    public init(id: UUID = UUID(), name: String, gains: [Float], isBuiltIn: Bool = false) throws {
        guard gains.count == Self.bandCount else {
            throw EQPresetError.invalidBandCount(expected: Self.bandCount, actual: gains.count)
        }
        if let bad = gains.first(where: { !Self.gainRange.contains($0) }) {
            throw EQPresetError.gainOutOfRange(gain: bad, allowed: Self.gainRange)
        }
        self.id = id
        self.name = name
        self.gains = gains
        self.isBuiltIn = isBuiltIn
    }

    /// Private unchecked initializer reserved for built-in literals.
    private init(unvalidatedName name: String, gains: [Float], isBuiltIn: Bool) {
        self.id = UUID()
        self.name = name
        self.gains = gains
        self.isBuiltIn = isBuiltIn
    }

    /// Returns one of the shipped built-in presets.
    public static func builtIn(_ kind: BuiltInPreset) -> EQPreset {
        let gains: [Float] = switch kind {
        case .flat: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBoost: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
        case .trebleBoost: [0, 0, 0, 0, 0, 0, 2, 4, 5, 6]
        case .vocalBoost: [-2, -1, 0, 2, 4, 4, 3, 1, 0, -1]
        case .pop: [-1, 1, 3, 4, 3, 1, 0, -1, -1, -1]
        case .rock: [5, 4, 2, 0, -1, 0, 2, 4, 4, 3]
        case .jazz: [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]
        case .classical: [3, 2, 0, 0, 0, 0, -1, -1, 0, 3]
        case .electronic: [5, 4, 1, 0, -2, 1, 1, 3, 4, 5]
        case .hipHop: [6, 5, 3, 1, -1, -1, 0, 1, 2, 3]
        }
        return EQPreset(unvalidatedName: kind.rawValue, gains: gains, isBuiltIn: true)
    }

    /// Validates an arbitrary gain array against the EQ constraints.
    public static func isValidGains(_ gains: [Float]) -> Bool {
        gains.count == bandCount && gains.allSatisfy { gainRange.contains($0) }
    }
}
