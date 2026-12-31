import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import os.log

/// Processes images inside an extracted office document.
///
/// Strategy: Use ImageMagick (`magick`) when available for best JPEG compression
/// (libjpeg with chroma subsampling and optimized Huffman tables). Fall back to
/// CoreImage/ImageIO with binary-search quality when ImageMagick is not installed.
final class ImageProcessor {

    private static let logger = Logger(subsystem: "net.wastlund.DocCompressor", category: "ImageProcessor")

    private let settings: CompressionSettings
    private let context = CIContext()
    private let lock = NSLock()
    private var convertedStems = Set<String>() // PNG stems that became JPG

    /// Called for each image processed: (currentIndex, totalCount, fileName).
    var onProgress: ((Int, Int, String) -> Void)?

    /// Is ImageMagick's `magick` available? (resolved via the shared ToolLocator)
    static var imagemagickAvailable: Bool { ToolLocator.shared.path(for: .imagemagick) != nil }

    /// Is `pngquant` available? (resolved via the shared ToolLocator)
    static var pngquantAvailable: Bool { ToolLocator.shared.path(for: .pngquant) != nil }

    /// Test hook exposing the resolved binary path.
    static var pngquantBinaryPathForTesting: String? { ToolLocator.shared.path(for: .pngquant) }

    /// Filename patterns suggesting the image should stay as PNG (icons, logos, etc.)
    private static let pngKeepPatterns: [String] = [
        "icon", "logo", "button", "icon_", "_icon",
        "transparent", "alpha", "ui_", "emoji",
        "line", "diagram", "screenshot", "chart"
    ]

