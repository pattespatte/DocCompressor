import Foundation
import UniformTypeIdentifiers

/// Supported Office document formats.
enum DocumentFormat: String, CaseIterable, Codable {
    case docx
    case pptx
    case xlsx

    // MARK: - Path structure

    /// Subdirectory containing media files (e.g., "word/media", "ppt/media", "xl/media").
    var mediaPath: String {
        switch self {
        case .docx: return "word/media"
        case .pptx: return "ppt/media"
        case .xlsx: return "xl/media"
        }
    }

    /// Subdirectory containing embedded fonts.
    var fontsPath: String {
        switch self {
        case .docx: return "word/fonts"
        case .pptx: return "ppt/fonts"
        case .xlsx: return "" // XLSX doesn't embed fonts
        }
    }

    /// Subdirectory containing OLE/embedded objects.
    var embeddingsPath: String {
        switch self {
        case .docx: return "word/embeddings"
        case .pptx: return "ppt/embeddings"
        case .xlsx: return "" // XLSX doesn't embed OLE the same way
        }
    }

    /// Prefix for XML paths (used by XmlHandler for font removal).
    var xmlPrefix: String {
        switch self {
        case .docx: return "word"
        case .pptx: return "ppt"
        case .xlsx: return "xl"
        }
    }

    /// File extension for output files.
    var fileExtension: String { rawValue }

    /// Whether this format supports embedded font removal.
    var supportsFontRemoval: Bool {
        switch self {
        case .docx, .pptx: return true
        case .xlsx: return false
        }
    }

    /// Whether this format supports OLE object removal.
    var supportsOleRemoval: Bool {
        switch self {
        case .docx, .pptx: return true
        case .xlsx: return false
        }
    }

    /// Human-readable format name for display.
    var displayName: String {
        switch self {
        case .docx: return "DOCX"
        case .pptx: return "PPTX"
        case .xlsx: return "XLSX"
        }
    }

    /// UTType for this format.
    var utType: UTType? {
        switch self {
        case .docx: return UTType(filenameExtension: "docx")
        case .pptx: return UTType(filenameExtension: "pptx")
        case .xlsx: return UTType(filenameExtension: "xlsx")
        }
    }
}

/// Detects Office document format from file paths and URLs.
enum FormatDetector {

    /// All supported file extensions (lowercase).
    static let supportedExtensions: Set<String> = Set(DocumentFormat.allCases.map { $0.rawValue })

    /// UTTypes for all supported formats.
    static var supportedUTTypes: [UTType] {
        DocumentFormat.allCases.compactMap { $0.utType }
    }

    /// Detect format from a file path.
    static func detect(filePath: String) -> DocumentFormat? {
        let ext = (filePath as NSString).pathExtension.lowercased()
        return DocumentFormat(rawValue: ext)
    }

    /// Detect format from a URL.
    static func detect(url: URL) -> DocumentFormat? {
        detect(filePath: url.path)
    }

    /// Check if a file path has a supported extension.
    static func isSupported(filePath: String) -> Bool {
        let ext = (filePath as NSString).pathExtension.lowercased()
        return supportedExtensions.contains(ext)
    }

    /// Check if a URL has a supported extension.
    static func isSupported(url: URL) -> Bool {
        isSupported(filePath: url.path)
    }

    // MARK: - Directory scanning

    /// Extensions to skip when scanning directories (macOS bundles).
    private static let bundleExtensions: Set<String> = [
        "app", "framework", "plugin", "kext", "bundle", "package"
    ]

    /// Recursively scan a directory for all compressible files.
    /// Skips hidden directories, macOS bundles, and `*--optimized.*` files.
    /// - Parameter directoryPath: Absolute path to scan.
    /// - Returns: Array of (filePath, format) pairs, sorted by path.
    static func scanDirectory(_ directoryPath: String) -> [(String, DocumentFormat)] {
        var results: [(String, DocumentFormat)] = []
        let fm = FileManager.default

        guard let enumerator = fm.enumerator(atPath: directoryPath) else { return results }

        for relativePath in enumerator {
            guard let relative = relativePath as? String else { continue }
            let fullPath = (directoryPath as NSString).appendingPathComponent(relative)

            // Skip hidden directories and files
            let components = (relative as NSString).pathComponents
            if components.contains(where: { $0.hasPrefix(".") }) {
                enumerator.skipDescendants()
                continue
            }

            // Skip macOS bundles
            let ext = (relative as NSString).pathExtension.lowercased()
            if bundleExtensions.contains(ext) {
                enumerator.skipDescendants()
                continue
            }

            // Check if it's a supported file
            guard isSupported(filePath: fullPath) else { continue }

            // Skip already-optimized files
            let stem = (fullPath as NSString).deletingPathExtension
            if stem.hasSuffix("--optimized") { continue }

            // Skip directories (only interested in files)
            var isDir: ObjCBool = false
            fm.fileExists(atPath: fullPath, isDirectory: &isDir)
            if isDir.boolValue { continue }

            if let format = detect(filePath: fullPath) {
                results.append((fullPath, format))
            }
        }

        return results.sorted { $0.0 < $1.0 }
    }
}
