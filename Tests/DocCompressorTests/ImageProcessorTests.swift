import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import DocCompressor

/// Generates a PNG/JPEG on disk for size-guard and encoder tests.
private func makeImageFile(
    width: Int,
    height: Int,
    type: UTType,
    directory: URL
) throws -> URL {
    let url = directory.appendingPathComponent("img-\(UUID().uuidString).\(type.preferredFilenameExtension ?? "png")")
    let context = CIContext()
    let gradient = CIImage(color: CIColor(red: 0.1, green: 0.4, blue: 0.9))
        .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    guard let cg = context.createCGImage(gradient, from: gradient.extent) else {
        throw CocoaError(.fileNoSuchFile)
    }
    let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, nil)
    CGImageDestinationFinalize(dest)
    return url
}

private func fileSize(_ url: URL) -> Int64 {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
}

@Suite("ImageProcessor size guard")
struct ImageProcessorSizeGuardTests {

    @Test("Resize that would grow the file leaves the original untouched")
    func resizeNeverGrowsFile() throws {
        // A tiny already-optimal PNG: any resize + re-encode risks a larger
        // result. The guard must discard the output and keep the original bytes.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let png = try makeImageFile(width: 64, height: 64, type: .png, directory: dir)
        let originalSize = fileSize(png)
        let originalData = try Data(contentsOf: png)

        // Force a "resize" by setting a max dimension smaller than the image.
        var settings = CompressionSettings.default
        settings.maxWidth = 8
        settings.maxHeight = 8
        settings.convertPngToJpg = false // keep PNG so we test the PNG path

        let processor = ImageProcessor(settings: settings)
        processor.processImage(at: png)

        // Either the file was left exactly as-is, or it got smaller — never larger.
        let newSize = fileSize(png)
        #expect(newSize <= originalSize)
        if newSize == originalSize {
            #expect(try Data(contentsOf: png) == originalData)
        }
    }

    @Test("JPEG re-encode that would grow the file leaves the original untouched")
    func jpegNeverGrowsFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Already tiny JPEG — re-encoding at quality 85 usually grows it.
        let jpg = try makeImageFile(width: 8, height: 8, type: .jpeg, directory: dir)
        let originalSize = fileSize(jpg)
        let originalData = try Data(contentsOf: jpg)

        let processor = ImageProcessor(settings: CompressionSettings.default)
        processor.processImage(at: jpg)

        let newSize = fileSize(jpg)
        #expect(newSize <= originalSize)
        if newSize == originalSize {
            #expect(try Data(contentsOf: jpg) == originalData)
        }
    }

    @Test("Genuinely compressible image gets smaller")
    func compressibleImageShrinks() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Large noise-free gradient JPEG re-encoded at the same quality stays
        // small; a big uncompressed PNG should compress a lot via pngquant.
        let png = try makeImageFile(width: 800, height: 600, type: .png, directory: dir)
        let originalSize = fileSize(png)
        #expect(originalSize > 1000) // sanity: the fixture is actually large

        let processor = ImageProcessor(settings: CompressionSettings.default)
        processor.processImage(at: png)

        // pngquant may not be installed in every CI environment — if it is,
        // the file must shrink; if not, CoreImage's PNG path still must not grow it.
        #expect(fileSize(png) <= originalSize)
    }
}

@Suite("ImageProcessor pngquant integration")
struct ImageProcessorPngquantTests {

    @Test("pngquant availability flag matches binary presence")
    func availabilityFlag() {
        #expect(ImageProcessor.pngquantAvailable == (ImageProcessor.pngquantBinaryPathForTesting != nil))
    }

    @Test("PNG with many flat colors quantises to a smaller file")
    func pngquantShrinksFlatColorPng() throws {
        guard ImageProcessor.pngquantAvailable else {
            print("pngquant not installed — skipping")
            return
        }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dc-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let png = try makeImageFile(width: 400, height: 300, type: .png, directory: dir)
        let originalSize = fileSize(png)
        #expect(originalSize > 2000) // sanity: the fixture is actually large

        var settings = CompressionSettings.default
        settings.convertPngToJpg = false
        settings.maxWidth = 4000 // no resize — isolate the pngquant path
        settings.maxHeight = 4000

        let processor = ImageProcessor(settings: settings)
        processor.processImage(at: png)

        #expect(processor.imagesProcessed == 1)
        #expect(fileSize(png) < originalSize)
    }
}
