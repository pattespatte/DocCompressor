import Foundation

/// Progress information reported during document processing.
struct ProgressReport: Sendable {
    let currentImage: Int
    let totalImages: Int
    let fileName: String
}

/// Protocol for format-specific compression pipelines.
///
/// Each Office format (DOCX, PPTX, XLSX) implements this protocol
/// to define format-specific behavior while sharing the common pipeline:
/// extract → process images → remove unused → update XML → repack.
protocol CompressionPipeline {
    var format: DocumentFormat { get }
    var settings: CompressionSettings { get }
    var onProgress: ((ProgressReport) -> Void)? { get set }

    /// Compress an Office document file.
    /// - Parameters:
    ///   - inputPath: Absolute path to the source file.
    ///   - replaceOriginal: If true, overwrite source. If false, create `name--optimized.ext`.
    ///   - verbose: Print detailed progress.
    ///   - outputPathOverride: If provided, write to this path instead (preview mode).
    /// - Returns: A `CompressionResult` with statistics.
    func process(
        inputPath: String,
        replaceOriginal: Bool,
        verbose: Bool,
        outputPathOverride: String?
    ) -> CompressionResult
}

// MARK: - Shared pipeline helpers

extension CompressionPipeline {

    /// Build the output path based on replacement mode.
    func determineOutputPath(
        inputURL: URL,
        replaceOriginal: Bool,
        outputPathOverride: String?
    ) -> String {
        if let override = outputPathOverride {
            return override
        } else if replaceOriginal {
            return inputURL.path
        } else {
            let dir = inputURL.deletingLastPathComponent()
            let stem = inputURL.deletingPathExtension().lastPathComponent
            return dir.appendingPathComponent("\(stem)--optimized.\(format.fileExtension)").path
        }
    }

    /// Make a result for error cases.
    func errorResult(
        inputPath: String,
        outputPath: String,
        originalSize: Int64 = 0,
        imagesProcessed: Int = 0,
        imagesResized: Int = 0,
        imagesConverted: Int = 0,
        unusedFilesRemoved: Int = 0,
        fontsRemoved: Int = 0,
        oleObjectsRemoved: Int = 0,
        thumbnailCompressed: Bool = false,
        error: String
    ) -> CompressionResult {
        CompressionResult(
            inputPath: inputPath,
            outputPath: outputPath,
            originalSize: originalSize,
            compressedSize: 0,
            imagesProcessed: imagesProcessed,
            imagesResized: imagesResized,
            imagesConverted: imagesConverted,
            unusedFilesRemoved: unusedFilesRemoved,
            fontsRemoved: fontsRemoved,
            oleObjectsRemoved: oleObjectsRemoved,
            thumbnailCompressed: thumbnailCompressed,
            format: format,
            error: error
        )
    }
}
