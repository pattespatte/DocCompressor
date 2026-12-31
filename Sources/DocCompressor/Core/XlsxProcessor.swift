import Foundation
import os.log

/// Orchestrates the full XLSX compression pipeline:
/// extract → process images → remove unused → update XML → repack → restore mtime.
///
/// XLSX differs from DOCX/PPTX:
/// - No embedded fonts to remove
/// - No OLE objects to remove
/// - Media in `xl/media/`, relationships in `xl/drawings/_rels/` and `xl/worksheets/_rels/`
final class XlsxProcessor: CompressionPipeline {

    private static let logger = Logger(subsystem: "net.wastlund.DocCompressor", category: "XlsxProcessor")

    let format: DocumentFormat = .xlsx
    let settings: CompressionSettings
    var onProgress: ((ProgressReport) -> Void)?

    init(settings: CompressionSettings) {
        self.settings = settings
    }

    // MARK: - CompressionPipeline

    func process(
        inputPath: String,
        replaceOriginal: Bool = false,
        verbose: Bool = false,
        outputPathOverride: String? = nil
    ) -> CompressionResult {
        let url = URL(fileURLWithPath: inputPath)

        // Validate input
        guard url.pathExtension.lowercased() == "xlsx" else {
            return errorResult(inputPath: inputPath, outputPath: "", error: "Not a .xlsx file: \(inputPath)")
        }

        let fm = FileManager.default
        guard let inputAttrs = try? fm.attributesOfItem(atPath: inputPath),
              let originalSize = inputAttrs[.size] as? Int64 else {
            return errorResult(inputPath: inputPath, outputPath: "", error: "Cannot read file: \(inputPath)")
        }

        let outputPath = determineOutputPath(inputURL: url, replaceOriginal: replaceOriginal, outputPathOverride: outputPathOverride)
        let originalModDate = inputAttrs[.modificationDate] as? Date

        if verbose { fputs("Extracting \(url.lastPathComponent)...\n", stderr) }
        Self.logger.info("Processing: \(url.lastPathComponent, privacy: .public)")

        // Step 1: Extract
        let extractedDir: URL
        do {
            extractedDir = try ZipHelper.extract(zipPath: inputPath, verbose: verbose)
        } catch {
            Self.logger.error("Extract failed: \(error.localizedDescription, privacy: .public)")
            return errorResult(inputPath: inputPath, outputPath: outputPath, originalSize: originalSize, error: error.localizedDescription)
        }

        defer {
            try? fm.removeItem(at: extractedDir)
        }

        // Step 2: Process images
        let mediaDir = extractedDir.appendingPathComponent(format.mediaPath)
        var convertedStems = Set<String>()
        var imgProcessed = 0, imgResized = 0, imgConverted = 0

        if fm.fileExists(atPath: mediaDir.path) {
            let imageProcessor = ImageProcessor(settings: settings)
            imageProcessor.onProgress = { [weak self] current, total, name in
                self?.onProgress?(ProgressReport(currentImage: current, totalImages: total, fileName: name))
            }
            convertedStems = imageProcessor.processAllImages(in: mediaDir)
            imgProcessed = imageProcessor.imagesProcessed
            imgResized = imageProcessor.imagesResized
            imgConverted = imageProcessor.imagesConverted
            if verbose { fputs("  Images: \(imgProcessed) processed, \(imgResized) resized, \(imgConverted) converted\n", stderr) }
        }

        // Step 2.5: Compress thumbnail
        var thumbnailCompressed = false
        if settings.compressThumbnail {
            let thumbnailPath = extractedDir.appendingPathComponent("docProps/thumbnail.jpeg")
            if fm.fileExists(atPath: thumbnailPath.path) {
                if verbose { fputs("  Compressing thumbnail...\n", stderr) }
                onProgress?(ProgressReport(currentImage: 0, totalImages: 1, fileName: "thumbnail.jpeg"))
                let originalThumbSize = (try? fm.attributesOfItem(atPath: thumbnailPath.path)[.size] as? Int64) ?? 0
                let thumbProcessor = ImageProcessor(settings: settings)
                thumbProcessor.processImage(at: thumbnailPath)
                let newThumbSize = (try? fm.attributesOfItem(atPath: thumbnailPath.path)[.size] as? Int64) ?? originalThumbSize
                thumbnailCompressed = newThumbSize < originalThumbSize
                if verbose && thumbnailCompressed {
                    fputs("  Thumbnail: compressed \(CompressionResult.formatSize(originalThumbSize)) → \(CompressionResult.formatSize(newThumbSize))\n", stderr)
                }
            }
        }

        // Step 2.6: Update XML references for PNG→JPG conversions
        if !convertedStems.isEmpty {
            try? XmlHandler.updatePngToJpgReferences(in: extractedDir, convertedStems: convertedStems)
            if verbose { fputs("  Updated XML references for \(convertedStems.count) converted images\n", stderr) }
        }

        // Step 3: Remove unused media
        var unusedRemoved = 0
        if settings.removeUnusedMedia && fm.fileExists(atPath: mediaDir.path) {
            let referenced = XmlHandler.findReferencedMedia(in: extractedDir)
            if let files = try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: nil) {
                for file in files {
                    if !referenced.contains(file.lastPathComponent) {
                        try? fm.removeItem(at: file)
                        unusedRemoved += 1
                    }
                }
            }
            if verbose && unusedRemoved > 0 { fputs("  Removed \(unusedRemoved) unused media files\n", stderr) }
        }

