import Foundation
import Testing
@testable import DocCompressor

@Suite("FormatDetector")
struct FormatDetectorTests {

    @Test("Detects .docx files")
    func detectDocx() {
        let format = FormatDetector.detect(filePath: "/path/to/file.docx")
        #expect(format == .docx)
    }

    @Test("Detects .pptx files")
    func detectPptx() {
        let format = FormatDetector.detect(filePath: "/path/to/file.pptx")
        #expect(format == .pptx)
    }

    @Test("Detects .xlsx files")
    func detectXlsx() {
        let format = FormatDetector.detect(filePath: "/path/to/file.xlsx")
        #expect(format == .xlsx)
    }

    @Test("Returns nil for unsupported formats")
    func detectUnsupported() {
        #expect(FormatDetector.detect(filePath: "/path/to/file.pdf") == nil)
        #expect(FormatDetector.detect(filePath: "/path/to/file.txt") == nil)
    }

    @Test("Case insensitive detection")
    func caseInsensitive() {
        #expect(FormatDetector.detect(filePath: "/path/to/FILE.DOCX") == .docx)
        #expect(FormatDetector.detect(filePath: "/path/to/File.Pptx") == .pptx)
    }

    @Test("Detects from URL")
    func detectFromURL() {
        let url = URL(fileURLWithPath: "/path/to/file.xlsx")
        #expect(FormatDetector.detect(url: url) == .xlsx)
    }

    @Test("isSupported checks")
    func isSupported() {
        #expect(FormatDetector.isSupported(filePath: "test.docx") == true)
        #expect(FormatDetector.isSupported(filePath: "test.pdf") == false)
    }
}

@Suite("DocumentFormat")
struct DocumentFormatTests {

    @Test("DOCX paths are correct")
    func docxPaths() {
        #expect(DocumentFormat.docx.mediaPath == "word/media")
        #expect(DocumentFormat.docx.fontsPath == "word/fonts")
        #expect(DocumentFormat.docx.embeddingsPath == "word/embeddings")
        #expect(DocumentFormat.docx.xmlPrefix == "word")
        #expect(DocumentFormat.docx.supportsFontRemoval == true)
        #expect(DocumentFormat.docx.supportsOleRemoval == true)
    }

    @Test("PPTX paths are correct")
    func pptxPaths() {
        #expect(DocumentFormat.pptx.mediaPath == "ppt/media")
        #expect(DocumentFormat.pptx.fontsPath == "ppt/fonts")
        #expect(DocumentFormat.pptx.xmlPrefix == "ppt")
    }

    @Test("XLSX paths are correct and has no font/OLE support")
    func xlsxPaths() {
        #expect(DocumentFormat.xlsx.mediaPath == "xl/media")
        #expect(DocumentFormat.xlsx.supportsFontRemoval == false)
        #expect(DocumentFormat.xlsx.supportsOleRemoval == false)
    }

    @Test("Display names")
    func displayNames() {
        #expect(DocumentFormat.docx.displayName == "DOCX")
        #expect(DocumentFormat.pptx.displayName == "PPTX")
        #expect(DocumentFormat.xlsx.displayName == "XLSX")
    }
}

@Suite("CompressionSettings")
struct CompressionSettingsTests {

    @Test("Default values are correct")
    func defaults() {
        let s = CompressionSettings.default
        #expect(s.maxWidth == 1920)
        #expect(s.maxHeight == 1920)
        #expect(s.jpegQuality == 85)
        #expect(s.convertPngToJpg == true)
        #expect(s.removeUnusedMedia == true)
        #expect(s.removeFonts == true)
        #expect(s.removeOleObjects == true)
        #expect(s.stripMetadata == true)
        #expect(s.compressThumbnail == true)
    }
}

@Suite("CompressionResult")
struct CompressionResultTests {

    @Test("Savings calculation")
    func savings() {
        let result = CompressionResult(
            inputPath: "/test.docx", outputPath: "/out.docx",
            originalSize: 1000, compressedSize: 600,
            imagesProcessed: 5, imagesResized: 3, imagesConverted: 1,
            unusedFilesRemoved: 2, fontsRemoved: 1, oleObjectsRemoved: 0,
            thumbnailCompressed: true, format: .docx,
            error: nil
        )
        #expect(result.savedBytes == 400)
        #expect(result.savingsPercent == 40.0)
        #expect(result.isSuccess == true)
    }

    @Test("Error result is not success")
    func errorResult() {
        let result = CompressionResult(
            inputPath: "/test.docx", outputPath: "",
            originalSize: 0, compressedSize: 0,
            imagesProcessed: 0, imagesResized: 0, imagesConverted: 0,
            unusedFilesRemoved: 0, fontsRemoved: 0, oleObjectsRemoved: 0,
            thumbnailCompressed: false, format: .docx,
            error: "Some error"
        )
        #expect(result.isSuccess == false)
        #expect(result.error == "Some error")
    }
}
