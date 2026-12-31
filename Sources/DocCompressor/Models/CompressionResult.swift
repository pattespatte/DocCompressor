import Foundation

struct CompressionResult: Identifiable {
    let id = UUID()
    let inputPath: String
    let outputPath: String
    let originalSize: Int64
    let compressedSize: Int64
    let imagesProcessed: Int
    let imagesResized: Int
    let imagesConverted: Int
    let unusedFilesRemoved: Int
    let fontsRemoved: Int
    let oleObjectsRemoved: Int
    let thumbnailCompressed: Bool
    let format: DocumentFormat
    let error: String?

    var savedBytes: Int64 { originalSize - compressedSize }
    var savingsPercent: Double {
        guard originalSize > 0 else { return 0 }
        return Double(savedBytes) / Double(originalSize) * 100
    }
    var isSuccess: Bool { error == nil }

    // MARK: - Formatting helpers

    static func formatSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    var originalSizeFormatted: String { Self.formatSize(originalSize) }
    var compressedSizeFormatted: String { Self.formatSize(compressedSize) }
    var savedFormatted: String { Self.formatSize(savedBytes) }

    var summary: String {
        if let error {
            return "Error: \(error)"
        }
        var lines = [
            "\(format.displayName): Original: \(originalSizeFormatted) → Compressed: \(compressedSizeFormatted)",
            "Saved: \(savedFormatted) (\(String(format: "%.1f", savingsPercent))%)",
            "Images: \(imagesProcessed) processed, \(imagesResized) resized, \(imagesConverted) converted"
        ]
        if thumbnailCompressed {
            lines.append("Thumbnail: compressed")
        }
        return lines.joined(separator: "\n")
    }
}
