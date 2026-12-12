import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Running RGB sums used by the bucket histogram.
private struct BucketSums {
    var red = 0.0
    var green = 0.0
    var blue = 0.0

    func adding(red: Double, green: Double, blue: Double) -> BucketSums {
        BucketSums(red: self.red + red, green: self.green + green, blue: self.blue + blue)
    }
}

/// RGB accent color extracted from album artwork.
public struct AccentColor: Equatable, Sendable {
    /// Components normalized to [0, 1].
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// Extracts a representative accent color from artwork bytes.
///
/// Downsamples the image, buckets pixels into a 12-bit RGB histogram and
/// picks the most frequent bucket weighted by saturation and brightness, so
/// washed-out whites/blacks and dull grays lose against vivid colors.
public enum AccentColorExtractor {
    /// Extracts the dominant accent; `nil` when the data is not an image.
    public static func extract(from data: Data, sampleSize: Int = 24) -> AccentColor? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: sampleSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        return dominantColor(in: pixels, width: width, height: height)
    }

    /// Weighted histogram over 4-bit-per-channel buckets.
    static func dominantColor(in pixels: [UInt8], width: Int, height: Int) -> AccentColor? {
        var bucketCounts: [Int: Int] = [:]
        var bucketSums: [Int: BucketSums] = [:]

        for row in 0..<height {
            for column in 0..<width {
                let offset = (row * width + column) * 4
                let red = Double(pixels[offset]) / 255
                let green = Double(pixels[offset + 1]) / 255
                let blue = Double(pixels[offset + 2]) / 255
                let key = ((Int(pixels[offset]) >> 4) << 8)
                    | ((Int(pixels[offset + 1]) >> 4) << 4)
                    | (Int(pixels[offset + 2]) >> 4)
                bucketCounts[key, default: 0] += 1
                let sum = bucketSums[key, default: BucketSums()]
                bucketSums[key] = sum.adding(red: red, green: green, blue: blue)
            }
        }

        var bestKey: Int?
        var bestScore = -1.0
        for (key, count) in bucketCounts {
            let sums = bucketSums[key] ?? BucketSums()
            let average = AccentColor(
                red: sums.red / Double(count),
                green: sums.green / Double(count),
                blue: sums.blue / Double(count))
            let score = Self.score(for: average) * Double(count)
            if score > bestScore {
                bestScore = score
                bestKey = key
            }
        }
        guard let key = bestKey, let sums = bucketSums[key], let count = bucketCounts[key] else {
            return nil
        }
        return AccentColor(
            red: sums.red / Double(count),
            green: sums.green / Double(count),
            blue: sums.blue / Double(count))
    }

    /// Vivid mid-brightness colors score highest.
    static func score(for color: AccentColor) -> Double {
        let components = [color.red, color.green, color.blue]
        let maxValue = components.max() ?? 0
        let minValue = components.min() ?? 0
        let saturation = maxValue > 0 ? (maxValue - minValue) / maxValue : 0
        let brightness = (maxValue + minValue) / 2
        let brightnessPenalty = abs(brightness - 0.5) * 2
        return 0.15 + saturation - brightnessPenalty * 0.5
    }
}
