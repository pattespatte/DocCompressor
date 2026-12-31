import Foundation

/// Handles XML reference updates inside Office document bundles (DOCX, PPTX, XLSX).
///
/// Office files use `.rels` files to map relationship IDs to media paths,
/// and `[Content_Types].xml` to declare MIME types for file extensions.
/// When we convert a PNG to JPEG we must update both.
///
/// This handler is format-aware: it searches the correct subdirectory
/// (`word/`, `ppt/`, `xl/`) based on the document format.
enum XmlHandler {

    // MARK: - Pre-compiled regex patterns

    /// Matches `Target="…media/filename"` in .rels files (capture group 1 = filename).
    private static let mediaTargetRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"Target="[^"]*media/([^"]+)""#, options: [])
    }()

    /// Matches `<w:embeddedFont…>…</w:embeddedFont>` elements (DOCX).
    private static let docxEmbeddedFontRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"<w:embeddedFont[^>]*>.*?</w:embeddedFont>"#,
            options: [.dotMatchesLineSeparators]
        )
    }()

    /// Matches `<a:embeddedFont…>…</a:embeddedFont>` elements (PPTX).
    private static let pptxEmbeddedFontRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"<\w+:embeddedFont[^>]*>.*?</\w+:embeddedFont>"#,
            options: [.dotMatchesLineSeparators]
        )
    }()

    /// Matches `<Relationship … Target="fonts/…" />` self-closing elements.
    private static let fontRelRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"<Relationship[^>]*Target="[^"]*fonts/[^"]*"[^>]*/>"#,
            options: [.dotMatchesLineSeparators]
        )
    }()

    /// Matches `<Override PartName="/{prefix}/fonts/…" />` entries in [Content_Types].xml.
    private static func fontContentTypeRegex(prefix: String) -> NSRegularExpression {
        try! NSRegularExpression(
            pattern: "<Override[^>]*PartName=\"/\(prefix)/fonts/[^\"]*\"[^>]*/>",
            options: [.dotMatchesLineSeparators]
        )
    }

    /// Matches `<Default Extension="fntdata" …/>` entries in [Content_Types].xml.
    private static let fntdataDefaultRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"<Default[^>]*Extension="fntdata"[^>]*/>"#,
            options: [.dotMatchesLineSeparators]
        )
    }()

    /// Matches `<p:embeddedFontLst>…</p:embeddedFontLst>` in PPTX presentation.xml.
    private static let embeddedFontLstRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"<p:embeddedFontLst>.*?</p:embeddedFontLst>"#,
            options: [.dotMatchesLineSeparators]
        )
    }()

    // MARK: - Find referenced media

    /// Scan all `.rels` files and return the set of media filenames that are
    /// actually referenced in the document.
    static func findReferencedMedia(in extractedDir: URL) -> Set<String> {
        var referenced = Set<String>()
        let fm = FileManager.default

        // Walk all .rels files recursively
        if let enumerator = fm.enumerator(at: extractedDir, includingPropertiesForKeys: nil),
           let relsFiles = enumerator.allObjects as? [URL] {
            for file in relsFiles where file.pathExtension == "rels" {
                guard let content = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let range = NSRange(content.startIndex..., in: content)
                for match in mediaTargetRegex.matches(in: content, options: [], range: range) {
                    if let r = Range(match.range(at: 1), in: content) {
                        referenced.insert(String(content[r]))
                    }
                }
            }
        }

        return referenced
    }

    // MARK: - Update PNG → JPG references

    /// Update `.rels` files and `[Content_Types].xml` to reflect PNG→JPG conversions.
    /// - Parameters:
    ///   - extractedDir: The extracted temp directory.
    ///   - convertedStems: Set of filename stems (without extension) that were converted.
    static func updatePngToJpgReferences(in extractedDir: URL, convertedStems: Set<String>) throws {
        guard !convertedStems.isEmpty else { return }

        let fm = FileManager.default

        // Update all .rels files recursively
        if let enumerator = fm.enumerator(at: extractedDir, includingPropertiesForKeys: nil),
           let relsFiles = enumerator.allObjects as? [URL] {
            for file in relsFiles where file.pathExtension == "rels" {
                guard var content = try? String(contentsOf: file, encoding: .utf8) else { continue }
                var modified = false
                for stem in convertedStems {
                    // Handle both relative path styles: "../media/stem.png" and "media/stem.png"
                    let pngRef1 = "Target=\"../media/\(stem).png\""
                    let jpgRef1 = "Target=\"../media/\(stem).jpg\""
                    let pngRef2 = "Target=\"media/\(stem).png\""
                    let jpgRef2 = "Target=\"media/\(stem).jpg\""

                    if content.contains(pngRef1) {
                        content = content.replacingOccurrences(of: pngRef1, with: jpgRef1)
                        modified = true
                    }
                    if content.contains(pngRef2) {
                        content = content.replacingOccurrences(of: pngRef2, with: jpgRef2)
                        modified = true
                    }
                }
                if modified {
                    try content.write(to: file, atomically: true, encoding: .utf8)
                }
            }
        }

        // Update [Content_Types].xml — ensure jpg extension entry exists
        let contentTypesPath = extractedDir.appendingPathComponent("[Content_Types].xml")
        if let content = try? String(contentsOf: contentTypesPath, encoding: .utf8) {
            // Check if jpg extension is already declared.
            // Note: .jpg and .jpeg are different extensions in the OOXML spec —
            // we must register .jpg specifically when converting images to that extension.
            if !content.contains("Extension=\"jpg\"") {
                // Insert jpg entry before </Types>
                let insertion = "<Default Extension=\"jpg\" ContentType=\"image/jpeg\"/>"
                let updated = content.replacingOccurrences(of: "</Types>", with: "\(insertion)</Types>")
                try updated.write(to: contentTypesPath, atomically: true, encoding: .utf8)
            }
        }
    }

    // MARK: - Remove font references

    /// Remove embedded font entries for the given format prefix (`word`, `ppt`, `xl`).
    static func removeFontReferences(in extractedDir: URL, prefix: String) {
        // Remove font entries from fontTable.xml
        let fontTablePaths = [
            extractedDir.appendingPathComponent("\(prefix)/fontTable.xml"),
            extractedDir.appendingPathComponent("\(prefix)/fonts/fontTable.xml")
        ]
        let fontRegex = (prefix == "word") ? docxEmbeddedFontRegex : pptxEmbeddedFontRegex
        for fontTablePath in fontTablePaths {
            if var content = try? String(contentsOf: fontTablePath, encoding: .utf8) {
                content = removeMatches(of: fontRegex, from: content)
                try? content.write(to: fontTablePath, atomically: true, encoding: .utf8)
            }
        }

        // Remove font relationships from .rels files in the format subtree
        let subtreeDir = extractedDir.appendingPathComponent(prefix)
        let fm = FileManager.default
        if let enumerator = fm.enumerator(at: subtreeDir, includingPropertiesForKeys: nil),
           let relsFiles = enumerator.allObjects as? [URL] {
            for file in relsFiles where file.pathExtension == "rels" {
                if let content = try? String(contentsOf: file, encoding: .utf8) {
                    let updated = removeMatches(of: fontRelRegex, from: content)
                    if updated != content {
                        try? updated.write(to: file, atomically: true, encoding: .utf8)
                    }
                }
            }
        }

        // Remove font entries from [Content_Types].xml
        let contentTypesPath = extractedDir.appendingPathComponent("[Content_Types].xml")
        if var content = try? String(contentsOf: contentTypesPath, encoding: .utf8) {
            content = removeMatches(of: fontContentTypeRegex(prefix: prefix), from: content)
            content = removeMatches(of: fntdataDefaultRegex, from: content)
            try? content.write(to: contentTypesPath, atomically: true, encoding: .utf8)
        }

        // PPTX-specific: remove <p:embeddedFontLst> from presentation.xml
        if prefix == "ppt" {
            let presentationPath = extractedDir.appendingPathComponent("ppt/presentation.xml")
            if var content = try? String(contentsOf: presentationPath, encoding: .utf8) {
                content = removeMatches(of: embeddedFontLstRegex, from: content)
                content = content.replacingOccurrences(of: #"embedTrueTypeFonts="1""#, with: #"embedTrueTypeFonts="0""#)
                try? content.write(to: presentationPath, atomically: true, encoding: .utf8)
            }
        }
    }

    // MARK: - Private helpers

    /// Remove all regex matches from a string (reverse-order to preserve indices).
    private static func removeMatches(of regex: NSRegularExpression, from content: String) -> String {
        var result = content
        let range = NSRange(result.startIndex..., in: result)
        let matches = regex.matches(in: result, options: [], range: range)
        for match in matches.reversed() {
            if let r = Range(match.range, in: result) {
                result.removeSubrange(r)
            }
        }
        return result
    }
}