        // XLSX: no font removal, no OLE removal

        // Step 6: Repack
        if verbose { fputs("  Repacking...\n", stderr) }

        let finalOutputPath: String
        let tempOutputForReplace: String?
        if outputPathOverride != nil {
            finalOutputPath = outputPath
            tempOutputForReplace = nil
        } else if replaceOriginal {
            let tmpOutput = fm.temporaryDirectory
                .appendingPathComponent("doc-compressor-\(UUID().uuidString).xlsx").path
            finalOutputPath = tmpOutput
            tempOutputForReplace = tmpOutput
        } else {
            finalOutputPath = outputPath
            tempOutputForReplace = nil
        }

        do {
            try ZipHelper.repack(sourceDir: extractedDir, outputPath: finalOutputPath, verbose: verbose)
        } catch {
            Self.logger.error("Repack failed: \(error.localizedDescription, privacy: .public)")
            return CompressionResult(
                inputPath: inputPath, outputPath: outputPath,
                originalSize: originalSize, compressedSize: 0,
                imagesProcessed: imgProcessed, imagesResized: imgResized, imagesConverted: imgConverted,
                unusedFilesRemoved: unusedRemoved, fontsRemoved: 0, oleObjectsRemoved: 0,
                thumbnailCompressed: thumbnailCompressed, format: format,
                error: error.localizedDescription
            )
        }

        // Replace original if requested
        if outputPathOverride == nil, replaceOriginal, let tempPath = tempOutputForReplace {
            try? fm.removeItem(atPath: inputPath)
            try? fm.moveItem(atPath: tempPath, toPath: inputPath)
        }

        // Restore modification date
        let targetPath: String
        if outputPathOverride != nil {
            targetPath = outputPath
        } else {
            targetPath = replaceOriginal ? inputPath : outputPath
            if let modDate = originalModDate {
                try? fm.setAttributes([.modificationDate: modDate], ofItemAtPath: targetPath)
            }
        }

        let compressedSize = (try? fm.attributesOfItem(atPath: targetPath)[.size] as? Int64) ?? 0

        if verbose {
            fputs("  Done: \(CompressionResult.formatSize(originalSize)) → \(CompressionResult.formatSize(compressedSize))\n", stderr)
        }
        Self.logger.info("Completed: \(url.lastPathComponent, privacy: .public) — \(CompressionResult.formatSize(originalSize)) → \(CompressionResult.formatSize(compressedSize))")

        return CompressionResult(
            inputPath: inputPath, outputPath: targetPath,
            originalSize: originalSize, compressedSize: compressedSize,
            imagesProcessed: imgProcessed, imagesResized: imgResized, imagesConverted: imgConverted,
            unusedFilesRemoved: unusedRemoved, fontsRemoved: 0, oleObjectsRemoved: 0,
            thumbnailCompressed: thumbnailCompressed, format: format,
            error: nil
        )
    }
}
