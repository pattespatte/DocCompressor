import Foundation

/// Controls how the optimized file is written after preview.
enum OutputMode: String, CaseIterable, Codable {
    case replaceSource = "replace-source"
    case writeOptimized = "write-optimized"
}

struct CompressionSettings: Codable {
    var maxWidth: Int
    var maxHeight: Int
    var jpegQuality: Int // 1–100
    var convertPngToJpg: Bool
    var removeUnusedMedia: Bool
    var removeFonts: Bool
    var removeOleObjects: Bool
    var stripMetadata: Bool
    var compressThumbnail: Bool
    var outputMode: OutputMode

    static let `default` = CompressionSettings(
        maxWidth: 1920,
        maxHeight: 1920,
        jpegQuality: 85,
        convertPngToJpg: true,
        removeUnusedMedia: true,
        removeFonts: true,
        removeOleObjects: true,
        stripMetadata: true,
        compressThumbnail: true,
        outputMode: .replaceSource
    )

    // MARK: - UserDefaults (individual keys, matching @AppStorage)

    /// UserDefaults keys — kept in sync with SettingsView @AppStorage.
    private enum Key {
        static let maxWidth = "maxWidth"
        static let maxHeight = "maxHeight"
        static let jpegQuality = "jpegQuality"
        static let convertPngToJpg = "convertPngToJpg"
        static let removeUnusedMedia = "removeUnusedMedia"
        static let removeFonts = "removeFonts"
        static let removeOleObjects = "removeOleObjects"
        static let stripMetadata = "stripMetadata"
        static let compressThumbnail = "compressThumbnail"
        static let outputMode = "outputMode"
    }

    /// Read current settings from UserDefaults (set by SettingsView's @AppStorage).
    /// Falls back to defaults for any missing keys.
    static func fromDefaults() -> CompressionSettings {
        let defaults = UserDefaults.standard
        return CompressionSettings(
            maxWidth: Int(defaults.double(forKey: Key.maxWidth).rounded()).clamped(to: 256...4096, default: `default`.maxWidth),
            maxHeight: Int(defaults.double(forKey: Key.maxHeight).rounded()).clamped(to: 256...4096, default: `default`.maxHeight),
            jpegQuality: Int(defaults.double(forKey: Key.jpegQuality).rounded()).clamped(to: 1...100, default: `default`.jpegQuality),
            convertPngToJpg: defaults.object(forKey: Key.convertPngToJpg) as? Bool ?? `default`.convertPngToJpg,
            removeUnusedMedia: defaults.object(forKey: Key.removeUnusedMedia) as? Bool ?? `default`.removeUnusedMedia,
            removeFonts: defaults.object(forKey: Key.removeFonts) as? Bool ?? `default`.removeFonts,
            removeOleObjects: defaults.object(forKey: Key.removeOleObjects) as? Bool ?? `default`.removeOleObjects,
            stripMetadata: defaults.object(forKey: Key.stripMetadata) as? Bool ?? `default`.stripMetadata,
            compressThumbnail: defaults.object(forKey: Key.compressThumbnail) as? Bool ?? `default`.compressThumbnail,
            outputMode: defaults.string(forKey: Key.outputMode).flatMap { OutputMode(rawValue: $0) } ?? `default`.outputMode
        )
    }
}

// MARK: - Int clamping helper

private extension Int {
    /// Clamp to `range`, returning `default` if zero (unset UserDefaults double).
    func clamped(to range: ClosedRange<Int>, default fallback: Int) -> Int {
        if self == 0 { return fallback }
        return Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