    /// Image extensions we know how to process.
    private static let processableExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "bmp", "tiff", "tif"
    ]

    // Result counters
    private(set) var imagesProcessed = 0
    private(set) var imagesResized = 0
    private(set) var imagesConverted = 0

    init(settings: CompressionSettings) {
        self.settings = settings
    }

    // MARK: - Public API

    /// Process all images in the `media/` directory of an extracted office document.
    /// - Parameter mediaDir: URL of the `media/` directory.
    /// - Returns: Set of filename stems that were converted from PNG to JPG.
    func processAllImages(in mediaDir: URL) -> Set<String> {
        lock.lock()
        convertedStems.removeAll()
        imagesProcessed = 0
        imagesResized = 0
        imagesConverted = 0
        lock.unlock()

        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: nil) else {
            return convertedStems
        }

        // Pre-filter to processable files so we can report accurate totals
        let processable = files.filter { Self.processableExtensions.contains($0.pathExtension.lowercased()) }
        let total = processable.count

        if total == 0 { return convertedStems }

        // Parallel processing — DispatchQueue.concurrentPerform auto-uses all cores
        var completedCount = 0
        let countLock = NSLock()

        DispatchQueue.concurrentPerform(iterations: processable.count) { i in
            let file = processable[i]
            self.processImage(at: file)

            countLock.lock()
            completedCount += 1
            let current = completedCount
            countLock.unlock()

            // Dispatch progress to main thread for UI updates
            DispatchQueue.main.async { [weak self] in
                self?.onProgress?(current, total, file.lastPathComponent)
            }
        }

        return convertedStems
    }

    /// The set of PNG stems that were converted to JPG (for XML reference updates).
    var convertedPngStems: Set<String> { convertedStems }

    // MARK: - Single image processing

    /// Process a single image file. Access level `internal` so DocxProcessor can
    /// call it directly for thumbnail compression.
    func processImage(at url: URL) {
        let ext = url.pathExtension.lowercased()
        let fm = FileManager.default
        let originalSize = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              width > 0, height > 0 else {
            return
        }

        let needsResize = width > settings.maxWidth || height > settings.maxHeight
        let isPng = (ext == "png")
        let isJpeg = (ext == "jpg" || ext == "jpeg")

        // Determine if we should convert this PNG to JPEG
        var shouldConvertToJpg = false
        if isPng && settings.convertPngToJpg {
            shouldConvertToJpg = shouldConvertPngToJpg(at: url, width: width, height: height)
        }

        // For JPEGs: always try to re-compress to save space.
        // For PNGs: only process if resizing or converting.
        guard needsResize || shouldConvertToJpg || isJpeg || settings.stripMetadata else {
            return // Nothing to do
        }

        // Determine output path and type
        let outputURL: URL
        let outputType: UTType

        if shouldConvertToJpg {
            outputURL = url.deletingPathExtension().appendingPathExtension("jpg")
            outputType = .jpeg
            lock.lock()
            imagesConverted += 1
            convertedStems.insert(url.deletingPathExtension().lastPathComponent)
            lock.unlock()
        } else if isPng {
            outputURL = url
            outputType = .png
        } else {
            outputURL = url
            outputType = .jpeg
        }

        if needsResize {
            lock.lock()
            imagesResized += 1
            lock.unlock()
        }

        // Write to a temp file first, then only replace original if smaller
        let tempOutputURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("doc-compressor-\(UUID().uuidString).\(outputType.preferredFilenameExtension ?? "dat")")

        // Choose the best encoder
        if outputType == .jpeg && Self.imagemagickAvailable {
            writeJpegWithImageMagick(at: url, to: tempOutputURL, originalWidth: width, originalHeight: height,
                                     needsResize: needsResize, shouldConvert: shouldConvertToJpg)
        } else if outputType == .jpeg {
            writeJpegWithCoreImage(source: source, to: tempOutputURL, originalWidth: width, originalHeight: height,
                                   needsResize: needsResize, maxBytes: originalSize)
        } else if outputType == .png && Self.pngquantAvailable {
            // pngquant does lossy palette quantisation (up to 256 colors) —
            // far smaller than Apple's PNG encoder for slide art.
            writePngWithPngquant(at: url, to: tempOutputURL, needsResize: needsResize)
        } else {
            // PNG or other — use CoreImage
            writePngWithCoreImage(source: source, to: tempOutputURL, originalWidth: width, originalHeight: height,
                                  needsResize: needsResize)
        }

        let newSize = (try? fm.attributesOfItem(atPath: tempOutputURL.path)[.size] as? Int64) ?? Int64.max

        // Never replace the original with a larger file — even when a resize or
        // conversion was performed. A re-encoded image can outgrow its source
        // (e.g. Apple's PNG encoder inflating an already-optimized PNG), which
        // would make the whole document larger.
        if newSize >= originalSize {
            try? fm.removeItem(at: tempOutputURL)
            return
        }

        try? fm.removeItem(at: url)
        try? fm.moveItem(at: tempOutputURL, to: outputURL)

        lock.lock()
        imagesProcessed += 1
        lock.unlock()
    }

    // MARK: - ImageMagick JPEG encoder (best compression)

    /// Write JPEG using ImageMagick. Produces much smaller files than Apple's encoder
    /// thanks to libjpeg's chroma subsampling and optimized Huffman tables.
    /// Calls `magick` directly via Process (no shell invocation — no quoting needed).
    private func writeJpegWithImageMagick(
        at inputURL: URL,
        to outputURL: URL,
        originalWidth: Int,
        originalHeight: Int,
        needsResize: Bool,
        shouldConvert: Bool
    ) {
        guard let magickPath = ToolLocator.shared.path(for: .imagemagick) else { return }

        var args: [String] = [inputURL.path]

        // Resize if needed
        if needsResize {
            args.append("-resize")
            args.append("\(settings.maxWidth)x\(settings.maxHeight)>")
        }

        // Strip metadata
        if settings.stripMetadata {
            args.append("-strip")
        }

        // JPEG quality and output
        args.append("-quality")
        args.append("\(settings.jpegQuality)")
        args.append(outputURL.path)

        // Call magick directly — Process.arguments handles paths safely without shell quoting
        let process = Process()
        process.executableURL = URL(fileURLWithPath: magickPath)
        process.arguments = args

        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            // ImageMagick failed to launch — fall back to CoreImage
            Self.logger.warning("ImageMagick launch failed, falling back to CoreImage: \(error.localizedDescription, privacy: .public)")
            guard let source = CGImageSourceCreateWithURL(inputURL as CFURL, nil) else { return }
            writeJpegWithCoreImage(
                source: source,
                to: outputURL,
                originalWidth: originalWidth,
                originalHeight: originalHeight,
                needsResize: needsResize,
                maxBytes: Int64.max // Don't limit — must produce output for resize/conversion
            )
        }
    }

    // MARK: - pngquant PNG encoder (best compression)

    /// Write PNG using pngquant: resize with CoreImage (Lanczos) if needed, then
    /// quantise to at most 256 colors with pngquant. Falls back to CoreImage
    /// when pngquant fails. Output larger than the input is discarded by the
    /// caller's size guard, so a failure here just means "no change".
    private func writePngWithPngquant(
        at inputURL: URL,
        to outputURL: URL,
        needsResize: Bool
    ) {
        guard let pngquantPath = ToolLocator.shared.path(for: .pngquant) else { return }

        // pngquant reads from stdin or a file and writes with --output;
        // give it a pre-resized temp file so quantisation runs on final pixels.
        let resizedURL: URL
        if needsResize {
            let tmpResized = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("doc-compressor-resize-\(UUID().uuidString).png")
            guard let source = CGImageSourceCreateWithURL(inputURL as CFURL, nil) else { return }
            writePngWithCoreImage(source: source, to: tmpResized, originalWidth: 0, originalHeight: 0, needsResize: true)
            resizedURL = tmpResized
        } else {
            resizedURL = inputURL
        }
        defer {
            if needsResize { try? FileManager.default.removeItem(at: resizedURL) }
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: pngquantPath)
        process.arguments = [
            "--force",                       // overwrite output if it exists
            "--skip-if-larger",              // never produce a bigger file
            "--speed", "1",                  // best quality quantisation
            "--quality", "65-95",            // bail out if quality would drop below 65
            "256",                           // max palette size
            "--output", outputURL.path,
            resizedURL.path
        ]

        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            // pngquant failed to launch — fall back to CoreImage
            Self.logger.warning("pngquant launch failed, falling back to CoreImage: \(error.localizedDescription, privacy: .public)")
            guard let source = CGImageSourceCreateWithURL(inputURL as CFURL, nil) else { return }
            writePngWithCoreImage(source: source, to: outputURL, originalWidth: 0, originalHeight: 0, needsResize: needsResize)
        }
    }

    // MARK: - CoreImage JPEG encoder (fallback)

    /// Write JPEG using Apple's CoreImage/ImageIO with binary search for best quality.
    /// Less efficient than ImageMagick but requires no external dependencies.
    private func writeJpegWithCoreImage(
        source: CGImageSource,
        to outputURL: URL,
        originalWidth: Int,
        originalHeight: Int,
        needsResize: Bool,
        maxBytes: Int64
    ) {
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        var ciImage = CIImage(cgImage: cgImage)

        if needsResize {
            ciImage = resize(ciImage: ciImage, originalWidth: originalWidth, originalHeight: originalHeight)
        }

        guard let cgOutput = context.createCGImage(ciImage, from: ciImage.extent) else { return }

        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory
        let userQuality = Double(settings.jpegQuality) / 100.0

        // Binary search: find highest quality that's still smaller than maxBytes
        var lo = 0.10
        var hi = userQuality
        var bestQuality: Double?

        for _ in 0..<8 {
            let mid = (lo + hi) / 2.0
            let tmpURL = tmpDir.appendingPathComponent("jpeg-search-\(UUID().uuidString).jpg")

            if let dest = CGImageDestinationCreateWithURL(tmpURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, cgOutput, [kCGImageDestinationLossyCompressionQuality: mid] as CFDictionary)
                CGImageDestinationFinalize(dest)

                let size = (try? fm.attributesOfItem(atPath: tmpURL.path)[.size] as? Int64) ?? Int64.max
                try? fm.removeItem(at: tmpURL)

                if size < maxBytes {
                    bestQuality = mid
                    lo = mid
                } else {
                    hi = mid
                }
            }
        }

        let finalQuality = bestQuality ?? userQuality

        if let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, cgOutput, [kCGImageDestinationLossyCompressionQuality: finalQuality] as CFDictionary)
            CGImageDestinationFinalize(dest)
        }
    }

    // MARK: - CoreImage PNG encoder

    private func writePngWithCoreImage(
        source: CGImageSource,
        to outputURL: URL,
        originalWidth: Int,
        originalHeight: Int,
        needsResize: Bool
    ) {
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        var ciImage = CIImage(cgImage: cgImage)

        if needsResize {
            ciImage = resize(ciImage: ciImage, originalWidth: originalWidth, originalHeight: originalHeight)
        }

        writeImage(ciImage, to: outputURL, type: .png)
    }

    // MARK: - Resize

    private func resize(ciImage: CIImage, originalWidth: Int, originalHeight: Int) -> CIImage {
        let widthRatio = CGFloat(settings.maxWidth) / CGFloat(originalWidth)
        let heightRatio = CGFloat(settings.maxHeight) / CGFloat(originalHeight)
        let scale = min(widthRatio, heightRatio)

        guard let filter = CIFilter(name: "CILanczosScaleTransform") else { return ciImage }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(NSNumber(value: Float(scale)), forKey: kCIInputScaleKey)
        filter.setValue(NSNumber(value: 1.0), forKey: kCIInputAspectRatioKey)

        return filter.outputImage ?? ciImage
    }

    // MARK: - Generic write (PNG, etc.)

    private func writeImage(_ ciImage: CIImage, to url: URL, type: UTType) {
        guard let cgOutput = context.createCGImage(ciImage, from: ciImage.extent) else { return }

        let options: [CFString: Any] = [:]
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, cgOutput, options as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    // MARK: - PNG conversion decision

    private func shouldConvertPngToJpg(at url: URL, width: Int, height: Int) -> Bool {
        let filename = url.deletingPathExtension().lastPathComponent.lowercased()

        for pattern in Self.pngKeepPatterns {
            if filename.contains(pattern) { return false }
        }

        if width <= 64 && height <= 64 { return false }

        return !hasAlphaChannel(at: url)
    }

    // MARK: - Alpha detection

    private func hasAlphaChannel(at url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return true
        }

        let alphaInfo = cgImage.alphaInfo
        let hasAlpha = (alphaInfo == .premultipliedLast ||
                        alphaInfo == .premultipliedFirst ||
                        alphaInfo == .last ||
                        alphaInfo == .first)

        if !hasAlpha { return false }

        // Sample pixels to check for actual transparency
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return hasAlpha }

        let sampleSize = min(100, min(width, height))
        let sampleScale = CGFloat(sampleSize) / CGFloat(max(width, height))
        let sampleWidth = max(1, Int(CGFloat(width) * sampleScale))
        let sampleHeight = max(1, Int(CGFloat(height) * sampleScale))

        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let bitmapContext = CGContext(
            data: nil, width: sampleWidth, height: sampleHeight,
            bitsPerComponent: 8, bytesPerRow: sampleWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo.rawValue
        ) else { return hasAlpha }

        bitmapContext.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleWidth, height: sampleHeight))

        guard let data = bitmapContext.data else { return hasAlpha }
        let buffer = data.bindMemory(to: UInt8.self, capacity: sampleWidth * sampleHeight * 4)

        for y in 0..<sampleHeight {
            for x in 0..<sampleWidth {
                let offset = (y * sampleWidth + x) * 4
                if buffer[offset + 3] < 255 { return true }
            }
        }

        return false
    }
}
